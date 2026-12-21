using System.Net.Http;
using System.Buffers;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Security;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Runtime.Versioning;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

public sealed record CompanyXmlObservation(Guid Guid, string Company, string PayloadSha256)
{
    internal DateOnly? BooksFrom { get; init; }
    internal DateOnly? StartingFrom { get; init; }
    internal string? CurrencyCode { get; init; }
    internal string? CurrencySymbol { get; init; }
    internal string? CurrencyFormalName { get; init; }
    internal string? CompanyNumber { get; init; }
}

public partial class XmlTallyDataSource : ITallyDataSource
{
    internal static bool BusinessWritesHeld { get; } = true;
    private readonly HttpClient _http;
    private readonly ILogger<XmlTallyDataSource> _logger;
    private readonly TimeSpan _deadline;
    private static readonly ConcurrentDictionary<string, ProviderGate> Endpoints = new(StringComparer.OrdinalIgnoreCase);
    private sealed class ProviderGate
    {
        internal readonly SemaphoreSlim Lease = new(1, 1);
        internal long NextRequestAt;
        internal long LastCompletedAt;
        internal long LastExportMs;
        internal int LastExportBytes;
        internal bool CheckWindow;
    }
    internal static string? ProviderStateDirectory { get; set; }
    private static readonly string LegacyProviderStateDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "StockFlow", "tally-provider");
    private const int DefaultTimeoutSeconds = 30;
    private const int MaxResponseBytes = 8 * 1024 * 1024;
    private static readonly SearchValues<char> InvalidXmlControls = SearchValues.Create(
        "\u0000\u0001\u0002\u0003\u0004\u0005\u0006\u0007\u0008\u000B\u000C\u000E\u000F"
        + "\u0010\u0011\u0012\u0013\u0014\u0015\u0016\u0017\u0018\u0019\u001A\u001B\u001C\u001D\u001E\u001F");
    public const string ProviderHeldMessage = "Tally may still be processing. Check that reports navigate normally, then use Test Connection to resume.";
    public const string ReadOnlyProviderHeldMessage = "Tally is busy. The connector will check the enrolled company and resume synchronization automatically.";
    private const int UncertainProviderWork = 1;
    private const int ReadOnlyProviderWork = 2;
    internal static readonly TimeSpan ReadRecoveryDelay = TimeSpan.FromSeconds(30);

    internal static void ResetTestEndpoints() => ProviderStateDirectory = Path.Combine(Path.GetTempPath(),
        "stockflow-xml-tests", Environment.ProcessId.ToString(), Guid.NewGuid().ToString("N"));

    public XmlTallyDataSource(HttpClient http, ILogger<XmlTallyDataSource>? logger = null)
        : this(http, TimeSpan.FromSeconds(DefaultTimeoutSeconds), logger) { }

    internal XmlTallyDataSource(HttpClient http, TimeSpan deadline, ILogger<XmlTallyDataSource>? logger = null)
    {
        _http = http;
        _deadline = deadline;
        _logger = logger ?? NullLogger<XmlTallyDataSource>.Instance;
        _http.Timeout = Timeout.InfiniteTimeSpan;
    }

    // Only an explicitly requested, identity-checked company export may close an open circuit.
    public async Task ReestablishHealthAsync(string url, string expectedName, string expectedGuid, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(expectedName) || string.IsNullOrWhiteSpace(expectedGuid))
            throw new ArgumentException("A company name and GUID are required to reestablish Tally health.");
        await VerifyCompanyAsync(url, expectedName, expectedGuid, ct, healthCheck: true);
    }

    internal async Task RecoverEnrolledCompanyAsync(string endpoint, string name, Guid company,
        CancellationToken ct, Action? verifyRuntime = null, bool automatic = false)
    {
        verifyRuntime?.Invoke();
        var request = BuildCollectionRequest("StockFlowCompanies", "Company", null, "Name", "GUID");
        await PostXmlAsync(endpoint, request, ct, reply =>
        {
            RequireUnambiguousOpenCompany(ReadOpenCompanies(reply), name, company);
            verifyRuntime?.Invoke();
        }, automaticRecovery: automatic);
    }

    public async Task<bool> TestConnectionAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        try
        {
            var request = BuildCompanyRequest();
            await PostXmlAsync(dsnOrConnectionString, request, ct);
            return true;
        }
        catch { return false; }
    }

    public async Task<CompanyInfo?> GetCompanyAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildCompanyRequest();
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseCompany(xml);
    }

    public async Task<IReadOnlyList<GstRegistration>> GetGstRegistrationsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var request = BuildTaxUnitCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseGstRegistrations(xml);
    }

    public async Task<IReadOnlyList<LedgerGroup>> GetGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildGroupCollectionRequest(companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseGroups(xml);
    }

    public async Task<IReadOnlyList<LedgerGroup>> GetGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var request = BuildGroupCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseGroups(xml);
    }

    public async Task<IReadOnlyList<Ledger>> GetLedgersAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildLedgerCollectionRequest(companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseLedgers(xml);
    }

    public async Task<IReadOnlyList<Ledger>> GetLedgersVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var request = BuildLedgerCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseLedgers(xml);
    }

    public async Task<IReadOnlyList<StockMaster>> GetStockMastersVerifiedAsync(
        string dsnOrConnectionString,
        string expectedCompanyName,
        string expectedCompanyGuid,
        CancellationToken ct = default)
        => (await GetStockMastersAndGroupsVerifiedAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct)).Masters;

    internal async Task<(IReadOnlyList<StockMaster> Masters, IReadOnlyList<StockGroup> Groups)> GetStockMastersAndGroupsVerifiedAsync(
        string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct)
    {
        var verifiedCompany = await VerifyCompanyAsync(
            dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var groupXml = await PostXmlAsync(
            dsnOrConnectionString, BuildStockGroupCollectionRequest(verifiedCompany), ct);
        var groups = ParseStockGroups(groupXml);
        var request = BuildStockItemCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return (ParseStockMasters(xml, groups), groups);
    }

    public async Task<IReadOnlyList<VoucherType>> GetVoucherTypesAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildVoucherTypeCollectionRequest(companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseVoucherTypes(xml);
    }

    public async Task<IReadOnlyList<VoucherType>> GetVoucherTypesVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await ReadVoucherTypesForCompanyAsync(dsnOrConnectionString, verifiedCompany, ct);
    }

    internal async Task<IReadOnlyList<VoucherType>> ReadVoucherTypesForCompanyAsync(string endpoint, string? verifiedCompany,
        CancellationToken ct) => ParseVoucherTypes(await PostXmlAsync(endpoint, BuildVoucherTypeCollectionRequest(verifiedCompany), ct));

    public async Task<IReadOnlyList<StockGroup>> GetStockGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildStockGroupCollectionRequest(companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseStockGroups(xml);
    }

    public async Task<IReadOnlyList<StockGroup>> GetStockGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var request = BuildStockGroupCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseStockGroups(xml);
    }

    public async Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var request = BuildUnitCollectionRequest(companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseUnitsOfMeasure(xml);
    }

    public async Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        var request = BuildUnitCollectionRequest(verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseUnitsOfMeasure(xml);
    }

    public async Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default)
    {
        RequireFullVoucherRead(fromAlterId);
        var request = BuildVoucherCollectionRequest(null, null, companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseVouchers(xml);
    }

    public async Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, CancellationToken ct = default)
    {
        RequireFullVoucherRead(fromAlterId);
        if (fromDate.HasValue && toDate.HasValue && fromDate.Value > toDate.Value)
        {
            throw new ArgumentException($"FromDate ({fromDate:yyyyMMdd}) cannot be after ToDate ({toDate:yyyyMMdd})");
        }

        var request = BuildVoucherCollectionRequest(fromDate, toDate, companyName: null);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseVouchers(xml);
    }

    public async Task<IReadOnlyList<Voucher>> GetVouchersVerifiedAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        RequireFullVoucherRead(fromAlterId);
        if (fromDate.HasValue && toDate.HasValue && fromDate.Value > toDate.Value)
        {
            throw new ArgumentException($"FromDate ({fromDate:yyyyMMdd}) cannot be after ToDate ({toDate:yyyyMMdd})");
        }

        var verifiedCompany = await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);

        var request = BuildVoucherCollectionRequest(fromDate, toDate, verifiedCompany);
        var xml = await PostXmlAsync(dsnOrConnectionString, request, ct);
        return ParseVouchers(xml);
    }

    private static void RequireFullVoucherRead(long fromAlterId)
    {
        if (fromAlterId != 0)
            throw new NotSupportedException("Native voucher changes require a qualified bounded provider profile.");
    }

    // Metadata is intentionally a distinct API: callers needing accounting entries must use GetVouchersVerifiedAsync.
    public async Task<IReadOnlyList<Voucher>> GetVoucherMetadataVerifiedAsync(string url, DateTime? fromDate,
        DateTime? toDate, string expectedName, string expectedGuid, CancellationToken ct = default)
    {
        if (fromDate.HasValue && toDate.HasValue && fromDate > toDate)
            throw new ArgumentException("FromDate cannot be after ToDate.");
        var company = await VerifyCompanyAsync(url, expectedName, expectedGuid, ct);
        return ParseVouchers(await PostXmlAsync(url, BuildVoucherCollectionRequest(fromDate, toDate, company, metadataOnly: true), ct));
    }

    public async Task<IReadOnlyList<Voucher>> GetCompleteVouchersVerifiedAsync(string url, DateTime? fromDate,
        DateTime? toDate, string expectedName, string expectedGuid, CancellationToken ct = default,
        IProgress<SyncProgress>? progress = null)
    {
        if (fromDate.HasValue && toDate.HasValue && fromDate > toDate)
            throw new ArgumentException("FromDate cannot be after ToDate.");
        var company = await VerifyCompanyAsync(url, expectedName, expectedGuid, ct);
        progress?.Report(new("Reading voucher headers from Tally…"));
        var expected = await ReadVoucherCensusAsync(url, company, fromDate, toDate, ct);
        return await ReadWholeVouchersAsync(url, fromDate, toDate, company, expected, ct, progress);
    }

    internal async Task<IReadOnlyList<Voucher>> ReadLedgerVouchersAsync(string url, string name, Guid companyGuid,
        CancellationToken ct, IProgress<SyncProgress>? progress, IReadOnlyList<string>? voucherTypes = null,
        VoucherBrowseCache? browseCache = null)
    {
        var company = await VerifyCompanyAsync(url, name, companyGuid.ToString(), ct)
            ?? throw new InvalidDataException("The Tally company was not confirmed for voucher export.");
        var from = new DateTime(1900, 1, 1);
        var to = new DateTime(2099, 12, 31);
        progress?.Report(new("Reading Tally voucher headers…"));
        if (voucherTypes is not null)
        {
            var before = await ReadTypedVoucherCensusAsync(url, company, companyGuid, from, to, voucherTypes, ct);
            var result = new List<Voucher>(before.Count);
            var reused = 0;
            var observed = new List<(VoucherCensusRow Row, Voucher Detail)>();
            foreach (var day in before.Values.GroupBy(row => row.Date).OrderBy(group => group.Key))
            {
                var rows = day.ToArray();
                var recent = rows.Select(row => (Row: row, Data: browseCache?.Find(row))).ToArray();
                var missing = recent.Where(entry => entry.Data is null).Select(entry => entry.Row).ToArray();
                // Avoid unfiltered voucher detail collections. A small day can use the native
                // report directly. On busy days use individual named objects under the same limits.
                if (missing.Length != 0 && rows.Length <= 12
                    && await TryReadDayBookForBrowsingAsync(url, company, day.Key, rows, ct) is { } report
                    && missing.All(row => LedgerVoucherSync.HasOriginalDetails(report[row.MasterId])))
                {
                    // Check all rows already returned, including same-marker corrections.
                    foreach (var row in rows)
                    {
                        var value = ParseVouchers(new XDocument(new XElement("DATA", report[row.MasterId])),
                            strictWhole: true, ledgerBrowsing: true).Single();
                        observed.Add((row, value));
                        result.Add(value);
                    }
                }
                else
                {
                    foreach (var entry in recent.Where(entry => entry.Data is not null))
                    {
                        var value = VoucherBrowseCache.Read(entry.Data!);
                        result.Add(ParseVouchers(new XDocument(new XElement("DATA", value)), strictWhole: true, ledgerBrowsing: true).Single());
                        reused++;
                    }
                    foreach (var row in missing)
                    {
                        var detail = await ReadVoucherObjectAsync(url, row.MasterId, company, companyGuid.ToString("D"),
                            ct, strictWhole: true, ledgerBrowsing: true);
                        var node = XElement.Parse(detail.RawXml);
                        if (detail.AlterId != row.Key.Marker || detail.Date != row.Date || detail.VoucherType != row.VoucherType
                            || ReadFlag(node, "ISCANCELLED") != row.Cancelled || ReadFlag(node, "ISOPTIONAL") != row.Optional)
                            throw new InvalidDataException("Voucher details changed during the named-object read.");
                        result.Add(detail);
                        observed.Add((row, detail));
                    }
                }
                progress?.Report(new($"Reading ledger vouchers from Tally · {reused:N0} recent details reused", result.Count, before.Count));
            }
            var after = await ReadTypedVoucherCensusAsync(url, company, companyGuid, from, to, voucherTypes, ct);
            if (before.Count != after.Count || before.Any(pair => !after.TryGetValue(pair.Key, out var row) || row != pair.Value))
                throw new InvalidDataException("Voucher identities or posting status changed during the read.");
            await RequireExactCompanyAsync(url, name, companyGuid, ct);
            if (browseCache is not null)
                foreach (var (row, detail) in observed)
                    browseCache.Remember(row, detail);
            return result;
        }

        var opening = await ReadVoucherCensusAsync(url, company, from, to, ct);
        if (opening.Count > 100_000)
            throw new InvalidDataException("Tally returned more than 100,000 vouchers in this read.");
        var vouchers = await ReadWholeVouchersAsync(url, from, to, company, opening, ct, progress, strictWhole: true,
            ledgerBrowsing: true);
        var closing = await ReadVoucherCensusAsync(url, company, from, to, ct);
        if (opening.Count != closing.Count || opening.Any(row => !closing.TryGetValue(row.Key, out var last) || last != row.Value))
            throw new InvalidDataException("Vouchers changed in Tally during the read. Run Sync now again when Tally is idle.");
        await RequireExactCompanyAsync(url, name, companyGuid, ct);
        return vouchers;
    }

    internal async Task<Dictionary<long, VoucherCensusRow>> ReadTypedVoucherCensusAsync(string url, string company,
        Guid companyGuid, DateTime from, DateTime to, IReadOnlyList<string> types, CancellationToken ct,
        IEnumerable<VoucherCensusRow>? retainedAnchors = null, int anchorPageSize = 80,
        bool qualifyUnion = false, bool groupUnion = false)
    {
        var limit = qualifyUnion ? 256 : 96;
        if (anchorPageSize < 1 || anchorPageSize >= limit)
            throw new ArgumentOutOfRangeException(nameof(anchorPageSize));
        if (types.Count == 0 || types.Distinct(StringComparer.OrdinalIgnoreCase).Count() != types.Count)
            throw new InvalidDataException("A complete voucher type catalog is required for this read.");
        var result = new Dictionary<long, VoucherCensusRow>();
        var anchors = (retainedAnchors ?? []).ToLookup(row => row.VoucherType);
        if (qualifyUnion)
        {
            if (types.Count > 64)
                throw new InvalidDataException("The voucher type catalog exceeds the union qualification limit.");
            if (!groupUnion)
                await ReadPartitionAsync(types, anchors.SelectMany(group => group));
            else
            {
                var partition = new List<string>();
                var expectedRows = 0;
                foreach (var type in types.OrderByDescending(type => anchors[type].Count()))
                {
                    var count = anchors[type].Count();
                    if (partition.Count > 0 && expectedRows + count > anchorPageSize)
                    {
                        await ReadPartitionAsync(partition, partition.SelectMany(type => anchors[type]));
                        partition.Clear();
                        expectedRows = 0;
                    }
                    partition.Add(type);
                    expectedRows += count;
                }
                if (partition.Count > 0)
                    await ReadPartitionAsync(partition, partition.SelectMany(type => anchors[type]));
            }
            return result;
        }
        foreach (var type in types)
            await ReadPartitionAsync([type], anchors[type]);
        return result;

        async Task ReadPartitionAsync(IReadOnlyList<string> partition, IEnumerable<VoucherCensusRow> prior)
        {
            var boundaries = prior.Select(row => row.Key.Marker).Where(marker => marker < int.MaxValue)
                .Distinct().Order().Chunk(anchorPageSize).Where(page => page.Length == anchorPageSize).Select(page => page[^1]);
            var allowedTypes = partition.ToHashSet(StringComparer.Ordinal);
            var metadata = VoucherMetadata(company, from, to, qualifyUnion ? null : partition[0]);
            var lower = 0L;
            foreach (var upper in boundaries)
            {
                await ReadRangeAsync(lower, upper);
                lower = upper;
            }
            await ReadRangeAsync(lower, null);

            async Task ReadRangeAsync(long lower, long? upper)
            {
                var query = BoundAlterCollection(metadata, lower, upper, null, limit, dates: (from, to));
                if (qualifyUnion)
                    query = BuildVoucherUnionRequest(query, partition);
                var rows = await ReadVoucherAlterHeadersAsync(url, query, ct);
                if (rows.Length > limit)
                    throw new InvalidDataException("Tally exceeded the requested voucher page size.");
                if (rows.Any(row => (long?)row.Element("ALTERID") > int.MaxValue))
                    throw new InvalidDataException("The installed provider exceeded the proven voucher marker range.");
                if (rows.Length == limit)
                {
                    var pivot = rows.Select(row => (long?)row.Element("ALTERID") ?? 0).Order().ElementAt(limit / 2);
                    if (pivot <= lower || pivot >= (upper ?? int.MaxValue))
                        throw new InvalidDataException("A native marker tie exceeded its verified page capacity.");
                    await ReadRangeAsync(lower, pivot);
                    await ReadRangeAsync(pivot, upper);
                    return;
                }
                foreach (var row in rows)
                {
                    var id = (row.Element("GUID")?.Value ?? "").Trim().ToLowerInvariant();
                    var key = new TallyAlterKey((long?)row.Element("ALTERID") ?? 0, id);
                    var master = (long?)row.Element("MASTERID") ?? 0;
                    var date = ParseTallyDate(row.Element("DATE")?.Value);
                    if (!InsideWindow(key, companyGuid, lower, upper ?? int.MaxValue) || master is <= 0 or > uint.MaxValue
                        || !id.EndsWith($"-{master:x8}", StringComparison.Ordinal))
                        throw new InvalidDataException("The voucher type page returned an identity outside the exact company or marker bounds.");
                    var type = row.Element("VOUCHERTYPENAME")?.Value ?? "";
                    if (!allowedTypes.Contains(type) || date < from || date > to)
                        throw new InvalidDataException($"Tally returned a voucher outside the requested type or dates ({date:yyyy-MM-dd}).");
                    if (!result.TryAdd(master, new(key, master, date, ReadFlag(row, "ISCANCELLED"), ReadFlag(row, "ISOPTIONAL"), type))
                        || result.Count > 100_000)
                        throw new InvalidDataException("The voucher type page duplicated an identity or exceeded the capture capacity.");
                }
            }
        }
    }

    private async Task<Dictionary<long, (string Id, long Alter, DateTime Date)>> ReadVoucherCensusAsync(
        string url, string? company, DateTime? fromDate, DateTime? toDate, CancellationToken ct)
    {
        var metadata = await PostXmlAsync(url, BuildVoucherCollectionRequest(fromDate, toDate, company, metadataOnly: true), ct);
        ThrowIfTallyFailed(metadata);
        var headers = metadata.Descendants("VOUCHER").Where(node => node.HasElements).ToArray();
        var expected = new Dictionary<long, (string Id, long Alter, DateTime Date)>();
        var identities = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var node in headers)
        {
            var guid = node.Element("GUID")?.Value.Trim();
            var date = ParseTallyDate(node.Element("DATE")?.Value);
            if ((fromDate.HasValue || toDate.HasValue) && (date == DateTime.MinValue
                || (fromDate.HasValue && date < fromDate.Value.Date) || (toDate.HasValue && date > toDate.Value.Date)))
                throw new InvalidOperationException("Tally returned a voucher header outside the requested dates.");
            if (string.IsNullOrWhiteSpace(guid) || !identities.Add(guid)
                || !long.TryParse(node.Element("MASTERID")?.Value, out var masterId) || masterId <= 0
                || !long.TryParse(node.Element("ALTERID")?.Value, out var alterId) || alterId <= 0
                || !expected.TryAdd(masterId, (guid, alterId, date)))
                throw new InvalidOperationException("Voucher headers contain missing or duplicate source identities.");
        }
        return expected;
    }

    private async Task<IReadOnlyList<Voucher>> ReadWholeVouchersAsync(string url, DateTime? fromDate, DateTime? toDate,
        string? company, IReadOnlyDictionary<long, (string Id, long Alter, DateTime Date)> expected, CancellationToken ct,
        IProgress<SyncProgress>? progress = null, bool strictWhole = false, bool ledgerBrowsing = false)
    {
        var result = new Dictionary<long, Voucher>();
        var masterIds = expected.Keys.ToArray();
        progress?.Report(new("Reading vouchers from Tally", 0, masterIds.Length));
        var batchSize = 4;
        for (var offset = 0; offset < masterIds.Length;)
        {
            var ids = masterIds.Skip(offset).Take(batchSize).ToArray();
            var request = BuildVoucherCollectionRequest(fromDate, toDate, company, observation: ledgerBrowsing);
            var filter = string.Join(" OR ", ids.Select(id => FormattableString.Invariant($"$MasterID = {id}")));
            var started = Stopwatch.GetTimestamp();
            var bytes = 0;
            var page = await PostXmlAsync(url, WithVoucherFilter(request, filter), ct,
                observeBytes: size => bytes = size, diagnosticOperation: "voucher-detail-batch");
            var nodes = page.Descendants("VOUCHER").Where(node => node.HasElements).ToArray();
            var vouchers = ParseVouchers(page, strictWhole, ledgerBrowsing);
            var required = ids.ToHashSet();
            if (nodes.Length != ids.Length || vouchers.Count != ids.Length)
                throw new InvalidOperationException("Tally returned an incomplete voucher batch.");
            for (var i = 0; i < nodes.Length; i++)
            {
                var voucher = vouchers[i];
                if (!long.TryParse(nodes[i].Element("MASTERID")?.Value, out var masterId)
                    || !required.Remove(masterId) || !string.Equals(voucher.ExternalId, expected[masterId].Id,
                        strictWhole ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal)
                    || voucher.AlterId != expected[masterId].Alter || voucher.Date != expected[masterId].Date)
                    throw new InvalidOperationException("Voucher identities changed during extraction.");
                result.Add(masterId, voucher);
            }
            offset += ids.Length;
            progress?.Report(new("Reading vouchers from Tally", offset, masterIds.Length));
            batchSize = NextVoucherBatchSize(batchSize, Stopwatch.GetElapsedTime(started), bytes);
        }
        return masterIds.Select(id => result[id]).ToArray();
    }

    private static int NextVoucherBatchSize(int size, TimeSpan elapsed, int bytes) =>
        elapsed.TotalSeconds >= 2 || bytes >= MaxResponseBytes / 4 ? Math.Max(1, size / 2)
        : elapsed.TotalSeconds < 1 && bytes < MaxResponseBytes / 8 ? Math.Min(12, size * 2) : size;

    public async Task<Voucher> GetVoucherDetailVerifiedAsync(string url, long masterId, string expectedName,
        string expectedGuid, CancellationToken ct = default)
    {
        if (masterId <= 0) throw new ArgumentOutOfRangeException(nameof(masterId));
        var company = await VerifyCompanyAsync(url, expectedName, expectedGuid, ct);
        return await ReadVoucherObjectAsync(url, masterId, company!, expectedGuid, ct);
    }

    internal async Task<Voucher> ReadVoucherObjectAsync(string url, long masterId, string company, string expectedGuid,
        CancellationToken ct, bool strictWhole = false, bool ledgerBrowsing = false)
    {
        var id = masterId.ToString(CultureInfo.InvariantCulture);
        var request = $"""
            <ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Object</TYPE>
            <SUBTYPE>Voucher</SUBTYPE><ID TYPE="Name">ID:{id}</ID></HEADER><BODY><DESC><STATICVARIABLES>
            <SVCURRENTCOMPANY>{XmlEscape(company)}</SVCURRENTCOMPANY><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
            </STATICVARIABLES><FETCHLIST><FETCH>GUID</FETCH><FETCH>MasterID</FETCH><FETCH>AlterID</FETCH><FETCH>Date</FETCH>
            <FETCH>VoucherNumber</FETCH><FETCH>VoucherTypeName</FETCH><FETCH>IsOptional</FETCH><FETCH>IsCancelled</FETCH>
            <FETCH>Reference</FETCH><FETCH>PartyLedgerName</FETCH><FETCH>Narration</FETCH><FETCH>AllLedgerEntries</FETCH>
            <FETCH>LedgerEntries</FETCH><FETCH>AllInventoryEntries</FETCH><FETCH>InventoryEntries</FETCH>
            <FETCH>InventoryEntriesIn</FETCH><FETCH>InventoryEntriesOut</FETCH><FETCH>VchEntryMode</FETCH><FETCH>PersistedView</FETCH>
            <FETCH>IsInvoice</FETCH><FETCH>ClassName</FETCH><FETCH>PartyMailingName</FETCH><FETCH>PartyGSTIN</FETCH>
            <FETCH>Address</FETCH><FETCH>BasicBuyerAddress</FETCH>
            </FETCHLIST></DESC></BODY></ENVELOPE>
            """;
        var xml = await PostXmlAsync(url, request, ct, diagnosticOperation: "voucher-object");
        ThrowIfTallyFailed(xml);
        if (xml.Descendants("VOUCHER").Where(node => node.HasElements).ToArray() is not [var row]
            || row.Element("MASTERID")?.Value.Trim() != id
            || (!string.IsNullOrWhiteSpace(expectedGuid) &&
                !string.Equals(row.Element("GUID")?.Value.Trim(), $"{expectedGuid.Trim()}-{masterId:x8}",
                    StringComparison.OrdinalIgnoreCase)))
            throw new InvalidOperationException("Tally did not return exactly the requested voucher identity.");
        return ParseVouchers(xml, strictWhole, ledgerBrowsing).Single();
    }

    public async Task<string> ImportVoucherAsync(string url, string xml, CancellationToken ct = default)
    {
        if (BusinessWritesHeld)
            throw new InvalidOperationException("Tally business writes are held during Phase 0.");
        var response = await PostXmlAsync(url, xml, ct);
        var created = ParseInt(response.Descendants("CREATED").FirstOrDefault()?.Value);
        var exceptions = ParseInt(response.Descendants("EXCEPTIONS").FirstOrDefault()?.Value);
        var errors = ParseInt(response.Descendants("ERRORS").FirstOrDefault()?.Value);
        if (created < 1 || exceptions > 0 || errors > 0)
            throw new InvalidOperationException(
                $"Tally did not confirm voucher creation (created {created}, exceptions {exceptions}, errors {errors}).");

        return response.Descendants("LASTVCHID").FirstOrDefault()?.Value
            ?? response.Descendants("VOUCHERNUMBER").FirstOrDefault()?.Value
            ?? string.Empty;
    }

    public async Task<TallyVoucherReadBack?> FindVerifiedInvoiceAsync(string url, OutboundInvoice invoice,
        string companyName, CancellationToken ct = default)
    {
        var expectedGuid = !string.IsNullOrWhiteSpace(invoice.TallyCompanyGuid)
            ? invoice.TallyCompanyGuid
            : Guid.TryParse(invoice.TallyCompanyIdentifier, out _) ? invoice.TallyCompanyIdentifier : "";
        var company = await VerifyCompanyAsync(url, companyName, expectedGuid, ct);
        var voucherDate = DateTime.Parse(invoice.InvoiceDate, System.Globalization.CultureInfo.InvariantCulture);
        var response = await PostXmlAsync(url, BuildVoucherCollectionRequest(voucherDate, voucherDate, company, metadataOnly: true), ct);
        var matches = response.Descendants("VOUCHER").Where(v =>
            (v.Element("REFERENCE")?.Value ?? "").Trim() == invoice.ExternalReference).ToList();
        if (matches.Count == 0) return null;
        if (matches.Count != 1) throw new InvalidOperationException("Duplicate external invoice references require reconciliation.");
        if (!long.TryParse(matches[0].Element("MASTERID")?.Value, out var masterId) || masterId <= 0)
            throw new InvalidOperationException("Read-back voucher identity is missing.");
        var detail = await PostXmlAsync(url, BuildVoucherCollectionRequest(voucherDate, voucherDate, company, masterId: masterId), ct);
        var detailed = detail.Descendants("VOUCHER").ToList();
        if (detailed.Count != 1 || detailed[0].Element("MASTERID")?.Value.Trim() != masterId.ToString(System.Globalization.CultureInfo.InvariantCulture))
            throw new InvalidOperationException("Read-back voucher identity differs from the metadata match.");
        var voucher = detailed[0];
        if (ParseTallyDate(voucher.Element("DATE")?.Value).Date != voucherDate.Date
            || !string.Equals(voucher.Element("VOUCHERTYPENAME")?.Value.Trim(), invoice.VoucherType.Trim(), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Voucher date or type differs from the approved invoice.");
        var entries = voucher.Elements().Where(e => e.Name.LocalName is "LEDGERENTRIES.LIST" or "ALLLEDGERENTRIES.LIST").ToList();
        if (entries.Count != invoice.TaxAllocations.Count + 1)
            throw new InvalidOperationException("Voucher ledger entries differ from the approved invoice.");
        decimal AmountFor(string ledger) => entries.Where(e => string.Equals(e.Element("LEDGERNAME")?.Value.Trim(),
            ledger.Trim(), StringComparison.OrdinalIgnoreCase)).Sum(e => ParseDecimal(e.Element("AMOUNT")?.Value));
        if (voucher.Element("ISCANCELLED")?.Value == "Yes" || AmountFor(invoice.LedgerName) != -invoice.Total
            || !string.Equals(voucher.Element("PARTYLEDGERNAME")?.Value.Trim(), invoice.LedgerName.Trim(), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Voucher customer/total differs from the immutable invoice.");
        foreach (var tax in invoice.TaxAllocations)
            if (AmountFor(tax.Ledger) != tax.Amount) throw new InvalidOperationException("Voucher tax allocation differs from the invoice.");
        var inventory = voucher.Elements().Where(e => e.Name.LocalName is "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST").ToList();
        if (inventory.Count != invoice.Lines.Count) throw new InvalidOperationException("Voucher inventory lines differ from the invoice.");
        bool QuantityMatches(string? value, OutboundInvoiceLine line) {
            var parts = (value ?? "").Trim().Split((char[]?)null, 2, StringSplitOptions.RemoveEmptyEntries);
            return parts.Length == 2 && ParseDecimal(parts[0]) == line.QuantityPieces && parts[1].Trim() == line.Unit;
        }
        var remaining = inventory.ToList();
        foreach (var line in invoice.Lines)
        {
            var match = remaining.FirstOrDefault(e => e.Element("STOCKITEMNAME")?.Value == line.StockItemName
                && QuantityMatches(e.Element("BILLEDQTY")?.Value, line)
                && QuantityMatches(e.Element("ACTUALQTY")?.Value, line)
                && ParseDecimal(e.Element("RATE")?.Value.Split('/')[0]) == line.Rate
                && ParseDecimal(e.Element("AMOUNT")?.Value) == line.Amount);
            if (match == null) throw new InvalidOperationException("Voucher stock item, quantity, rate or amount differs from the invoice.");
            var allocations = match.Elements("ACCOUNTINGALLOCATIONS.LIST").ToList();
            var salesLedger = string.IsNullOrWhiteSpace(line.SalesLedger) ? invoice.SalesLedger : line.SalesLedger;
            if (allocations.Count != 1 || allocations[0].Element("LEDGERNAME")?.Value != salesLedger
                || ParseDecimal(allocations[0].Element("AMOUNT")?.Value) != line.Amount)
                throw new InvalidOperationException("Voucher sales allocation differs from the approved invoice.");
            remaining.Remove(match);
        }
        var identifier = voucher.Element("MASTERID")?.Value ?? voucher.Element("GUID")?.Value
            ?? throw new InvalidOperationException("Read-back voucher identity is missing.");
        var voucherNumber = voucher.Element("VOUCHERNUMBER")?.Value ?? string.Empty;
        var parsedDate = ParseTallyDate(voucher.Element("DATE")?.Value);
        var readDate = parsedDate == DateTime.MinValue
            ? string.Empty
            : parsedDate.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
        return new TallyVoucherReadBack(identifier, voucherNumber, readDate, ParseOptionalFlag(FirstValue(voucher, "ISOPTIONAL")));
    }

    public async Task<string> ImportLedgerAsync(string url, string xml, CancellationToken ct = default)
    {
        if (BusinessWritesHeld)
            throw new InvalidOperationException("Tally business writes are held during Phase 0.");
        var response = await PostXmlAsync(url, xml, ct);
        return CreatedLedgerMasterId(response).ToString(System.Globalization.CultureInfo.InvariantCulture);
    }

    internal static async Task<(string LedgerGuid, int MasterId)> RehearseLedgerCreateAsync(
        OutboundLedger ledger, string companyName, Guid companyGuid, int claimAttempt,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange, CancellationToken ct = default,
        Action<LedgerStage, int?, string?>? checkpoint = null)
    {
        var groupGuid = MasterCaptureSync.NormalizeRecordIdentity(ledger.GroupGuid, companyGuid);
        if (claimAttempt != 1 || companyGuid == Guid.Empty || groupGuid is null)
            throw new InvalidOperationException("First attempt, stable company and group identities are required.");
        var importXml = new Sync.TallyLedgerXmlBuilder().Build(ledger, companyName);

        async Task<XDocument> Exchange(string request)
        {
            var result = await mockedExchange(request, ct);
            RequireOperationCompany(result, companyName, companyGuid);
            return result;
        }

        async Task VerifyGroup()
        {
            var response = await Exchange(BuildGroupCollectionRequest(companyName));
            var groups = response.Descendants("GROUP").Where(row =>
                Exact(row.Attribute("NAME")?.Value ?? row.Element("NAME")?.Value, ledger.Group)).ToList();
            if (groups.Count != 1 || groups[0].Elements("GUID").Count() != 1
                || MasterCaptureSync.NormalizeRecordIdentity(groups[0].Element("GUID")?.Value, companyGuid) != groupGuid)
                throw new InvalidOperationException("The response does not confirm the exact ledger parent group.");
        }

        await VerifyGroup();
        var collection = BuildCollectionRequest("StockFlowLedgers", "Ledger", companyName, "Name", "Parent", "GUID",
            "MasterID", "Address", "StateName", "CountryOfResidence", "Pincode", "IncomeTaxNumber", "PartyGSTIN",
            "GSTRegistrationType");
        string LedgerName(XElement row) => row.Attribute("NAME")?.Value ?? row.Element("NAME")?.Value ?? "";
        bool Candidate(XElement row) => Exact(LedgerName(row), ledger.Name)
            || (!string.IsNullOrWhiteSpace(ledger.Gstin) && Exact(FirstValue(row, "PARTYGSTIN", "GSTIN"), ledger.Gstin));
        var before = await Exchange(collection);
        if (before.Descendants("LEDGER").Any(row => string.IsNullOrWhiteSpace(LedgerName(row)) || Candidate(row)))
            throw new InvalidOperationException("An existing ledger candidate requires review before creation.");

        checkpoint?.Invoke(LedgerStage.Preflight, null, null);
        // Commit the uncertainty boundary before a transport call can have a side effect.
        checkpoint?.Invoke(LedgerStage.PossibleSend, null, null);
        var masterId = CreatedLedgerMasterId(await Exchange(importXml));
        checkpoint?.Invoke(LedgerStage.Receipt, masterId, null);
        await VerifyGroup();
        var after = await Exchange(collection);
        var matches = after.Descendants("LEDGER").Where(row => Candidate(row)
            || ParseInt(row.Element("MASTERID")?.Value) == masterId).ToList();
        if (matches.Count != 1 || matches[0].Elements("MASTERID").Count() != 1
            || ParseInt(matches[0].Element("MASTERID")?.Value) != masterId || matches[0].Elements("GUID").Count() != 1
            || MasterCaptureSync.NormalizeRecordIdentity(matches[0].Element("GUID")?.Value, companyGuid) is not { } ledgerGuid)
            throw new InvalidOperationException("The created ledger lacks an unambiguous master reference and stable GUID.");
        var actual = ParseLedgers(new XDocument(new XElement("RESPONSE", new XElement(matches[0])))).SingleOrDefault();
        if (actual is null || !Exact(actual.Name, ledger.Name) || !Exact(actual.Parent, ledger.Group)
            || !Exact(actual.Gstin, ledger.Gstin) || !Exact(actual.GstRegistrationType, ledger.GstRegistrationType)
            || actual.Address.Trim() != ledger.Address.Trim() || !Exact(actual.State, ledger.State)
            || !Exact(actual.Country, ledger.Country) || !Exact(actual.Pincode, ledger.Pincode) || !Exact(actual.Pan, ledger.Pan))
            throw new InvalidOperationException("The created ledger does not match the approved accounting payload.");
        checkpoint?.Invoke(LedgerStage.Verified, masterId, ledgerGuid);
        return (ledgerGuid, masterId);
    }

    private static bool Exact(string? left, string? right) =>
        string.Equals(left?.Trim() ?? "", right?.Trim() ?? "", StringComparison.OrdinalIgnoreCase);

    private static void RequireOperationCompany(XDocument result, string companyName, Guid companyGuid)
    {
        var companies = result.Descendants("COMPANY").ToList();
        if (companyGuid == Guid.Empty || companies.Count != 1 || companies[0].Elements("NAME").Count() != 1
            || !Exact(companies[0].Element("NAME")?.Value, companyName)
            || companies[0].Elements("GUID").Count() != 1
            || !Guid.TryParse(companies[0].Element("GUID")?.Value, out var observed) || observed != companyGuid)
            throw new InvalidOperationException("The response does not prove the exact company for this operation.");
    }

    private static int CreatedLedgerMasterId(XDocument response) => CreatedMasterId(response, "LASTMASTERID", "ledger");

    private static int CreatedMasterId(XDocument response, string masterTag, string objectName)
    {
        int Counter(string name, bool required = true)
        {
            var nodes = response.Descendants(name).ToList();
            if (nodes.Count == 0 && !required) return 0;
            return nodes.Count == 1 && int.TryParse(nodes[0].Value.Trim(), out var number) && number >= 0 ? number : -1;
        }

        var masterId = Counter(masterTag);
        if (Counter("CREATED") == 0 && Counter("ALTERED") == 0 && Counter("ERRORS") > 0
            && Counter("DELETED", false) == 0 && Counter("COMBINED", false) == 0)
            throw new InvalidOperationException($"Tally explicitly rejected the {objectName} import. Preserve the attempt for review.");
        if (Counter("CREATED") != 1 || Counter("ALTERED") != 0 || Counter("EXCEPTIONS") != 0 || Counter("ERRORS") != 0
            || Counter("DELETED", false) != 0 || Counter("IGNORED", false) != 0 || Counter("COMBINED", false) != 0
            || masterId < 1 || response.Descendants("LINEERROR").Any(node => !string.IsNullOrWhiteSpace(node.Value)))
            throw new InvalidOperationException($"The import did not prove exactly one new {objectName}. Review the outcome.");
        return masterId;
    }

    private static int ParseInt(string? value)
        => int.TryParse(value?.Trim(), out var result) ? result : 0;

    private static bool? ParseOptionalFlag(string? value)
    {
        var normalized = NormalizeTallyValue(value);
        if (normalized.Equals("Yes", StringComparison.OrdinalIgnoreCase) || normalized == "1") return true;
        if (normalized.Equals("No", StringComparison.OrdinalIgnoreCase) || normalized == "0") return false;
        return null;
    }

    public async Task<IReadOnlyList<BillAllocation>> GetBillAllocationsAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default)
    {
        var vouchers = await GetVouchersAsync(dsnOrConnectionString, fromAlterId, ct);
        var allocations = new List<BillAllocation>();
        foreach (var v in vouchers)
        {
            foreach (var entry in v.LedgerEntries)
            {
                foreach (var alloc in entry.BillAllocations)
                {
                    allocations.Add(alloc);
                }
            }
        }
        return allocations;
    }

    private async Task<string?> VerifyCompanyAsync(string url, string expectedName, string expectedGuid, CancellationToken ct, bool healthCheck = false)
    {
        if (string.IsNullOrWhiteSpace(expectedName) && string.IsNullOrWhiteSpace(expectedGuid))
            throw new ArgumentException("A company name or GUID is required for verified XML extraction", nameof(expectedName));

        string? verified = null;
        var request = BuildCollectionRequest("StockFlowCompanies", "Company", null, "Name", "GUID");
        var xml = await PostXmlAsync(url, request, ct, healthCheck
            ? reply => verified = VerifiedCompanyName(reply, expectedName, expectedGuid) : null);
        return verified ?? VerifiedCompanyName(xml, expectedName, expectedGuid);
    }

    private static string VerifiedCompanyName(XDocument xml, string expectedName, string expectedGuid)
    {
        var companies = xml.Root?.Descendants("COMPANY")
            .Where(c => c.Element("NAME") != null)
            .ToList() ?? new List<XElement>();

        if (companies.Count == 0)
            throw new CompanyNotFoundException("No company information returned from Tally");

        XElement? companyNode = null;
        if (!string.IsNullOrWhiteSpace(expectedGuid))
        {
            companyNode = companies.FirstOrDefault(c =>
                string.Equals(
                    c.Element("GUID")?.Value?.Trim(),
                    expectedGuid.Trim(),
                    StringComparison.OrdinalIgnoreCase));
        }
        else if (!string.IsNullOrWhiteSpace(expectedName))
        {
            companyNode = companies.FirstOrDefault(c =>
                string.Equals(
                    c.Element("NAME")?.Value?.Trim(),
                    expectedName.Trim(),
                    StringComparison.OrdinalIgnoreCase));
        }
        else if (companies.Count == 1)
        {
            companyNode = companies[0];
        }

        if (companyNode is null && !string.IsNullOrWhiteSpace(expectedGuid) &&
            companies.Count == 1 &&
            string.IsNullOrWhiteSpace(companies[0].Element("GUID")?.Value))
        {
            throw new NotSupportedException(
                "Tally did not return a company GUID, so expected company GUID verification is unsupported.");
        }

        if (companyNode is null)
        {
            var names = string.Join(", ", companies.Select(c => c.Element("NAME")?.Value ?? "Unknown"));
            throw new CompanyMismatchException(expectedName, $"Multiple or unmatched companies: {names}");
        }

        var returnedName = companyNode.Element("NAME")?.Value ?? string.Empty;
        var returnedGuid = companyNode.Element("GUID")?.Value ?? string.Empty;

        if (string.IsNullOrWhiteSpace(returnedName))
            throw new CompanyMismatchException(expectedName, "Missing company name");

        if (!string.IsNullOrWhiteSpace(expectedName) &&
            !string.Equals(returnedName, expectedName, StringComparison.OrdinalIgnoreCase))
        {
            throw new CompanyMismatchException(expectedName, returnedName);
        }

        if (!string.IsNullOrWhiteSpace(expectedGuid))
        {
            if (string.IsNullOrWhiteSpace(returnedGuid))
                throw new NotSupportedException("Tally did not return a company GUID, so expected company GUID verification is unsupported.");

            if (!string.Equals(returnedGuid, expectedGuid, StringComparison.OrdinalIgnoreCase))
                throw new CompanyMismatchException($"GUID:{expectedGuid}", $"GUID:{returnedGuid}");
        }

        return returnedName;
    }

    public Task<CompanyXmlObservation> ObserveCompanyAsync(string url, string companySelector, CancellationToken ct = default) =>
        ObserveCompanyCoreAsync(url, companySelector, ct);

    internal async Task<CompanyXmlObservation> RequireFinancialBooksAsync(string endpoint, string name, Guid company,
        DateOnly from, CancellationToken ct)
    {
        var observation = await ObserveCompanyCoreAsync(endpoint, name, ct, includeBooksFrom: true, includeFiscal: true);
        if (observation.Guid != company)
            throw new CompanyMismatchException("Approved isolated company", "Different company GUID");
        if (observation.Company != name || observation.BooksFrom != from)
            throw new InvalidDataException("The exact Tally books opening period differs from the committed financial baseline.");
        return observation;
    }

    internal async Task<CompanyXmlObservation> ObserveSuccessorAsync(string endpoint, string name, Guid company,
        TallySuccessorRuntime approved, CancellationToken ct, bool healthCheck = false, bool automaticRecovery = false)
    {
        if (!string.Equals(endpoint.TrimEnd('/'), approved.Endpoint.TrimEnd('/'), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("The Tally endpoint differs from the verified split.");
        TallyRuntimeDirectory.Verify(new Uri(endpoint), approved.DataDirectory, approved.ProviderVersion);
        var observation = await ObserveCompanyCoreAsync(endpoint, name, ct, healthCheck ? company : null,
            includeBooksFrom: true, includeFiscal: true, checkRecovery: healthCheck ? CheckRuntime : null,
            automaticRecovery: automaticRecovery);
        if (!healthCheck)
            CheckRuntime(observation);
        return observation;

        void CheckRuntime(CompanyXmlObservation result)
        {
            TallyRuntimeDirectory.Verify(new Uri(endpoint), approved.DataDirectory, approved.ProviderVersion);
            if (result.Guid != company || result.StartingFrom != approved.StartingFrom
                || result.BooksFrom != approved.BooksFrom || result.Company != name)
                throw new CompanyMismatchException("Approved successor", "Different Tally identity or fiscal period");
        }
    }

    internal async Task<CompanyXmlObservation> ObserveInitialFinancialBooksAsync(string url, string name, Guid company,
        CancellationToken ct)
    {
        var row = await ObserveCompanyCoreAsync(url, name, ct, includeBooksFrom: true, includeFiscal: true, includeCurrency: true);
        if (row.Guid != company || row.Company != name || row.BooksFrom is null || row.BooksFrom != row.StartingFrom)
            throw new InvalidDataException("Tally did not verify the company's exact books opening.");
        return await VerifyCompanyCurrencyAsync(url, name, row, ct);
    }

    private async Task<CompanyXmlObservation> VerifyCompanyCurrencyAsync(string url, string name,
        CompanyXmlObservation row, CancellationToken ct)
    {
        if (row.CurrencyCode is not null)
            return row;
        if (string.IsNullOrWhiteSpace(row.CurrencyFormalName) || string.IsNullOrWhiteSpace(row.CurrencySymbol))
            throw new InvalidDataException("Tally did not return explicit base currency evidence.");

        var selector = XmlEscape(name);
        var request = $"""
            <ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
            <TYPE>Collection</TYPE><ID>StockFlowCurrencyProbe</ID></HEADER><BODY><DESC><STATICVARIABLES>
            <SVCURRENTCOMPANY>{selector}</SVCURRENTCOMPANY><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
            </STATICVARIABLES><TDL><TDLMESSAGE><COLLECTION NAME="StockFlowCurrencyProbe" ISMODIFY="No">
            <TYPE>Currency</TYPE><NATIVEMETHOD>Name</NATIVEMETHOD><NATIVEMETHOD>OriginalName</NATIVEMETHOD>
            <NATIVEMETHOD>FormalName</NATIVEMETHOD><NATIVEMETHOD>ISOCode</NATIVEMETHOD>
            <NATIVEMETHOD>IsBaseCurrency</NATIVEMETHOD>
            </COLLECTION></TDLMESSAGE></TDL></DESC></BODY></ENVELOPE>
            """;
        return VerifyInitialCurrency(row, await PostXmlAsync(url, request, ct));
    }

    internal static CompanyXmlObservation VerifyInitialCurrency(CompanyXmlObservation company, XDocument currencies)
    {
        static string? Value(XElement item, string field) => item.Elements(field).Take(2).ToArray() is [var value]
            ? value.Value.Trim() : null;

        ThrowIfTallyFailed(currencies);
        var collection = currencies.Root?.Element("BODY")?.Element("DATA")?.Element("COLLECTION");
        if (currencies.Root?.Element("HEADER")?.Element("STATUS")?.Value != "1" ||
            string.IsNullOrEmpty(company.CurrencySymbol) || string.IsNullOrEmpty(company.CurrencyFormalName) ||
            collection?.Elements("CURRENCY").Where(row =>
                Value(row, "NAME") is { Length: > 0 } name &&
                (name == company.CurrencySymbol || Value(row, "ORIGINALNAME") == company.CurrencySymbol) &&
                string.Equals(Value(row, "MAILINGNAME"), company.CurrencyFormalName, StringComparison.Ordinal)
            ).Take(2).ToArray() is not [var matched])
            throw new InvalidDataException("Tally did not identify a unique base currency master for this company.");

        var iso = Value(matched, "ISOCODE");
        // The installed provider returns a lossy symbol. Both company and currency master
        // must agree on the observed formal name before using its established ISO code.
        var indianRupees = company.CurrencyFormalName is "Indian Rupees" or "INR";
        if (string.IsNullOrEmpty(iso) && indianRupees)
            iso = "INR";
        if (iso is null || !Regex.IsMatch(iso, @"\A[A-Z]{3}\z")
            || indianRupees && iso != "INR")
            throw new InvalidDataException("The identified Tally currency has no verified ISO code.");
        // Tally can present an aliased currency name after restart. Use the exact original
        // symbol agreed by both source objects so a display alias does not invalidate the import journal.
        var witness = new XElement(matched);
        if (Value(matched, "NAME") != company.CurrencySymbol)
            witness.Element("NAME")!.Value = company.CurrencySymbol;
        var witnessed = company.PayloadSha256 + "\n" + witness.ToString(SaveOptions.DisableFormatting);
        return company with { CurrencyCode = iso,
            PayloadSha256 = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(witnessed))).ToLowerInvariant() };
    }

    private async Task<CompanyXmlObservation> ObserveCompanyCoreAsync(string url, string companySelector,
        CancellationToken ct, Guid? recoverCompany = null, bool includeBooksFrom = false, bool includeFiscal = false,
        Action<CompanyXmlObservation>? checkRecovery = null, bool includeCurrency = false, bool automaticRecovery = false)
    {
        if (string.IsNullOrWhiteSpace(companySelector))
            throw new ArgumentException("An explicit company selector is required.", nameof(companySelector));
        var selector = XmlEscape(companySelector);
        const string currencyFields = "<FETCH>BaseCurrencyName</FETCH><FETCH>FormalName</FETCH>"
            + "<FETCH>CurrencyName</FETCH><FETCH>ISOCode</FETCH><FETCH>BasicBaseCurrency</FETCH>";
        var request = $"""
            <ENVELOPE>
              <HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Object</TYPE>
              <SUBTYPE>Company</SUBTYPE><ID TYPE="Name">{selector}</ID></HEADER>
              <BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
              <SVCURRENTCOMPANY>{selector}</SVCURRENTCOMPANY></STATICVARIABLES>
              <FETCHLIST><FETCH>Name</FETCH><FETCH>GUID</FETCH>{(includeBooksFrom ? "<FETCH>BooksFrom</FETCH>" : "")}{(includeFiscal ? "<FETCH>StartingFrom</FETCH><FETCH>CompanyNumber</FETCH>" : "")}{(includeCurrency ? currencyFields : "")}</FETCHLIST>
              </DESC></BODY>
            </ENVELOPE>
            """;
        CompanyXmlObservation? verified = null;
        var xml = await PostXmlAsync(url, request, ct, recoverCompany is Guid expected ? reply =>
        {
            verified = ReadCompanyObservation(reply, companySelector);
            if (verified.Guid != expected)
                throw new CompanyMismatchException("Approved isolated company", "Different company GUID");
            checkRecovery?.Invoke(verified);
        } : null, automaticRecovery: automaticRecovery);
        return verified ?? ReadCompanyObservation(xml, companySelector);
    }

    private static CompanyXmlObservation ReadCompanyObservation(XDocument xml, string companySelector)
    {
        // CMPINFO contains the company count alongside the exported object.
        var nodes = xml.Descendants("COMPANY").Where(node => node.Parent?.Name != "CMPINFO").Take(2).ToArray();
        if (nodes.Length != 1)
            throw new InvalidOperationException("Tally did not return one company in the requested scope.");
        var names = nodes[0].Elements("NAME").ToArray();
        var guids = nodes[0].Elements("GUID").ToArray();
        if (names.Length != 1 || guids.Length != 1 ||
            !string.Equals(names[0].Value.Trim(), companySelector.Trim(), StringComparison.OrdinalIgnoreCase) ||
            !Guid.TryParse(guids[0].Value.Trim(), out var guid) || guid == Guid.Empty)
            throw new InvalidOperationException("Tally company observation is incomplete or outside the requested scope.");
        var digest = SHA256.HashData(Encoding.UTF8.GetBytes(xml.ToString(SaveOptions.DisableFormatting)));
        var currency = nodes[0].Elements("CURRENCYNAME").Take(2).ToArray();
        var currencyName = currency is [var symbol] ? symbol.Value.Trim() : null;
        return new CompanyXmlObservation(guid, names[0].Value.Trim(), Convert.ToHexString(digest).ToLowerInvariant())
        {
            BooksFrom = ReadDate("BOOKSFROM"),
            StartingFrom = ReadDate("STARTINGFROM"),
            CompanyNumber = nodes[0].Elements("COMPANYNUMBER").Take(2).ToArray() is [var companyNumber]
                ? companyNumber.Value.Trim() : null,
            CurrencyCode = currencyName is not null && Regex.IsMatch(currencyName, @"\A[A-Z]{3}\z") ? currencyName : null,
            CurrencySymbol = currencyName,
            CurrencyFormalName = currencyName is not null && nodes[0].Elements("MAILINGNAME").Take(2).ToArray() is [var formal]
                ? formal.Value.Trim() : null,
        };

        DateOnly? ReadDate(string field)
        {
            var values = nodes[0].Elements(field).Take(2).ToArray();
            return values.Length == 1 && DateOnly.TryParseExact(values[0].Value.Trim(), "yyyyMMdd",
                CultureInfo.InvariantCulture, DateTimeStyles.None, out var date) ? date : null;
        }
    }

    private static string BuildCompanyRequest() => """
        <ENVELOPE>
          <HEADER>
            <VERSION>1</VERSION>
            <TALLYREQUEST>Export</TALLYREQUEST>
            <TYPE>Collection</TYPE>
            <ID>StockFlowCompanies</ID>
          </HEADER>
          <BODY>
            <DESC>
              <STATICVARIABLES>
                <SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
              </STATICVARIABLES>
              <TDL>
                <TDLMESSAGE>
                  <COLLECTION NAME="StockFlowCompanies" ISMODIFY="No">
                    <TYPE>Company</TYPE>
                    <NATIVEMETHOD>Name</NATIVEMETHOD>
                    <NATIVEMETHOD>GUID</NATIVEMETHOD>
                    <NATIVEMETHOD>Address</NATIVEMETHOD>
                    <NATIVEMETHOD>Phone</NATIVEMETHOD>
                    <NATIVEMETHOD>Email</NATIVEMETHOD>
                    <NATIVEMETHOD>GSTIN</NATIVEMETHOD>
                  </COLLECTION>
                </TDLMESSAGE>
              </TDL>
            </DESC>
          </BODY>
        </ENVELOPE>
        """;

    private static string BuildGroupCollectionRequest(string? companyName) =>
        BuildCollectionRequest(
            "StockFlowGroups",
            "Group",
            companyName,
            "Name",
            "Parent",
            "Guid");

    private static string BuildTaxUnitCollectionRequest(string? companyName) =>
        BuildCollectionRequest(
            "StockFlowTaxUnits",
            "TaxUnit",
            companyName,
            "GUID",
            "Name",
            "UsedFor",
            "IsDeleted",
            "GSTRegNumber",
            "StateName",
            "GSTRegistrationDetails",
            "GSTRegistrationDetails.LIST",
            "GSTRegistrationDetails.LIST.FromDate",
            "GSTRegistrationDetails.LIST.RegistrationType",
            "GSTRegistrationDetails.LIST.State",
            "GSTRegistrationDetails.LIST.IsInactive",
            "GSTRegistrationDetails.LIST.GSTR1Periodicity");

    private static string BuildLedgerCollectionRequest(string? companyName) =>
        BuildCollectionRequest(
            "StockFlowLedgers",
            "Ledger",
            companyName,
            "Name",
            "Parent",
            "GUID",
            "ISCUSTOMER",
            "MailingName",
            "Address",
            "OpeningBalance",
            "ClosingBalance",
            "LedGSTRegDetails");

    private static string BuildVoucherCollectionRequest(
        DateTime? fromDate,
        DateTime? toDate,
        string? companyName,
        bool metadataOnly = false,
        long? masterId = null,
        bool observation = false,
        Guid? recoveryVoucher = null,
        string? recoveryReference = null)
    {
        // Date variables are advisory. Bounded candidate reads add an explicit AlterID filter.
        var variables = new List<(string Name, string Value)>();
        if (fromDate.HasValue)
            variables.Add(("SVFROMDATE", fromDate.Value.ToString("yyyyMMdd")));
        if (toDate.HasValue)
            variables.Add(("SVTODATE", toDate.Value.ToString("yyyyMMdd")));

        string[] methods = ["Date", "VoucherNumber", "VoucherTypeName", "Narration", "PartyLedgerName",
            "Guid", "AlterID", "IsCancelled", "IsOptional", "Reference", "MasterID"];
        if (!metadataOnly)
            methods = [..methods, "AllLedgerEntries", "LedgerEntries", "AllInventoryEntries", "InventoryEntries"];
        if (observation)
            methods = [..methods, "IsDeleted", "PartyLedgerGUID", "VoucherTypeGUID", "VchEntryMode", "PersistedView", "IsInvoice",
                "ClassName", "InventoryEntriesIn", "InventoryEntriesOut", "PartyMailingName", "PartyGSTIN", "Address", "BasicBuyerAddress",
                "IRN", "IRNAckNo", "IRNAckDate"];
        if (observation && masterId is not null)
            methods = [..methods, "CountryOfResidence", "StateName", "PlaceOfSupply"];
        var request = BuildCollectionRequest(
            "StockFlowVouchers",
            "Voucher",
            companyName,
            variables.ToArray(),
            methods);
        if (masterId is null) return request;
        var formula = "$MasterID = " + masterId.Value.ToString(System.Globalization.CultureInfo.InvariantCulture);
        if (recoveryVoucher is Guid identity)
            // The synthetic caller validates the reference against the numeric invoice ID.
            formula += $" OR $GUID = \"{identity:D}\" OR $Reference = \"{recoveryReference}\"";
        return WithVoucherFilter(request, formula);
    }

    private static string WithVoucherFilter(string request, string formula) =>
        request.Replace("</COLLECTION>",
            "<FILTER>StockFlowExactMaster</FILTER></COLLECTION><SYSTEM TYPE=\"Formulae\" NAME=\"StockFlowExactMaster\">" +
            XmlEscape(formula) + "</SYSTEM>", StringComparison.Ordinal);

    private static string BuildCollectionRequest(
        string id,
        string type,
        string? companyName,
        params string[] methods)
        => BuildCollectionRequest(id, type, companyName, Array.Empty<(string Name, string Value)>(), methods);

    private static string BuildCollectionRequest(
        string id,
        string type,
        string? companyName,
        (string Name, string Value)[] extraVariables,
        params string[] methods)
    {
        var companyVar = string.IsNullOrWhiteSpace(companyName)
            ? ""
            : $"<SVCURRENTCOMPANY>{XmlEscape(companyName)}</SVCURRENTCOMPANY>";
        var extras = string.Join(
            "",
            extraVariables.Select(variable =>
                $"<{variable.Name}>{XmlEscape(variable.Value)}</{variable.Name}>"));
        var nativeMethods = string.Join(
            "",
            methods.Select(method => $"<NATIVEMETHOD>{XmlEscape(method)}</NATIVEMETHOD>"));

        return $@"
<ENVELOPE>
    <HEADER>
        <VERSION>1</VERSION>
        <TALLYREQUEST>Export</TALLYREQUEST>
        <TYPE>Collection</TYPE>
        <ID>{XmlEscape(id)}</ID>
    </HEADER>
    <BODY>
        <DESC>
            <STATICVARIABLES>
                <SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
                {companyVar}
                {extras}
            </STATICVARIABLES>
            <TDL>
                <TDLMESSAGE>
                    <COLLECTION NAME=""{XmlEscape(id)}"" ISMODIFY=""No"">
                        <TYPE>{XmlEscape(type)}</TYPE>
                        {nativeMethods}
                    </COLLECTION>
                </TDLMESSAGE>
            </TDL>
        </DESC>
    </BODY>
</ENVELOPE>";
    }

    private static string EndpointKey(string url)
    {
        var uri = new Uri(url, UriKind.Absolute);
        return uri.IsLoopback ? $"loopback:{uri.Port}" : $"{uri.IdnHost.ToLowerInvariant()}:{uri.Port}";
    }

    private static string ProviderStatePath(string url, bool create = false)
    {
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(EndpointKey(url))));
        if (ProviderStateDirectory is { } fixture)
        {
            if (create) Directory.CreateDirectory(fixture);
            return Path.Combine(fixture, hash + ".state");
        }
        if (!OperatingSystem.IsWindows())
            throw new UnauthorizedAccessException("Local Tally provider ownership requires Windows.");
        var endpoint = new Uri(url, UriKind.Absolute);
        if (!endpoint.IsLoopback || endpoint.Scheme != "http")
            throw new UnauthorizedAccessException("Use a local Tally HTTP endpoint owned by the current Windows account.");
        var directory = new DirectoryInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
            "StockFlow.TallyProvider." + hash));
        if (create)
        {
            LocalTallyDiscovery.RequireProviderOwner(endpoint);
            EnsurePrivateProviderDirectory(directory);
        }
        return Path.Combine(directory.FullName, hash + ".state");
    }

    [SupportedOSPlatform("windows")]
    private static void EnsurePrivateProviderDirectory(DirectoryInfo directory)
    {
        using var identity = WindowsIdentity.GetCurrent();
        var owner = identity.User ?? throw new UnauthorizedAccessException("The Windows provider owner could not be verified.");
        if (!directory.Exists)
        {
            var security = new DirectorySecurity();
            security.SetOwner(owner);
            security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
            security.AddAccessRule(new FileSystemAccessRule(owner, FileSystemRights.FullControl,
                InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
            directory.Create(security);
        }
        directory.Refresh();
        if ((directory.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new UnauthorizedAccessException("The machine Tally provider state must be a local directory.");
        var persisted = directory.GetAccessControl(AccessControlSections.Owner | AccessControlSections.Access);
        if (!owner.Equals(persisted.GetOwner(typeof(SecurityIdentifier))) || !persisted.AreAccessRulesProtected
            || persisted.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>()
                .Any(rule => rule.AccessControlType == AccessControlType.Allow && !owner.Equals(rule.IdentityReference)))
            throw new UnauthorizedAccessException("The endpoint is registered to another Windows provider account or has unsupported permissions.");
    }

    private static long ProviderWorkLength(string path)
    {
        try { return new FileInfo(path).Length; }
        catch (FileNotFoundException) { return 0; }
        catch (DirectoryNotFoundException) { return 0; }
    }

    internal static bool IsReadOnlyProviderWork(long shared, long legacy) =>
        shared is 0 or ReadOnlyProviderWork && legacy is 0 or ReadOnlyProviderWork
        && (shared == ReadOnlyProviderWork || legacy == ReadOnlyProviderWork);

    internal static bool IsReadOnlyProviderHeld(string? url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out _)) return false;
        try
        {
            var path = ProviderStatePath(url);
            return IsReadOnlyProviderWork(ProviderWorkLength(path), ProviderStateDirectory is null
                ? ProviderWorkLength(Path.Combine(LegacyProviderStateDirectory, Path.GetFileName(path))) : 0);
        }
        catch (IOException) { return false; }
        catch (UnauthorizedAccessException) { return false; }
    }

    public static bool IsProviderHeld(string? url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out _)) return false;
        try
        {
            var path = ProviderStatePath(url);
            return ProviderWorkLength(path) != 0 || (ProviderStateDirectory is null
                && ProviderWorkLength(Path.Combine(LegacyProviderStateDirectory, Path.GetFileName(path))) != 0);
        }
        catch (IOException) { return true; }
        catch (UnauthorizedAccessException) { return true; }
    }

    internal static int ProviderIntervalMs(int configured, long responseMs, int responseBytes)
    {
        if (configured > 250 || responseMs > 300 || responseBytes > 512 * 1024) return configured;
        if (responseMs <= 35 && responseBytes <= 32 * 1024) return Math.Max(40, configured / 5);
        return Math.Max(60, configured * 2 / 5);
    }

    private async Task<XDocument> PostXmlAsync(string url, string xmlContent, CancellationToken ct,
        Action<XDocument>? verifyRecovery = null, Action<int>? observeBytes = null, bool outstandingReport = false,
        string? diagnosticOperation = null, bool allowEmptyReport = false, bool automaticRecovery = false)
    {
        var gate = Endpoints.GetOrAdd(EndpointKey(url), _ => new ProviderGate());
        var requestXml = XDocument.Parse(xmlContent);
        var requestType = requestXml.Root?.Element("HEADER")?.Element("TALLYREQUEST")?.Value;
        var readOnly = requestType is "Export" or "Export Data";
        var operation = readOnly ? "export" : "import";
        var requestShape = requestXml.Descendants()
            .Where(e => e.Name.LocalName is "TYPE" or "ID" or "NATIVEMETHOD" or "TALLYREQUEST")
            .Select(e => e.Value);
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(string.Join("|", requestShape))))[..16];
        var id = Guid.NewGuid();
        var timer = new Stopwatch();
        long waitMs = 0, headersMs = 0, bodyMs = 0, parseMs = 0;
        var size = 0;
        var outcome = "success";
        await gate.Lease.WaitAsync(ct);
        try
        {
            var path = ProviderStatePath(url, create: true);
            using var provider = OpenProviderLease(path);
            using var legacy = ProviderStateDirectory is null ? OpenLegacyProviderLease(path) : null;
            var legacyLength = legacy?.Length ?? 0;
            var held = provider.Length != 0 || legacyLength != 0;
            var readHold = IsReadOnlyProviderWork(provider.Length, legacyLength);
            if (held && verifyRecovery is null)
                throw new InvalidOperationException(readHold ? ReadOnlyProviderHeldMessage : ProviderHeldMessage);
            if (automaticRecovery)
            {
                // Decide under both leases so an older or uncertain import cannot be mistaken for a read.
                var cooledUntil = DateTime.UtcNow - ReadRecoveryDelay;
                if (!readOnly || verifyRecovery is null || !readHold
                    || provider.Length != 0 && File.GetLastWriteTimeUtc(provider.Name) > cooledUntil
                    || legacy is { Length: > 0 } && File.GetLastWriteTimeUtc(legacy.Name) > cooledUntil)
                    throw new InvalidOperationException("Tally is not ready for an automatic read recovery check.");
            }
            var next = gate.NextRequestAt;
            var paced = diagnosticOperation is "ledger-trial-opening" or "ledger-monthly-summary" or "ledger-opening-object"
                or "ledger-group-summary" or "ledger-wise-trial" or "ledger-books-opening"
                or "voucher-headers" or "voucher-object" or "voucher-detail-batch" or "day-book"
                or "bulk-bills" or "ledger-outstanding" or "native-bills" or "outstanding-ledger";
            if (paced && gate.LastCompletedAt != 0)
                next = Math.Max(next, gate.LastCompletedAt
                    + ProviderIntervalMs(VoucherPagePacingMs(), gate.LastExportMs, gate.LastExportBytes));
            var remainingMs = next - Environment.TickCount64;
            if (remainingMs > 0 && verifyRecovery is null)
            {
                var waiting = Stopwatch.GetTimestamp();
                await Task.Delay(TimeSpan.FromMilliseconds(remainingMs), ct);
                waitMs = (long)Stopwatch.GetElapsedTime(waiting).TotalMilliseconds;
            }
            ct.ThrowIfCancellationRequested();
            if ((automaticRecovery || verifyRecovery is null && gate.CheckWindow)
                && ProviderStateDirectory is null && OperatingSystem.IsWindows())
            {
                using var tally = Process.GetProcessById(LocalTallyDiscovery.RequireProviderOwner(new Uri(url)));
                if (tally.MainWindowHandle != IntPtr.Zero && !tally.Responding)
                {
                    // This request has not been dispatched. An existing hold is still authoritative.
                    if (!held)
                    {
                        SetProviderWork(provider, ReadOnlyProviderWork);
                        SetProviderWork(legacy, ReadOnlyProviderWork);
                    }
                    throw new InvalidOperationException(ReadOnlyProviderHeldMessage);
                }
            }
            // Retain uncertain execution across HTTP cancellation and connector restarts.
            var work = readOnly && (!held || readHold) ? ReadOnlyProviderWork : UncertainProviderWork;
            SetProviderWork(provider, work, renewCooldown: automaticRecovery);
            SetProviderWork(legacy, work, renewCooldown: automaticRecovery);
            timer.Start();
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(automaticRecovery && _deadline > TimeSpan.FromSeconds(5)
                ? TimeSpan.FromSeconds(5) : _deadline);
            using var content = new StringContent(xmlContent, Encoding.UTF8, "text/xml");
            using var request = new HttpRequestMessage(HttpMethod.Post, url) { Content = content };
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            headersMs = timer.ElapsedMilliseconds;
            var declared = response.Content.Headers.ContentLength;
            if (declared > MaxResponseBytes)
                throw new InvalidDataException("Tally response exceeds the size limit.");
            await using var stream = await response.Content.ReadAsStreamAsync(deadline.Token);
            using var buffer = new MemoryStream(declared is > 0 ? (int)declared.Value : 0);
            var chunk = new byte[8192];
            int read;
            while ((read = await stream.ReadAsync(chunk, deadline.Token)) != 0)
            {
                size += read;
                if (size > MaxResponseBytes) throw new InvalidDataException("Tally response exceeds the size limit.");
                buffer.Write(chunk, 0, read);
            }
            bodyMs = timer.ElapsedMilliseconds - headersMs;
            var charset = response.Content.Headers.ContentType?.CharSet?.Trim('"');
            var encoding = string.IsNullOrWhiteSpace(charset) ? Encoding.UTF8 : Encoding.GetEncoding(charset);
            buffer.Position = 0;
            using var reader = new StreamReader(buffer, encoding, detectEncodingFromByteOrderMarks: true);
            var responseString = reader.ReadToEnd();
        
            if (!response.IsSuccessStatusCode)
                throw new HttpRequestException($"Tally XML request failed: {(int)response.StatusCode} {response.ReasonPhrase}.");

            XDocument xml;
            // A framed, read-only report can finish successfully at the transport layer and still return unusable data.
            if (declared is not null && declared != size)
                throw new IOException("Tally did not finish sending the declared XML response.");
            var reportCompleted = (outstandingReport || allowEmptyReport) && verifyRecovery is null && operation == "export" && size > 0
                && (declared == size || declared is null && response.Headers.TransferEncodingChunked == true)
                && !deadline.IsCancellationRequested;
            try { xml = XDocument.Parse(StripInvalidXmlCharacters(responseString)); }
            catch (System.Xml.XmlException ex)
            {
                var unsupportedFormat = false;
                _logger.LogWarning("TallyXML invalid response requestId={RequestId} operation={Operation} line={Line} column={Column} completedReport={CompletedReport}",
                    id, operation, ex.LineNumber, ex.LinePosition, reportCompleted);
                if (outstandingReport)
                {
                    var framed = responseString.Trim();
                    var shape = framed.Length == 0 ? "blank" : framed[0] == '<' ? "markup" :
                        framed[0] == '\uFEFF' ? "leading-bom" :
                        framed[0] == '\uFFFD' || framed.IndexOf('\0') >= 0 ? "encoding-suspect" : "plain-text";
                    var mediaType = response.Content.Headers.ContentType?.MediaType?.ToLowerInvariant() switch
                    {
                        "text/xml" or "application/xml" => "xml",
                        "text/plain" => "text",
                        "text/html" => "html",
                        null => "missing",
                        _ => "other",
                    };
                    unsupportedFormat = diagnosticOperation == "ledger-outstanding" && shape == "plain-text" && mediaType == "xml";
                    QualificationLog?.Info($"Ledger Outstandings invalid XML requestId={id} line={ex.LineNumber} column={ex.LinePosition} completeHttpResponse={reportCompleted} bodyShape={shape} mediaType={mediaType} decodedEncoding={reader.CurrentEncoding.WebName}");
                }
                if (outstandingReport && reportCompleted)
                {
                    SetProviderWork(legacy, 0);
                    SetProviderWork(provider, 0);
                    throw new UnsupportedLedgerOutstandingReportException(new InvalidDataException(
                        "Ledger Outstandings returned malformed XML in a complete HTTP response.", ex), unsupportedFormat);
                }
                throw new InvalidOperationException("Invalid XML response from Tally.", ex);
            }

            parseMs = timer.ElapsedMilliseconds - headersMs - bodyMs;
            var rootName = xml.Root?.Name.LocalName.ToUpperInvariant();
            if (rootName is not ("ENVELOPE" or "RESPONSE"))
            {
                var root = rootName switch
                {
                    "HTML" => "HTML",
                    "LEDGER" => "LEDGER",
                    "COLLECTION" => "COLLECTION",
                    "TALLYMESSAGE" => "TALLYMESSAGE",
                    _ => "other",
                };
                QualificationLog?.Info($"TallyXML unexpected envelope requestId={id} rootType={root} responseBytes={size} completeHttpReport={reportCompleted}");
            }
            try
            {
                // Some valid report scopes have no rows. Accept only the complete, empty envelope.
                if (!(allowEmptyReport && reportCompleted && rootName == "ENVELOPE" && xml.Root is { HasElements: false } empty
                    && string.IsNullOrWhiteSpace(empty.Value)))
                    ThrowIfTallyFailed(xml);
            }
            catch (InvalidOperationException ex) when (outstandingReport && reportCompleted)
            {
                SetProviderWork(legacy, 0);
                SetProviderWork(provider, 0);
                throw new UnsupportedLedgerOutstandingReportException(new InvalidDataException(
                    "Ledger Outstandings returned an unsupported report envelope.", ex));
            }
            catch (InvalidOperationException ex) when (verifyRecovery is null &&
                ex.Message is "Tally returned an error envelope." or "Tally returned an error in its response envelope.")
            {
                SetProviderWork(legacy, 0);
                SetProviderWork(provider, 0);
                throw;
            }
            verifyRecovery?.Invoke(xml);
            SetProviderWork(legacy, 0);
            SetProviderWork(provider, 0);
            observeBytes?.Invoke(size);
            gate.LastCompletedAt = Environment.TickCount64;
            gate.LastExportMs = operation == "export" ? timer.ElapsedMilliseconds : long.MaxValue;
            gate.LastExportBytes = size;
            gate.CheckWindow = operation == "export" && (gate.LastExportMs >= 2000 || size >= 2 * 1024 * 1024);
            // Give Tally a chance to service its own reports after an expensive export.
            if (gate.CheckWindow)
                gate.NextRequestAt = gate.LastCompletedAt + Math.Clamp(gate.LastExportMs, 1000, 5000);
            return xml;
        }
        catch (Exception ex)
        {
            gate.LastExportMs = long.MaxValue;
            outcome = ex.GetType().Name;
            throw;
        }
        finally
        {
            _logger.LogInformation("TallyXML requestId={RequestId} operation={Operation} durationMs={DurationMs} responseBytes={ResponseBytes} outcome={Outcome} requestHash={RequestHash}",
                id, operation, timer.ElapsedMilliseconds, size, outcome, hash);
            gate.Lease.Release();
            QualificationLog?.Info($"TallyXML requestId={id} durationMs={timer.ElapsedMilliseconds} responseBytes={size} outcome={outcome}"
                + (diagnosticOperation is null ? "" : $" query={diagnosticOperation}")
                + $" waitMs={waitMs} headersMs={headersMs} bodyMs={bodyMs} parseMs={parseMs}");
        }
    }

    private static FileStream OpenProviderLease(string path)
    {
        try { return new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException ex) when (File.Exists(path))
        {
            throw new InvalidOperationException("Another connector is using Tally. Wait for that operation to finish.", ex);
        }
    }

    private static FileStream OpenLegacyProviderLease(string path)
    {
        // Older builds use the per-account marker, including for any unresolved request from before the upgrade.
        Directory.CreateDirectory(LegacyProviderStateDirectory);
        return OpenProviderLease(Path.Combine(LegacyProviderStateDirectory, Path.GetFileName(path)));
    }

    private static void SetProviderWork(FileStream? lease, long length, bool renewCooldown = false)
    {
        if (lease is null) return;
        lease.SetLength(length);
        // A failed probe must restart the cooldown even when the marker length remains unchanged.
        if (renewCooldown)
        {
            lease.Position = 0;
            lease.WriteByte(0);
        }
        lease.Flush(flushToDisk: true);
    }

    internal static string StripInvalidXmlCharacters(string value)
    {
        value = Regex.Replace(
            value,
            @"&#(?:[0-8]|1[0-1]|1[3-9]|2[0-9]|3[0-1]);",
            string.Empty);

        var firstInvalid = value.AsSpan().IndexOfAny(InvalidXmlControls);
        if (firstInvalid < 0)
            return value;
        var builder = new StringBuilder(value.Length).Append(value.AsSpan(0, firstInvalid));
        foreach (var ch in value.AsSpan(firstInvalid + 1))
        {
            if (ch == '\t' || ch == '\n' || ch == '\r' || ch >= '\u0020')
                builder.Append(ch);
        }
        return builder.ToString();
    }

    private static void ThrowIfTallyFailed(XDocument xml)
    {
        var root = xml.Root;
        if (root is null)
            throw new InvalidOperationException(
                "Invalid XML response from Tally: missing root element.");

        var rootName = root.Name.LocalName;
        if (string.Equals(rootName, "RESPONSE", StringComparison.OrdinalIgnoreCase))
        {
            // Tally reports rejected requests as a text-only RESPONSE element.
            // An element-only RESPONSE is a legacy collection and stays valid.
            if (!root.HasElements && !string.IsNullOrWhiteSpace(root.Value))
                throw new InvalidOperationException(
                    "Tally returned an error envelope.");
        }
        else if (!string.Equals(rootName, "ENVELOPE", StringComparison.OrdinalIgnoreCase))
        {
            throw new InvalidOperationException(
                "Unexpected XML response root from Tally.");
        }
        else if (!root.HasElements)
        {
            throw new InvalidOperationException(
                "Tally returned an empty response envelope.");
        }

        var status = root.Element("HEADER")?.Element("STATUS")?.Value;
        var errors = xml.Descendants("LINEERROR")
            .Select(e => e.Value)
            .Where(e => !string.IsNullOrWhiteSpace(e))
            .ToList();

        errors.AddRange(xml.Descendants()
            .Where(e => string.Equals(e.Name.LocalName, "STATUSLIST", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(e.Name.LocalName, "STATUS.LIST", StringComparison.OrdinalIgnoreCase))
            .Descendants()
            .Where(e => !string.IsNullOrWhiteSpace(e.Value) && !string.Equals(e.Value.Trim(), "0", StringComparison.Ordinal))
            .Select(e => $"{e.Name.LocalName}: {e.Value.Trim()}"));

        if (!string.IsNullOrWhiteSpace(status) && status != "1")
            errors.Add($"HEADER/STATUS: {status}");

        if (errors.Count > 0)
            throw new InvalidOperationException("Tally returned an error in its response envelope.");
    }

    internal CompanyInfo? ParseCompany(XDocument xml)
    {
        var root = xml.Root;
        if (root == null) return null;

        var companyNode = root.Descendants("COMPANY").FirstOrDefault(c => c.Element("NAME") != null);
        if (companyNode == null) return null;

        return new CompanyInfo
        {
            Name = companyNode.Element("NAME")?.Value ?? string.Empty,
            Address = companyNode.Element("ADDRESS")?.Value ?? string.Empty,
            Phone = companyNode.Element("PHONE")?.Value ?? string.Empty,
            Email = companyNode.Element("EMAIL")?.Value ?? string.Empty,
            Gstin = companyNode.Element("GSTIN")?.Value ?? string.Empty,
            Guid = companyNode.Element("GUID")?.Value ?? string.Empty
        };
    }

    internal IReadOnlyList<GstRegistration> ParseGstRegistrations(XDocument xml, bool retainIncomplete = false)
    {
        var registrations = new List<GstRegistration>();
        var root = xml.Root;
        if (root == null) return registrations;

        foreach (var node in root.Descendants().Where(e =>
                     string.Equals(e.Name.LocalName, "TAXUNIT", StringComparison.OrdinalIgnoreCase)))
        {
            var name = node.Attribute("NAME")?.Value ?? FirstValue(node, "NAME");
            var gstin = retainIncomplete ? ObservedTaxUnitGstin(node)
                : node.Attribute("TAXREGISTRATION")?.Value?.Trim() ?? FirstValue(node, "GSTREGNUMBER");
            if (!retainIncomplete && string.IsNullOrWhiteSpace(gstin) && LooksLikeGstin(name)) gstin = name;
            gstin = gstin?.Trim().ToUpperInvariant() ?? string.Empty;
            if (gstin.Length == 0 && !retainIncomplete) continue;

            var taxUnitState = FirstValue(node, "STATENAME");
            var details = node.Descendants()
                .Where(e => string.Equals(e.Name.LocalName, "GSTREGISTRATIONDETAILS.LIST", StringComparison.OrdinalIgnoreCase)
                            || string.Equals(e.Name.LocalName, "GSTREGISTRATIONDETAILS", StringComparison.OrdinalIgnoreCase))
                .Where(e => !string.IsNullOrWhiteSpace(FirstValue(e, "FROMDATE")))
                .ToList();
            if (details.Count == 0)
            {
                registrations.Add(new GstRegistration
                {
                    ExternalId = $"{name}:none",
                    Name = name ?? string.Empty,
                    Gstin = gstin,
                    State = taxUnitState,
                });
                continue;
            }

            foreach (var detail in details)
            {
                var parsed = ParseTallyDate(FirstValue(detail, "FROMDATE"));
                var effectiveFrom = parsed == DateTime.MinValue ? (DateTime?)null : parsed;
                registrations.Add(new GstRegistration
                {
                    ExternalId = $"{name}:{(effectiveFrom?.ToString("yyyyMMdd") ?? "none")}",
                    Name = name ?? string.Empty,
                    Gstin = gstin,
                    State = FirstNonEmpty(FirstValue(detail, "STATE"), taxUnitState),
                    RegistrationType = FirstValue(detail, "REGISTRATIONTYPE"),
                    EffectiveFrom = effectiveFrom,
                    IsActive = !string.Equals(
                        FirstValue(detail, "ISINACTIVE"), "Yes", StringComparison.OrdinalIgnoreCase),
                    Gstr1Periodicity = FirstValue(detail, "GSTR1PERIODICITY"),
                });
            }
        }

        return registrations
            .GroupBy(r => r.ExternalId, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.Last())
            .ToList();
    }

    private static string FirstNonEmpty(params string?[] values)
        => values.FirstOrDefault(v => !string.IsNullOrWhiteSpace(v))?.Trim() ?? string.Empty;

    private static bool LooksLikeGstin(string? value)
    {
        if (string.IsNullOrWhiteSpace(value) || value.Trim().Length != 15) return false;
        var candidate = value.Trim().ToUpperInvariant();
        return char.IsDigit(candidate[0]) && char.IsDigit(candidate[1])
               && char.IsLetter(candidate[2]) && char.IsLetter(candidate[6]);
    }

    private IReadOnlyList<LedgerGroup> ParseGroups(XDocument xml) => ParseGroups(xml, useReservedSpelling: false);

    private static IReadOnlyList<LedgerGroup> ParseGroups(XDocument xml, bool useReservedSpelling)
    {
        var groups = new List<LedgerGroup>();
        var root = xml.Root;
        if (root == null) return groups;

        var raw = new List<(string Id, string Name, string Parent)>();
        foreach (var gNode in root.Descendants("GROUP"))
        {
            try
            {
                var guid = gNode.Element("GUID")?.Value ?? string.Empty;
                var name = gNode.Attribute("NAME")?.Value ?? gNode.Element("NAME")?.Value ?? string.Empty;
                var reserved = gNode.Attribute("RESERVEDNAME")?.Value ?? gNode.Element("RESERVEDNAME")?.Value;
                if (useReservedSpelling && !string.IsNullOrEmpty(reserved)
                    && name.Equals(reserved, StringComparison.OrdinalIgnoreCase))
                    name = reserved;
                var parent = gNode.Element("PARENT")?.Value ?? string.Empty;
                if (string.IsNullOrWhiteSpace(name)) continue;
                raw.Add((string.IsNullOrWhiteSpace(guid) ? name : guid, name, parent));
            }
            catch { }
        }

        var pathById = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var idByName = raw.ToDictionary(
            group => group.Name,
            group => group.Id,
            StringComparer.OrdinalIgnoreCase);
        string ResolvePath(string id, string name, string parent, HashSet<string> seen)
        {
            if (pathById.TryGetValue(id, out var existing)) return existing;
            if (!seen.Add(id)) return name;
            var path = name;
            if (!string.IsNullOrWhiteSpace(parent)
                && !IsPrimaryGroup(parent)
                && idByName.TryGetValue(parent, out var parentId))
            {
                var parentName = raw.First(group => group.Id == parentId).Name;
                path = $"{ResolvePath(parentId, parentName, raw.First(group => group.Id == parentId).Parent, seen)}/{name}";
            }
            pathById[id] = path;
            return path;
        }

        foreach (var (id, name, parent) in raw)
        {
            var path = ResolvePath(id, name, parent, new HashSet<string>(StringComparer.OrdinalIgnoreCase));
            groups.Add(new LedgerGroup
            {
                ExternalId = id,
                Name = name,
                ParentExternalId = string.IsNullOrWhiteSpace(parent) || IsPrimaryGroup(parent)
                    ? string.Empty
                    : idByName.TryGetValue(parent, out var resolvedParentId) ? resolvedParentId : parent,
                Path = path,
                Depth = path.Count(c => c == '/')
            });
        }
        return groups;
    }

    internal static IReadOnlyList<StockMaster> ParseStockMasters(
        XDocument xml, IReadOnlyList<StockGroup>? stockGroups = null)
    {
        var masters = new List<StockMaster>();
        foreach (var node in xml.Descendants().Where(e =>
                     string.Equals(e.Name.LocalName, "STOCKITEM", StringComparison.OrdinalIgnoreCase)))
        {
            var name = NormalizeTallyValue(
                node.Attribute("NAME")?.Value ?? FirstValue(node, "NAME", "STOCKITEMNAME"));
            if (string.IsNullOrWhiteSpace(name)) continue;
            var guid = FirstValue(node, "GUID");
            var parentGroup = NormalizeTallyValue(FirstValue(node, "PARENT", "PARENTGROUP"));
            var (hsn, hsnSource) = ReadHsn(node, "STOCK_ITEM");
            if (string.IsNullOrWhiteSpace(hsn))
            {
                hsn = InheritedStockGroupHsn(parentGroup, stockGroups ?? Array.Empty<StockGroup>());
                hsnSource = string.IsNullOrWhiteSpace(hsn) ? "NONE" : "STOCK_GROUP";
            }
            var gstRates = ReadGstRates(node, stockGroups ?? Array.Empty<StockGroup>(), parentGroup, "StockItem");
            var gstHistoryEvidence = NormalizeGstHistory(node, gstRates);
            var (openingQty, openingUnit) = ParseQuantityParts(FirstValue(node, "OPENINGBALANCE"));
            var (closingQty, closingUnit) = ParseQuantityParts(FirstValue(node, "CLOSINGBALANCE"));
            masters.Add(new StockMaster
            {
                ExternalId = string.IsNullOrWhiteSpace(guid) ? name : guid,
                Name = name,
                Hsn = hsn,
                HsnSource = hsnSource,
                Unit = NormalizeTallyValue(FirstValue(node, "BASEUNITS", "BASEUNIT", "UNIT")),
                GstClassification = NormalizeTallyValue(FirstValue(node, "GSTCLASSIFICATION", "GSTAPPLICABLE", "TAXABILITY")),
                ParentGroup = parentGroup,
                Guid = guid,
                AlterId = NormalizeTallyValue(FirstValue(node, "ALTERID")),
                OpeningBalance = openingQty,
                OpeningBalanceUnit = openingUnit,
                ClosingBalance = closingQty,
                ClosingBalanceUnit = closingUnit,
                GstRates = gstRates,
                GstHistoryEvidence = gstHistoryEvidence,
                RawXml = node.ToString(SaveOptions.DisableFormatting),
            });
        }
        return masters
            .GroupBy(master => master.ExternalId, StringComparer.OrdinalIgnoreCase)
            .Select(group => group.First())
            .ToList();
    }

    private static (string Hsn, string Source) ReadHsn(XElement node, string directSource)
    {
        string[] fieldNames = ["GSTHSNCODE", "HSNCODE", "HSNSAC", "HSN", "GSTHSNNAME"];
        foreach (var fieldName in fieldNames)
        {
            var direct = node.Elements().FirstOrDefault(element =>
                string.Equals(element.Name.LocalName, fieldName, StringComparison.OrdinalIgnoreCase));
            var value = NormalizeTallyValue(direct?.Value);
            if (!string.IsNullOrWhiteSpace(value)) return (value, directSource);
        }

        string nested = string.Empty;
        foreach (var fieldName in fieldNames)
        {
            nested = node.Descendants()
                .Where(element => string.Equals(element.Name.LocalName, fieldName, StringComparison.OrdinalIgnoreCase)
                    && element.Ancestors().Any(parent =>
                        parent.Name.LocalName.Contains("GSTDETAILS", StringComparison.OrdinalIgnoreCase)
                        || parent.Name.LocalName.Contains("HSNDETAILS", StringComparison.OrdinalIgnoreCase)))
                .Select(element => NormalizeTallyValue(element.Value))
                .FirstOrDefault(value => !string.IsNullOrWhiteSpace(value)) ?? string.Empty;
            if (!string.IsNullOrWhiteSpace(nested)) break;
        }
        return string.IsNullOrWhiteSpace(nested)
            ? (string.Empty, "NONE")
            : (nested, "GST_DETAILS");
    }

    private static IReadOnlyList<GstRateInfo> ReadGstRates(XElement node, IReadOnlyList<StockGroup> stockGroups, string parentGroup, string source)
    {
        var rates = new List<GstRateInfo>();
        var rateFieldNames = new[] { "RATE", "GSTRATE", "TAXRATE", "CGSTRATE", "SGSTRATE", "IGSTRATE", "CESSRATE" };
        var componentByField = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase)
        {
            ["RATE"] = "",
            ["GSTRATE"] = "",
            ["TAXRATE"] = "",
            ["CGSTRATE"] = "CGST",
            ["SGSTRATE"] = "SGST",
            ["IGSTRATE"] = "IGST",
            ["UTGSTRATE"] = "UTGST",
            ["UGSTRATE"] = "UGST",
            ["CESSRATE"] = "CESS",
        };

        foreach (var lst in node.Descendants()
                     .Where(e => string.Equals(e.Name.LocalName, "GSTDETAILS.LIST", StringComparison.OrdinalIgnoreCase)))
        {
            var effectiveFrom = FirstValue(lst, "APPLICABLEFROM", "FROMDATE", "EFFECTIVEDATE");
            var effectiveTo = FirstValue(lst, "TODATE", "EFFECTIVETO");
            var supplyClass = FirstValue(lst, "SUPPLYTYPE", "SUPPLYCLASSIFICATION");
            var placeOfSupply = FirstValue(lst, "PLACEOFSUPPLYCODE", "PLACEOFSUPPLYSTATECODE");

            // Tally reports item rates as RATEDETAILS.LIST entries whose component
            // is named by GSTRATEDUTYHEAD while the rate itself is a generic GSTRATE.
            foreach (var rated in lst.Descendants().Where(e =>
                         string.Equals(e.Name.LocalName, "RATEDETAILS.LIST", StringComparison.OrdinalIgnoreCase)))
            {
                var component = GstComponentForDutyHead(FirstValue(rated, "GSTRATEDUTYHEAD", "DUTYHEAD"));
                if (component.Length == 0) continue;
                var value = NormalizeTallyValue(FirstValue(rated, "GSTRATE", "RATE"));
                if (string.IsNullOrWhiteSpace(value) ||
                    !decimal.TryParse(value, System.Globalization.NumberStyles.Any,
                        System.Globalization.CultureInfo.InvariantCulture, out var parsed))
                    continue;
                var info = new GstRateInfo
                {
                    Component = component,
                    Rate = parsed,
                    EffectiveFrom = effectiveFrom,
                    EffectiveTo = effectiveTo,
                    Source = source == "StockItem" ? "STOCK_ITEM" : "STOCK_GROUP",
                    SourcePriority = source == "StockItem" ? 10 : 50,
                    SupplyClassification = supplyClass,
                    PlaceOfSupplyCode = placeOfSupply,
                };
                if (!rates.Any(r =>
                    r.Component == info.Component &&
                    r.Rate == info.Rate &&
                    r.EffectiveFrom == info.EffectiveFrom &&
                    r.Source == info.Source))
                {
                    rates.Add(info);
                }
            }

            foreach (var fieldName in rateFieldNames)
            {
                var rateNode = lst.Element(fieldName) ?? lst.Descendants().FirstOrDefault(e =>
                    string.Equals(e.Name.LocalName, fieldName, StringComparison.OrdinalIgnoreCase));
                var value = NormalizeTallyValue(rateNode?.Value);
                if (!string.IsNullOrWhiteSpace(value) &&
                    decimal.TryParse(value, System.Globalization.NumberStyles.Any,
                        System.Globalization.CultureInfo.InvariantCulture, out var parsed))
                {
                    var component = componentByField.TryGetValue(fieldName, out var c) ? c : "";
                    if (component.Length == 0) continue;
                    var info = new GstRateInfo
                    {
                        Component = component,
                        Rate = parsed,
                        EffectiveFrom = effectiveFrom,
                        EffectiveTo = effectiveTo,
                        Source = source == "StockItem" ? "STOCK_ITEM" : "STOCK_GROUP",
                        SourcePriority = source == "StockItem" ? 10 : 50,
                        SupplyClassification = supplyClass,
                        PlaceOfSupplyCode = placeOfSupply,
                    };
                    if (!rates.Any(r =>
                        r.Component == info.Component &&
                        r.Rate == info.Rate &&
                        r.EffectiveFrom == info.EffectiveFrom &&
                        r.Source == info.Source))
                    {
                        rates.Add(info);
                    }
                }
            }
        }

        if (rates.Count > 0) return rates;
        return InheritedStockGroupGstRates(parentGroup, stockGroups);
    }

    private static string GstComponentForDutyHead(string dutyHead)
    {
        var normalized = NormalizeTallyValue(dutyHead).Replace(" ", "").ToUpperInvariant();
        return normalized switch
        {
            "CGST" => "CGST",
            // Tally names the intra-state component "SGST/UTGST"; SGST is the
            // state default and the backend resolves the UTGST variant itself.
            "SGST" or "SGST/UTGST" or "UTGST" => "SGST",
            "IGST" => "IGST",
            "CESS" or "STATECESS" => "CESS",
            _ => "",
        };
    }

    private static IReadOnlyList<GstRateInfo> InheritedStockGroupGstRates(string parentName, IReadOnlyList<StockGroup> groups)
    {
        var rates = new List<GstRateInfo>();
        var byName = new Dictionary<string, StockGroup>(StringComparer.OrdinalIgnoreCase);
        var byId = new Dictionary<string, StockGroup>(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups)
        {
            if (!string.IsNullOrWhiteSpace(group.Name)) byName.TryAdd(group.Name.Trim(), group);
            if (!string.IsNullOrWhiteSpace(group.ExternalId)) byId.TryAdd(group.ExternalId.Trim(), group);
        }

        var visited = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var current = parentName;
        while (!string.IsNullOrWhiteSpace(current) && !IsPrimaryGroup(current) && visited.Add(current))
        {
            if (!byName.TryGetValue(current, out var group) && !byId.TryGetValue(current, out group))
                break;
            foreach (var rate in group.GstRates)
            {
                var inherited = new GstRateInfo
                {
                    Component = rate.Component,
                    Rate = rate.Rate,
                    EffectiveFrom = rate.EffectiveFrom,
                    EffectiveTo = rate.EffectiveTo,
                    Source = "STOCK_GROUP",
                    SourcePriority = rate.SourcePriority + 10,
                    SupplyClassification = rate.SupplyClassification,
                    PlaceOfSupplyCode = rate.PlaceOfSupplyCode,
                };
                if (!rates.Any(r =>
                    r.Component == inherited.Component &&
                    r.Rate == inherited.Rate &&
                    r.EffectiveFrom == inherited.EffectiveFrom &&
                    r.Source == inherited.Source))
                {
                    rates.Add(inherited);
                }
            }
            current = NormalizeTallyValue(group.Parent);
        }
        return rates;
    }

    private static string InheritedStockGroupHsn(string parentName, IReadOnlyList<StockGroup> groups)
    {
        var byName = new Dictionary<string, StockGroup>(StringComparer.OrdinalIgnoreCase);
        var byId = new Dictionary<string, StockGroup>(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups)
        {
            if (!string.IsNullOrWhiteSpace(group.Name)) byName.TryAdd(group.Name.Trim(), group);
            if (!string.IsNullOrWhiteSpace(group.ExternalId)) byId.TryAdd(group.ExternalId.Trim(), group);
        }

        var visited = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var current = parentName;
        while (!string.IsNullOrWhiteSpace(current) && !IsPrimaryGroup(current) && visited.Add(current))
        {
            if (!byName.TryGetValue(current, out var group) && !byId.TryGetValue(current, out group))
                return string.Empty;
            var hsn = NormalizeTallyValue(group.Hsn);
            if (!string.IsNullOrWhiteSpace(hsn)) return hsn;
            current = NormalizeTallyValue(group.Parent);
        }
        return string.Empty;
    }

    private static IReadOnlyList<Ledger> ParseLedgers(XDocument xml)
    {
        var ledgers = new List<Ledger>();
        var root = xml.Root;
        if (root == null) return ledgers;

        foreach (var lNode in root.Descendants("LEDGER"))
        {
            try
            {
                var guid = lNode.Element("GUID")?.Value ?? string.Empty;
                var name = lNode.Attribute("NAME")?.Value
                    ?? lNode.Element("NAME")?.Value
                    ?? string.Empty;
                var parent = lNode.Element("PARENT")?.Value ?? string.Empty;
                var opening = FinancialAmount.Parse(lNode.Element("OPENINGBALANCE")?.Value);
                var closing = FinancialAmount.Parse(lNode.Element("CLOSINGBALANCE")?.Value);
                var isCustomer = NormalizeTallyValue(lNode.Element("ISCUSTOMER")?.Value);

                if (string.IsNullOrWhiteSpace(name)) continue;

                var externalId = string.IsNullOrWhiteSpace(guid) ? name : guid;
                ledgers.Add(new Ledger
                {
                    ExternalId = externalId,
                    Name = name,
                    Parent = parent,
                    ParentGroupExternalId = string.Empty,
                    GroupName = parent,
                    GroupPath = parent,
                    IsCustomer = string.Equals(isCustomer, "Yes", StringComparison.OrdinalIgnoreCase) || IsCustomerGroup(parent),
                    OpeningBalance = opening.Value,
                    ClosingBalance = closing.Value,
                    SignedClosingBalance = closing.Value,
                    OpeningBalanceStatus = opening.Status,
                    ClosingBalanceStatus = closing.Status,
                    Guid = guid,
                    Alias = FirstValue(lNode, "ALIAS"),
                    MailingName = FirstValue(lNode, "MAILINGNAME"),
                    Address = JoinValues(lNode, "ADDRESS"),
                    State = FirstValue(lNode, "LEDGERSTATE", "STATENAME", "STATE"),
                    Country = FirstValue(
                        lNode,
                        "LEDGERCOUNTRY",
                        "COUNTRYNAME",
                        "COUNTRYOFRESIDENCE",
                        "COUNTRY"),
                    Pincode = FirstValue(lNode, "LEDGERPINCODE", "PINCODE", "PINCODE"),
                    Phone = FirstValue(lNode, "LEDGERPHONE", "PHONENUMBER"),
                    Mobile = FirstValue(lNode, "LEDGERMOBILE", "MOBILENUMBER"),
                    MailId = FirstValue(lNode, "EMAIL", "LEDGEREMAIL"),
                    Pan = FirstValue(lNode, "INCOMETAXNUMBER", "PAN"),
                    Gstin = FirstValue(lNode, "PARTYGSTIN", "GSTIN", "GSTINUIN", "GSTNUMBER"),
                    GstRegistrationType = FirstValue(lNode, "GSTREGISTRATIONTYPE"),
                    BillCreditPeriod = FirstValue(lNode, "BILLCREDITPERIOD"),
                    BankName = FirstValue(lNode, "BANKNAME"),
                    BankBranch = FirstValue(lNode, "BANKBRANCH"),
                    BankAccountNumber = FirstValue(lNode, "BANKACCOUNTNUMBER"),
                    IfscCode = FirstValue(lNode, "IFSCODE", "IFSCCODE"),
                    SwiftCode = FirstValue(lNode, "SWIFTCODE"),
                    BankAccountHolder = FirstValue(lNode, "BANKACCOUNTHOLDER"),
                    SourceTransport = "XML",
                    RawXml = lNode.ToString(SaveOptions.DisableFormatting),
                    RawJson = null
                });
            }
            catch { }
        }
        return ledgers;
    }

    public IReadOnlyList<Voucher> ParseVouchers(XDocument xml)
        => ParseVouchers(xml, strictWhole: false);

    private IReadOnlyList<Voucher> ParseVouchers(XDocument xml, bool strictWhole, bool ledgerBrowsing = false)
    {
        var vouchers = new List<Voucher>();
        var root = xml.Root;
        if (root == null) return vouchers;

        foreach (var vNode in root.Descendants("VOUCHER"))
        {
            if (!vNode.HasElements) continue;
            try
            {
                var rawXml = vNode.ToString(SaveOptions.DisableFormatting);
                var alterId = long.TryParse(vNode.Element("ALTERID")?.Value, out var aid) ? aid : 0;
                var externalId = FirstValue(vNode, "GUID", "MASTERID");
                if (string.IsNullOrWhiteSpace(externalId) && alterId > 0)
                    externalId = $"ALTERID:{alterId}";
                if (string.IsNullOrWhiteSpace(externalId))
                {
                    var hash = SHA256.HashData(Encoding.UTF8.GetBytes(rawXml));
                    externalId = $"XML:{Convert.ToHexString(hash)[..32]}";
                }

                var v = new Voucher
                {
                    ExternalId = externalId,
                    AlterId = alterId,
                    VoucherNumber = vNode.Element("VOUCHERNUMBER")?.Value ?? string.Empty,
                    Date = ParseTallyDate(vNode.Element("DATE")?.Value),
                    VoucherType = vNode.Element("VOUCHERTYPENAME")?.Value ?? string.Empty,
                    Narration = vNode.Element("NARRATION")?.Value ?? string.Empty,
                    IsCancelled = vNode.Element("ISCANCELLED")?.Value?.Equals("Yes", StringComparison.OrdinalIgnoreCase) ?? false,
                    IsOptional = ParseOptionalFlag(FirstValue(vNode, "ISOPTIONAL")),
                    SourceTransport = "XML",
                    RawXml = rawXml
                };

                var partyLedger = vNode.Element("PARTYLEDGERNAME")?.Value;
                if (!string.IsNullOrWhiteSpace(partyLedger))
                    v.PartyLedgerName = partyLedger;

                var refNumber = vNode.Element("REFERENCE")?.Value;
                if (!string.IsNullOrWhiteSpace(refNumber))
                    v.ReferenceNumber = refNumber;

                var postings = vNode.Elements("ALLLEDGERENTRIES.LIST").Where(node => node.HasElements).ToArray();
                if (strictWhole && postings.Length == 0)
                {
                    var stock = vNode.Elements("ALLINVENTORYENTRIES.LIST").Where(node => node.HasElements).ToArray();
                    postings = vNode.Elements("LEDGERENTRIES.LIST").Concat(
                        (stock.Length > 0 ? stock : vNode.Elements("INVENTORYENTRIES.LIST"))
                        .SelectMany(node => node.Elements("ACCOUNTINGALLOCATIONS.LIST")))
                        .Where(node => node.HasElements).ToArray();
                }
                foreach (var lNode in postings)
                {
                    var entry = new VoucherLedgerEntry
                    {
                        LedgerName = lNode.Element("LEDGERNAME")?.Value ?? string.Empty,
                        Amount = FinancialAmount.Parse(lNode.Element("AMOUNT")?.Value).Value,
                        IsDeemedPositive = lNode.Element("ISDEEMEDPOSITIVE")?.Value?.Equals("Yes", StringComparison.OrdinalIgnoreCase) ?? false
                    };
                    if (strictWhole && (string.IsNullOrWhiteSpace(entry.LedgerName) || !ledgerBrowsing && entry.Amount is null))
                        throw new InvalidDataException("A voucher posting has no usable ledger or amount.");

                    var billName = lNode.Element("BILLNAME")?.Value;
                    if (!string.IsNullOrWhiteSpace(billName))
                        entry.BillName = billName;

                    var billCreditPeriod = lNode.Element("BILLCREDITPERIOD")?.Value;
                    if (!string.IsNullOrWhiteSpace(billCreditPeriod))
                        entry.BillCreditPeriod = billCreditPeriod;

                    var dueDate = ParseTallyDate(lNode.Element("DUEDATE")?.Value);
                    if (dueDate != DateTime.MinValue)
                        entry.DueDate = dueDate;

                    foreach (var bNode in ledgerBrowsing ? Enumerable.Empty<XElement>() :
                        lNode.Elements("BILLALLOCATIONS.LIST").Where(node => node.HasElements))
                    {
                        var amount = FinancialAmount.Parse(bNode.Element("AMOUNT")?.Value).Value;
                        if (strictWhole && amount is null)
                            throw new InvalidDataException("A voucher allocation has no usable amount.");
                        entry.BillAllocations.Add(new BillAllocation
                        {
                            BillId = NativeBillId(bNode),
                            BillDate = DateOnly.TryParseExact(ObservationField(bNode, "BILLDATE"), "yyyyMMdd",
                                CultureInfo.InvariantCulture, DateTimeStyles.None, out var billDate) ? billDate : null,
                            DueDate = NativeBillDueDate(bNode),
                            BillName = bNode.Element("NAME")?.Value ?? string.Empty,
                            BillType = bNode.Element("BILLTYPE")?.Value ?? string.Empty,
                            Amount = amount
                        });
                    }
                    v.LedgerEntries.Add(entry);
                }
                if (ledgerBrowsing)
                    v.RawXml = BrowseVoucherXml(vNode).ToString(SaveOptions.DisableFormatting);
                vouchers.Add(v);
            }
            catch when (!strictWhole) { }
        }
        return vouchers;
    }

    private static string FirstValue(XElement node, params string[] names)
    {
        foreach (var name in names)
        {
            var value = node.Descendants()
                .FirstOrDefault(element => string.Equals(
                    element.Name.LocalName,
                    name,
                    StringComparison.OrdinalIgnoreCase))
                ?.Value;
            if (!string.IsNullOrWhiteSpace(value)) return value.Trim();
        }
        return string.Empty;
    }

    private static string JoinValues(XElement node, params string[] names)
    {
        var values = node.Descendants()
            .Where(element => names.Any(name => string.Equals(
                element.Name.LocalName,
                name,
                StringComparison.OrdinalIgnoreCase)))
            .Select(element => element.Value.Trim())
            .Where(value => value.Length > 0)
            .Distinct()
            .ToList();
        return string.Join(", ", values);
    }

    private static bool IsPrimaryGroup(string parent)
    {
        var normalized = parent.Trim().TrimStart('\u0004').Trim();
        return normalized.Equals("Primary", StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsCustomerGroup(string parent)
    {
        if (string.IsNullOrWhiteSpace(parent)) return false;
        var p = parent.Trim();
        return p.Equals("Sundry Debtors", StringComparison.OrdinalIgnoreCase) ||
               p.Equals("Sundry Debtor", StringComparison.OrdinalIgnoreCase);
    }

    private static decimal ParseDecimal(string? value)
    {
        if (decimal.TryParse(value, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var d)) return d;
        return 0m;
    }

    // Tally reports quantities as "<qty> <unit>"; missing or sentinel text
    // means unknown (null), not zero.
    private static (decimal? Qty, string Unit) ParseQuantityParts(string? value)
    {
        var tokens = NormalizeTallyValue(value)
            .Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (tokens.Length == 0) return (null, string.Empty);
        decimal? qty = decimal.TryParse(tokens[0], System.Globalization.NumberStyles.AllowLeadingSign,
            System.Globalization.CultureInfo.InvariantCulture, out var d)
            ? d
            : null;
        return (qty, tokens.Length > 1 ? tokens[1] : string.Empty);
    }

    // Tally prefixes empty fields with U+0004 and uses text sentinels.
    private static string NormalizeTallyValue(string? value)
    {
        var text = (value ?? "").Trim().TrimStart('\u0004').Trim();
        if (text.Equals("Not Found", StringComparison.OrdinalIgnoreCase) ||
            text.Equals("Not Applicable", StringComparison.OrdinalIgnoreCase))
            return string.Empty;
        return text;
    }

    private static DateTime ParseTallyDate(string? value)
    {
        if (DateTime.TryParseExact(value, "yyyyMMdd", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out var dt)) return dt;
        return DateTime.MinValue;
    }

    private static string XmlEscape(string value)
    {
        return System.Security.SecurityElement.Escape(value) ?? value;
    }

    private static string BuildVoucherTypeCollectionRequest(string? companyName, bool includeClasses = false, bool includeStockEffect = false)
    {
        string[] fields = ["Name", "GUID", "Parent", "NUMBERINGMETHOD", "PREFIX", "SUFFIX", "STARTINGNUMBER",
            "WIDTHOFNUMBER", "PREVENTDUPLICATES", "ISINVENTORYVOUCHER", "*"];
        if (includeClasses) fields = [..fields, "VoucherClassList"];
        if (includeStockEffect) fields = [..fields, "AffectsStock"];
        return BuildCollectionRequest(
            "StockFlowVoucherTypes",
            "Voucher Type",
            companyName,
            fields);
    }

    private static string BuildStockGroupCollectionRequest(string? companyName)
    {
        return BuildCollectionRequest(
            "StockFlowStockGroups",
            "Stock Group",
            companyName,
            "Name",
            "Parent",
            "GUID",
            "GSTHSNCODE",
            "GSTHSNNAME",
            "GSTCLASSIFICATION",
            "GSTDETAILS.LIST",
            "HSNDETAILS.LIST");
    }

    private static string BuildUnitCollectionRequest(string? companyName)
    {
        return BuildCollectionRequest(
            "StockFlowUnits",
            "Unit",
            companyName,
            "Name",
            "FORMALNAME",
            "DECIMALPLACES",
            "GUID");
    }

    private static string BuildStockItemCollectionRequest(string? companyName)
    {
        return BuildCollectionRequest(
            "StockFlowStockItems",
            "StockItem",
            companyName,
            "Name",
            "GUID",
            "ALTERID",
            "BASEUNITS",
            "PARENT",
            "GSTHSNCODE",
            "GSTHSNNAME",
            "GSTCLASSIFICATION",
            "GSTDETAILS.LIST",
            "HSNDETAILS.LIST",
            "OPENINGBALANCE",
            "CLOSINGBALANCE");
    }

    internal static string EffectiveVoucherNumbering(XElement voucher)
    {
        var series = voucher.Elements("VOUCHERNUMBERSERIES.LIST").Where(row => row.HasElements).ToArray();
        var links = voucher.Elements("VCHNUMSERIESID.LIST").Count(row => row.HasElements);
        if (series.Length == 0 && links == 0)
            return ObservationField(voucher, "NUMBERINGMETHOD") is { Length: > 0 } legacy
                ? legacy : "UNKNOWN";
        // StockFlow sends without an explicit series. A single Default series is
        // the only eligible case until the invoice contract carries a series ID.
        return links <= 1 && series is [var only] && ObservationField(only, "NAME") == "Default"
            && ObservationField(only, "NUMBERINGMETHOD") is { Length: > 0 } method
            ? method : "UNKNOWN";
    }

    private IReadOnlyList<VoucherType> ParseVoucherTypes(XDocument xml)
    {
        var types = new List<VoucherType>();
        foreach (var node in xml.Descendants().Where(e =>
                     string.Equals(e.Name.LocalName, "VOUCHERTYPE", StringComparison.OrdinalIgnoreCase)))
        {
            var name = ((string?)node.Attribute("NAME") ?? ObservationField(node, "NAME")
                ?? ObservationField(node, "VOUCHERTYPENAME"))?.Trim();
            if (string.IsNullOrWhiteSpace(name)) continue;
            var guid = FirstValue(node, "GUID", "ALTERID");
            var inventoryFlags = node.Elements("ISINVENTORYVOUCHER").Take(2)
                .Select(field => NormalizeTallyValue(field.Value).ToUpperInvariant()).ToArray();
            types.Add(new VoucherType
            {
                ExternalId = string.IsNullOrWhiteSpace(guid) ? name : guid,
                Name = name,
                NativeParent = DirectValue(node, "PARENT"),
                NumberingMethod = EffectiveVoucherNumbering(node),
                Prefix = FirstValue(node, "PREFIX"),
                Suffix = FirstValue(node, "SUFFIX"),
                StartNumber = int.TryParse(FirstValue(node, "STARTINGNUMBER"), out var sn) ? sn : 0,
                Width = int.TryParse(FirstValue(node, "WIDTHOFNUMBER"), out var w) ? w : 0,
                PreventDuplicates = FirstValue(node, "PREVENTDUPLICATES").Equals("Yes", StringComparison.OrdinalIgnoreCase),
                // A class can allocate inventory without establishing type
                // capability. Only the explicit type field supplies this fact.
                IsInventoryVoucher = inventoryFlags switch
                {
                    ["YES"] => true,
                    ["NO"] => false,
                    _ => null,
                },
                Guid = guid,
                RawXml = node.ToString(SaveOptions.DisableFormatting),
            });
        }
        return types
            .GroupBy(t => t.ExternalId, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.First())
            .ToList();
    }

    private IReadOnlyList<StockGroup> ParseStockGroups(XDocument xml)
    {
        var groups = new List<StockGroup>();
        var root = xml.Root;
        if (root == null) return groups;

        var raw = new List<(string Id, string Name, string Parent, string Hsn, IReadOnlyList<GstRateInfo> GstRates, string RawXml)>();
        foreach (var gNode in root.Descendants().Where(e =>
                     string.Equals(e.Name.LocalName, "STOCKGROUP", StringComparison.OrdinalIgnoreCase)))
        {
            try
            {
                var guid = FirstValue(gNode, "GUID", "ALTERID");
                var name = FirstValue(gNode, "NAME", "STOCKGROUPNAME");
                var parent = FirstValue(gNode, "PARENT", "PARENTGROUP");
                if (string.IsNullOrWhiteSpace(name)) continue;
                var (hsn, _) = ReadHsn(gNode, "STOCK_GROUP");
                var gstRates = ReadGstRates(gNode, Array.Empty<StockGroup>(), parent, "StockGroup");
                raw.Add((string.IsNullOrWhiteSpace(guid) ? name : guid, name, parent,
                    hsn, gstRates,
                    gNode.ToString(SaveOptions.DisableFormatting)));
            }
            catch { }
        }

        var pathById = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var idByName = raw.ToDictionary(
            group => group.Name,
            group => group.Id,
            StringComparer.OrdinalIgnoreCase);
        string ResolvePath(string id, string name, string parent, HashSet<string> seen)
        {
            if (pathById.TryGetValue(id, out var existing)) return existing;
            if (!seen.Add(id)) return name;
            var path = name;
            if (!string.IsNullOrWhiteSpace(parent)
                && !IsPrimaryGroup(parent)
                && idByName.TryGetValue(parent, out var parentId))
            {
                var parentName = raw.First(group => group.Id == parentId).Name;
                path = $"{ResolvePath(parentId, parentName, raw.First(group => group.Id == parentId).Parent, seen)}/{name}";
            }
            pathById[id] = path;
            return path;
        }

        foreach (var (id, name, parent, hsn, gstRates, rawXml) in raw)
        {
            var path = ResolvePath(id, name, parent, new HashSet<string>(StringComparer.OrdinalIgnoreCase));
            groups.Add(new StockGroup
            {
                ExternalId = id,
                Name = name,
                Parent = parent,
                ParentExternalId = string.IsNullOrWhiteSpace(parent) || IsPrimaryGroup(parent)
                    ? string.Empty
                    : idByName.TryGetValue(parent, out var resolvedParentId) ? resolvedParentId : parent,
                Path = path,
                Depth = path.Count(c => c == '/'),
                Guid = id == name ? string.Empty : id,
                Hsn = hsn,
                GstRates = gstRates,
                RawXml = rawXml,
            });
        }
        return groups;
    }

    private static IReadOnlyList<UnitOfMeasure> ParseUnitsOfMeasure(XDocument xml)
    {
        var units = new List<UnitOfMeasure>();
        foreach (var node in xml.Descendants().Where(e =>
                     string.Equals(e.Name.LocalName, "UNIT", StringComparison.OrdinalIgnoreCase)))
        {
            var name = FirstValue(node, "NAME", "UNITNAME");
            if (string.IsNullOrWhiteSpace(name)) continue;
            var guid = FirstValue(node, "GUID", "ALTERID");
            units.Add(new UnitOfMeasure
            {
                ExternalId = string.IsNullOrWhiteSpace(guid) ? name : guid,
                Name = name,
                FormalName = FirstValue(node, "FORMALNAME"),
                DecimalPlaces = int.TryParse(FirstValue(node, "DECIMALPLACES"), out var dp) ? dp : 0,
                Guid = guid,
                RawXml = node.ToString(SaveOptions.DisableFormatting),
            });
        }
        return units
            .GroupBy(u => u.ExternalId, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.First())
            .ToList();
    }
}

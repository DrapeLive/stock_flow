using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record TallyAlterKey(long Marker, string Identity);
internal sealed record VoucherAlterRecord(TallyAlterKey Key, long MasterId, DateTime Date, string DetailSha256);
internal sealed record VoucherAlterWindow(string CompanyName, Guid Company, Guid Epoch, DateTime From, DateTime To,
    long Lower, long Upper, TallyAlterKey? After, IReadOnlyList<VoucherAlterRecord> Expected, TallyAlterKey? Through = null, string? VoucherType = null);
internal sealed record VoucherCensusRow(TallyAlterKey Key, long MasterId, DateTime Date, bool Cancelled, bool Optional, string? VoucherType = null);
internal sealed record VoucherCensus(Guid Company, Guid Epoch, long Upper,
    IReadOnlyList<VoucherCensusRow> Candidate, IReadOnlyList<VoucherCensusRow> IndependentCompanyWide);
internal sealed record VoucherCoverageObservation(Guid Company, Guid Epoch, long Upper, IReadOnlyList<VoucherCensusRow> Rows,
    IReadOnlyList<string>? VoucherTypes = null);
internal sealed record HybridVoucherCapture(VoucherCoverageObservation Opening, IReadOnlyList<Voucher> Changes,
    IReadOnlyList<VoucherCensusRow> RetirementCandidates);

public partial class XmlTallyDataSource
{
    // Qualification only. An independently frozen census and detail hashes are required for each slice.
    internal async Task<IReadOnlyList<Voucher>> ReadVoucherAlterWindowAsync(string endpoint, VoucherAlterWindow window,
        CancellationToken ct, IProgress<SyncProgress>? progress = null)
    {
        var request = BuildVoucherAlterWindowRequest(window);
        await RequireExactCompanyAsync(endpoint, window.CompanyName, window.Company, ct);
        var headers = await ReadVoucherAlterHeadersAsync(endpoint, request, ct);
        if (headers.Length != window.Expected.Count)
            throw new InvalidDataException("The voucher window differs from the independent record count.");
        for (var index = 0; index < headers.Length; index++)
        {
            var node = headers[index];
            var record = window.Expected[index];
            if (!string.Equals(node.Element("GUID")?.Value.Trim(), record.Key.Identity, StringComparison.OrdinalIgnoreCase)
                || !long.TryParse(node.Element("ALTERID")?.Value, out var marker) || marker != record.Key.Marker
                || !long.TryParse(node.Element("MASTERID")?.Value, out var master) || master != record.MasterId
                || ParseTallyDate(node.Element("DATE")?.Value) != record.Date
                || (window.VoucherType is not null && node.Element("VOUCHERTYPENAME")?.Value != window.VoucherType))
                throw new InvalidDataException("Voucher headers conflict with the frozen order, identity or revision.");
        }
        var vouchers = new List<Voucher>(window.Expected.Count);
        foreach (var record in window.Expected)
        {
            vouchers.Add(await ReadReviewedVoucherAsync(endpoint, window.CompanyName, window.Company, record, ct));
            progress?.Report(new("Reading changed vouchers from Tally", vouchers.Count, window.Expected.Count));
        }
        var closingHeaders = await ReadVoucherAlterHeadersAsync(endpoint, request, ct);
        if (!headers.SequenceEqual(closingHeaders, XNode.EqualityComparer))
            throw new InvalidDataException("The voucher window changed during traversal. Preserve the committed checkpoint.");
        await RequireExactCompanyAsync(endpoint, window.CompanyName, window.Company, ct);
        return vouchers;
    }

    private async Task<Voucher> ReadReviewedVoucherAsync(string endpoint, string companyName, Guid company,
        VoucherAlterRecord record, CancellationToken ct)
    {
        var voucher = await ReadVoucherObjectAsync(endpoint, record.MasterId, companyName,
            company.ToString("D"), ct, strictWhole: true);
        if (voucher.AlterId != record.Key.Marker || voucher.Date != record.Date
            || !string.Equals(voucher.ExternalId, record.Key.Identity, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Voucher identity, revision or date changed during the direct detail read.");
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(voucher.RawXml)));
        if (!string.Equals(hash, record.DetailSha256, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Whole voucher detail differs from evidence for the same revision.");
        return voucher;
    }

    private async Task<XElement[]> ReadVoucherAlterHeadersAsync(string endpoint, string request, CancellationToken ct)
    {
        var reply = await PostXmlAsync(endpoint, request, ct, diagnosticOperation: "voucher-headers");
        var collection = reply.Root?.Element("BODY")?.Element("DATA")?.Elements("COLLECTION").SingleOrDefault();
        if (reply.Root?.Element("HEADER")?.Element("STATUS")?.Value.Trim() != "1" || collection is null)
            throw new InvalidDataException("The voucher window returned no acknowledged collection.");
        return collection.Descendants("VOUCHER").ToArray();
    }

    internal static int VoucherPagePacingMs() =>
        int.TryParse(Environment.GetEnvironmentVariable("STOCKFLOW_TALLY_XML_PACE_MS"), out var configured)
            ? Math.Clamp(configured, 100, 5000) : 250;

    // Only qualification callers with a separately verified, company-wide reference can supply these observations.
    internal async Task<HybridVoucherCapture> ReadHybridVoucherWindowAsync(string endpoint, string companyName,
        DateTime from, DateTime to, VoucherCensus committed,
        Func<CancellationToken, Task<VoucherCoverageObservation>> observeCoverage,
        IReadOnlyDictionary<string, string>? changedDetailHashes, CancellationToken ct, int pageSize = 500)
    {
        if (pageSize is < 1 or > 500 || committed.Company == Guid.Empty || committed.Epoch == Guid.Empty
            || committed.Upper < 0 || string.IsNullOrWhiteSpace(companyName) || from == DateTime.MinValue || from.Date > to.Date)
            throw new InvalidDataException("Hybrid accounting requires its exact company, generation, period and page bound.");
        await RequireExactCompanyAsync(endpoint, companyName, committed.Company, ct);
        var opening = await observeCoverage(ct);
        if (opening.Company != committed.Company || opening.Epoch != committed.Epoch || opening.Upper < committed.Upper)
            throw new InvalidDataException("Accounting source continuity requires reviewed rebaseline evidence.");
        var first = await ReadCensusAsync(opening);
        var candidates = ReconcileVoucherRetirementCandidates(committed, first, first);
        var changes = new List<Voucher>();
        if (candidates.Count == 0 && changedDetailHashes is null)
        {
            if (opening.VoucherTypes is null)
                throw new InvalidDataException("Automatic voucher verification requires the complete typed census.");
            var prior = committed.Candidate.ToDictionary(row => row.Key.Identity, StringComparer.Ordinal);
            var changed = first.Candidate.Where(row => !prior.TryGetValue(row.Key.Identity, out var old) || old != row);
            var days = first.Candidate.ToLookup(row => row.Date);
            foreach (var day in changed.GroupBy(row => row.Date))
            {
                var reference = await ReadDayBookAsync(endpoint, companyName, day.Key, days[day.Key].ToArray(), ct);
                foreach (var row in day)
                {
                    var detail = await ReadVoucherObjectAsync(endpoint, row.MasterId, companyName,
                        committed.Company.ToString("D"), ct, strictWhole: true);
                    VerifyDayBookVoucher(reference[row.MasterId], XElement.Parse(detail.RawXml));
                    changes.Add(detail);
                }
            }
        }
        else if (candidates.Count == 0 && changedDetailHashes is not null)
        {
            var prior = committed.Candidate.ToDictionary(row => row.Key.Identity, StringComparer.Ordinal);
            var rows = first.Candidate.Where(row => !prior.TryGetValue(row.Key.Identity, out var retained)
                || retained.Key != row.Key || changedDetailHashes.ContainsKey(row.Key.Identity)).Select(row =>
                new VoucherAlterRecord(row.Key, row.MasterId, row.Date,
                    changedDetailHashes.TryGetValue(row.Key.Identity, out var digest) ? digest
                        : throw new InvalidDataException("A changed voucher lacks independently supplied detail evidence."))).ToArray();
            if (rows.Length != changedDetailHashes.Count)
                throw new InvalidDataException("The independent detail manifest contains an unexpected voucher identity.");
            foreach (var row in rows.Where(row => row.Key.Marker <= committed.Upper))
                changes.Add(await ReadReviewedVoucherAsync(endpoint, companyName, committed.Company, row, ct));
            var censusByIdentity = first.Candidate.ToDictionary(row => row.Key.Identity, StringComparer.OrdinalIgnoreCase);
            foreach (var partition in rows.Where(row => row.Key.Marker > committed.Upper)
                .GroupBy(row => censusByIdentity[row.Key.Identity].VoucherType))
            {
                TallyAlterKey? after = null;
                foreach (var slice in partition.Chunk(pageSize))
                {
                    var window = new VoucherAlterWindow(companyName, committed.Company, committed.Epoch, from.Date, to.Date,
                        committed.Upper, opening.Upper, after, slice, slice[^1].Key, partition.Key);
                    changes.AddRange(await ReadVoucherAlterWindowAsync(endpoint, window, ct));
                    after = slice[^1].Key;
                }
            }
            if (changes.Any(voucher => !censusByIdentity.TryGetValue(voucher.ExternalId, out var header)
                || voucher.IsOptional != header.Optional || voucher.IsCancelled != header.Cancelled
                || (header.VoucherType is not null && voucher.VoucherType != header.VoucherType)))
                throw new InvalidDataException("Whole voucher status differs from the independently verified census.");
        }
        var closing = await observeCoverage(ct);
        if (closing.Company != opening.Company || closing.Epoch != opening.Epoch || closing.Upper != opening.Upper
            || (opening.VoucherTypes is null) != (closing.VoucherTypes is null)
            || (opening.VoucherTypes is not null && !opening.VoucherTypes.ToHashSet(StringComparer.Ordinal).SetEquals(closing.VoucherTypes!)))
            throw new InvalidDataException("Accounting source or upper anchor moved during extraction.");
        var last = await ReadCensusAsync(closing);
        candidates = ReconcileVoucherRetirementCandidates(committed, first, last);
        await RequireExactCompanyAsync(endpoint, companyName, committed.Company, ct);
        return new(opening, changes, candidates);

        async Task<VoucherCensus> ReadCensusAsync(VoucherCoverageObservation reference)
        {
            var ordered = reference.Rows.OrderBy(row => row.Key.Marker)
                .ThenBy(row => row.Key.Identity, StringComparer.Ordinal).ToArray();
            _ = VerifiedCensusRows(new(reference.Company, reference.Epoch, reference.Upper, ordered, reference.Rows));
            if (ordered.Any(row => row.Date < from.Date || row.Date > to.Date))
                throw new InvalidDataException("The independent census contains vouchers outside the approved dates.");
            var checkedRows = new List<VoucherCensusRow>(ordered.Length);
            var partitions = reference.VoucherTypes;
            if (partitions is not null && (partitions.Count == 0
                || partitions.Distinct(StringComparer.OrdinalIgnoreCase).Count() != partitions.Count
                || ordered.Any(row => row.VoucherType is null || !partitions.Contains(row.VoucherType, StringComparer.Ordinal))))
                throw new InvalidDataException("Independent voucher types do not cover the observed census.");
            if (partitions is null && ordered.Any(row => row.VoucherType is not null))
                throw new InvalidDataException("Typed voucher observations require the complete voucher type catalog.");
            var byType = ordered.ToLookup(row => row.VoucherType);
            foreach (var type in partitions?.Cast<string?>() ?? new string?[] { null })
            {
                TallyAlterKey? after = null;
                foreach (var expected in byType[type].Chunk(pageSize))
                {
                    var actual = await PageAsync(type, after, pageSize, type is null ? null : expected[^1].Key);
                    if (!actual.SequenceEqual(expected))
                        throw new InvalidDataException("The paged voucher census differs from the independent coverage.");
                    checkedRows.AddRange(actual);
                    after = actual[^1].Key;
                }
                if ((await PageAsync(type, after, 1, null)).Length != 0)
                    throw new InvalidDataException("The independently verified voucher census has an unexpected tail.");
            }
            return new(reference.Company, reference.Epoch, reference.Upper, checkedRows, reference.Rows);

            async Task<VoucherCensusRow[]> PageAsync(string? type, TallyAlterKey? afterKey, int max, TallyAlterKey? through)
            {
                var request = BoundAlterCollection(VoucherMetadata(companyName, from, to, type), 0, reference.Upper, afterKey, max, through,
                    dates: type is null ? null : (from, to));
                return (await ReadVoucherAlterHeadersAsync(endpoint, request, ct)).Select(row =>
                    new VoucherCensusRow(new((long?)row.Element("ALTERID") ?? -1,
                        row.Element("GUID")?.Value.Trim().ToLowerInvariant() ?? ""),
                        (long?)row.Element("MASTERID") ?? -1, ParseTallyDate(row.Element("DATE")?.Value),
                        ReadFlag(row, "ISCANCELLED"), ReadFlag(row, "ISOPTIONAL"),
                        type is null ? null : row.Element("VOUCHERTYPENAME")?.Value)).ToArray();
            }
        }
    }

    private static bool ReadFlag(XElement row, string field) => row.Element(field)?.Value.Trim().ToUpperInvariant() switch
    {
        "YES" => true,
        "NO" => false,
        _ => throw new InvalidDataException($"Voucher census lacks explicit {field} evidence."),
    };

    // The independent references are complete company-wide observations. Period or delta slices never enter this contract.
    internal static IReadOnlyList<VoucherCensusRow> ReconcileVoucherRetirementCandidates(
        VoucherCensus committed, VoucherCensus opening, VoucherCensus closing)
    {
        if (opening.Company == Guid.Empty || opening.Epoch == Guid.Empty || committed.Company != opening.Company
            || committed.Epoch != opening.Epoch || closing.Company != opening.Company || closing.Epoch != opening.Epoch
            || committed.Upper < 0 || committed.Upper > opening.Upper || opening.Upper != closing.Upper)
            throw new InvalidDataException("Census company, generation or upper anchor changed.");
        var prior = VerifiedCensusRows(committed);
        var current = VerifiedCensusRows(opening);
        if (!current.SequenceEqual(VerifiedCensusRows(closing)))
            throw new InvalidDataException("The company-wide voucher census changed during traversal.");
        var byIdentity = current.ToDictionary(row => row.Key.Identity, StringComparer.Ordinal);
        var byMaster = current.ToDictionary(row => row.MasterId);
        var missing = new List<VoucherCensusRow>();
        foreach (var row in prior)
        {
            if (byIdentity.TryGetValue(row.Key.Identity, out var same))
            {
                if (same.MasterId != row.MasterId || same.Key.Marker < row.Key.Marker
                    || (same.Key.Marker == row.Key.Marker && same != row))
                    throw new InvalidDataException("A stable voucher census identity or revision conflicts.");
            }
            else if (byMaster.ContainsKey(row.MasterId))
                throw new InvalidDataException("A missing voucher master ID was reused by another source identity.");
            else
                missing.Add(row);
        }
        var priorIdentities = prior.Select(row => row.Key.Identity).ToHashSet(StringComparer.Ordinal);
        if (current.Any(row => row.Key.Marker <= committed.Upper && !priorIdentities.Contains(row.Key.Identity)))
            throw new InvalidDataException("An unrecognized voucher appeared behind the committed cursor.");
        return missing;
    }

    private static VoucherCensusRow[] VerifiedCensusRows(VoucherCensus census)
    {
        var candidate = census.Candidate.OrderBy(row => row.Key.Identity, StringComparer.Ordinal).ToArray();
        if (!candidate.SequenceEqual(census.IndependentCompanyWide.OrderBy(row => row.Key.Identity, StringComparer.Ordinal))
            || candidate.Select(row => row.Key.Identity).Distinct(StringComparer.Ordinal).Count() != candidate.Length
            || candidate.Select(row => row.MasterId).Distinct().Count() != candidate.Length
            || candidate.Any(row => !InsideWindow(row.Key, census.Company, 0, census.Upper)
                || row.MasterId is <= 0 or > uint.MaxValue || !row.Key.Identity.EndsWith($"-{row.MasterId:x8}", StringComparison.Ordinal)
                || row.Date == DateTime.MinValue || row.Date != row.Date.Date))
            throw new InvalidDataException("Voucher census disagrees with independent company-wide identities.");
        return candidate;
    }

    internal static string BuildVoucherAlterWindowRequest(VoucherAlterWindow window)
    {
        if (window.Company == Guid.Empty || window.Epoch == Guid.Empty || string.IsNullOrWhiteSpace(window.CompanyName)
            || window.From == DateTime.MinValue || window.From > window.To || window.Lower < 0 || window.Upper < window.Lower
            || window.Expected.Count > 500)
            throw new InvalidDataException("A bounded voucher slice requires its exact company, epoch, period and census.");
        var previous = window.After;
        if (previous is not null && !InsideWindow(previous, window.Company, window.Lower, window.Upper))
            throw new InvalidDataException("The resume key is outside the authorized voucher window.");
        if (window.Through is { } end && (window.Expected.Count == 0 || end != window.Expected[^1].Key))
            throw new InvalidDataException("The closing key differs from the independently expected slice.");
        var masters = new HashSet<long>();
        var identities = new HashSet<string>(StringComparer.Ordinal);
        foreach (var row in window.Expected)
        {
            if (!InsideWindow(row.Key, window.Company, window.Lower, window.Upper)
                || (previous is not null && CompareAlterKeys(row.Key, previous) <= 0)
                || row.MasterId <= 0 || !masters.Add(row.MasterId) || !identities.Add(row.Key.Identity)
                || row.Date < window.From.Date || row.Date > window.To.Date
                || row.DetailSha256.Length != 64 || !row.DetailSha256.All(Uri.IsHexDigit))
                throw new InvalidDataException("The independent voucher window contains an invalid or duplicate record.");
            previous = row.Key;
        }

        // Fetch one extra row so truncation cannot look like an exact reference match.
        return BoundAlterCollection(VoucherMetadata(window.CompanyName, window.From, window.To, window.VoucherType),
            window.Lower, window.Upper, window.After, window.Expected.Count + 1, window.Through,
            dates: window.VoucherType is null ? null : (window.From, window.To));
    }

    private static string VoucherMetadata(string companyName, DateTime from, DateTime to, string? voucherType = null)
    {
        var request = BuildCollectionRequest("StockFlowVouchers", voucherType is null ? "Voucher" : "Vouchers : VoucherType", companyName,
            [("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
             ("SVTODATE", to.ToString("yyyyMMdd", CultureInfo.InvariantCulture))],
            "GUID", "MasterID", "AlterID", "Date", "IsOptional", "IsCancelled");
        var document = XDocument.Parse(request);
        SpecifyVoucherCollectionDates(document);
        if (voucherType is null)
            return document.ToString(SaveOptions.DisableFormatting);
        document.Descendants("COLLECTION").Single().Add(VoucherTypeChild(voucherType),
            new XElement("NATIVEMETHOD", "VoucherTypeName"));
        return document.ToString(SaveOptions.DisableFormatting);
    }

    private static XElement VoucherTypeChild(string voucherType)
    {
        if (string.IsNullOrWhiteSpace(voucherType) || voucherType.Length > 256
            || voucherType.Any(c => char.IsControl(c) || c is '"' or '\\'))
            throw new InvalidDataException("The native voucher type cannot be represented in a child collection.");
        return new XElement("CHILDOF", $"\"{voucherType}\"");
    }

    // Qualification only. Native child collections retain the voucher type
    // scope used by the reference reader, including Optional vouchers.
    private static string BuildVoucherUnionRequest(string boundedRequest, IReadOnlyList<string> types)
    {
        var request = XDocument.Parse(boundedRequest);
        var union = request.Descendants("COLLECTION").Single();
        union.Element("TYPE")!.Remove();
        union.Add(new XElement("NATIVEMETHOD", "VoucherTypeName"));
        var names = new List<string>(types.Count);
        foreach (var type in types)
        {
            var name = FormattableString.Invariant($"StockFlowVoucherChild{names.Count}");
            names.Add(name);
            union.AddAfterSelf(new XElement("COLLECTION", new XAttribute("NAME", name),
                new XElement("TYPE", "Vouchers : VoucherType"), VoucherTypeChild(type),
                new XElement("FILTER", "StockFlowExactMaster"),
                union.Elements("NATIVEMETHOD").Select(method => new XElement(method))));
        }
        union.Add(new XElement("COLLECTION", string.Join(", ", names)));
        return request.ToString(SaveOptions.DisableFormatting);
    }

    private static void SpecifyVoucherCollectionDates(XDocument request)
    {
        // Tally can otherwise use the current financial year's scope for the collection.
        var variables = request.Descendants("STATICVARIABLES").Single();
        variables.Element("SVFROMDATE")!.SetAttributeValue("TYPE", "Date");
        variables.Element("SVTODATE")!.SetAttributeValue("TYPE", "Date");
    }

    internal static string BuildMasterAlterWindowRequest(string component, string companyName, Guid company, Guid epoch,
        long lower, long upper, TallyAlterKey? after = null, int limit = 500)
    {
        if (!MasterObjectTypes.TryGetValue(component, out var type) || string.IsNullOrWhiteSpace(companyName)
            || company == Guid.Empty || epoch == Guid.Empty || lower < 0 || upper < lower
            || limit is < 1 or > 500
            || (after is not null && !InsideWindow(after, company, lower, upper)))
            throw new InvalidDataException("A bounded master slice requires its exact component, company, epoch and range.");
        return BoundAlterCollection(BuildCollectionRequest("StockFlowMasterAlterKeys", type, companyName, "GUID", "AlterID"),
            lower, upper, after, limit);
    }

    private static string BoundAlterCollection(string collection, long lower, long? upper, TallyAlterKey? after, int? max = null,
        TallyAlterKey? through = null, (DateTime From, DateTime To)? dates = null)
    {
        var filter = FormattableString.Invariant($"$AlterID > {lower}");
        if (upper is not null)
            filter += FormattableString.Invariant($" AND $AlterID <= {upper.Value}");
        if (after is not null)
            filter += FormattableString.Invariant(
                $" AND ($AlterID > {after.Marker} OR ($AlterID = {after.Marker} AND $GUID > \"{after.Identity}\"))");
        if (through is not null)
            filter += FormattableString.Invariant(
                $" AND ($AlterID < {through.Marker} OR ($AlterID = {through.Marker} AND $GUID <= \"{through.Identity}\"))");
        // The voucher-type child collection can ignore the report period.
        // Apply the dates and marker bounds in the same native filter.
        if (dates is { } range)
            filter += FormattableString.Invariant($" AND $Date >= $$Date:\"{range.From:d-MMM-yyyy}\" AND $Date <= $$Date:\"{range.To:d-MMM-yyyy}\"");
        var request = XDocument.Parse(WithVoucherFilter(collection, filter));
        var definition = request.Descendants("COLLECTION").Single();
        definition.Add(new XElement("SORT", "Default : $AlterID, $GUID"));
        if (max is not null)
            definition.Add(new XElement("MAX", max.Value));
        return request.ToString(SaveOptions.DisableFormatting);
    }

    private static bool InsideWindow(TallyAlterKey key, Guid company, long lower, long upper) =>
        key.Marker > lower && key.Marker <= upper
        && key.Identity.Length == 45 && key.Identity.StartsWith($"{company:D}-", StringComparison.Ordinal)
        && uint.TryParse(key.Identity.AsSpan(37), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out _)
        && key.Identity == key.Identity.ToLowerInvariant();

    private static int CompareAlterKeys(TallyAlterKey left, TallyAlterKey right)
    {
        var markers = left.Marker.CompareTo(right.Marker);
        return markers != 0 ? markers : string.CompareOrdinal(left.Identity, right.Identity);
    }
}

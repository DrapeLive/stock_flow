using System.Text.Json;
using System.Xml.Linq;
using System.Diagnostics;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

public partial class XmlTallyDataSource
{
    internal Task<CompanyXmlObservation> ObserveInitialMasterCompanyAsync(string endpoint, string name, CancellationToken ct)
        => ObserveCompanyCoreAsync(endpoint, name, ct, includeFiscal: true);

    private static readonly (string Component, string Type, string Statistic)[] InitialMasterScopes =
    [
        ("ledger_groups", "Group", "Groups"), ("ledgers", "Ledger", "Ledgers"),
        ("stock_groups", "Stock Group", "Stock Groups"), ("stock_masters", "StockItem", "Stock Items"),
        ("units", "Unit", "Units"), ("voucher_types", "Voucher Type", "Voucher Types"),
        ("gst_registrations", "TaxUnit", ""),
    ];

    internal async Task<(MasterSourceWindow Capture, JsonElement Evidence)> ReadInitialMastersAsync(
        string endpoint, string name, Guid company, Guid epoch, CustomerRefreshRuntime runtime,
        CancellationToken ct, IProgress<SyncProgress>? progress = null, TallyRuntimeDirectory.Listener? expectedListener = null,
        bool readLedgerRevisions = false)
    {
        if (epoch == Guid.Empty)
            throw new InvalidDataException("Initial masters require the enrolled company generation.");
        var timing = Stopwatch.StartNew();
        var (openingCompany, multipleAtStart) = await CheckCompany();
        var taxDocument = await PostXmlAsync(endpoint, BuildTaxUnitCollectionRequest(name), ct,
            diagnosticOperation: "master-detail-gst_registrations");
        ThrowIfTallyFailed(taxDocument);
        var rawTaxUnits = ReadTaxIdentities(taxDocument);
        try
        {
            InvoiceRegistrationUnits(MasterObjects(taxDocument, "TAXUNIT").ToArray(), company, allowEmpty: true,
                retainIncomplete: true);
        }
        catch (InvalidDataException error) when (error.Data.Contains(InitialMasterProblemCode))
        {
            await CheckCompany();
            throw;
        }
        var labels = InitialMasterScopes.Select(scope => scope.Statistic).Where(label => label.Length != 0).ToArray();
        var statistics = ReadMasterStatistics(await ReadStatisticsAsync(endpoint, name, ct), labels);
        var before = await ReadCensus();
        if (multipleAtStart)
            RequireCompanyOwnedInitialMasterIdentities(company, before.Values.SelectMany(identities => identities));
        var revisions = new Dictionary<string, LedgerRevision>(StringComparer.Ordinal);
        Dictionary<string, Dictionary<string, JsonElement?>>? classes = null;
        var captured = await NormalizeMastersAsync(name, company, async (component, request) =>
        {
            ct.ThrowIfCancellationRequested();
            if (component == "gst_registrations") return taxDocument;
            var document = await PostXmlAsync(endpoint, request, ct, diagnosticOperation: $"master-detail-{component}");
            if (readLedgerRevisions && component == "ledgers")
                AddMasterLedgerRevisions(document, company, revisions);
            if (component == "voucher_types")
                classes = ReadSalesVoucherClasses(document, company);
            return document;
        }, (component, part) =>
        {
            var scope = InitialMasterScopes.Single(scope => scope.Component == component);
            if (scope.Statistic.Length != 0 && part.RecordCount != statistics[scope.Statistic])
                throw new InvalidDataException($"The {component.Replace('_', ' ')} count differs from Tally Statistics.");
            progress?.Report(new($"Verified {component.Replace('_', ' ')}", part.RecordCount, part.RecordCount));
        }, invoiceSetup: true, includeVoucherClasses: true, invoiceRegistrations: true, allowEmptyRegistrations: true,
            includeLedgerRevisions: readLedgerRevisions, includeLedgerBillTracking: true,
            retainIncompleteRegistrations: true);

        var after = await ReadCensus();
        var closing = ReadMasterStatistics(await ReadStatisticsAsync(endpoint, name, ct), labels);
        var (closingCompany, multipleAtEnd) = await CheckCompany();
        if (openingCompany.BooksFrom != closingCompany.BooksFrom
            || openingCompany.StartingFrom != closingCompany.StartingFrom
            || labels.Any(label => statistics[label] != closing[label]))
            throw new InvalidDataException("Tally master totals changed during the first import.");
        if (!multipleAtStart && multipleAtEnd)
            RequireCompanyOwnedInitialMasterIdentities(company, before.Values.SelectMany(identities => identities));
        foreach (var (component, part) in captured)
        {
            var identities = part.SourcePages.SelectMany(page => page.Records)
                .Select(row => row.GetProperty("identity").GetString()!).ToArray();
            var source = component == "gst_registrations" ? rawTaxUnits : identities;
            if (!before[component].SequenceEqual(after[component]) || !before[component].SequenceEqual(source))
                throw new InvalidDataException($"The {component.Replace('_', ' ')} identities changed or detail is incomplete.");
        }
        var capture = new MasterSourceWindow(company, epoch, Guid.NewGuid(), DateTimeOffset.UtcNow, captured,
            LedgerRevisions: readLedgerRevisions ? revisions : null, VoucherClasses: classes);
        var evidence = JsonSerializer.SerializeToElement(new
        {
            statistics,
            components = captured.ToDictionary(pair => pair.Key, pair => new
            {
                count = pair.Value.RecordCount,
                digest = pair.Value.DetailDigest,
                census_sha256 = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(before[pair.Key])),
            }),
            tax_units = rawTaxUnits.Length,
        });
        QualificationLog?.Info($"Installed master verification: elapsedMs={timing.ElapsedMilliseconds} components={captured.Count}");
        return (capture, evidence);

        async Task<(CompanyXmlObservation Identity, bool MultipleOpen)> CheckCompany()
        {
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime, expectedListener);
            var open = await ReadOpenCompaniesAsync(endpoint, ct);
            RequireUnambiguousOpenCompany(open, name, company);
            var identity = await ObserveInitialMasterCompanyAsync(endpoint, name, ct);
            if (identity.Guid != company || identity.Company != name
                || identity.CompanyNumber != Path.GetFileName(Path.TrimEndingDirectorySeparator(runtime.DataDirectory)))
                throw new AmbiguousTallyCompanyException();
            return (identity, open.Count > 1);
        }

        async Task<Dictionary<string, string[]>> ReadCensus()
        {
            var result = new Dictionary<string, string[]>();
            foreach (var (component, type, _) in InitialMasterScopes)
            {
                var request = BuildCollectionRequest("StockFlowInitialIdentity", type, name, "Name", "GUID");
                var document = await PostXmlAsync(endpoint, request, ct, diagnosticOperation: $"master-identities-{component}");
                ThrowIfTallyFailed(document);
                var identities = MasterObjects(document, MasterObjectTypes[component]).Select(row => NativeIdentity(row, company))
                    .Order(StringComparer.Ordinal).ToArray();
                if (identities.Distinct(StringComparer.Ordinal).Count() != identities.Length)
                    throw new InvalidDataException("The initial master census returned duplicate identities.");
                result.Add(component, identities);
            }
            return result;
        }
        string[] ReadTaxIdentities(XDocument document) =>
            MasterObjects(document, "TAXUNIT").Select(row => NativeIdentity(row, company)).Order(StringComparer.Ordinal).ToArray();
    }

    internal static void RequireCompanyOwnedInitialMasterIdentities(Guid company, IEnumerable<string> identities)
    {
        var prefix = company.ToString("D") + "-";
        var found = false;
        foreach (var identity in identities)
        {
            if (!identity.StartsWith(prefix, StringComparison.Ordinal) || identity.Length != 45)
                throw new AmbiguousTallyCompanyException();
            found = true;
        }
        if (!found)
            throw new AmbiguousTallyCompanyException();
    }
}

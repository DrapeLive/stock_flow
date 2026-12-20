using System.Globalization;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed class MasterReferenceMismatchException(string component, int expected, int observed)
    : IOException($"Tally {component.Replace('_', ' ')} differ from the approved reference ({observed} received, {expected} approved). A current independent export is required before publishing.");

public sealed class AmbiguousTallyCompanyException()
    : InvalidOperationException(LocalTallyDiscovery.AmbiguousCompanyMessage);

public partial class XmlTallyDataSource
{
    internal static readonly IReadOnlyDictionary<string, string> MasterObjectTypes = new Dictionary<string, string>
    {
        ["ledger_groups"] = "GROUP", ["ledgers"] = "LEDGER", ["stock_groups"] = "STOCKGROUP",
        ["units"] = "UNIT", ["stock_masters"] = "STOCKITEM", ["voucher_types"] = "VOUCHERTYPE",
        ["gst_registrations"] = "TAXUNIT",
    };
    internal IFileLogger? QualificationLog { get; init; }

    internal static HttpClient LocalReadOnlyClient(string endpoint)
        => LocalXmlClient(endpoint, null);

    internal static HttpClient LocalOptionalInvoiceClient(string endpoint, Func<string?> approvedDocument)
        => LocalXmlClient(endpoint, approvedDocument);

    private static HttpClient LocalXmlClient(string endpoint, Func<string?>? approvedDocument)
    {
        if (!Uri.TryCreate(endpoint, UriKind.Absolute, out var uri)
            || uri is not { Scheme: "http", Host: "127.0.0.1" or "[::1]", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" })
            throw new InvalidDataException("The approved XML endpoint must be an explicit local HTTP origin.");
        return new HttpClient(new LocalExportHandler(uri, approvedDocument));
    }

    internal async Task<IReadOnlyList<CompanyXmlObservation>> DiscoverCompaniesAsync(string endpoint, CancellationToken ct)
    {
        var companies = await ReadOpenCompaniesAsync(endpoint, ct);
        if (companies.Select(row => row.Guid).Distinct().Count() != companies.Count)
            throw new AmbiguousTallyCompanyException();
        return companies;
    }

    internal async Task<IReadOnlyList<CompanyXmlObservation>> ReadOpenCompaniesAsync(string endpoint, CancellationToken ct)
    {
        var xml = await PostXmlAsync(endpoint,
            BuildCollectionRequest("StockFlowDiscovery", "Company", null, "Name", "GUID"), ct);
        return ReadOpenCompanies(xml);
    }

    private static IReadOnlyList<CompanyXmlObservation> ReadOpenCompanies(XDocument xml)
    {
        ThrowIfTallyFailed(xml);
        var digest = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
            System.Text.Encoding.UTF8.GetBytes(xml.ToString(SaveOptions.DisableFormatting)))).ToLowerInvariant();
        var companies = new List<CompanyXmlObservation>();
        foreach (var row in xml.Descendants("COMPANY").Where(node => node.Parent?.Name != "CMPINFO"))
        {
            var names = row.Elements("NAME").ToArray();
            var ids = row.Elements("GUID").ToArray();
            if (names.Length != 1 || ids.Length != 1 || string.IsNullOrWhiteSpace(names[0].Value)
                || !Guid.TryParse(ids[0].Value, out var id) || id == Guid.Empty)
                throw new InvalidDataException("Tally returned an open company without a verifiable name and ID.");
            var name = names[0].Value.Trim();
            companies.Add(new(id, name, digest));
        }
        return companies;
    }

    internal static bool MatchesOpenCompany(CompanyXmlObservation row, string name, Guid company) =>
        row.Guid == company || string.Equals(row.Company, name, StringComparison.OrdinalIgnoreCase);

    internal static CompanyXmlObservation RequireUnambiguousOpenCompany(IReadOnlyList<CompanyXmlObservation> open, string name, Guid company)
    {
        var candidates = open.Where(row => MatchesOpenCompany(row, name, company)).Take(2).ToArray();
        if (candidates.Length != 1 || candidates[0].Guid != company || candidates[0].Company != name)
            throw new AmbiguousTallyCompanyException();
        return candidates[0];
    }

    private sealed class LocalExportHandler(Uri endpoint, Func<string?>? approvedDocument)
        : DelegatingHandler(new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false })
    {
        private int _importSent;

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.RequestUri != endpoint || request.Method != HttpMethod.Post || request.Content is null)
                throw new InvalidOperationException("The qualification client only sends exports to its approved origin.");
            var document = await request.Content.ReadAsStringAsync(ct);
            var envelope = XDocument.Parse(document);
            if (envelope.Root?.Element("HEADER")?.Elements("TALLYREQUEST").Single().Value is not ("Export" or "Export Data"))
            {
                var voucher = envelope.Descendants("VOUCHER").SingleOrDefault();
                if (approvedDocument?.Invoke() != document || voucher?.Attribute("ACTION")?.Value != "Create"
                    || voucher.Elements("ISOPTIONAL").Single().Value != "Yes" || Interlocked.Exchange(ref _importSent, 1) != 0)
                    throw new InvalidOperationException("The local client only accepts the authorized single Optional Sales import.");
            }
            return await base.SendAsync(request, ct);
        }
    }

    internal async Task RequireExactCompanyAsync(string endpoint, string name, Guid company, CancellationToken ct,
        bool healthCheck = false)
    {
        var observation = await ObserveCompanyCoreAsync(endpoint, name, ct, healthCheck ? company : null);
        if (observation.Guid != company)
            throw new CompanyMismatchException("Approved isolated company", "Different company GUID");
    }

    internal async Task<MasterSourceWindow> ReadFullMastersAsync(string endpoint, string name, Guid company, Guid epoch,
        JsonElement reference, CancellationToken ct, bool customersOnly = false, IProgress<SyncProgress>? progress = null,
        bool catalog = false, bool invoiceSetup = false, bool ledgerAdditions = false, bool readBooksOpening = false,
        bool observeVoucherClasses = false, bool refreshInvoiceCatalog = false, bool customerStatistics = false,
        bool readLedgerRevisions = false, bool allowEmptyRegistrations = false,
        bool retainIncompleteRegistrations = false)
    {
        if (customerStatistics && (!customersOnly || !ledgerAdditions))
            throw new InvalidDataException("Tally Statistics applies only to the qualified routine customer profile.");
        var readInvoiceCatalog = ledgerAdditions && invoiceSetup && refreshInvoiceCatalog;
        var invoiceRegistrations = invoiceSetup && !ledgerAdditions && reference.TryGetProperty("gst_registrations", out _);
        string[] invoiceCatalog = ["stock_groups", "units", "stock_masters"];
        IEnumerable<string> required = readInvoiceCatalog ? ["ledger_groups", "ledgers", "voucher_types", .. invoiceCatalog]
            : ledgerAdditions && invoiceSetup ? new[] { "ledger_groups", "ledgers", "voucher_types" }
            : customersOnly || ledgerAdditions ? new[] { "ledger_groups", "ledgers" }
            : invoiceSetup ? ["ledger_groups", "ledgers", "voucher_types", .. invoiceCatalog,
                .. (invoiceRegistrations ? new[] { "gst_registrations" } : Array.Empty<string>())]
            : catalog ? new[] { "ledger_groups", "ledgers", "stock_groups", "units", "stock_masters" }
            : MasterObjectTypes.Keys;
        if (ledgerAdditions ? required.Any(key => !reference.TryGetProperty(key, out _))
            : !required.ToHashSet().SetEquals(reference.EnumerateObject().Select(property => property.Name)))
            throw new InvalidDataException("The independent reference does not cover the approved XML master profile.");
        var total = required.Sum(component => (long)reference.GetProperty(component).GetProperty("count").GetInt32());
        long verified = 0;
        progress?.Report(new("Reading Tally masters", verified, total));
        var observedAt = DateTimeOffset.UtcNow;
        var booksFrom = await ObserveScopeAsync();
        var openingAmounts = new Dictionary<string, string>();
        var revisions = new Dictionary<string, LedgerRevision>();
        Dictionary<string, Dictionary<string, JsonElement?>>? voucherClasses = null;
        var catalogDiffers = false;
        var firstStats = customerStatistics ? await ReadCustomerStatisticsAsync(endpoint, name, ct) : ((int Groups, int Ledgers)?)null;
        var firstGroups = customerStatistics ? await ReadMasterIdentityCensusAsync(endpoint, name, company, "Group", ct) : null;
        var firstCensus = ledgerAdditions ? await ReadMasterIdentityCensusAsync(endpoint, name, company, "Ledger", ct) : null;
        var result = await NormalizeMastersAsync(name, company, async (component, request) =>
        {
            var document = await PostXmlAsync(endpoint, request, ct);
            if (readLedgerRevisions && component == "ledgers")
                AddMasterLedgerRevisions(document, company, revisions);
            if (observeVoucherClasses && component == "voucher_types" && document is not null)
                voucherClasses = ReadSalesVoucherClasses(document, company);
            if (component == "ledgers" && booksFrom is not null && document is not null)
                foreach (var row in MasterObjects(document, "LEDGER"))
                {
                    var fields = row.Elements("OPENINGBALANCE").Take(2).ToArray();
                    if (fields.Length == 1 && FinancialAmount.Parse(fields[0].Value).Value is decimal amount)
                        openingAmounts.Add(NativeIdentity(row, company), FinancialAmount.ToWire(amount)!);
                }
            return document;
        }, (component, proof) =>
        {
            if (ledgerAdditions && component == "ledgers") return;
            var expected = reference.GetProperty(component);
            if (proof.RecordCount != expected.GetProperty("count").GetInt32()
                || proof.DetailDigest != expected.GetProperty("digest").GetString())
            {
                if (readInvoiceCatalog && invoiceCatalog.Contains(component))
                {
                    catalogDiffers = true;
                    return;
                }
                throw new MasterReferenceMismatchException(component, expected.GetProperty("count").GetInt32(), proof.RecordCount);
            }
            verified += proof.RecordCount;
            progress?.Report(new($"Reading Tally masters · {component.Replace('_', ' ')} verified", verified, total));
        }, customersOnly: customersOnly || ledgerAdditions && !readInvoiceCatalog, catalog: catalog, invoiceSetup: invoiceSetup,
            includeLedgerOpening: booksFrom is not null, includeVoucherClasses: observeVoucherClasses,
            invoiceRegistrations: invoiceRegistrations, includeLedgerRevisions: readLedgerRevisions,
            allowEmptyRegistrations: allowEmptyRegistrations, includeLedgerBillTracking: allowEmptyRegistrations,
            retainIncompleteRegistrations: retainIncompleteRegistrations);
        if (catalogDiffers)
            foreach (var component in invoiceCatalog)
                result.Remove(component);
        string? censusDigest = null;
        if (firstCensus is not null)
        {
            var details = result["ledgers"].SourcePages.SelectMany(page => page.Records)
                .Select(row => row.GetProperty("identity").GetString()).ToArray();
            var lastCensus = await ReadMasterIdentityCensusAsync(endpoint, name, company, "Ledger", ct);
            if (!firstCensus.SequenceEqual(details) || !firstCensus.SequenceEqual(lastCensus))
                throw new InvalidDataException("The ledger census changed during extraction. Retry the sync after Tally is idle.");
            censusDigest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(firstCensus));
        }
        CustomerCensusEvidence? customerCensus = null;
        if (firstGroups is not null && firstStats is { } stats)
        {
            var lastGroups = await ReadMasterIdentityCensusAsync(endpoint, name, company, "Group", ct);
            var lastStats = await ReadCustomerStatisticsAsync(endpoint, name, ct);
            var groups = result["ledger_groups"].SourcePages.SelectMany(page => page.Records)
                .Select(row => row.GetProperty("identity").GetString());
            if (!firstGroups.SequenceEqual(groups) || !firstGroups.SequenceEqual(lastGroups)
                || stats != lastStats || stats.Groups != firstGroups.Length || stats.Ledgers != firstCensus!.Length)
                throw new InvalidDataException("Tally Statistics and the stable group and ledger identity censuses did not reconcile.");
            customerCensus = new(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(firstGroups)), stats.Groups, stats.Ledgers);
        }
        var booksFromAfter = await ObserveScopeAsync();
        var openings = booksFrom is DateOnly date && date == booksFromAfter && openingAmounts.Count is > 0 and <= 10000
            ? new LedgerBooksOpening(date, openingAmounts) : null;
        return new(company, epoch, Guid.NewGuid(), observedAt, result, censusDigest, openings, voucherClasses, customerCensus,
            readLedgerRevisions ? revisions : null);

        async Task<DateOnly?> ObserveScopeAsync()
        {
            var observation = await ObserveCompanyCoreAsync(endpoint, name, ct, includeBooksFrom: readBooksOpening);
            if (observation.Guid != company)
                throw new CompanyMismatchException("Approved isolated company", "Different company GUID");
            return readBooksOpening ? observation.BooksFrom : null;
        }
    }

    private static void AddMasterLedgerRevisions(XDocument document, Guid company,
        Dictionary<string, LedgerRevision> revisions)
    {
        foreach (var row in MasterObjects(document, "LEDGER"))
            if (ReadLedgerRevision(row) is { } revision)
                revisions.Add(NativeIdentity(row, company), revision);
    }

    private static LedgerRevision? ReadLedgerRevision(XElement row)
        => uint.TryParse(DirectValue(row, "MASTERID"), NumberStyles.None, CultureInfo.InvariantCulture, out var master)
            && master > 0 && long.TryParse(DirectValue(row, "ALTERID"), NumberStyles.None, CultureInfo.InvariantCulture, out var alter)
            && alter is > 0 and < 9_007_199_254_740_992 ? new(master, alter) : null;

    internal async Task<LedgerObservation?> ReadNamedLedgerAsync(string endpoint, string companyName, Guid company,
        string identity, JsonElement candidate, LedgerRevision revision, IReadOnlySet<string> approvedFields, CancellationToken ct)
    {
        var name = candidate.GetProperty("name").GetString()!;
        var request = $"""
            <ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Object</TYPE>
            <SUBTYPE>Ledger</SUBTYPE><ID TYPE="Name">{XmlEscape(name)}</ID></HEADER><BODY><DESC><STATICVARIABLES>
            <SVCURRENTCOMPANY>{XmlEscape(companyName)}</SVCURRENTCOMPANY><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
            </STATICVARIABLES><FETCHLIST><FETCH>GUID</FETCH><FETCH>MasterID</FETCH><FETCH>AlterID</FETCH><FETCH>Name</FETCH>
            <FETCH>Parent</FETCH><FETCH>LedgerMobile</FETCH><FETCH>LedgerPhone</FETCH><FETCH>Email</FETCH><FETCH>Address</FETCH>
            <FETCH>LedMailingDetails</FETCH><FETCH>LedgerState</FETCH><FETCH>StateName</FETCH>
            <FETCH>LedGSTRegDetails</FETCH><FETCH>PartyGSTIN</FETCH><FETCH>GSTRegistrationType</FETCH>
            <FETCH>BillCreditPeriod</FETCH>
            </FETCHLIST></DESC></BODY></ENVELOPE>
            """;
        var reply = await PostXmlAsync(endpoint, request, ct);
        ThrowIfTallyFailed(reply);
        if (MasterObjects(reply, "LEDGER").ToArray() is not [var row] || NativeIdentity(row, company) != identity
            || ReadLedgerRevision(row) != revision || !identity.EndsWith($"-{revision.MasterId:x8}", StringComparison.Ordinal)
            || (row.Attribute("NAME")?.Value ?? DirectValue(row, "NAME")) != name)
            return null;

        var fields = new Dictionary<string, string>();
        if (approvedFields.Contains("name")) fields.Add("name", name);
        if (approvedFields.Contains("group_external_id") && row.Elements("PARENT").ToArray() is [var parent])
            fields.Add("group_external_id", parent.Value.Trim());
        foreach (var (field, tag) in new[] { ("mobile", "LEDGERMOBILE"), ("phone", "LEDGERPHONE"), ("email", "EMAIL") })
            if (approvedFields.Contains(field) && row.Elements(tag).ToArray() is [var value]
                && value.Value.Trim() == candidate.GetProperty(field).GetString())
                fields.Add(field, value.Value.Trim());
        if (approvedFields.Overlaps(["address", "state", "gstin", "gst_registration_type", "bill_credit_period"]))
        {
            var mailing = LatestRecordedDetails(row, "LEDMAILINGDETAILS.LIST");
            var registration = LatestRecordedDetails(row, "LEDGSTREGDETAILS.LIST");
            var data = new Ledger();
            ReadVerifiedLedgerDetails(data, row);
            Observe("address", data.Address, (mailing ?? row).Elements().Any(value => value.Name.LocalName is "ADDRESS" or "ADDRESS.LIST"));
            Observe("state", data.State, (mailing ?? row).Elements().Any(value => value.Name.LocalName is "STATE" or "STATENAME" or "LEDGERSTATE"));
            Observe("gstin", data.Gstin, registration?.Elements("GSTIN").Take(2).Count() == 1
                || registration is null && row.Elements("PARTYGSTIN").Take(2).Count() == 1);
            Observe("gst_registration_type", data.GstRegistrationType,
                (registration ?? row).Elements("GSTREGISTRATIONTYPE").Take(2).Count() == 1);
            Observe("bill_credit_period", data.BillCreditPeriod, row.Elements("BILLCREDITPERIOD").Take(2).Count() == 1);
        }
        return fields.Count == 0 ? null : new(revision.MasterId, revision.AlterId, fields);

        void Observe(string field, string value, bool present)
        {
            if (present && approvedFields.Contains(field) && candidate.GetProperty(field).GetString() == value)
                fields.Add(field, value);
        }
    }

    private static Dictionary<string, Dictionary<string, JsonElement?>>? ReadSalesVoucherClasses(
        XDocument document, Guid company)
    {
        var vouchers = MasterObjects(document, "VOUCHERTYPE").ToArray();
        if (!vouchers.Any(row => row.Elements("VOUCHERCLASSLIST.LIST").Any()))
            return null;

        var catalog = new Dictionary<string, Dictionary<string, JsonElement?>>();
        foreach (var voucher in vouchers)
        {
            if (ObservationField(voucher, "PARENT") != "Sales" && FirstValue(voucher, "NAME") != "Sales")
                continue;

            var classes = new Dictionary<string, JsonElement?>();
            foreach (var group in voucher.Elements("VOUCHERCLASSLIST.LIST")
                         .GroupBy(row => ObservationField(row, "CLASSNAME"), StringComparer.OrdinalIgnoreCase))
            {
                if (group.Key is not { Length: > 0 and <= 100 } name)
                    continue;
                var rows = group.ToArray();
                // Preserve every observed spelling, withhold allocations when the name is ambiguous.
                foreach (var label in rows.Select(row => ObservationField(row, "CLASSNAME")!).Distinct())
                    classes.Add(label, rows.Length == 1 ? ClassAllocation(rows[0]) : null);
            }
            catalog.Add(NativeIdentity(voucher, company), classes);
        }
        return catalog;

        static JsonElement? ClassAllocation(XElement row)
        {
            var sales = row.Elements("LEDGERFORINVENTORYLIST.LIST").Where(entry => entry.HasElements).ToArray();
            var taxes = row.Elements("LEDGERENTRIESLIST.LIST")
                .Where(entry => ObservationField(entry, "METHODTYPE") == "GST")
                .Select(entry => ObservationField(entry, "NAME")).Order(StringComparer.Ordinal).ToArray();
            if (sales is not [var allocation] || ObservationField(allocation, "NAME") is not { Length: > 0 and <= 255 } ledger
                || !decimal.TryParse(ObservationField(allocation, "CLASSRATE"), NumberStyles.Number,
                    CultureInfo.InvariantCulture, out var rate) || rate != 100m
                || taxes.Any(name => name is not { Length: > 0 and <= 255 })
                || taxes.Contains(ledger, StringComparer.OrdinalIgnoreCase)
                || taxes.Distinct(StringComparer.OrdinalIgnoreCase).Count() != taxes.Length)
                return null;
            return JsonSerializer.SerializeToElement(new { sales_ledger = ledger, tax_ledgers = taxes });
        }
    }

    private async Task<string[]> ReadMasterIdentityCensusAsync(string endpoint, string name, Guid company, string type,
        CancellationToken ct)
    {
        var request = BuildCollectionRequest($"StockFlow{type}IdentityCensus", type, name, "GUID");
        var response = await PostXmlAsync(endpoint, request, ct)
            ?? throw new InvalidDataException("Tally did not return the master identity census.");
        ThrowIfTallyFailed(response);
        return MasterObjects(response, type.ToUpperInvariant()).Select(row => NativeIdentity(row, company))
            .OrderBy(identity => identity, StringComparer.Ordinal).ToArray();
    }

    private async Task<(int Groups, int Ledgers)> ReadCustomerStatisticsAsync(string endpoint, string name, CancellationToken ct)
        => ReadCustomerStatistics(await ReadStatisticsAsync(endpoint, name, ct));

    private async Task<XDocument> ReadStatisticsAsync(string endpoint, string name, CancellationToken ct)
    {
        var request = $"""
            <ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST>
            <TYPE>Data</TYPE><ID>Statistics</ID></HEADER><BODY><DESC><STATICVARIABLES>
            <SVCURRENTCOMPANY>{XmlEscape(name)}</SVCURRENTCOMPANY><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT>
            </STATICVARIABLES></DESC></BODY></ENVELOPE>
            """;
        return await PostXmlAsync(endpoint, request, ct);
    }

    internal static (int Groups, int Ledgers) ReadCustomerStatistics(XDocument document)
    {
        var counts = ReadMasterStatistics(document, ["Groups", "Ledgers"]);
        return (counts["Groups"], counts["Ledgers"]);
    }

    private static Dictionary<string, int> ReadMasterStatistics(XDocument document, string[] labels)
    {
        ThrowIfTallyFailed(document);
        var rows = document.Root?.Elements().Where(row => row.Name.LocalName is "STATNAME" or "STATVALUE").ToArray()
            ?? [];
        var counts = new Dictionary<string, int>();
        for (var i = 0; i < rows.Length; i += 2)
        {
            if (i + 1 >= rows.Length || rows[i].Name != "STATNAME" || rows[i + 1].Name != "STATVALUE")
                throw new InvalidDataException("The Tally Statistics report has an unexpected row shape.");
            var label = rows[i].Value.Trim();
            if (!labels.Contains(label, StringComparer.Ordinal)) continue;
            if (!int.TryParse(rows[i + 1].Value.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var count)
                || !counts.TryAdd(label, count))
                throw new InvalidDataException("The Tally Statistics report has ambiguous master totals.");
        }
        if (counts.Count != labels.Length)
            throw new InvalidDataException("The Tally Statistics report omitted master totals.");
        return counts;
    }

    internal async Task<Dictionary<string, object>> NormalizeIndependentMasterReferenceAsync(XDocument export, JsonElement counts)
    {
        ThrowIfTallyFailed(export);
        if (export.Descendants("VOUCHER").Any())
            throw new InvalidDataException("Use a masters-only export.");
        var result = await NormalizeMastersAsync("", null, (_, _) => Task.FromResult<XDocument?>(export), (component, proof) =>
        {
            if (proof.RecordCount != counts.GetProperty(component).GetInt32())
                throw new InvalidDataException($"The {component} export has a different count from the independent census.");
        });
        if (counts.EnumerateObject().Count() != result.Count)
            throw new InvalidDataException("Supply exactly one independent count for each master component.");
        return result.ToDictionary(pair => pair.Key, pair => (object)new
            { count = pair.Value.RecordCount, digest = pair.Value.DetailDigest });
    }

    internal Task<Dictionary<string, MasterSourceComponent>> InspectMasterDocumentsAsync(
        CompanyXmlObservation scope, IReadOnlyDictionary<string, XDocument> documents,
        Action<string, string> onIncomplete, bool catalog = false, bool invoiceRegistrations = false)
    {
        return NormalizeMastersAsync(scope.Company, scope.Guid,
            (component, _) => Task.FromResult(documents.GetValueOrDefault(component)), (_, _) => { }, onIncomplete,
            catalog: catalog, invoiceSetup: invoiceRegistrations, invoiceRegistrations: invoiceRegistrations);
    }

    internal async Task<Dictionary<string, XDocument>> CaptureMasterEvidenceAsync(string endpoint,
        CompanyXmlObservation approved, CancellationToken ct, bool customersOnly = false)
    {
        var documents = new Dictionary<string, XDocument>();
        await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        foreach (var (component, request) in MasterRequests(approved.Company, includeLedgerBalances: true))
        {
            if (customersOnly && component is not ("ledger_groups" or "ledgers"))
                continue;
            try
            {
                documents.Add(component, await PostXmlAsync(endpoint, request, ct));
            }
            catch (Exception error) when (!ct.IsCancellationRequested && !IsProviderHeld(endpoint) &&
                error is InvalidOperationException or InvalidDataException or HttpRequestException or OperationCanceledException)
            {
                QualificationLog?.Info($"Master evidence unavailable for {component} ({error.GetType().Name}).");
                await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
            }
        }
        await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        return documents;
    }

    internal async Task<Dictionary<string, XDocument>> CaptureTaxEvidenceAsync(string endpoint,
        CompanyXmlObservation approved, string stockIdentity, CancellationToken ct)
    {
        var target = MasterCaptureSync.RecordIdentity(stockIdentity, approved.Guid);
        var stock = BuildCollectionRequest("StockFlowTaxHistory", "StockItem", approved.Company,
            "Name", "GUID", "MasterID", "AlterID", "Parent", "GSTApplicable", "GSTDetails",
            "GSTDetails.StatewiseDetails.RateDetails.GSTRate", "GSTDetails.StatewiseDetails.RateDetails.GSTRatePerUnit")
            .Replace("</COLLECTION>", "<FILTER>StockFlowTaxIdentity</FILTER></COLLECTION>" +
                "<SYSTEM TYPE=\"Formulae\" NAME=\"StockFlowTaxIdentity\">" + XmlEscape($"$GUID = \"{target}\"") +
                "</SYSTEM>", StringComparison.Ordinal);
        var units = BuildCollectionRequest("StockFlowTaxUnitEvidence", "TaxUnit", approved.Company,
            "GUID", "Name", "MasterID", "AlterID", "IsSystem", "IsDeleted", "UsedFor", "TaxType", "ReserveName",
            "CanDelete", "GSTRegNumber", "GSTRegistrationDetails", "StateName");
        await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        var history = await PostXmlAsync(endpoint, stock, ct);
        if (NativeIdentity(MasterObjects(history, "STOCKITEM").Single(), approved.Guid) != target)
            throw new InvalidDataException("The tax history belongs to a different stock item.");
        var taxUnits = await PostXmlAsync(endpoint, units, ct);
        foreach (var unit in MasterObjects(taxUnits, "TAXUNIT"))
            NativeIdentity(unit, approved.Guid);
        await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        return new() { ["stock_tax_history"] = history, ["tax_units"] = taxUnits };
    }

    internal async Task<Dictionary<string, XDocument>> CaptureInvoiceSetupEvidenceAsync(string endpoint,
        CompanyXmlObservation approved, string? stockIdentity, string voucherIdentity, CancellationToken ct,
        bool includeVoucherClasses = false, bool includeGstHistory = false, bool includeNonGstTreatment = false,
        bool companyAlreadyVerified = false)
    {
        var captures = new Dictionary<string, XDocument>();
        if (!companyAlreadyVerified)
            await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        foreach (var (output, type, element, identity, fields) in new[] {
            ("invoice_stock", "StockItem", "STOCKITEM", stockIdentity,
                new[] { "Name", "GUID", "Parent", "BaseUnits", "GSTHSNCode", "HSNDetails.LIST", "ClosingBalance", "IsBatchWiseOn" }),
            ("invoice_voucher_type", "Voucher Type", "VOUCHERTYPE", voucherIdentity,
                new[] { "Name", "GUID", "Parent", "NumberingMethod", "IsInventoryVoucher", "AffectsStock", "IsOptional", "IsTaxInvoice", "*" }),
        })
        {
            if (identity is null) continue;
            string[] requestedFields = includeVoucherClasses && element == "VOUCHERTYPE" ? [..fields, "VoucherClassList"] : fields;
            if (includeGstHistory && element == "STOCKITEM")
                requestedFields = ["Name", "GUID", "BaseUnits", "HSNDetails.LIST", "GSTDetails",
                    "GSTDetails.StatewiseDetails.RateDetails.GSTRate", "GSTDetails.StatewiseDetails.RateDetails.GSTRatePerUnit",
                    "IsBatchWiseOn"];
            if (includeNonGstTreatment && element == "STOCKITEM")
                requestedFields = [..requestedFields, "GSTApplicable", "IsNonGSTGoods"];
            var target = MasterCaptureSync.RecordIdentity(identity, approved.Guid);
            var request = BuildCollectionRequest("StockFlowInvoiceSetupEvidence", type, approved.Company, requestedFields);
            var document = await PostXmlAsync(endpoint, WithVoucherFilter(request, $"$GUID = \"{target}\""), ct);
            var rows = MasterObjects(document, element).ToArray();
            if (rows.Length != 1 || NativeIdentity(rows[0], approved.Guid) != target)
                throw new InvalidDataException("The provider returned a different invoice master.");
            captures.Add(output, document);
        }
        if (!companyAlreadyVerified)
            await RequireExactCompanyAsync(endpoint, approved.Company, approved.Guid, ct);
        return captures;
    }

    internal async Task<XDocument> CaptureInvoiceLedgersAsync(string endpoint, CompanyXmlObservation company,
        IReadOnlyList<string> identities, CancellationToken ct, bool setupCheckOnly = false, bool companyAlreadyVerified = false,
        bool includeGstDuty = false)
    {
        var targets = identities.Select(identity => MasterCaptureSync.RecordIdentity(identity, company.Guid)).ToHashSet();
        if (targets.Count != identities.Count || targets.Count is < 1 or > 8)
            throw new InvalidDataException("The invoice requires a bounded set of distinct ledger identities.");
        var names = string.Join(" OR ", targets.Select(identity => $"$GUID = \"{identity}\""));
        string[] fields = setupCheckOnly ? ["Name", "GUID", "Parent"] :
            ["Name", "GUID", "Parent", "GSTRegistrationType", "PartyGSTIN", "LedGSTRegDetails", "StateName",
                "CountryName", "CountryOfResidence", "IsBillWiseOn", "BillCreditPeriod"];
        if (includeGstDuty) fields = [..fields, "GSTDutyHead", "TaxType"];
        var request = BuildCollectionRequest("StockFlowInvoiceLedgers", "Ledger", company.Company, fields);
        if (!companyAlreadyVerified)
            await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
        var result = await PostXmlAsync(endpoint, WithVoucherFilter(request, names), ct);
        await RequireExactCompanyAsync(endpoint, company.Company, company.Guid, ct);
        var rows = MasterObjects(result, "LEDGER").ToArray();
        if (rows.Length != targets.Count || !targets.SetEquals(rows.Select(row => NativeIdentity(row, company.Guid))))
            throw new InvalidDataException("The installed provider did not return the exact invoice ledgers.");
        return result;
    }

    internal async Task<XElement> CaptureExactInvoiceMasterAsync(string endpoint, CompanyXmlObservation company,
        string type, string element, string identity, string[] fields, CancellationToken ct)
    {
        var target = MasterCaptureSync.RecordIdentity(identity, company.Guid);
        var request = BuildCollectionRequest("StockFlowExactInvoiceScope", type, company.Company, fields);
        var result = await PostXmlAsync(endpoint, WithVoucherFilter(request, $"$GUID = \"{target}\""), ct);
        var rows = MasterObjects(result, element).ToArray();
        if (rows.Length != 1 || NativeIdentity(rows[0], company.Guid) != target)
            throw new InvalidDataException("The installed provider did not return the exact invoice master.");
        return rows[0];
    }

    internal object CompareLedgerEvidence(CompanyXmlObservation company, XDocument reference, XDocument live, XDocument groups)
    {
        if (reference.Descendants("SVCURRENTCOMPANY").Single().Value.Trim() != company.Company)
            throw new InvalidDataException("The independent ledger export names a different company.");
        var exported = Index(reference);
        var observed = Index(live);
        var referenceRoots = RootLedgers(reference, company.Guid);
        var observedRoots = RootLedgers(live, company.Guid);
        var common = exported.Keys.Intersect(observed.Keys).ToArray();
        var groupRows = ParseGroups(groups);
        var byName = groupRows.ToDictionary(group => group.Name, StringComparer.OrdinalIgnoreCase);
        var byId = groupRows.ToDictionary(group => group.ExternalId, StringComparer.OrdinalIgnoreCase);
        return new
        {
            reference_count = exported.Count,
            actual_count = observed.Count,
            matched_native_identities = common.Length,
            missing_from_provider = exported.Count - common.Length,
            missing_from_reference = observed.Count - common.Length,
            names_equal = common.Count(id => exported[id].Name == observed[id].Name),
            parents_equal = common.Count(id => exported[id].Parent.Trim() == observed[id].Parent.Trim()),
            verified_root_ledgers = common.Count(id => referenceRoots.Contains(id) && observedRoots.Contains(id)),
            normalized_parents_equal = common.Count(id => exported[id].Parent.Trim() == observed[id].Parent.Trim()
                || referenceRoots.Contains(id) && observedRoots.Contains(id)),
            reference_digest = CensusDigest(exported),
            actual_digest = CensusDigest(observed),
            customer_ledgers = observed.Values.Count(ledger => byName.TryGetValue(ledger.Parent.Trim(), out var group)
                && TallySyncService.ClassifyParty(group.ExternalId, byId) == "CUSTOMER"),
            unresolved_parent_ledgers = observed.Count(pair => !observedRoots.Contains(pair.Key)
                && !byName.ContainsKey(pair.Value.Parent.Trim())),
            opening = Balances(ledger => ledger.OpeningBalance),
            closing = Balances(ledger => ledger.ClosingBalance),
            exported_opening_vs_current_closing = Balances(ledger => ledger.OpeningBalance, ledger => ledger.ClosingBalance),
        };

        Dictionary<string, Ledger> Index(XDocument document) => ParseLedgers(document).ToDictionary(ledger =>
            MasterCaptureSync.RecordIdentity(ledger.Guid, company.Guid));

        static string CensusDigest(Dictionary<string, Ledger> rows) => MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(
            rows.OrderBy(entry => entry.Key, StringComparer.Ordinal).Select(entry => new
            {
                identity = entry.Key, name = entry.Value.Name, parent = entry.Value.Parent.Trim()
            })));

        object Balances(Func<Ledger, decimal?> select, Func<Ledger, decimal?>? observedAmount = null)
        {
            observedAmount ??= select;
            return new
            {
                reference_available = exported.Values.Count(ledger => select(ledger).HasValue),
                actual_available = observed.Values.Count(ledger => observedAmount(ledger).HasValue),
                comparable = common.Count(id => select(exported[id]).HasValue && observedAmount(observed[id]).HasValue),
                equal = common.Count(id => select(exported[id]) is decimal amount && observedAmount(observed[id]) == amount),
            };
        }
    }

    private static Dictionary<string, string> MasterRequests(string name, bool includeLedgerBalances = false,
        bool includeLedgerOpening = false, bool includeLedgerRevisions = false, bool includeLedgerBillTracking = false) => new()
    {
        ["ledger_groups"] = BuildGroupCollectionRequest(name),
        ["ledgers"] = BuildCollectionRequest("StockFlowLedgers", "Ledger", name, [
            "Name", "Parent", "GUID", "ReservedName", "MailingName", "Address", "Alias", "LedMailingDetails",
            "LedgerState", "StateName", "LedgerCountry", "CountryOfResidence", "LedgerPincode", "PinCode",
            "LedgerPhone", "PhoneNumber", "ContactDetails", "LedgerMobile", "MobileNumber", "Email", "IncomeTaxNumber",
            "PartyGSTIN", "GSTRegistrationType", "LedGSTRegDetails", "BillCreditPeriod", "BankName", "BankBranch",
            "BankAccountNumber", "IFSCODE", "IFSCCODE", "PaymentDetails", "SWIFTCode", "BankAccountHolder",
            ..(includeLedgerBillTracking ? new[] { "ISBILLWISEON" } : Array.Empty<string>()),
            ..(includeLedgerRevisions ? new[] { "MasterID", "AlterID" } : Array.Empty<string>()),
            ..(includeLedgerBalances ? new[] { "OpeningBalance", "ClosingBalance" }
                : includeLedgerOpening ? new[] { "OpeningBalance" } : Array.Empty<string>())]),
        ["stock_groups"] = BuildStockGroupCollectionRequest(name),
        ["units"] = BuildUnitCollectionRequest(name),
        ["stock_masters"] = BuildCollectionRequest("StockFlowStockItems", "StockItem", name,
            "Name", "GUID", "BASEUNITS", "PARENT", "GSTHSNCODE", "GSTHSNNAME", "GSTCLASSIFICATION",
            "GSTAPPLICABLE", "GSTDETAILS.LIST", "HSNDETAILS.LIST"),
        ["voucher_types"] = BuildVoucherTypeCollectionRequest(name),
        ["gst_registrations"] = BuildTaxUnitCollectionRequest(name),
    };

    private async Task<Dictionary<string, MasterSourceComponent>> NormalizeMastersAsync(string name, Guid? company,
        Func<string, string, Task<XDocument?>> readDocument, Action<string, MasterSourceComponent> compare,
        Action<string, string>? onIncomplete = null, bool customersOnly = false, bool catalog = false,
        bool invoiceSetup = false, bool includeLedgerOpening = false, bool includeVoucherClasses = false,
        bool invoiceRegistrations = false, bool includeLedgerRevisions = false, bool allowEmptyRegistrations = false,
        bool includeLedgerBillTracking = false, bool retainIncompleteRegistrations = false)
    {
        var result = new Dictionary<string, MasterSourceComponent>();
        var requests = MasterRequests(name, includeLedgerOpening: includeLedgerOpening, includeLedgerRevisions: includeLedgerRevisions,
            includeLedgerBillTracking: includeLedgerBillTracking);
        if (includeVoucherClasses)
            requests["voucher_types"] = BuildVoucherTypeCollectionRequest(name, includeClasses: true);
        if (catalog)
        {
            requests["stock_groups"] = BuildCollectionRequest("StockFlowStockGroups", "Stock Group", name,
                "Name", "GUID", "Parent");
            requests["stock_masters"] = BuildCollectionRequest("StockFlowStockItems", "StockItem", name,
                "Name", "GUID", "BASEUNITS", "PARENT");
        }
        var groups = await Read("ledger_groups", "GROUP", xml => ParseGroups(xml, useReservedSpelling: company.HasValue),
            row => row.ExternalId, TallyBackendClient.GroupFields);
        var byName = groups.ToDictionary(row => row.Name, StringComparer.OrdinalIgnoreCase);
        var byId = groups.ToDictionary(row => row.ExternalId, StringComparer.OrdinalIgnoreCase);
        var roots = new HashSet<string>();
        var billTracking = new Dictionary<string, bool>(StringComparer.Ordinal);
        await Read("ledgers", "LEDGER", xml =>
        {
            if (company is Guid scoped)
                roots = RootLedgers(xml, scoped);
            var ledgers = ParseLedgers(xml);
            if (company.HasValue)
            {
                var ledgerNodes = xml.Descendants("LEDGER").ToDictionary(node => NativeIdentity(node, company));
                foreach (var ledger in ledgers)
                {
                    var identity = MasterCaptureSync.RecordIdentity(ledger.ExternalId, company);
                    var node = ledgerNodes[identity];
                    ReadVerifiedLedgerDetails(ledger, node);
                    if (includeLedgerBillTracking && node.Elements("ISBILLWISEON").Take(2).ToArray() is [var field]
                        && field.Value.Trim() is "Yes" or "No")
                        billTracking.Add(identity, field.Value.Trim() == "Yes");
                }
            }
            return ledgers;
        }, row => row.ExternalId, row =>
        {
            if (roots.Contains(MasterCaptureSync.RecordIdentity(row.ExternalId, company)))
            {
                row.PartyType = "OTHER";
                row.IsCustomer = false;
                return TallyBackendClient.LedgerFields(row);
            }
            if (!byName.TryGetValue(row.Parent, out var group))
                throw new InvalidDataException("A ledger's exact parent group is absent from the verified census.");
            row.ParentGroupExternalId = group.ExternalId;
            row.PartyType = TallySyncService.ClassifyParty(group.ExternalId, byId);
            row.IsCustomer = row.PartyType == "CUSTOMER";
            return TallyBackendClient.LedgerFields(row);
        }, (data, row) =>
        {
            data.Remove("party_type"); // The backend derives party type from the verified group hierarchy.
            if (!company.HasValue)
                return;
            if (billTracking.TryGetValue(MasterCaptureSync.RecordIdentity(row.ExternalId, company), out var billWise))
                data["bill_wise"] = billWise;
            if (roots.Contains(MasterCaptureSync.RecordIdentity(row.ExternalId, company)))
                data["group_external_id"] = "";
            foreach (var field in new[] { "signed_closing_balance", "opening_balance", "closing_balance",
                         "opening_balance_status", "closing_balance_status" })
                data.Remove(field);
        });
        if (customersOnly)
        {
            if (invoiceSetup)
                await ReadVoucherTypes();
            return result;
        }
        var stockGroups = await Read("stock_groups", "STOCKGROUP", ParseStockGroups,
            row => row.ExternalId, TallyBackendClient.StockGroupFields, (data, row) =>
            {
                data["parent_external_id"] = row.ParentExternalId;
                if (catalog)
                    data.Remove("hsn");
            });
        await Read("units", "UNIT", ParseUnitsOfMeasure, row => row.ExternalId, TallyBackendClient.UnitFields);
        await Read("stock_masters", "STOCKITEM", xml =>
        {
            var items = ParseStockMasters(xml, stockGroups);
            if (company.HasValue && !catalog)
            {
                var itemNodes = xml.Descendants("STOCKITEM").ToDictionary(node => NativeIdentity(node, company));
                foreach (var item in items)
                    ReadVerifiedItemHsn(item, itemNodes[MasterCaptureSync.RecordIdentity(item.ExternalId, company)], stockGroups);
            }
            return items;
        },
            row => row.ExternalId, row => catalog ? new
            {
                external_id = row.ExternalId, guid = row.Guid, name = row.Name,
                parent_group = row.ParentGroup, unit = row.Unit,
            } : TallyBackendClient.StockMasterFields(row), (data, item) =>
            {
                if (!catalog && item.GstHistoryEvidence.Length > 0)
                    data["raw_xml"] = item.GstHistoryEvidence;
                if (!company.HasValue)
                    return;
                foreach (var field in new[] { "opening_balance", "closing_balance", "opening_unit", "closing_unit", "alter_id" })
                    data.Remove(field);
                if (data["parent_group"]?.GetValue<string>() is string parent && IsPrimaryGroup(parent))
                    data["parent_group"] = "";
            });
        if (catalog && !invoiceSetup)
            return result;
        await ReadVoucherTypes();
        if (catalog && !invoiceRegistrations)
            return result;
        await Read("gst_registrations", "TAXUNIT", xml =>
            xml.Descendants("TAXUNIT").Select(node =>
            {
                var rows = ParseGstRegistrations(new XDocument(new XElement("RESPONSE", new XElement(node))),
                    retainIncomplete: retainIncompleteRegistrations);
                if (rows.Count != 1 || node.Descendants().Count(detail => detail.Name.LocalName == "GSTREGISTRATIONDETAILS.LIST") > 1)
                    throw new InvalidDataException("A tax unit has missing or unsupported historical registration identity.");
                if (invoiceRegistrations && (rows[0].EffectiveFrom is null || string.IsNullOrWhiteSpace(rows[0].State)
                    || string.IsNullOrWhiteSpace(rows[0].RegistrationType) || DirectValue(node, "ISDELETED") == "Yes"))
                    throw new InvalidDataException("A GST registration lacks a verifiable dated registration.");
                rows[0].ExternalId = NativeIdentity(node, company);
                return rows[0];
            }).ToArray(), row => row.ExternalId, TallyBackendClient.GstRegistrationFields);
        return result;

        Task ReadVoucherTypes() => Read("voucher_types", "VOUCHERTYPE", ParseVoucherTypes,
            row => row.ExternalId, TallyBackendClient.VoucherTypeFields);

        async Task<IReadOnlyList<T>> Read<T>(string component, string objectName,
            Func<XDocument, IReadOnlyList<T>> parse, Func<T, string> identity, Func<T, object> fields,
            Action<JsonObject, T>? adjust = null)
        {
            var document = await readDocument(component, requests[component]);
            if (document is null)
            {
                if (onIncomplete is null)
                    throw new InvalidDataException($"The {component} export is missing.");
                onIncomplete(component, "missing_export");
                return [];
            }
            try
            {
                return Normalize(document);
            }
            catch (Exception ex) when (onIncomplete is not null && ex is InvalidDataException or InvalidOperationException or ArgumentException)
            {
                onIncomplete(component, "unsupported_or_incomplete_detail");
                return [];
            }

            IReadOnlyList<T> Normalize(XDocument document)
            {
                ThrowIfTallyFailed(document);
                var objects = MasterObjects(document, objectName).ToArray();
                if (invoiceRegistrations && component == "gst_registrations")
                    objects = InvoiceRegistrationUnits(objects, company, allowEmptyRegistrations, retainIncompleteRegistrations);
                var xml = new XDocument(new XElement("RESPONSE", objects.Select(row => new XElement(row))));
                var source = objects.Select(node => NativeIdentity(node, company)).ToList();
                var rows = parse(xml);
                var byGuid = rows.ToDictionary(row => MasterCaptureSync.RecordIdentity(identity(row), company));
                if (source.Count != byGuid.Count || !byGuid.Keys.ToHashSet().SetEquals(source))
                    throw new InvalidDataException($"The {component} response contains duplicate or omitted detail.");
                var entries = byGuid.OrderBy(pair => pair.Key, StringComparer.Ordinal).Select(pair =>
                {
                    var data = JsonSerializer.SerializeToNode(fields(pair.Value))!.AsObject();
                    data["external_id"] = pair.Key;
                    if (data.ContainsKey("guid"))
                        data["guid"] = pair.Key;
                    data.Remove("raw_xml");
                    data.Remove("raw_json");
                    adjust?.Invoke(data, pair.Value);
                    foreach (var field in new[] { "parent_external_id", "group_external_id" })
                        if (data[field]?.GetValue<string>() is { Length: > 0 } parent)
                            data[field] = MasterCaptureSync.RecordIdentity(parent, company);
                    foreach (var field in new[] { "opening_balance", "closing_balance" })
                        if (data[field]?.GetValueKind() == JsonValueKind.Number)
                            data[field] = data[field]!.ToJsonString();
                    if (data["gst_rates"] is JsonArray rates)
                        foreach (var rate in rates)
                            rate!["rate"] = rate["rate"]!.ToJsonString();
                    return JsonSerializer.SerializeToElement(new { identity = pair.Key, marker = 0, operation = "UPSERT", data });
                }).ToArray();
                var digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(entries));
                var batches = component == "stock_masters"
                    ? StockMasterPages(entries)
                    : entries.Chunk(500).ToList();
                if (batches.Count == 0)
                    batches.Add([]);
                var proof = new MasterSourceComponent("FULL", 0, 0, entries.Length, digest,
                    batches.Select((batch, index) => new MasterSourcePage(index, index == batches.Count - 1, batch)).ToArray());
                compare(component, proof);
                result.Add(component, proof);
                return rows;
            }
        }
    }

    // CMPINFO contains response statistics. The independent census supplies the qualification counts.
    internal static IEnumerable<XElement> MasterObjects(XDocument document, string objectName) =>
        document.Descendants(objectName).Where(node => node.Parent?.Name != "CMPINFO" || node.HasAttributes
            || node.HasElements || !node.Value.Trim().All(char.IsAsciiDigit));

    internal const string InitialMasterProblemCode = "StockFlowInitialMasterProblem";
    internal const string GstRegistrationIncomplete = "GST_REGISTRATION_INCOMPLETE";

    private static string ObservedTaxUnitGstin(XElement unit)
    {
        var attribute = unit.Attribute("TAXREGISTRATION")?.Value.Trim() ?? "";
        var field = DirectValue(unit, "GSTREGNUMBER");
        if (attribute.Length > 0 && field.Length > 0 && !attribute.Equals(field, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("The GST unit reports conflicting registration numbers.");
        return attribute.Length > 0 ? attribute : field;
    }

    internal static XElement[] InvoiceRegistrationUnits(XElement[] units, Guid? company, bool allowEmpty = false,
        bool retainIncomplete = false)
    {
        if (units.Select(unit => NativeIdentity(unit, company)).Distinct(StringComparer.Ordinal).Count() != units.Length)
            throw new InvalidDataException("The tax unit census contains duplicate identities.");
        var registrations = new List<XElement>();
        foreach (var unit in units)
        {
            if (string.Equals(DirectValue(unit, "USEDFOR"), "GST", StringComparison.OrdinalIgnoreCase))
            {
                var registration = ObservedTaxUnitGstin(unit);
                var detail = unit.Descendants("GSTREGISTRATIONDETAILS.LIST").SingleOrDefault();
                if ((!LooksLikeGstin(registration) && !(retainIncomplete && registration.Length == 0))
                    || DirectValue(detail, "ISINACTIVE") is not ("Yes" or "No"))
                    throw new InvalidDataException("The GST unit is missing its registration number or active status.")
                    { Data = { [InitialMasterProblemCode] = GstRegistrationIncomplete } };
                registrations.Add(unit);
                continue;
            }
            if (!string.IsNullOrWhiteSpace(unit.Attribute("TAXREGISTRATION")?.Value)
                || !string.IsNullOrWhiteSpace(DirectValue(unit, "GSTREGNUMBER"))
                || LooksLikeGstin(unit.Attribute("NAME")?.Value)
                || unit.Descendants("GSTREGISTRATIONDETAILS.LIST")
                    .Any(detail => !string.IsNullOrWhiteSpace(detail.Value)))
                throw new InvalidDataException("A tax unit has registration details without an explicit GST purpose.");
        }
        if (registrations.Count == 0 && !allowEmpty)
            throw new InvalidDataException("The invoice setup profile contains no explicit GST registrations.");
        return registrations.ToArray();
    }

    internal static List<JsonElement[]> StockMasterPages(JsonElement[] entries)
    {
        // The server permits 500 rows and 8 MiB per page. Leave room for its
        // envelope and for different JSON escaping when retaining source XML.
        int pageBytes = 0;
        var pages = new List<JsonElement[]>();
        var page = new List<JsonElement>();
        foreach (var entry in entries)
        {
            var bytes = Encoding.UTF8.GetByteCount(entry.GetRawText()) + 2;
            if (page.Count == 500 || page.Count > 0 && pageBytes + bytes > 4 * 1024 * 1024)
            {
                pages.Add(page.ToArray());
                page.Clear();
                pageBytes = 0;
            }
            page.Add(entry);
            pageBytes += bytes;
        }
        if (page.Count > 0)
            pages.Add(page.ToArray());
        return pages;
    }

    private static string NativeIdentity(XElement node, Guid? company) =>
        MasterCaptureSync.RecordIdentity(node.Elements("GUID").SingleOrDefault()?.Value, company);

    private static string DirectValue(XElement? node, string field) =>
        NormalizeTallyValue(node?.Element(field)?.Value);

    private static XElement? LatestRecordedDetails(XElement node, string collection)
    {
        var history = node.Elements(collection).Where(row => row.HasElements).Select(row =>
        {
            var text = DirectValue(row, "APPLICABLEFROM");
            if (text.Length == 0)
                return (row, date: DateTime.MinValue);
            var date = ParseTallyDate(text);
            if (date == DateTime.MinValue || date > DateTime.Today)
                throw new InvalidDataException("A master history revision lacks a verified effective date.");
            return (row, date);
        }).OrderByDescending(entry => entry.date).Take(2).ToArray();
        if (history.Length == 2 && history[0].date == history[1].date)
            throw new InvalidDataException("A master has multiple revisions at the same effective date.");
        return history.Length == 0 ? null : history[0].row;
    }

    private static void ReadVerifiedLedgerDetails(Ledger ledger, XElement node)
    {
        var mailing = LatestRecordedDetails(node, "LEDMAILINGDETAILS.LIST");
        var registration = LatestRecordedDetails(node, "LEDGSTREGDETAILS.LIST");
        var contactNumber = FirstNonEmpty(DirectValue(node, "LEDGERPHONE"), DirectValue(node, "PHONENUMBER"));
        if (contactNumber.Length == 0)
            contactNumber = node.Elements("CONTACTDETAILS.LIST").Select(row => DirectValue(row, "PHONENUMBER"))
                .Where(number => number.Length > 0).Distinct(StringComparer.Ordinal).SingleOrDefault() ?? "";
        var payment = node.Elements("PAYMENTDETAILS.LIST").SingleOrDefault(row =>
            DirectValue(row, "SETASDEFAULT").Equals("Yes", StringComparison.OrdinalIgnoreCase));

        var address = mailing ?? node;
        ledger.Address = string.Join(", ", address.Elements("ADDRESS").Concat(address.Elements("ADDRESS.LIST").Elements("ADDRESS"))
            .Select(part => part.Value.Trim()).Where(part => part.Length > 0).Distinct(StringComparer.Ordinal));
        ledger.MailingName = DirectValue(mailing ?? node, "MAILINGNAME");
        ledger.State = mailing is null ? FirstNonEmpty(DirectValue(node, "LEDGERSTATE"),
            DirectValue(node, "STATENAME"), DirectValue(node, "STATE")) : DirectValue(mailing, "STATE");
        ledger.Country = FirstNonEmpty(DirectValue(node, "COUNTRYOFRESIDENCE"), DirectValue(mailing, "COUNTRY"),
            DirectValue(node, "LEDGERCOUNTRY"), DirectValue(node, "COUNTRYNAME"));
        ledger.Pincode = DirectValue(mailing ?? node, "PINCODE");
        ledger.Phone = contactNumber;
        ledger.Mobile = FirstNonEmpty(DirectValue(node, "LEDGERMOBILE"), DirectValue(node, "MOBILENUMBER"));
        ledger.MailId = FirstNonEmpty(DirectValue(node, "EMAIL"), DirectValue(node, "LEDGEREMAIL"));
        ledger.Pan = FirstNonEmpty(DirectValue(node, "INCOMETAXNUMBER"), DirectValue(node, "PAN"));
        ledger.Gstin = registration is null ? FirstNonEmpty(DirectValue(node, "PARTYGSTIN"),
            DirectValue(node, "GSTIN")) : DirectValue(registration, "GSTIN");
        ledger.GstRegistrationType = DirectValue(registration ?? node, "GSTREGISTRATIONTYPE");
        ledger.BillCreditPeriod = DirectValue(node, "BILLCREDITPERIOD");
        ledger.BankName = FirstNonEmpty(DirectValue(node, "BANKNAME"), DirectValue(payment, "BANKNAME"));
        ledger.IfscCode = FirstNonEmpty(DirectValue(node, "IFSCODE"), DirectValue(node, "IFSCCODE"),
            DirectValue(payment, "IFSCODE"));
        ledger.BankAccountNumber = FirstNonEmpty(DirectValue(node, "BANKACCOUNTNUMBER"),
            DirectValue(payment, "ACCOUNTNUMBER"));
    }

    private static void ReadVerifiedItemHsn(StockMaster item, XElement node, IReadOnlyList<StockGroup> groups)
    {
        var history = LatestRecordedDetails(node, "HSNDETAILS.LIST");
        if (history is null)
            return;
        var observed = DirectValue(node, "GSTHSNCODE");
        var setting = DirectValue(history, "SRCOFHSNDETAILS");
        if (setting.Equals("Specify Details Here", StringComparison.OrdinalIgnoreCase))
        {
            var stored = FirstNonEmpty(DirectValue(history, "HSNCODE"), DirectValue(history, "HSN"));
            item.Hsn = FirstNonEmpty(observed, stored);
            item.HsnSource = item.Hsn.Length == 0 ? "NONE" : item.Hsn == stored ? "GST_DETAILS" : "UNKNOWN";
        }
        else if (setting.Equals("As per Company/Stock Group", StringComparison.OrdinalIgnoreCase))
        {
            var inherited = InheritedStockGroupHsn(item.ParentGroup, groups);
            item.Hsn = FirstNonEmpty(observed, inherited);
            item.HsnSource = item.Hsn.Length == 0 ? "NONE" : item.Hsn == inherited ? "STOCK_GROUP" : "UNKNOWN";
        }
    }

    private static HashSet<string> RootLedgers(XDocument xml, Guid company) => MasterObjects(xml, "LEDGER")
        .Where(node => string.Equals(node.Attribute("RESERVEDNAME")?.Value ?? node.Element("RESERVEDNAME")?.Value,
                "Profit & Loss A/c", StringComparison.OrdinalIgnoreCase)
            && node.Elements("PARENT").SingleOrDefault()?.Value.Trim() is string parent
            && (parent.Length == 0 || IsPrimaryGroup(parent)))
        .Select(node => NativeIdentity(node, company)).ToHashSet(StringComparer.Ordinal);
}

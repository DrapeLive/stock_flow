using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using Microsoft.Extensions.Logging.Abstractions;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

class Program
{
    const string DefaultUrl = "http://localhost:9000";
    const int VoucherLimit = 5;

    static async Task<int> Main(string[] args)
    {
        if (args is [var mode, var config] && OperatingSystem.IsWindows()
            && mode is "--live-financial-verifier" or "--provision-financial-verifier"
                or "--check-financial-verifier-destination" or "--check-financial-verifier-drain")
        {
            try { return await ProtectedFinancialVerifier.RunAsync(config, mode); }
            catch (Exception ex)
            {
                Console.Error.WriteLine(ex is UnauthorizedAccessException
                    ? ex.Message : $"Protected verifier failed ({ex.GetType().Name}).");
                return 1;
            }
        }
#if STOCKFLOW_VERIFIER_BUILD
        return 2;
#else
        if (args.FirstOrDefault() == "--identity-only")
            return await ObserveIdentityAsync(args);
        if (args.FirstOrDefault() == "--discover")
        {
            var found = await LocalTallyDiscovery.ScanAsync(args.Length == 2 ? args[1] : null);
            Console.WriteLine(JsonSerializer.Serialize(new
            {
                processes = found.Inventory.Processes, installations = found.Inventory.Installations.Length,
                endpoints = found.Inventory.Endpoints, verified_endpoints = found.Companies.Select(row => row.Endpoint).Distinct(),
                loaded_companies = found.Companies.Count, compatible_drivers = found.Inventory.Drivers.Length,
                compatible_dsns = found.Inventory.DataSources.Length,
            }));
            return 0;
        }
        if (args.FirstOrDefault() == "--master-reference")
            return await NormalizeReferenceAsync(args);
        if (args.FirstOrDefault() is "--audit-master-reference" or "--audit-stock-catalog" or "--audit-invoice-registrations")
            return await AuditMasterReferenceAsync(args);
        if (args.FirstOrDefault() is "--master-evidence" or "--tax-evidence" or "--verify-customer-copy" or "--customer-evidence" or "--invoice-evidence")
            return await CaptureMasterEvidenceAsync(args);
        if (args.FirstOrDefault() == "--compare-ledgers")
            return await CompareLedgersAsync(args);
        if (args.FirstOrDefault() == "--compare-voucher-census" && OperatingSystem.IsWindows())
            return await CompareVoucherCensusAsync(args);
        if (args.FirstOrDefault() == "--prepare-qualification-profile")
            return await PrepareQualificationProfileAsync(args);
        if (args.FirstOrDefault() == "--qualify-customer-device")
            return await QualifyCustomerDeviceAsync(args);

        if (args.Length < 2)
        {
            Console.WriteLine("Usage: StockFlow.TallyXmlTest <gateway_url> <company_name> [voucher_limit] [from_alter_id]");
            Console.WriteLine("Example: StockFlow.TallyXmlTest http://localhost:9000 \"My Company\" 5 0");
            Console.WriteLine();
            Console.WriteLine("Press any key to test with defaults...");
            Console.ReadKey();
            return await RunTest(DefaultUrl, "SVCURRENTCOMPANY", 1, 0);
        }

        var url = args[0];
        var companyName = args[1];
        var limit = args.Length > 2 && int.TryParse(args[2], out var l) ? l : VoucherLimit;
        var fromAlterId = args.Length > 3 && long.TryParse(args[3], out var a) ? a : 0;
        
        return await RunTest(url, companyName, limit, fromAlterId);
#endif
    }

    static async Task<int> ObserveIdentityAsync(string[] args)
    {
        if (args.Length != 3 || string.IsNullOrWhiteSpace(args[2])
            || args[2].Trim().Equals("SVCURRENTCOMPANY", StringComparison.OrdinalIgnoreCase))
        {
            Console.Error.WriteLine("Usage: --identity-only <approved-loopback-xml-url> <exact-approved-company>");
            return 2;
        }
        try
        {
            using var client = XmlTallyDataSource.LocalReadOnlyClient(args[1]);
            var source = new XmlTallyDataSource(client) { QualificationLog = new IdentityMetrics() };
            var observation = await source.ObserveCompanyAsync(args[1], args[2]);
            Console.WriteLine(JsonSerializer.Serialize(observation));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex is InvalidOperationException { InnerException: null }
                ? ex.Message : $"Company identity probe failed ({ex.GetType().Name}).");
            return 1;
        }
    }

    static async Task<int> NormalizeReferenceAsync(string[] args)
    {
        if (args.Length != 3)
        {
            Console.Error.WriteLine("Usage: --master-reference <independent-tally-masters.xml> <independent-counts.json>");
            return 2;
        }
        try
        {
            using var counts = JsonDocument.Parse(await File.ReadAllTextAsync(args[2]));
            using var unusedTransport = new HttpClient();
            var reference = await new XmlTallyDataSource(unusedTransport)
                .NormalizeIndependentMasterReferenceAsync(ReadLocalExport(args[1]), counts.RootElement);
            Console.WriteLine(JsonSerializer.Serialize(reference, new JsonSerializerOptions { WriteIndented = true }));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex is InvalidDataException
                ? ex.Message : $"Independent master export could not be normalized ({ex.GetType().Name}).");
            return 1;
        }
    }

    static async Task<int> AuditMasterReferenceAsync(string[] args)
    {
        var invoiceRegistrations = args[0] == "--audit-invoice-registrations";
        var catalog = args[0] == "--audit-stock-catalog";
        if (args.Length != 4 || Path.GetFullPath(args[2]).TrimEnd('\\').Equals(
                Path.GetFullPath(args[3]).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
        {
            Console.Error.WriteLine("Usage: --audit-master-reference <verified-identity.json> <independent-exports-dir> <saved-collection-dir>");
            return 2;
        }
        try
        {
            var identity = JsonSerializer.Deserialize<CompanyXmlObservation>(await File.ReadAllTextAsync(args[1]));
            if (identity is null || identity.Guid == Guid.Empty || string.IsNullOrWhiteSpace(identity.Company))
                return 2;
            var exportStatus = new Dictionary<string, object>();
            var sources = new Dictionary<string, (string File, int Count, XDocument Document)>();
            var captures = new Dictionary<string, XDocument>();
            foreach (var path in Directory.EnumerateFiles(args[2], "*.xml").Order(StringComparer.OrdinalIgnoreCase))
            {
                var file = Path.GetFileName(path);
                if (catalog && file is not ("stock_group.xml" or "stock_items.xml" or "units.xml"))
                    continue;
                using var input = File.OpenRead(path);
                var digest = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(input)).ToLowerInvariant();
                try
                {
                    var export = ReadLocalExport(path);
                    var company = export.Descendants("SVCURRENTCOMPANY").SingleOrDefault()?.Value.Trim();
                    var vouchers = XmlTallyDataSource.MasterObjects(export, "VOUCHER").Count();
                    var counts = new Dictionary<string, int>();
                    var matchesScope = company == identity.Company;
                    foreach (var (component, tag) in XmlTallyDataSource.MasterObjectTypes)
                    {
                        var rows = XmlTallyDataSource.MasterObjects(export, tag).ToArray();
                        if (rows.Length == 0)
                            continue;
                        counts.Add(component, rows.Length);
                        if (matchesScope && vouchers == 0 && (!sources.TryGetValue(component, out var prior)
                                                              || rows.Length > prior.Count))
                            sources[component] = (file, rows.Length,
                                new XDocument(new XElement("ENVELOPE", rows.Select(row => new XElement(row)))));
                    }
                    exportStatus[file] = new { sha256 = digest, company_matches = matchesScope, counts, vouchers };
                }
                catch (Exception ex) when (ex is XmlException or InvalidOperationException)
                {
                    exportStatus[file] = new { sha256 = digest, error = "invalid_export" };
                }
            }
            foreach (var component in XmlTallyDataSource.MasterObjectTypes.Keys)
            {
                var path = Path.Combine(args[3], component + ".xml");
                if (File.Exists(path + ".dpapi") || File.Exists(path))
                    captures[component] = ReadLocalExport(path);
            }
            using var transport = new HttpClient();
            var connector = new XmlTallyDataSource(transport);
            var exportErrors = new Dictionary<string, string>();
            var captureErrors = new Dictionary<string, string>();
            var references = await connector.InspectMasterDocumentsAsync(identity,
                sources.ToDictionary(pair => pair.Key, pair => pair.Value.Document),
                (key, error) => exportErrors.Add(key, error), catalog: catalog || invoiceRegistrations,
                invoiceRegistrations: invoiceRegistrations);
            var actual = await connector.InspectMasterDocumentsAsync(identity, captures,
                (key, error) => captureErrors.Add(key, error), catalog: catalog || invoiceRegistrations,
                invoiceRegistrations: invoiceRegistrations);
            var components = XmlTallyDataSource.MasterObjectTypes.ToDictionary(pair => pair.Key, pair =>
            {
                var key = pair.Key;
                sources.TryGetValue(key, out var source);
                var providerCount = captures.TryGetValue(key, out var capture)
                    ? XmlTallyDataSource.MasterObjects(capture, pair.Value).Count() : (int?)null;
                var reference = references.GetValueOrDefault(key);
                var observed = actual.GetValueOrDefault(key);
                var differences = new Dictionary<string, int>();
                int? common = null;
                if (reference is not null && observed is not null)
                {
                    var expected = reference.SourcePages.SelectMany(page => page.Records)
                        .ToDictionary(row => row.GetProperty("identity").GetString()!, row => row.GetProperty("data"));
                    var received = observed.SourcePages.SelectMany(page => page.Records)
                        .ToDictionary(row => row.GetProperty("identity").GetString()!, row => row.GetProperty("data"));
                    var matchingIds = expected.Keys.Intersect(received.Keys).ToArray();
                    common = matchingIds.Length;
                    foreach (var id in matchingIds)
                    foreach (var field in expected[id].EnumerateObject())
                    {
                        if (!received[id].TryGetProperty(field.Name, out var value) || field.Value.GetRawText() != value.GetRawText())
                            differences[field.Name] = differences.GetValueOrDefault(field.Name) + 1;
                    }
                }
                return new
                {
                    reference_file = source.File, reference_count = source.Document is null ? (int?)null : source.Count,
                    actual_count = providerCount, matched_identities = common,
                    reference_digest = reference?.DetailDigest, actual_digest = observed?.DetailDigest,
                    exact = reference is not null && observed is not null && reference.DetailDigest == observed.DetailDigest,
                    reference_error = exportErrors.GetValueOrDefault(key), actual_error = captureErrors.GetValueOrDefault(key),
                    different_fields = differences,
                };
            });
            Console.WriteLine(JsonSerializer.Serialize(new { exports = exportStatus, components },
                new JsonSerializerOptions { WriteIndented = true }));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Independent master audit failed ({ex.GetType().Name}).");
            return 1;
        }
    }

    static async Task<int> CaptureMasterEvidenceAsync(string[] args)
    {
        var taxOnly = args[0] == "--tax-evidence";
        var invoiceOnly = args[0] == "--invoice-evidence";
        var verifyCustomers = args[0] == "--verify-customer-copy";
        if (args.Length != (invoiceOnly ? 8 : taxOnly ? 5 : 4)
            || (!verifyCustomers && (!Directory.Exists(args[3]) || Directory.EnumerateFileSystemEntries(args[3]).Any())))
        {
            Console.Error.WriteLine("Usage: --master-evidence <approved-loopback-xml-url> <verified-identity.json> <empty-private-dir>");
            Console.Error.WriteLine("Usage: --tax-evidence <approved-loopback-xml-url> <verified-identity.json> <empty-private-dir> <stock-id>");
            Console.Error.WriteLine("Usage: --verify-customer-copy <approved-loopback-xml-url> <verified-identity.json> <independent-manifest.json>");
            Console.Error.WriteLine("Usage: --invoice-evidence <loopback-xml-url> <verified-identity.json> <empty-private-dir> <stock-id> <voucher-type-id> <company-data-dir> <release>");
            return 2;
        }
        try
        {
            var identity = JsonSerializer.Deserialize<CompanyXmlObservation>(await File.ReadAllTextAsync(args[2]));
            if (identity is null || identity.Guid == Guid.Empty || string.IsNullOrWhiteSpace(identity.Company))
                throw new InvalidDataException("A verified company identity is required.");
            using var client = XmlTallyDataSource.LocalReadOnlyClient(args[1]);
            var source = new XmlTallyDataSource(client) { QualificationLog = new IdentityMetrics() };
            if (verifyCustomers)
            {
                using var manifest = JsonDocument.Parse(await File.ReadAllTextAsync(args[3]));
                if (manifest.RootElement.GetProperty("profile").GetString() != "TALLY_XML_CUSTOMERS_V1")
                    throw new InvalidDataException("The manifest must use the customer-only profile.");
                var verified = await source.ReadFullMastersAsync(args[1], identity.Company, identity.Guid, Guid.NewGuid(),
                    manifest.RootElement.GetProperty("components"), default, customersOnly: true);
                Console.WriteLine(JsonSerializer.Serialize(verified.Components.ToDictionary(pair => pair.Key,
                    pair => new { count = pair.Value.RecordCount, digest = pair.Value.DetailDigest })));
                return 0;
            }
            if (!OperatingSystem.IsWindows())
                throw new PlatformNotSupportedException("Protected evidence export requires Windows.");
            Dictionary<string, XDocument> captures;
            if (invoiceOnly)
            {
                TallyRuntimeDirectory.Verify(new Uri(args[1]), args[6], args[7]);
                captures = await source.CaptureInvoiceSetupEvidenceAsync(args[1], identity, args[4], args[5], default);
                TallyRuntimeDirectory.Verify(new Uri(args[1]), args[6], args[7]);
            }
            else
            {
                captures = taxOnly ? await source.CaptureTaxEvidenceAsync(args[1], identity, args[4], default)
                    : await source.CaptureMasterEvidenceAsync(args[1], identity, default, customersOnly: args[0] == "--customer-evidence");
            }
            foreach (var (component, xml) in captures)
                WriteProtectedExport(Path.Combine(args[3], component + ".xml.dpapi"), xml);
            Console.WriteLine(JsonSerializer.Serialize(new { captured = captures.Keys }));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Master evidence capture failed ({ex.GetType().Name}).");
            return 1;
        }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    static async Task<int> CompareVoucherCensusAsync(string[] args)
    {
        if (args is not [_, var name, var directory, var companyId, var start, var end]
            || !Guid.TryParse(companyId, out var expectedCompany)
            || !DateOnly.TryParseExact(start, "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture,
                System.Globalization.DateTimeStyles.None, out var from)
            || !DateOnly.TryParseExact(end, "yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture,
                System.Globalization.DateTimeStyles.None, out var to)
            || to < from)
        {
            Console.Error.WriteLine("Usage: --compare-voucher-census <name> <exact-data-directory> <guid> <from> <through>");
            return 2;
        }

        using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(12));
        var ct = timeout.Token;
        var first = from.ToDateTime(TimeOnly.MinValue);
        var last = to.ToDateTime(TimeOnly.MinValue);
        const string endpoint = "http://127.0.0.1:9000";
        using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var log = new CensusDiagnostics();
        var source = new XmlTallyDataSource(http) { QualificationLog = log };
        try
        {
            var types = await VerifyScopeAsync();
            var anchors = await ReadAsync("reference-seed", [], union: false);
            var baseline = await ReadAsync("typed", anchors.Values, union: false);
            var candidate = await ReadAsync("union", baseline.Values, union: true);
            var groupsMatch = true;
            foreach (var sample in Enumerable.Range(1, 3))
            {
                var label = $"grouped-union-{sample}";
                var grouped = await ReadAsync(label, baseline.Values, union: true, grouped: true);
                groupsMatch &= ReportCoverage(label, grouped);
            }
            var closing = await ReadAsync("typed-closing", baseline.Values, union: false);
            if (!types.SequenceEqual(await VerifyScopeAsync(), StringComparer.Ordinal)
                || !Matches(baseline, closing))
                throw new InvalidDataException("Source coverage changed during comparison.");
            var unionMatches = ReportCoverage("union", candidate);
            return unionMatches && groupsMatch ? 0 : 1;

            bool ReportCoverage(string label, Dictionary<long, VoucherCensusRow> rows)
            {
                var absent = baseline.Keys.Count(id => !rows.ContainsKey(id));
                var extra = rows.Keys.Count(id => !baseline.ContainsKey(id));
                var different = baseline.Count(pair => rows.TryGetValue(pair.Key, out var header) && header != pair.Value);
                Console.WriteLine($"{label} coverage: missing={absent} unexpected={extra} different={different}");
                return absent == 0 && extra == 0 && different == 0;
            }

            async Task<string[]> VerifyScopeAsync()
            {
                var company = await LocalTallyDiscovery.VerifySelectionAsync(endpoint, name, ct);
                if (company.Id != expectedCompany)
                    throw new InvalidDataException("The selected company does not match the expected GUID.");
                await LocalTallyDiscovery.VerifyInitialCompanyDirectoryAsync(company, directory, ct);
                return (await source.ReadVoucherTypesForCompanyAsync(endpoint, name, ct))
                    .Select(type => type.Name).Order(StringComparer.Ordinal).ToArray();
            }

            async Task<Dictionary<long, VoucherCensusRow>> ReadAsync(
                string label, IEnumerable<VoucherCensusRow> prior, bool union, bool grouped = false)
            {
                log.Reset();
                var timer = System.Diagnostics.Stopwatch.StartNew();
                var rows = await source.ReadTypedVoucherCensusAsync(endpoint, name, expectedCompany, first, last,
                    types, ct, prior, anchorPageSize: union ? 224 : 80, qualifyUnion: union, groupUnion: grouped);
                await source.CompleteTerminalVoucherCensusAsync(endpoint, name, expectedCompany, last, types, rows, ct);
                Console.WriteLine($"{label}: rows={rows.Count} requests={log.Requests} bytes={log.Bytes}"
                    + $" elapsedMs={timer.ElapsedMilliseconds} pacingMs={log.PacingMs} headersMs={log.HeadersMs}");
                return rows;
            }
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Voucher census comparison failed ({ex.GetType().Name}).");
            return 1;
        }

        static bool Matches(Dictionary<long, VoucherCensusRow> left, Dictionary<long, VoucherCensusRow> right) =>
            left.Count == right.Count && left.All(pair => right.TryGetValue(pair.Key, out var row) && row == pair.Value);
    }

    private sealed class CensusDiagnostics : IFileLogger
    {
        public int Requests { get; private set; }
        public long Bytes { get; private set; }
        public long PacingMs { get; private set; }
        public long HeadersMs { get; private set; }
        public string LogFilePath => "";
        public void Reset() => (Requests, Bytes, PacingMs, HeadersMs) = (0, 0, 0, 0);
        public void Error(string message, Exception? ex = null) { }
        public void Info(string message)
        {
            if (!message.StartsWith("TallyXML requestId=", StringComparison.Ordinal)) return;
            Requests++;
            Bytes += Metric("responseBytes");
            PacingMs += Metric("waitMs");
            HeadersMs += Metric("headersMs");

            long Metric(string name)
            {
                var match = System.Text.RegularExpressions.Regex.Match(message, $@"\b{name}=(\d+)");
                return match.Success && long.TryParse(match.Groups[1].Value, out var value) ? value : 0;
            }
        }
    }

    static async Task<int> CompareLedgersAsync(string[] args)
    {
        if (args.Length != 4)
        {
            Console.Error.WriteLine("Usage: --compare-ledgers <verified-identity.json> <independent-masters.xml> <private-live-dir>");
            return 2;
        }
        try
        {
            var identity = JsonSerializer.Deserialize<CompanyXmlObservation>(await File.ReadAllTextAsync(args[1]));
            if (identity is null || identity.Guid == Guid.Empty)
                throw new InvalidDataException("A verified company identity is required.");
            using var unusedTransport = new HttpClient();
            var comparison = new XmlTallyDataSource(unusedTransport).CompareLedgerEvidence(identity, ReadLocalExport(args[2]),
                ReadLocalExport(Path.Combine(args[3], "ledgers.xml")), ReadLocalExport(Path.Combine(args[3], "ledger_groups.xml")));
            Console.WriteLine(JsonSerializer.Serialize(comparison));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Ledger comparison failed ({ex.GetType().Name}).");
            return 1;
        }
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    static void WriteProtectedExport(string path, XDocument xml)
    {
        using var plain = new MemoryStream();
        xml.Save(plain, SaveOptions.DisableFormatting);
        var bytes = plain.ToArray();
        try
        {
            var protectedBytes = ProtectedData.Protect(bytes, null, DataProtectionScope.CurrentUser);
            using var output = new FileStream(path, FileMode.CreateNew);
            output.Write(protectedBytes);
            output.Flush(flushToDisk: true);
        }
        finally
        {
            CryptographicOperations.ZeroMemory(bytes);
            CryptographicOperations.ZeroMemory(plain.GetBuffer());
        }
    }

    static XDocument ReadLocalExport(string path)
    {
        var protectedPath = path.EndsWith(".dpapi", StringComparison.OrdinalIgnoreCase) ? path : path + ".dpapi";
        if (File.Exists(protectedPath))
        {
            if (!OperatingSystem.IsWindows())
                throw new PlatformNotSupportedException("Protected evidence import requires Windows.");
            var bytes = ProtectedData.Unprotect(File.ReadAllBytes(protectedPath), null, DataProtectionScope.CurrentUser);
            try
            {
                using var buffer = new MemoryStream(bytes, writable: false);
                using var reader = XmlReader.Create(buffer, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit });
                return XDocument.Load(reader);
            }
            finally
            {
                CryptographicOperations.ZeroMemory(bytes);
            }
        }
        using var input = File.OpenText(path);
        using var cleaned = new StringReader(XmlTallyDataSource.StripInvalidXmlCharacters(input.ReadToEnd()));
        using var xml = XmlReader.Create(cleaned, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit });
        return XDocument.Load(xml);
    }

    static async Task<int> PrepareQualificationProfileAsync(string[] args)
    {
        if (args.Length != 3 || Directory.Exists(args[2]))
        {
            Console.Error.WriteLine("Usage: --prepare-qualification-profile <verified-identity.json> <new-profile-dir>");
            return 2;
        }
        var identity = JsonSerializer.Deserialize<CompanyXmlObservation>(await File.ReadAllTextAsync(args[1]));
        if (identity is null || identity.Guid == Guid.Empty || string.IsNullOrWhiteSpace(identity.Company))
            return 2;
        var profile = new SqliteSettingsRepository(Path.Combine(args[2], "agent.db"), new IdentityMetrics());
        await profile.SaveAsync(new ConnectionSettings
        {
            BackendUrl = "http://127.0.0.1:8014",
            CompanyName = identity.Company,
            TallyXmlUrl = "http://127.0.0.1:9000",
            AutoSyncEnabled = false,
            LedgerClaimsPaused = true,
            InvoiceClaimsPaused = true,
        });
        return 0;
    }

    sealed class IdentityMetrics : IFileLogger
    {
        public string LogFilePath => string.Empty;
        public void Info(string message) => Console.Error.WriteLine(message);
        public void Error(string message, Exception? ex = null) => Console.Error.WriteLine(message);
    }

    static async Task<int> QualifyCustomerDeviceAsync(string[] args)
    {
        const string providerOrigin = "http://127.0.0.1:9000";
        const string localBackend = "http://127.0.0.1:8014";
        var backendOrigin = args.Length == 5 ? args[4] : localBackend;
        if (args.Length is not (4 or 5) || backendOrigin is not (localBackend or "https://backendtest.xlapparals.in")
            || Path.GetFileName(Path.GetDirectoryName(Path.GetFullPath(args[1]))) != "actual-master-profile"
            || Path.GetFileName(args[1]) != "agent.db" || (args[3] != "device" && !File.Exists(args[1])))
            return 2;
        try
        {
            var identity = JsonSerializer.Deserialize<CompanyXmlObservation>(await File.ReadAllTextAsync(args[2]))
                ?? throw new InvalidDataException("Missing approved identity.");
            var log = new IdentityMetrics();
            var journal = new SqliteSettingsRepository(args[1], log);
            using var transport = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false });
            var backend = new TallyBackendClient(transport, NullLogger<TallyBackendClient>.Instance);
            var setup = new ConnectorSetup(journal, backend);
            var current = await journal.GetAsync();
            if (args[3] == "device")
            {
                Console.WriteLine(JsonSerializer.Serialize(new { device = setup.DeviceId, paired = current.FleetInstallation is not null }));
                return 0;
            }
            if (args[3] == "pair" && current.FleetInstallation is null)
            {
                Console.InputEncoding = System.Text.Encoding.UTF8;
                var code = (await Console.In.ReadLineAsync() ?? "").TrimStart('\uFEFF');
                current = await setup.PairAsync(backendOrigin, code, default);
            }
            if (current.BackendUrl != backendOrigin || current.PairedCompanyIdentifier != identity.Guid.ToString("D"))
                throw new InvalidDataException("The protected profile belongs to a different qualification scope.");
            if (args[3] is "pair" or "discover")
            {
                var found = await LocalTallyDiscovery.ScanAsync(providerOrigin, identity.Guid, identity.Company);
                var selected = found.Companies.Single(row => row.Id == identity.Guid && row.Name == identity.Company
                    && row.Endpoint == providerOrigin);
                await setup.ConfirmAsync(backendOrigin, selected, default);
                Console.WriteLine("Paired and verified the isolated Tally company through connector discovery.");
                return 0;
            }
            if (args[3] != "sync" || current.TallyCompanyIdentifier != identity.Guid.ToString("D")
                || current.TallyXmlUrl != providerOrigin)
                return 2;
            using var local = XmlTallyDataSource.LocalReadOnlyClient(providerOrigin);
            var xml = new XmlTallyDataSource(local) { QualificationLog = log };
            var service = new TallySyncService(xml, backend, journal, log, xml, actualMasterQualification: true);
            var outcome = await service.SyncNowAsync();
            Console.WriteLine(outcome);
            return outcome.StartsWith("Verified customer and ledger baseline published.", StringComparison.Ordinal) ? 0 : 1;
        }
        catch (HttpRequestException error)
        {
            Console.Error.WriteLine($"Qualification device request failed ({error.StatusCode}).");
            return 1;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"Qualification device operation failed ({error.GetType().Name}).");
            return 1;
        }
    }

    static async Task<int> RunTest(string url, string companyName, int limit, long fromAlterId)
    {
        if (fromAlterId != 0)
        {
            Console.Error.WriteLine("A native voucher cursor requires a qualified bounded provider profile.");
            return 1;
        }
        Console.WriteLine("========================================");
        Console.WriteLine("StockFlow Tally XML Connector Test Tool");
        Console.WriteLine("========================================");
        Console.WriteLine();
        Console.WriteLine($"Gateway URL: {url}");
        Console.WriteLine($"Test Company: {companyName}");
        Console.WriteLine($"Voucher Limit: {limit}");
        Console.WriteLine($"From AlterId: {fromAlterId}");
        Console.WriteLine();

        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme != "http")
        {
            Console.WriteLine("ERROR: Invalid URL. Must be http://host:port");
            return 1;
        }

        using var httpClient = new HttpClient();
        var dataSource = new XmlTallyDataSource(httpClient);
        var cancellationToken = new CancellationTokenSource(TimeSpan.FromSeconds(30)).Token;

        Console.WriteLine("--- Step 1: Connection Test ---");
        var isConnected = await dataSource.TestConnectionAsync(url, cancellationToken);
        Console.WriteLine($"Connection Status: {(isConnected ? "CONNECTED" : "FAILED")}");
        if (!isConnected)
        {
            Console.WriteLine("ERROR: Cannot connect to Tally gateway");
            return 1;
        }

        Console.WriteLine();
        Console.WriteLine("--- Step 2: Get Company Info ---");
        CompanyInfo? companyInfo = null;
        try
        {
            companyInfo = await dataSource.GetCompanyAsync(url, cancellationToken);
            if (companyInfo != null)
            {
                Console.WriteLine($"Company Name: {companyInfo.Name}");
                Console.WriteLine($"Company GUID: {companyInfo.Guid}");
                Console.WriteLine($"Address: {companyInfo.Address}");
                Console.WriteLine($"Phone: {companyInfo.Phone}");
                Console.WriteLine($"Email: {companyInfo.Email}");
                Console.WriteLine($"GSTIN: {companyInfo.Gstin}");
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
            return 1;
        }

        if (companyInfo == null || string.IsNullOrWhiteSpace(companyInfo.Name))
        {
            Console.WriteLine("ERROR: Company info not available from Tally");
            return 1;
        }

        Console.WriteLine();
        Console.WriteLine("--- Step 3: Verify Company Identity ---");
        if (!string.IsNullOrWhiteSpace(companyName) && companyName != "SVCURRENTCOMPANY")
        {
            if (companyInfo.Name.Equals(companyName, StringComparison.OrdinalIgnoreCase))
            {
                Console.WriteLine($"VERIFIED: Expected '{companyName}' matches returned '{companyInfo.Name}'");
            }
            else
            {
                Console.WriteLine("ERROR: Tally company does not match the requested company.");
                return 1;
            }
        }

        Console.WriteLine();
        Console.WriteLine("--- Step 4: Fetch Vouchers ---");
        try
        {
            var vouchers = await dataSource.GetCompleteVouchersVerifiedAsync(url, null, null,
                companyInfo.Name, companyInfo.Guid, cancellationToken);
            Console.WriteLine($"Total vouchers returned: {vouchers.Count}");
            
            if (vouchers.Count == 0)
            {
                Console.WriteLine("No vouchers found in this company.");
            }
            else
            {
                var sample = vouchers.Count > limit ? vouchers[limit - 1] : vouchers[^1];
                DisplayVoucher(sample);
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR: {ex.Message}");
            return 1;
        }

        Console.WriteLine();
        Console.WriteLine("========================================");
        Console.WriteLine("Test completed successfully.");
        Console.WriteLine("========================================");

        return 0;
    }

    static void DisplayVoucher(Voucher v)
    {
        Console.WriteLine();
        Console.WriteLine($"  Voucher Number: {v.VoucherNumber}");
        Console.WriteLine($"  Date: {v.Date:yyyy-MM-dd}");
        Console.WriteLine($"  Type: {v.VoucherType}");
        Console.WriteLine($"  AlterId: {v.AlterId}");
        Console.WriteLine($"  ExternalId: {v.ExternalId}");
        Console.WriteLine($"  Cancelled: {v.IsCancelled}");
        Console.WriteLine($"  Party Ledger: {v.PartyLedgerName}");
        Console.WriteLine($"  Reference: {v.ReferenceNumber}");
        Console.WriteLine($"  Narration: {v.Narration}");
        Console.WriteLine();
        Console.WriteLine($"  Ledger Entries ({v.LedgerEntries.Count}):");
        
        foreach (var entry in v.LedgerEntries)
        {
            Console.WriteLine($"    - {entry.LedgerName}: {entry.Amount} (Deemed Pos: {entry.IsDeemedPositive})");
            if (!string.IsNullOrEmpty(entry.BillName))
            {
                Console.WriteLine($"      Bill: {entry.BillName} ({entry.BillCreditPeriod} days, Due: {entry.DueDate:yyyy-MM-dd})");
            }
            Console.WriteLine($"      Bill Allocations ({entry.BillAllocations.Count}):");
            foreach (var alloc in entry.BillAllocations)
            {
                Console.WriteLine($"        * {alloc.BillName}: {alloc.Amount} ({alloc.BillType})");
            }
        }
        
        var totalEntries = v.LedgerEntries.Sum(e => e.Amount);
        var totalAllocs = v.LedgerEntries.Sum(e => e.BillAllocations.Sum(a => a.Amount));
        Console.WriteLine();
        Console.WriteLine($"  Totals: Ledger Entries Sum = {totalEntries}, Bill Allocations Sum = {totalAllocs}");
    }

}

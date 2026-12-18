using System.Net;
using System.Net.Security;
using System.Runtime.Versioning;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;
using Org.BouncyCastle.Pkcs;
using Org.BouncyCastle.Security;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Logging;
using StockFlowTallyAgent.Infrastructure.Sync;

[SupportedOSPlatform("windows")]
internal static class ProtectedFinancialVerifier
{
    private sealed record Configuration(string Origin, string? CertificateSha256, string Profile, string Key,
        string? EvidenceDirectory, Guid Company, Guid Epoch, string? Sid);

    public static async Task<int> RunAsync(string path, string mode)
    {
        var provision = mode == "--provision-financial-verifier";
        var preflight = mode is "--check-financial-verifier-destination" or "--check-financial-verifier-drain";
        using var identity = WindowsIdentity.GetCurrent();
        if (!new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator))
            throw new UnauthorizedAccessException("Run the protected verifier with its machine elevation boundary.");
        RequireProtected(Path.GetDirectoryName(Path.GetFullPath(path))!, allowRead: false, directory: true);
        RequireProtected(path, allowRead: false);
        var config = JsonSerializer.Deserialize<Configuration>(await File.ReadAllTextAsync(path))
            ?? throw new InvalidDataException("The protected verifier configuration is unavailable.");
        if (!provision && config.Sid is not null && identity.User?.Value != config.Sid)
            throw new UnauthorizedAccessException("The verifier must run under the Windows account enrolled during setup.");
        if (ConnectorBackendOrigin.HttpsOrigin(config.Origin) != config.Origin
            || !Uri.TryCreate(config.Origin, UriKind.Absolute, out var origin)
            || !string.IsNullOrEmpty(config.CertificateSha256) && (!origin.IsLoopback
                || config.CertificateSha256.Length != 64 || !config.CertificateSha256.All(Uri.IsHexDigit)))
            throw new InvalidDataException("The machine verifier requires an approved HTTPS origin.");
        if (preflight)
        {
            await CheckTransitionAsync(config, outgoing: mode == "--check-financial-verifier-drain");
            return 0;
        }
        RequireProtected(Path.GetDirectoryName(Path.GetFullPath(config.Key))!, allowRead: false, directory: true);
        if (provision && !File.Exists(config.Key))
        {
            var generated = new Ed25519PrivateKeyParameters(new SecureRandom());
            var temporaryKey = config.Key + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                await File.WriteAllBytesAsync(temporaryKey, PrivateKeyInfoFactory.CreatePrivateKeyInfo(generated).GetDerEncoded());
                File.Move(temporaryKey, config.Key);
            }
            finally { File.Delete(temporaryKey); }
        }
        RequireProtected(config.Key, allowRead: false);
        var keyBytes = await File.ReadAllBytesAsync(config.Key);
        Ed25519PrivateKeyParameters key;
        try
        {
            if (keyBytes.AsSpan().StartsWith("-----BEGIN PRIVATE KEY-----"u8))
            {
                string pem = Encoding.ASCII.GetString(keyBytes);
                var parsed = PemEncoding.Find(pem);
                var der = Convert.FromBase64String(pem[parsed.Base64Data]);
                try { key = (Ed25519PrivateKeyParameters)PrivateKeyFactory.CreateKey(der); }
                finally { CryptographicOperations.ZeroMemory(der); }
            }
            else key = (Ed25519PrivateKeyParameters)PrivateKeyFactory.CreateKey(keyBytes);
        }
        finally { CryptographicOperations.ZeroMemory(keyBytes); }
        var publicKey = Convert.ToHexString(key.GeneratePublicKey().GetEncoded()).ToLowerInvariant();
        if (provision)
        {
            var health = RandomNumberGenerator.GetBytes(32);
            var verifier = new Ed25519Signer();
            verifier.Init(false, key.GeneratePublicKey());
            verifier.BlockUpdate(health);
            if (!verifier.VerifySignature(Sign(key, health)))
                throw new InvalidDataException("The protected signing key did not pass its self-check.");
            Console.WriteLine(publicKey);
            return 0;
        }
        var expectedOrigin = config.Origin;
        using var client = BackendClient(config);
        using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(4));
        var ct = deadline.Token;
        var log = new FileLogger(Path.Combine(Path.GetDirectoryName(config.Key)!, "verifier.log"));
        var profile = Path.IsPathFullyQualified(config.Profile) ? config.Profile : Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), config.Profile);
        if (!File.Exists(profile))
            return 0;
        var settings = await SqliteSettingsRepository.ReadVerifierProfileAsync(profile, ct);
        if (settings.BackendUrl.TrimEnd('/') != expectedOrigin)
            throw new UnauthorizedAccessException("The verifier enrollment uses a different origin.");
        if (settings.FleetInstallation is null || settings.PreparationOnly) return 0;
        var backend = new TallyBackendClient(client, NullLogger<TallyBackendClient>.Instance);
        var pinned = await backend.PinWorkspaceAsync(settings, ct);
        if (await CheckReplacementAsync(backend, pinned, profile, config, log, Signed, ct))
            return 0;
        JsonElement work;
        try { work = await backend.FleetAsync(pinned, new { action = "routine_finance_basis" }, ct); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Forbidden)
        {
            var registration = await backend.FleetAsync(pinned, new { action = "routine_finance_registration" }, ct);
            if (registration.GetProperty("registered_key").GetString() != publicKey)
            {
                var statement = registration.GetProperty("statement");
                var scope = statement.GetProperty("scope");
                var company = scope.GetProperty("company_guid").GetGuid();
                if (!ConnectorSetup.IsApprovedCompany(pinned, company)
                    || config.Company != Guid.Empty && company != config.Company)
                    throw new UnauthorizedAccessException("The registration belongs to a different company.");
                await backend.FleetAsync(pinned, new { action = "routine_finance_register", public_key = publicKey,
                    signature = Signed(statement) }, ct);
            }
            return 0;
        }
        var basis = work.GetProperty("basis").Deserialize<LiveFinancialBasis>()
            ?? throw new InvalidDataException("The assigned financial checkpoint is unavailable.");
        if (!ConnectorSetup.IsApprovedCompany(pinned, basis.Company)
            || config.Company != Guid.Empty && basis.Company != config.Company
            || config.Epoch != Guid.Empty && basis.Epoch != config.Epoch)
            throw new UnauthorizedAccessException("The assigned company is outside the verifier's protected scope.");
        var endpoint = work.GetProperty("endpoint").GetString()!;
        var runtime = work.GetProperty("runtime");
        using var transport = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var source = new XmlTallyDataSource(transport) { QualificationLog = log };
        var evidence = await LiveFinancialVerification.CaptureAsync(source, endpoint, work.GetProperty("company").GetString()!,
            new CustomerRefreshRuntime(runtime.GetProperty("data_directory").GetString()!, runtime.GetProperty("provider_version").GetString()!),
            basis, ct);
        var intent = work.GetProperty("intent");
        var connection = work.GetProperty("connection").GetInt64();
        var payload = JsonSerializer.SerializeToElement(new
        {
            authority = work.GetProperty("authority").GetInt64(),
            connection,
            request = intent.GetProperty("request").GetInt64(),
            nonce = intent.GetProperty("nonce").GetString(),
            observation = evidence,
            voucher_types = basis.VoucherTypes
        });
        var signed = new { payload, signature = Signed(payload) };
        if (string.IsNullOrEmpty(config.EvidenceDirectory))
        {
            await backend.FleetAsync(pinned, new { action = "routine_finance_submit", envelope = signed }, ct);
            log.Info($"Live verifier request {intent.GetProperty("request").GetInt64()} delivered {evidence.Vouchers.Count} voucher changes over HTTPS.");
            return 0;
        }
        RequireProtected(config.EvidenceDirectory, allowRead: true, directory: true);
        var output = Path.Combine(config.EvidenceDirectory, $"{connection}-{basis.Publication:D}.json");
        var temporary = output + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            var envelope = JsonSerializer.SerializeToUtf8Bytes(signed);
            if (envelope.Length > 2 * 1024 * 1024)
                throw new InvalidDataException("The signed financial observation exceeds its bounded envelope.");
            await using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                await file.WriteAsync(envelope, ct);
                file.Flush(flushToDisk: true);
            }
            File.Move(temporary, output, overwrite: true);
        }
        finally { File.Delete(temporary); }
        log.Info($"Live verifier request {intent.GetProperty("request").GetInt64()} witnessed {evidence.Vouchers.Count} voucher changes.");
        return 0;

        string Signed(JsonElement value, string contract = "TALLY_XML_MOVEMENT_DELTA_V1") => Convert.ToHexString(Sign(key,
            Encoding.ASCII.GetBytes($"stockflow:{contract}:" + MasterCaptureSync.Hash(value)))).ToLowerInvariant();
    }

    private static HttpClient BackendClient(Configuration config)
    {
        if (string.IsNullOrEmpty(config.CertificateSha256))
            return new HttpClient(BackendHttpTransport.Create()) { Timeout = TimeSpan.FromSeconds(45) };

        var handler = new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false, UseCookies = false };
        var pin = Convert.FromHexString(config.CertificateSha256);
        handler.ServerCertificateCustomValidationCallback = (request, certificate, chain, errors) =>
            request.RequestUri?.GetLeftPart(UriPartial.Authority) == config.Origin && certificate is not null
            && CryptographicOperations.FixedTimeEquals(certificate.GetCertHash(HashAlgorithmName.SHA256), pin)
            && certificate.NotBefore.ToUniversalTime() <= DateTime.UtcNow && certificate.NotAfter.ToUniversalTime() > DateTime.UtcNow
            && (errors == SslPolicyErrors.None || (errors == SslPolicyErrors.RemoteCertificateChainErrors
                && chain?.ChainStatus.All(status => status.Status == System.Security.Cryptography.X509Certificates.X509ChainStatusFlags.UntrustedRoot) == true));
        return new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(45) };
    }

    private static async Task CheckTransitionAsync(Configuration config, bool outgoing)
    {
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        var ct = deadline.Token;
        using var client = BackendClient(config);
        await ConnectorBackendOrigin.VerifyAsync(client, config.Origin, ct);
        var profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), config.Profile);
        var settings = await SqliteSettingsRepository.ReadVerifierProfileAsync(profile, ct, requireIdleJournal: true,
            readParkedEnrollmentForDrain: outgoing);
        if (ConnectorBackendOrigin.HttpsOrigin(settings.BackendUrl) != config.Origin || settings.SignedOut
            || !ConnectorSetup.HasConfirmedPairedCompany(settings)
            || !Guid.TryParse(settings.FleetInstallation, out var installation) || installation == Guid.Empty
            || string.IsNullOrWhiteSpace(settings.FleetSecret))
            throw new UnauthorizedAccessException("Sign in to the selected backend and verify its enrolled Tally company first.");
        var backend = new TallyBackendClient(client, NullLogger<TallyBackendClient>.Instance);
        var pinned = await backend.PinWorkspaceAsync(settings, ct, refresh: true);
        var state = await backend.FleetAsync(pinned, new { action = "status" }, ct);
        var scope = state.GetProperty("scope");
        var company = scope.GetProperty("company_guid").GetGuid();
        var workspace = FormattableString.Invariant(
            $"""{scope.GetProperty("brand").GetInt64()}:dataset:{scope.GetProperty("dataset").GetInt64()}@{scope.GetProperty("revision").GetInt64()}""");
        var installations = state.GetProperty("installations").EnumerateArray().ToArray();
        if (!pinned.OperationalCompany || !pinned.ManagedFleet || pinned.CommercialWorkspace != workspace
            || !ConnectorSetup.IsApprovedCompany(pinned, company) || config.Company != Guid.Empty && config.Company != company
            || !installations.Any(row => row.GetProperty("id").GetGuid() == installation && row.GetProperty("enrolled").GetBoolean())
            || installations.Any(row => row.GetProperty("active_window").GetBoolean())
            || pinned.InstalledOptionalRequested || pinned.InstalledOptionalObservationRequested
            || pinned.InterruptedOptionalObservation || pinned.InvoiceSetupCheckWaiting)
            throw new UnauthorizedAccessException("The enrolled workspace does not match or still has active provider or invoice work.");
        if (outgoing)
        {
            if (state.GetProperty("state").GetString() != "DRAINED")
                throw new UnauthorizedAccessException("Positively drain the outgoing backend's connector fleet before changing the verifier.");
            return;
        }
        if (pinned.RegisteredCompanyName is not { Length: > 0 } name || pinned.ManualDesktopRefresh is not { } runtime
            || TallySyncService.ResolveXmlUrl(pinned) is not { } endpoint)
            throw new UnauthorizedAccessException("Verify the destination company's exact provider runtime through the existing enrollment.");
        var local = new Uri(endpoint);
        var listener = TallyRuntimeDirectory.ReadListener(local);
        TallyRuntimeDirectory.Verify(local, runtime.DataDirectory, listener);
        using var tally = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var source = new XmlTallyDataSource(tally);
        var companies = await source.DiscoverCompaniesAsync(endpoint, ct);
        if (companies.Count != 1 || companies[0].Company != name || companies[0].Guid != company)
            throw new AmbiguousTallyCompanyException();
        if (pinned.SuccessorRuntime is { } successor)
            await source.ObserveSuccessorAsync(endpoint, name, company, successor, ct);
        else
        {
            var observed = await source.ObserveInitialFinancialBooksAsync(endpoint, name, company, ct);
            if (observed.CompanyNumber != Path.GetFileName(runtime.DataDirectory) || observed.StartingFrom is null)
                throw new UnauthorizedAccessException("Tally did not verify the destination's numbered directory and fiscal dates.");
        }
        TallyRuntimeDirectory.Verify(local, runtime.DataDirectory, listener);
    }

    private static async Task<bool> CheckReplacementAsync(TallyBackendClient backend, ConnectionSettings pinned,
        string profile, Configuration config, IFileLogger log, Func<JsonElement, string, string> sign, CancellationToken ct)
    {
        if (pinned.ManualDesktopRefresh is not { } approved || !pinned.OperationalCompany || pinned.FleetPause is not null
            || !Uri.TryCreate(TallySyncService.ResolveXmlUrl(pinned), UriKind.Absolute, out var endpoint))
            return false;
        TallyRuntimeDirectory.Listener listener;
        try { listener = TallyRuntimeDirectory.ReadListener(endpoint); }
        catch (InvalidOperationException) { return false; }
        if (listener.Version == approved.ProviderVersion && approved.ExecutableSha256 is null)
            return false;
        var fingerprint = TallyRuntimeDirectory.Fingerprint(endpoint, listener);
        if (listener.Version == approved.ProviderVersion && fingerprint == approved.ExecutableSha256)
            return true;

        var journal = new SqliteSettingsRepository(profile, log);
        using var exclusion = journal.TryEnterFleetWorker();
        if (exclusion is null || XmlTallyDataSource.IsProviderHeld(endpoint.AbsoluteUri)
            || journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(pinned)) is not null
            || journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(pinned)) is not null)
            return true;
        TallyRuntimeDirectory.Verify(endpoint, approved.DataDirectory, listener);
        JsonElement work;
        try
        {
            work = await backend.FleetAsync(pinned, new { action = "provider_compatibility_prepare",
                runtime = new { provider_version = listener.Version, executable_sha256 = fingerprint } }, ct);
        }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Forbidden)
        {
            log.Info("Changed-release master synchronization needs a current reviewed protected verifier and an idle company.");
            return false;
        }
        if (work.TryGetProperty("ready", out var ready) && ready.GetBoolean()
            || work.TryGetProperty("pending", out var pending) && pending.GetBoolean()) return true;
        var statement = work.GetProperty("statement");
        var scope = statement.GetProperty("scope");
        const string contract = "TALLY_XML_MASTER_CONTINUITY_V1";
        var company = scope.GetProperty("company_guid").GetGuid();
        var epoch = scope.GetProperty("epoch").GetGuid();
        var name = scope.GetProperty("company").GetString()!;
        var requestedRuntime = statement.GetProperty("runtime");
        if (!ConnectorSetup.IsApprovedCompany(pinned, company) || config.Company != Guid.Empty && company != config.Company
            || config.Epoch != Guid.Empty && epoch != config.Epoch
            || name != pinned.RegisteredCompanyName || scope.GetProperty("contract").GetString() != contract
            || scope.GetProperty("installation").GetString() != pinned.FleetInstallation
            || requestedRuntime.GetProperty("provider_version").GetString() != listener.Version
            || requestedRuntime.GetProperty("executable_sha256").GetString() != fingerprint
            || scope.GetProperty("data_directory").GetString() != approved.DataDirectory
            || !Uri.TryCreate(scope.GetProperty("endpoint").GetString(), UriKind.Absolute, out var expected)
            || expected is not { Scheme: "http", Host: "127.0.0.1" or "[::1]", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" }
            || endpoint.Port != expected.Port)
            throw new UnauthorizedAccessException("The compatibility challenge belongs to a different enrolled source.");

        endpoint = expected;
        using var transport = XmlTallyDataSource.LocalReadOnlyClient(endpoint.AbsoluteUri);
        var source = new XmlTallyDataSource(transport) { QualificationLog = log };
        void Verify() => TallyRuntimeDirectory.Verify(endpoint, approved.DataDirectory, listener);
        var observation = await source.ObserveProviderCompatibilityAsync(endpoint.AbsoluteUri, name, company,
            approved.DataDirectory, pinned.SuccessorRuntime?.BooksFrom, pinned.SuccessorRuntime?.StartingFrom, Verify, ct);
        var replacement = new CustomerRefreshRuntime(approved.DataDirectory, listener.Version, fingerprint);
        var masters = await source.ReadInitialMastersAsync(endpoint.AbsoluteUri, name, company,
            epoch, replacement, ct, expectedListener: listener);
        Verify();
        var fingerprints = masters.Capture.Components.ToDictionary(entry => entry.Key, entry => new
        {
            count = entry.Value.RecordCount,
            digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(entry.Value.SourcePages
                .SelectMany(page => page.Records).ToDictionary(row => row.GetProperty("identity").GetString()!,
                    MasterCaptureSync.Hash, StringComparer.Ordinal))),
        });
        var payload = JsonSerializer.SerializeToElement(new
        {
            statement,
            identity = new { number = observation.Company.CompanyNumber, books_from = observation.Company.BooksFrom,
                starting_from = observation.Company.StartingFrom, currency = observation.Company.CurrencyCode },
            catalog = masters.Evidence,
            fingerprints,
        });
        await backend.FleetAsync(pinned, new { action = "provider_compatibility_submit",
            envelope = new { payload, signature = sign(payload, contract) } }, ct);
        log.Info($"TallyPrime {listener.Version} verified unchanged installed masters for the enrolled source. Financial and invoice qualification were unchanged.");
        return true;
    }

    private static byte[] Sign(Ed25519PrivateKeyParameters key, byte[] message)
    {
        var signer = new Ed25519Signer();
        signer.Init(true, key);
        signer.BlockUpdate(message);
        return signer.GenerateSignature();
    }

    private static void RequireProtected(string path, bool allowRead, bool directory = false)
    {
        if (!Path.IsPathFullyQualified(path) || new Uri(path).IsUnc)
            throw new UnauthorizedAccessException("The verifier's private paths must be local and absolute.");
        var file = directory ? (FileSystemInfo)new DirectoryInfo(path) : new FileInfo(path);
        for (var item = file; item is not null; item = item is DirectoryInfo dir ? dir.Parent : ((FileInfo)item).Directory)
            if (!item.Exists || item.Attributes.HasFlag(FileAttributes.ReparsePoint))
                throw new UnauthorizedAccessException("The verifier's private paths cannot be redirected.");
        FileSystemSecurity acl = directory ? ((DirectoryInfo)file).GetAccessControl() : ((FileInfo)file).GetAccessControl();
        static bool Privileged(IdentityReference sid) => sid.Value is "S-1-5-18" or "S-1-5-32-544";
        const FileSystemRights writing = FileSystemRights.Write | FileSystemRights.Delete | FileSystemRights.DeleteSubdirectoriesAndFiles
            | FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership;
        if (!Privileged(acl.GetOwner(typeof(SecurityIdentifier))!)
            || acl.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>()
                .Any(rule => rule.AccessControlType == AccessControlType.Allow && !Privileged(rule.IdentityReference)
                    && (!allowRead || (rule.FileSystemRights & writing) != 0)))
            throw new UnauthorizedAccessException("Only the protected verifier may control its configuration, key and output.");
    }
}

using System.Text.RegularExpressions;
using System.Text.Json;
using System.Xml.Linq;
using Microsoft.Extensions.Logging;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public class TallySyncService
{
    private const int BatchSize = 500;

    private readonly ITallyDataSource _dataSource;
    private readonly ITallySyncClient _client;
    private readonly ISettingsRepository _settings;
    private readonly IFileLogger _logger;
    private readonly XmlTallyDataSource? _xmlDataSource;
    private readonly bool _actualMasterQualification;
    private sealed record PreparationFolder(string Backend, string? Enrollment, string? Company, string? Endpoint, string? Directory);
    private sealed record PreparationFolderHold(PreparationFolder Folder, string State, string Message, DateTimeOffset RetryAfter);
    private PreparationFolderHold? _preparationFolderHold;
    private (string Scope, VoucherBrowseCache Cache)? _voucherBrowseCache;
    private readonly HashSet<(string Origin, string Workspace, Guid Company, Guid Epoch)> _deferredFinance = new();
    internal Func<string, HttpClient> ApprovedXmlClient { get; init; } = XmlTallyDataSource.LocalReadOnlyClient;
    internal Func<Uri, string?, string?, CustomerRefreshRuntime> ReadInitialRuntime { get; init; } =
        TallyRuntimeDirectory.ReadConfiguredCompany;
    public bool UsesSyntheticMasterSource => _dataSource is ISyntheticMasterSource;
    public bool UsesSyntheticAccountingSource => _dataSource is ISyntheticAccountingSource;
    public bool UsesApprovedXmlMaster(ConnectionSettings settings) => _actualMasterQualification || settings.ApprovedXmlMaster;

    public static bool CanReadQueuedCustomers(ConnectionSettings settings) =>
        CanReadApprovedRuntime(settings, settings.QueuedCustomerRefresh);

    public static bool CanReadScheduledMasters(ConnectionSettings settings) =>
        settings.ScheduledMasterRefreshDue && CanReadApprovedRuntime(settings, settings.ManualDesktopRefresh);

    private static bool CanReadApprovedRuntime(ConnectionSettings settings, CustomerRefreshRuntime? runtime)
    {
        if (runtime is null
            || !Uri.TryCreate(ResolveXmlUrl(settings), UriKind.Absolute, out var endpoint)
            || IsProviderHeld(settings))
            return false;
        try
        {
            TallyRuntimeDirectory.Verify(endpoint, runtime);
            return true;
        }
        catch (Exception error) when (error is InvalidOperationException or IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    private sealed record CompatibilityScope(string Origin, string Workspace, string Installation,
        Guid Company, string Name, Uri Endpoint, CustomerRefreshRuntime Approved, TallySuccessorRuntime? Successor);
    public sealed record ProviderCompatibilityStatus(string State, string Message, bool CanReadMasters = false);

    private sealed record CompatibilityResult(CompatibilityScope Scope, TallyRuntimeDirectory.Listener Listener,
        DateTimeOffset RetryAfter, ProviderCompatibilityStatus Status);

    private CompatibilityResult? _compatibility;

    // Called on the existing desktop poll and dashboard refresh. It uses the
    // existing protected provider lock and never enters an admitted work window.
    public async Task<ProviderCompatibilityStatus?> CheckProviderCompatibilityAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        if (!OperatingSystem.IsWindows() || !settings.OperationalCompany || settings.PreparationOnly
            || settings.FleetPause is not null || settings.CommercialWorkspace is not { } workspace
            || settings.FleetInstallation is not { } installation || settings.ManualDesktopRefresh is not { } approved
            || !ConnectorSetup.HasConfirmedPairedCompany(settings)
            || !Guid.TryParse(settings.TallyCompanyIdentifier, out var company)
            || settings.CompanyName is not { Length: > 0 } name || settings.RegisteredCompanyName != name
            || !Uri.TryCreate(ResolveXmlUrl(settings), UriKind.Absolute, out var endpoint)
            || _settings is not SqliteSettingsRepository journal)
            return null;
        if (IsProviderHeld(settings))
            return new("Action required", XmlTallyDataSource.ProviderHeldMessage);

        var scope = new CompatibilityScope(settings.BackendUrl, workspace, installation, company, name, endpoint,
            approved, settings.SuccessorRuntime);
        TallyRuntimeDirectory.Listener listener;
        try { listener = await Task.Run(() => TallyRuntimeDirectory.ReadListener(endpoint), ct); }
        catch (Exception error) when (CompatibilityUnavailable(error, ct))
        {
            _compatibility = null;
            return new("Action required", "Open the enrolled Tally company and verify its local XML listener.");
        }

        // Historical enrollment records still pin version-specific capabilities.
        // Keep all existing execution and publication fences authoritative.
        if (listener.Version == approved.ProviderVersion)
        {
            if (approved.ExecutableSha256 is not null)
            {
                if (!CanReadApprovedRuntime(settings, approved))
                    return new("Action required", $"TallyPrime {listener.Version} · Verify the current executable and exact enrolled company again.");
                return new("Partially ready", $"TallyPrime {listener.Version} · Master synchronization verified. "
                    + "Financial synchronization and invoice execution need their separate provider evidence.", CanReadMasters: true);
            }
            _compatibility = null;
            return null;
        }
        if (_compatibility is { } cached && cached.Scope == scope && cached.Listener == listener
            && cached.RetryAfter > DateTimeOffset.UtcNow)
            return cached.Status;

        using var providerLock = journal.TryEnterFleetWorker();
        if (providerLock is null)
            return new("Verifying", $"TallyPrime {listener.Version} · Compatibility checks are waiting for the current provider work.");
        if (journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(settings)) is not null
            || journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings)) is not null)
            return new("Action required", $"TallyPrime {listener.Version} · Resolve the existing Tally transaction before rechecking compatibility.");

        ProviderCompatibilityStatus status;
        var retryAfter = DateTimeOffset.MaxValue;
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
            deadline.CancelAfter(TimeSpan.FromSeconds(18));
            using var client = XmlTallyDataSource.LocalReadOnlyClient(endpoint.AbsoluteUri);
            var evidence = await new XmlTallyDataSource(client).ObserveProviderCompatibilityAsync(endpoint.AbsoluteUri,
                name, company, approved.DataDirectory, scope.Successor?.BooksFrom, scope.Successor?.StartingFrom,
                () => TallyRuntimeDirectory.Verify(endpoint, approved.DataDirectory, listener), deadline.Token);
            status = new("Partially ready", $"TallyPrime {listener.Version} · Last compatibility check verified company identity, "
                + $"HTTP XML and ledger statistics. Synchronization and invoice execution still require their enrolled provider evidence ({approved.ProviderVersion}).");
            _logger.Info($"Tally compatibility observation: release={listener.Version} listener={listener.ProcessId} "
                + $"company={company:D} installation={installation} workspace={workspace} "
                + $"books={evidence.Company.BooksFrom:yyyy-MM-dd} "
                + $"fiscal={evidence.Company.StartingFrom:yyyy-MM-dd} currency={evidence.Company.CurrencyCode} "
                + $"groups={evidence.Groups} ledgers={evidence.Ledgers} voucherTypes={evidence.VoucherTypes} "
                + $"elapsedMs={evidence.ElapsedMilliseconds}");
        }
        catch (Exception error) when (CompatibilityUnavailable(error, ct))
        {
            retryAfter = DateTimeOffset.UtcNow.AddMinutes(5);
            status = new("Action required", $"TallyPrime {listener.Version} · The local read checks could not verify the approved company. "
                + "Keep only that company open in Tally and check the connector history.");
            _logger.Info($"Tally compatibility verification stopped ({error.GetType().Name}): {error.Message}");
        }
        _compatibility = new CompatibilityResult(scope, listener, retryAfter, status);
        if (IsProviderHeld(settings))
            return new("Action required", XmlTallyDataSource.ProviderHeldMessage);
        return status;
    }

    private static bool CompatibilityUnavailable(Exception error, CancellationToken caller) =>
        !caller.IsCancellationRequested && error is (InvalidDataException or InvalidOperationException or IOException
            or UnauthorizedAccessException or HttpRequestException or OperationCanceledException
            or System.ComponentModel.Win32Exception or ArgumentException or CompanyMismatchException or CompanyNotFoundException);

    public TallySyncService(
        ITallyDataSource dataSource,
        ITallySyncClient client,
        ISettingsRepository settings,
        IFileLogger logger,
        XmlTallyDataSource? xmlDataSource = null,
        bool actualMasterQualification = false)
    {
        _dataSource = dataSource;
        _client = client;
        _settings = settings;
        _logger = logger;
        _xmlDataSource = xmlDataSource;
        _actualMasterQualification = actualMasterQualification;
    }

    public async Task<string[]> ReadSyncStatusAsync(ConnectionSettings settings, CancellationToken ct = default) =>
        (await ReadSyncOverviewAsync(settings, ct)).Evidence;

    public async Task<(string[] Evidence, int? LedgerCount, DateTimeOffset? LastSync, string? RequestState, bool InitialFinancialPending)>
        ReadSyncOverviewAsync(ConnectionSettings settings, CancellationToken ct = default) =>
        _client is TallyBackendClient backend && !settings.PreparationOnly && !string.IsNullOrEmpty(settings.AuthToken)
            ? await backend.ReadSyncOverviewAsync(settings, ct) : ([], null, null, null, false);

    // ODBC's async APIs can execute synchronously. Keep the entire pipeline
    // off the caller's UI thread, including extraction and CPU-heavy mapping.
    public async Task<string> SyncNowAsync(CancellationToken ct = default, IProgress<SyncProgress>? progress = null)
    {
        if (_client is not TallyBackendClient backend)
            return await Task.Run(() => SyncCoreAsync(null, ct, progress), ct);
        var current = await _settings.GetAsync(ct);
        if (current.PreparationOnly && current.FleetInstallation is not null)
            current = await backend.PinWorkspaceAsync(current, ct);
        if (current.PreparationOnly)
            return await ProcessPreparedMastersAsync(current, manual: true, ct, progress)
                ?? "A ledger sync is running or the previous read needs recovery. Check the sync status.";
        var settings = await backend.PinWorkspaceAsync(current, ct);
        if (!settings.OperationalCompany)
            return "Select the active Tally company in Setup before syncing.";
        if (current.PairedCompanyIdentifier is not null && !UsesApprovedXmlMaster(settings) && settings.FleetPause is null)
            return "Manual publication requires an approved read-only provider profile.";
        if (_actualMasterQualification && !settings.ManagedFleet)
            return "An approved, enrolled local workspace is required for qualification.";
        if (IsProviderHeld(settings))
            return XmlTallyDataSource.ProviderHeldMessage;
        if (!await RecoverInterruptedRegularizationAsync(settings, ct))
            return IsProviderHeld(settings) ? XmlTallyDataSource.ProviderHeldMessage
                : "The previous invoice check is still finishing. Try Sync Now again.";
        var requestFromDesktop = settings.FleetPause is null && settings.ManualDesktopRefresh is not null;
        if (requestFromDesktop && !CanReadApprovedRuntime(settings, settings.ManualDesktopRefresh))
            return "Open the approved isolated company in Tally before starting a sync.";
        async Task QueueDesktopRefreshAsync(CancellationToken token)
        {
            await backend.FleetAsync(settings, new { action = "queue_actual_master" }, token);
            settings.QueuedCustomerRefresh = settings.ManualDesktopRefresh;
        }
        return await new FleetWorker(backend, _settings).RunAsync(settings, scoped => ProcessRefreshAsync(scoped, ct, progress),
            ct: ct, recoverSyntheticMaster: UsesSyntheticMasterSource, recoverSyntheticAccounting: UsesSyntheticAccountingSource,
            recoverActualMaster: UsesApprovedXmlMaster(settings), beforeOpen: requestFromDesktop ? QueueDesktopRefreshAsync : null)
            ?? "No refresh is queued. Request a sync in the XL Apparals app.";
    }

    private const string ReviewPreparedCompany = "Waiting for initial import authorization. If this persists, check the device enrollment in Tally Integration.";
    private const string ReviewGstRegistration = "Check this company's GST registration in TallyPrime (F11). " +
        "Save the correct GST setup and keep the connector open. The import retries automatically.";

    private static PreparationFolder PreparedFolder(ConnectionSettings settings) =>
        new(settings.BackendUrl, settings.FleetInstallation, settings.PairedCompanyIdentifier ?? settings.TallyCompanyIdentifier,
            settings.TallyXmlUrl, settings.InitialCompanyDirectory);

    public string? PreparedCompanyFolderProblem(ConnectionSettings settings) =>
        _preparationFolderHold is { } hold && hold.Folder == PreparedFolder(settings)
            ? hold.Message : null;

    private bool WaitForFolderRetry(ConnectionSettings settings) =>
        _preparationFolderHold is { } hold && hold.RetryAfter > DateTimeOffset.UtcNow && hold.Folder == PreparedFolder(settings);

    public async Task<(bool CanSync, string State, string Message)> ReadPreparedSyncReadinessAsync(
        ConnectionSettings settings, CancellationToken ct = default)
    {
        if (!settings.PreparationOnly || _client is not TallyBackendClient backend)
            return (false, "Setup needed", "Open Setup to check the connected company.");
        if (IsProviderHeld(settings))
            return (false, "Action required", XmlTallyDataSource.ProviderHeldMessage);
        if (_preparationFolderHold is { } hold && hold.Folder == PreparedFolder(settings) && hold.RetryAfter > DateTimeOffset.UtcNow)
            return (false, hold.State, hold.Message);
        try
        {
            var status = await backend.PreparedMastersAsync(settings, new
            {
                action = "status",
                enrollment_device = settings.FleetInstallation is null
                    ? (_settings as SqliteSettingsRepository)?.GetAccountingInstallation() : null
            }, ct);
            if (status.TryGetProperty("initial_problem", out var problem) && problem.ValueKind == JsonValueKind.Object
                && problem.TryGetProperty("code", out var code) && code.GetString() == XmlTallyDataSource.GstRegistrationIncomplete)
                return (false, "GST setup needs attention", ReviewGstRegistration);
            if (status.GetProperty("enabled").GetBoolean() && status.TryGetProperty("initial_automatic", out var automatic)
                && automatic.ValueKind == JsonValueKind.True)
                return (true, "Initial synchronization", "The connector checks the open company folder and starts the import automatically.");
            return status.GetProperty("enabled").GetBoolean()
                ? (true, "Initial synchronization required", "The read-only ledger import is approved. Choose Sync now to start.")
                : (false, "Verification pending", ReviewPreparedCompany);
        }
        catch (PreparedMasterVerificationPendingException)
        {
            return (false, "Verification pending", ReviewPreparedCompany);
        }
        catch (HttpRequestException ex) when (ex.StatusCode is System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden)
        {
            return (false, "Action required", "Check this device’s enrollment and workspace access in Tally Integration, then refresh status.");
        }
        catch (HttpRequestException ex) when (ex.HttpRequestError == HttpRequestError.SecureConnectionError)
        {
            return (false, "Action required", "XL Apparals could not verify the backend’s HTTPS certificate. Check the connector build.");
        }
        catch (Exception ex) when (!ct.IsCancellationRequested && ex is HttpRequestException or OperationCanceledException)
        {
            return (false, "Backend unavailable", "Check the XL Apparals connection, then refresh status.");
        }
    }

    public async Task<string?> ProcessPreparedMastersAsync(ConnectionSettings settings, bool manual,
        CancellationToken ct = default, IProgress<SyncProgress>? progress = null)
    {
        if (!settings.PreparationOnly || _client is not TallyBackendClient backend
            || _settings is not SqliteSettingsRepository journal)
            return null;
        if (IsProviderHeld(settings))
            return manual ? XmlTallyDataSource.ProviderHeldMessage : null;
        if (!manual && WaitForFolderRetry(settings))
            return null;
        using var held = journal.TryEnterFleetWorker();
        if (held is null) return null;
        JsonElement scope;
        MasterSourceWindow? observed = null;
        try
        {
            scope = await backend.PreparedMastersAsync(settings, new
            {
                action = "claim", manual,
                enrollment_device = settings.FleetInstallation is null ? journal.GetAccountingInstallation() : (Guid?)null
            }, ct);
            if (settings.FleetInstallation is null && scope.TryGetProperty("preparation_installation", out var enrollment))
            {
                var installation = enrollment.GetProperty("installation").GetGuid();
                var secret = enrollment.GetProperty("secret").GetString();
                if (installation == Guid.Empty || string.IsNullOrWhiteSpace(secret))
                    throw new InvalidDataException("XL Apparals did not return a scoped preparation installation.");
                settings.FleetInstallation = installation.ToString("D");
                settings.FleetSecret = secret;
                await journal.SaveAsync(settings, CancellationToken.None);
                scope = await backend.PreparedMastersAsync(settings, new { action = "claim", manual }, ct);
            }
            if (scope.TryGetProperty("initial_probe", out var probe))
            {
                var endpoint = ResolveXmlUrl(settings) ?? throw new InvalidDataException("Open the local Tally XML connection.");
                var company = probe.GetProperty("company_guid").GetGuid();
                var name = probe.GetProperty("company").GetString()!;
                if (!ConnectorSetup.IsApprovedCompany(settings, company) || name != settings.CompanyName)
                    throw new InvalidDataException("The first import requires the exact selected Tally company.");
                using var http = ApprovedXmlClient(endpoint);
                var source = new XmlTallyDataSource(http) { QualificationLog = _logger };
                var identity = await source.ObserveInitialMasterCompanyAsync(endpoint, name, ct);
                if (identity.Guid != company)
                    throw new InvalidDataException("Tally returned a different company.");
                var runtime = ReadInitialRuntime(new Uri(endpoint), identity.CompanyNumber,
                    settings.InitialCompanyDirectory);
                _preparationFolderHold = null;
                MasterSourceWindow capture;
                JsonElement evidence;
                try
                {
                    (capture, evidence) = await source.ReadInitialMastersAsync(endpoint, name, company,
                        probe.GetProperty("epoch").GetGuid(), runtime, ct, progress);
                }
                catch (InvalidDataException error) when (error.Data[XmlTallyDataSource.InitialMasterProblemCode]
                    is XmlTallyDataSource.GstRegistrationIncomplete)
                {
                    _preparationFolderHold = new(PreparedFolder(settings), "GST setup needs attention",
                        ReviewGstRegistration, DateTimeOffset.UtcNow.AddMinutes(1));
                    try
                    {
                        await backend.PreparedMastersAsync(settings, new
                        {
                            action = "initial_blocked", challenge = probe.GetProperty("challenge").GetString(),
                            problem = XmlTallyDataSource.GstRegistrationIncomplete, observed_at = DateTimeOffset.UtcNow,
                        }, ct);
                    }
                    catch (Exception reportError) when (!ct.IsCancellationRequested &&
                        reportError is HttpRequestException or PreparedMasterVerificationPendingException)
                    {
                        _logger.Info($"Could not share the initial import problem ({reportError.GetType().Name}).");
                    }
                    return ReviewGstRegistration;
                }
                await backend.PreparedMastersAsync(settings, new
                {
                    action = "initial_evidence", challenge = probe.GetProperty("challenge").GetString(),
                    proof = evidence, observed_at = capture.ObservedAt, endpoint,
                    data_directory = runtime.DataDirectory, provider_version = runtime.ProviderVersion,
                    provider_edition = "TallyPrime",
                }, ct);
                observed = capture;
                scope = await backend.PreparedMastersAsync(settings, new { action = "claim", manual }, ct);
            }
        }
        catch (PreparedMasterVerificationPendingException) { return manual ? ReviewPreparedCompany : null; }
        catch (InvalidOperationException error) when (error is TallyCompanyFolderRequiredException or AmbiguousTallyCompanyException)
        {
            var state = error is TallyCompanyFolderRequiredException ? "Company folder required" : "Company verification required";
            _preparationFolderHold = new(PreparedFolder(settings), state, error.Message, DateTimeOffset.UtcNow.AddMinutes(1));
            _logger.Info($"Initial master verification stopped: {error.Message}");
            if (manual) throw;
            return null;
        }
        catch (Exception error) when (!manual && !ct.IsCancellationRequested &&
            error is InvalidDataException or InvalidOperationException or IOException or UnauthorizedAccessException)
        {
            _logger.Info($"Initial master verification stopped: {error.Message}");
            return null;
        }
        if (scope.GetProperty("request").ValueKind == JsonValueKind.Null) return null;
        var request = scope.GetProperty("request").GetInt64();
        var claim = scope.GetProperty("claim").GetString();
        try
        {
            var company = scope.GetProperty("company_guid").GetGuid();
            var endpoint = ResolveXmlUrl(settings);
            var runtime = new CustomerRefreshRuntime(scope.GetProperty("data_directory").GetString()!,
                scope.GetProperty("provider_version").GetString()!);
            if (!ConnectorSetup.IsApprovedCompany(settings, company) || string.IsNullOrWhiteSpace(settings.CompanyName)
                || endpoint is null || scope.GetProperty("endpoint").GetString()?.TrimEnd('/') != endpoint.TrimEnd('/')
                || !CanReadApprovedRuntime(settings, runtime))
                throw new InvalidOperationException("Open the approved isolated company before reading ledgers.");
            using var http = ApprovedXmlClient(endpoint);
            var source = new XmlTallyDataSource(http);
            var epoch = scope.GetProperty("epoch").GetGuid();
            if (settings.SuccessorRuntime is { } prepared && prepared.Epoch != epoch)
                throw new InvalidDataException("Prepared masters belong to a different Tally source generation.");
            await VerifySuccessorAsync(settings, source, endpoint, settings.CompanyName, company, ct);
            var invoiceSetup = scope.TryGetProperty("profile", out var profile)
                && profile.GetString() == "TALLY_XML_INVOICE_SETUP_V1";
            var installed = scope.TryGetProperty("installed_initial", out var initial) && initial.GetBoolean();
            var capture = observed ?? await source.ReadFullMastersAsync(endpoint, settings.CompanyName, company,
                epoch, scope.GetProperty("components"), ct,
                customersOnly: !invoiceSetup, progress: progress, catalog: invoiceSetup && !installed, invoiceSetup: invoiceSetup,
                observeVoucherClasses: scope.TryGetProperty("observe_voucher_classes", out var observeClasses)
                    && observeClasses.ValueKind == JsonValueKind.True,
                allowEmptyRegistrations: installed, retainIncompleteRegistrations: installed);
            if (!CanReadApprovedRuntime(settings, runtime))
                throw new InvalidOperationException("The Tally source changed during the read.");
            await VerifySuccessorAsync(settings, source, endpoint, settings.CompanyName, company, ct);
            var (_, pages) = MasterCaptureSync.Prepare(capture, JsonSerializer.SerializeToElement(new { }), actualFull: true);
            var total = capture.Components.Values.Sum(component => (long)component.RecordCount);
            long uploaded = 0;
            foreach (var page in pages)
            {
                await backend.PreparedMastersAsync(settings, new { action = "page", request, claim, page }, ct);
                uploaded += page.GetProperty("records").GetArrayLength();
                progress?.Report(new("Uploading verified masters", uploaded, total));
            }
            var result = await backend.PreparedMastersAsync(settings, new { action = "finish", request, claim }, ct);
            if (result.GetProperty("status").GetString() != "COMPLETED")
                throw new InvalidOperationException("The prepared ledger import was not confirmed.");
            progress?.Report(new("Ledger import complete", total, total, Published: true));
            return invoiceSetup ? "Ledgers, stock catalog, units and voucher types synced."
                : $"{result.GetProperty("ledgers").GetInt32():N0} ledgers synced.";
        }
        catch (Exception error)
        {
            try
            {
                using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await backend.PreparedMastersAsync(settings, new { action = "fail", request, claim }, deadline.Token);
            }
            catch (Exception report) when (report is HttpRequestException or OperationCanceledException)
            {
                _logger.Info("Prepared sync failure report could not reach XL Apparals.");
            }
            _logger.Info($"Prepared ledger import stopped ({error.GetType().Name}).");
            if (manual) throw;
            return null;
        }
    }

    public async Task<string?> ProcessRefreshAsync(ConnectionSettings settings, CancellationToken ct = default,
        IProgress<SyncProgress>? progress = null)
    {
        if (IsProviderHeld(settings))
            return XmlTallyDataSource.ProviderHeldMessage;
        if (settings.QueuedCustomerRefresh is not null && !CanReadQueuedCustomers(settings))
            return "Open the approved isolated company in Tally to start the queued customer sync.";
        var approvedXml = UsesApprovedXmlMaster(settings);
        if (_client is TallyBackendClient && !approvedXml && !UsesSyntheticMasterSource && !UsesSyntheticAccountingSource)
            return "Master refresh is held until XL Apparals approves an atomic provider profile.";
        if (approvedXml && (!settings.ManagedFleet || string.IsNullOrEmpty(settings.ProviderWindow)
                || _client is not TallyBackendClient))
            throw new InvalidOperationException("Actual qualification requires its admitted fleet window.");
        if (approvedXml && _client is TallyBackendClient qualificationBackend)
        {
            try
            {
                var scope = await qualificationBackend.FleetAsync(settings, new { action = "actual_master_scope" }, ct);
                ActualScope(settings, scope);
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                return $"Actual master qualification is held ({ex.GetType().Name}).";
            }
        }
        if (string.IsNullOrWhiteSpace(settings.TallyCompanyIdentifier) ||
            !approvedXml && string.IsNullOrWhiteSpace(FirstNonEmpty(settings.Dsn, settings.ConnectionString)))
            return "Configure the enrolled Tally company and the master data connection.";
        if (settings.CommercialWorkspace is not null && _settings is SqliteSettingsRepository journal &&
            (journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(settings)) is not null ||
             journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings)) is not null))
            return "Resolve the original accounting operation before refreshing Tally masters.";
        var claimed = await _client.ClaimSyncRequestAsync(settings, ct);
        if (!claimed.Found)
            return string.IsNullOrWhiteSpace(claimed.Message) ? null : claimed.Message;
        if (settings.CommercialWorkspace?.Contains(":dataset:", StringComparison.Ordinal) == true &&
            string.IsNullOrWhiteSpace(claimed.Lease))
            throw new InvalidOperationException("The backend did not issue a scoped refresh lease.");
        var scoped = settings.ForSyncRequest(claimed.RequestId, claimed.Lease);
        JsonElement approvedMaster = default;
        if (settings.ManagedFleet && _client is TallyBackendClient fleetBackend)
        {
            try
            {
                var admission = await fleetBackend.FleetAsync(scoped,
                    new { action = "start_master", request = claimed.RequestId, synthetic_master = UsesSyntheticMasterSource,
                        synthetic_accounting = UsesSyntheticAccountingSource, actual_master = approvedXml, ledger_vouchers = approvedXml,
                        routine_finance_connected = approvedXml, routine_finance_initial = approvedXml,
                          routine_finance_initial_paged = approvedXml && _settings is SqliteSettingsRepository,
                        routine_finance = approvedXml,
                        provider_compatibility = settings.ManualDesktopRefresh?.CompatibilityEvidence }, ct);
                if (approvedXml)
                    approvedMaster = admission.GetProperty("actual_master");
            }
            catch (System.Net.Http.HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.Conflict)
            {
                return "Server pause is holding the unstarted master request.";
            }
        }
        string result;
        try
        {
            if (approvedXml && _client is TallyBackendClient actualBackend)
            {
                progress?.Report(new("Checking the approved Tally company and master profile…"));
                result = await PublishActualMastersAsync(actualBackend, scoped, approvedMaster, ct, progress);
            }
            else if (_client is TallyBackendClient backend && _dataSource is ISyntheticAccountingSource accounting)
                result = await SyntheticAccountingSync.PublishAsync(accounting, backend, scoped, ct);
            else if (_client is TallyBackendClient masterBackend && _dataSource is ISyntheticMasterSource source)
                result = await MasterCaptureSync.PublishAsync(source, masterBackend, scoped, ct, progress);
            else
                result = await Task.Run(() => SyncCoreAsync(scoped, ct, progress), ct);
        }
        catch (Exception ex) when (ex is CompanyMismatchException or CompanyNotFoundException)
        {
            await _client.ReportSyncRequestAsync(scoped, claimed.RequestId, false,
                ex is CompanyMismatchException ? "identity_mismatch" : "provider_unavailable", ct);
            throw;
        }
        catch (MasterReferenceMismatchException ex)
        {
            if (!await _client.ReportSyncRequestAsync(scoped, claimed.RequestId, false, "reference_changed", ct))
                throw new IOException("The backend did not acknowledge the reference mismatch.", ex);
            return ex.Message;
        }
        catch (MasterPublicationHeldException ex)
        {
            return ex.Message;
        }
        catch (LedgerVerificationContinuationException ex)
        {
            if (!await _client.ReportSyncRequestAsync(scoped, claimed.RequestId, false, "verification_pending", ct))
                throw new IOException("The backend did not acknowledge completed verification work.", ex);
            return ex.Message;
        }
        if (!await _client.ReportSyncRequestAsync(scoped, claimed.RequestId, true, ct: ct))
            return "Publication confirmed. Check the request status in XL Apparals for acknowledgment.";
        return result;
    }

    public async Task<bool> RecoverInterruptedRegularizationAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        if (!settings.InterruptedOptionalObservation || settings.FleetPause is not null)
            return true;
        if (_client is not TallyBackendClient backend || IsProviderHeld(settings))
            return false;
        var status = await backend.FleetAsync(settings, new { action = "status" }, ct);
        return !status.TryGetProperty("unclosed_optional_regularization_window", out var recovery)
            || await CloseInterruptedInvoiceReadAsync(settings, backend, recovery, ct);
    }

    public async Task<bool> TryRecoverReadOnlyProviderAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        if (_client is not TallyBackendClient backend || _settings is not SqliteSettingsRepository journal
            || !settings.ManagedFleet || settings.CommercialWorkspace is null
            || !Guid.TryParse(settings.PairedCompanyIdentifier, out var company) || company == Guid.Empty
            || !ConnectorSetup.IsApprovedCompany(settings, company)
            || ResolveXmlUrl(settings) is not { } endpoint || !XmlTallyDataSource.IsReadOnlyProviderHeld(endpoint))
            return false;

        using var worker = journal.TryEnterFleetWorker();
        if (worker is null || journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(settings)) is not null
            || journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings)) is not null)
            return false;

        try
        {
            var status = await backend.FleetAsync(settings, new { action = "status" }, ct);
            var unassigned = status.TryGetProperty("unassigned_provider_window", out var window);
            if (unassigned || status.TryGetProperty("unclosed_optional_regularization_window", out window)
                || status.TryGetProperty("unclosed_invoice_setup_window", out window))
                await new FleetWorker(backend, _settings).RecoverWindowAsync(settings, window,
                    healthCheck: true, unassignedOnly: unassigned, ct, automaticRecovery: true);
            else
                await RecoverEnrolledCompanyAsync(settings, endpoint, company, ct, automatic: true);
            _logger.Info("Recovered an interrupted read from the enrolled Tally company.");
            return true;
        }
        catch (Exception error) when (CompatibilityUnavailable(error, ct))
        {
            _logger.Info($"Automatic Tally read recovery is waiting for the enrolled provider ({error.GetType().Name}).");
            return false;
        }
    }

    private async Task<bool> CloseInterruptedInvoiceReadAsync(ConnectionSettings settings, TallyBackendClient backend,
        JsonElement recovery, CancellationToken ct, bool operatorConfirmed = false, bool unassignedOnly = false)
    {
        using var worker = (_settings as SqliteSettingsRepository)?.TryEnterFleetWorker();
        if (worker is null || (!operatorConfirmed && IsProviderHeld(settings)))
            return false;
        await new FleetWorker(backend, _settings).RecoverWindowAsync(settings, recovery,
            operatorConfirmed && IsProviderHeld(settings), unassignedOnly, ct);
        return true;
    }

    public async Task<string> TestActualCompanyAsync(CancellationToken ct = default)
    {
        if (!_actualMasterQualification || _client is not TallyBackendClient backend)
            throw new InvalidOperationException("Company qualification requires the isolated desktop build.");
        var settings = await backend.PinWorkspaceAsync(await _settings.GetAsync(ct), ct);
        if (!settings.ManagedFleet)
            throw new InvalidOperationException("Enroll the approved local installation first.");
        var status = await backend.FleetAsync(settings, new { action = "status" }, ct);
        if (status.TryGetProperty("unassigned_provider_window", out var unused))
            return await CloseInterruptedInvoiceReadAsync(settings, backend, unused, ct, operatorConfirmed: true, unassignedOnly: true)
                ? "Tally company verified. Synchronization can resume." : "Wait for the current provider operation to finish.";
        var regularization = status.TryGetProperty("unclosed_optional_regularization_window", out var recovery);
        if (regularization || status.TryGetProperty("unclosed_invoice_setup_window", out recovery))
        {
            if (!await CloseInterruptedInvoiceReadAsync(settings, backend, recovery, ct, operatorConfirmed: true))
                return "Wait for the current verification to finish.";
            return regularization
                ? "Tally connection verified. Invoice status checks will resume."
                : "Tally connection verified. Run Verify in Tally again from the mobile app.";
        }
        if (IsProviderHeld(settings))
        {
            if (!Guid.TryParse(settings.PairedCompanyIdentifier, out var paired)
                || !Guid.TryParse(settings.TallyCompanyIdentifier, out var company) || paired != company
                || string.IsNullOrWhiteSpace(settings.CompanyName))
                return "Confirm the enrolled Tally company before resuming the provider.";
            await RecoverEnrolledCompanyAsync(settings, settings.TallyXmlUrl!, company, ct);
        }
        return await new FleetWorker(backend, _settings).RunAsync(settings, async scoped =>
        {
            try
            {
                var approved = await backend.FleetAsync(scoped, new { action = "actual_master_scope" }, ct);
                var (endpoint, name, company) = ActualScope(scoped, approved);
                using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
                var source = new XmlTallyDataSource(http) { QualificationLog = _logger };
                await source.RequireExactCompanyAsync(endpoint, name, company, ct);
                return "The provider returned the exact approved company GUID.";
            }
            catch (Exception ex) when (!ct.IsCancellationRequested)
            {
                return $"The approved company could not be verified ({ex.GetType().Name}).";
            }
        }, ct: ct, recoverActualMaster: true) ?? "The approved company could not be verified.";
    }

    private async Task<string> PublishActualMastersAsync(TallyBackendClient backend, ConnectionSettings settings,
        JsonElement approved, CancellationToken ct, IProgress<SyncProgress>? progress)
    {
        var (endpoint, name, company) = ActualScope(settings, approved);
        var profile = approved.TryGetProperty("profile", out var value) ? value.GetString() : "TALLY_XML_FULL_V1";
        var ledgerAdditions = approved.TryGetProperty("routine_ledger_additions", out var routine) && routine.ValueKind == JsonValueKind.True;
        var customerStatistics = approved.TryGetProperty("customer_statistics", out var statistics)
            && statistics.ValueKind == JsonValueKind.True;
        var namedLedgerFields = customerStatistics && approved.TryGetProperty("named_ledger_fields", out var namedFields)
            ? namedFields.EnumerateArray().Select(field => field.GetString()!).ToHashSet(StringComparer.Ordinal)
            : [];
        var customersOnly = profile == "TALLY_XML_CUSTOMERS_V1" || customerStatistics;
        var invoiceSetup = profile == "TALLY_XML_INVOICE_SETUP_V1" && !customerStatistics;
        var catalog = (profile == "TALLY_XML_CUSTOMER_CATALOG_V1" || invoiceSetup) && !customerStatistics;
        var installed = approved.TryGetProperty("installed_initial", out var installedProfile) && installedProfile.GetBoolean();
        var connectedFinance = approved.TryGetProperty("routine_finance_connected", out var connected) && connected.ValueKind == JsonValueKind.True;
        if (!customersOnly && !catalog && profile != "TALLY_XML_FULL_V1")
            throw new InvalidDataException("The isolated workspace approved an unsupported XML master profile.");
        var masterTiming = System.Diagnostics.Stopwatch.StartNew();
        var checkpoints = await backend.SendCaptureAsync(settings, "/api/tally/sync/master-checkpoints/",
            new { sync_request_id = settings.SyncRequestId, installed_master_delta = installed && !ledgerAdditions }, ct);
        _logger.Info($"Master checkpoint read: roundTripMs={masterTiming.ElapsedMilliseconds}.");
        using var http = ApprovedXmlClient(endpoint);
        var source = new XmlTallyDataSource(http) { QualificationLog = _logger };
        var runtime = approved.TryGetProperty("ledger_vouchers", out var voucherRuntime)
            ? new CustomerRefreshRuntime(voucherRuntime.GetProperty("data_directory").GetString()!,
                voucherRuntime.GetProperty("provider_version").GetString()!) : null;
        var masterRuntime = approved.TryGetProperty("provider_runtime", out var providerRuntime)
            ? new CustomerRefreshRuntime(providerRuntime.GetProperty("data_directory").GetString()!,
                providerRuntime.GetProperty("provider_version").GetString()!,
                providerRuntime.TryGetProperty("executable_sha256", out var executable) ? executable.GetString() : null) : runtime;
        var provider = new Uri(endpoint);
        var listener = masterRuntime?.ExecutableSha256 is not null ? TallyRuntimeDirectory.ReadListener(provider) : null;
        if (masterRuntime is not null)
            TallyRuntimeDirectory.Verify(provider, masterRuntime, listener);
        var epoch = approved.GetProperty("epoch").GetGuid();
        if (settings.SuccessorRuntime is { } successor && successor.Epoch != epoch)
            throw new InvalidDataException("Approved masters belong to a different Tally source generation.");
        await VerifySuccessorAsync(settings, source, endpoint, name, company, ct, listener is not null ? masterRuntime : null);
        var refreshInvoiceCatalog = ledgerAdditions && invoiceSetup
            && approved.TryGetProperty("refresh_invoice_catalog", out var refresh) && refresh.ValueKind == JsonValueKind.True;
        JsonElement? providerCensus = null;
        var readLedgerRevisions = namedLedgerFields.Count != 0 || connectedFinance;
        MasterSourceWindow window;
        if (installed && !ledgerAdditions)
        {
            var observed = await source.ReadInitialMastersAsync(endpoint, name, company, epoch,
                masterRuntime ?? throw new InvalidDataException("The enrolled Tally runtime is missing."), ct, progress,
                expectedListener: listener, readLedgerRevisions: readLedgerRevisions);
            window = observed.Capture;
            providerCensus = observed.Evidence;
        }
        else window = await source.ReadFullMastersAsync(endpoint, name, company, epoch,
            approved.GetProperty("components"), ct, customersOnly, progress, catalog && !installed, invoiceSetup, ledgerAdditions,
            readBooksOpening: runtime is not null,
            observeVoucherClasses: invoiceSetup && approved.TryGetProperty("observe_voucher_classes", out var observeClasses)
                && observeClasses.ValueKind == JsonValueKind.True,
            refreshInvoiceCatalog: refreshInvoiceCatalog,
            customerStatistics: customerStatistics,
            readLedgerRevisions: readLedgerRevisions, allowEmptyRegistrations: installed,
            retainIncompleteRegistrations: installed);
        HashSet<string>? unchangedLedgers = null;
        if (namedLedgerFields.Count != 0)
        {
            var fingerprints = await MasterCaptureSync.ReadFingerprintsAsync(backend, settings, "ledgers", checkpoints, company, ct);
            var ledgerPart = window.Components["ledgers"];
            var rows = ledgerPart.SourcePages.SelectMany(page => page.Records)
                .ToDictionary(row => row.GetProperty("identity").GetString()!, row => row.GetProperty("data"));
            if (fingerprints.Keys.Any(key => !rows.ContainsKey(key)))
                throw new MasterReferenceMismatchException("ledger identities", fingerprints.Count, rows.Count);
            unchangedLedgers = fingerprints.Where(entry => MasterCaptureSync.Hash(rows[entry.Key]) == entry.Value)
                .Select(entry => entry.Key).ToHashSet(StringComparer.Ordinal);
            var edits = fingerprints.Keys.Except(unchangedLedgers, StringComparer.Ordinal)
                .ToDictionary(identity => identity, identity => MasterCaptureSync.Hash(rows[identity]), StringComparer.Ordinal);
            if (edits.Count > MasterCaptureSync.MaxLedgerVerificationRecords)
                throw new MasterReferenceMismatchException("changed ledger verification capacity",
                    MasterCaptureSync.MaxLedgerVerificationRecords, edits.Count);
            var journal = _settings as SqliteSettingsRepository;
            var cacheScope = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
            {
                installation = SqliteSettingsRepository.LedgerScope(settings), settings.AuthToken, epoch,
                checkpoint = checkpoints.GetProperty("ledgers").GetProperty("digest").GetString(),
                fields = namedLedgerFields.Order(StringComparer.Ordinal),
            }));
            var cached = journal?.ReadLedgerVerificationProgress(cacheScope) ?? new(StringComparer.Ordinal);
            var revisions = window.LedgerRevisions!;
            var proofs = MasterCaptureSync.CurrentLedgerVerification(edits, revisions, cached);
            foreach (var identity in edits.Keys.Where(key => !proofs.ContainsKey(key))
                         .Order(StringComparer.Ordinal).Take(MasterCaptureSync.LedgerVerificationBatchSize).ToArray())
            {
                if (!revisions.TryGetValue(identity, out var revision)
                    || await source.ReadNamedLedgerAsync(endpoint, name, company, identity, rows[identity], revision, namedLedgerFields, ct) is not { } proof)
                    throw new MasterReferenceMismatchException("independent named ledger evidence", edits.Count, proofs.Count);
                proofs.Add(identity, new(edits[identity], proof));
            }
            await source.RequireExactCompanyAsync(endpoint, name, company, ct);
            if (masterRuntime is not null)
                TallyRuntimeDirectory.Verify(new Uri(endpoint), masterRuntime.DataDirectory, masterRuntime.ProviderVersion);
            if (proofs.Count != 0)
                journal?.SaveLedgerVerificationProgress(cacheScope, proofs);
            if (proofs.Count != edits.Count)
                throw new LedgerVerificationContinuationException(proofs.Count, edits.Count);
            var components = window.Components.ToDictionary(row => row.Key, row => row.Value, StringComparer.Ordinal);
            components["ledgers"] = ledgerPart with { Strategy = "FINGERPRINT" };
            window = window with { Components = components,
                                   LedgerObservations = proofs.ToDictionary(row => row.Key, row => row.Value.Evidence) };
        }
        if (masterRuntime is not null)
            TallyRuntimeDirectory.Verify(provider, masterRuntime, listener);
        await VerifySuccessorAsync(settings, source, endpoint, name, company, ct, listener is not null ? masterRuntime : null);
        masterTiming.Restart();
        var unchangedInstalled = providerCensus is not null && !ledgerAdditions
            ? await MasterCaptureSync.InstalledUnchangedAsync(backend, settings, window, checkpoints, profile!, ct) : null;
        var (manifest, pages) = MasterCaptureSync.Prepare(window, checkpoints, actualFull: true,
            unchangedLedgers: unchangedLedgers, unchangedInstalled: unchangedInstalled);
        _logger.Info($"Verified master transport: preparationMs={masterTiming.ElapsedMilliseconds} pages={pages.Count} "
            + $"records={pages.Sum(page => page.GetProperty("records").GetArrayLength())}.");
        masterTiming.Restart();
        await MasterCaptureSync.PublishWindowAsync(backend, settings, window, manifest, pages,
            ledgerAdditions ? "TALLY_XML_LEDGER_ADDITIONS_V1" : profile!, ct, progress, providerCensus,
            listener is not null ? () => TallyRuntimeDirectory.Verify(provider, masterRuntime!, listener) : null);
        _logger.Info($"Master publication: roundTripMs={masterTiming.ElapsedMilliseconds}.");
        var catalogStatus = !refreshInvoiceCatalog ? ""
            : window.Components.ContainsKey("stock_masters") ? " Invoice stock catalog refreshed."
            : " Invoice stock refresh requires review because the Tally catalog differs from the approved reference.";
        var hasFinance = approved.TryGetProperty("routine_finance", out var finance);
        var initialFinance = approved.TryGetProperty("routine_finance_initial", out var initial) && initial.ValueKind == JsonValueKind.True;
        string? initialHold = null;
        if (masterRuntime is not null && (hasFinance || connectedFinance))
        {
            if (connectedFinance && !initialFinance && settings.CommercialWorkspace is { } workspace)
            {
                var key = (settings.BackendUrl, workspace, company, epoch);
                // A second due run gets a financial turn even if invoices keep arriving.
                if (!_deferredFinance.Remove(key) && await RoutineFinancialSync.InvoiceHasPriorityAsync(backend, settings, ct))
                {
                    _deferredFinance.Add(key);
                    return "Masters synchronized. Financial sync will continue after the pending invoice.";
                }
            }
            string financialStatus;
            InitialFinancialPages? initialPages = null;
            var deferredCount = 0;
            try
            {
                if (connectedFinance)
                {
                    if (initialFinance)
                        progress?.Report(new("Verifying the first financial import"));
                    (finance, initialPages, deferredCount) = await RoutineFinancialSync.CaptureConnectedPlanAsync(backend, settings,
                        _settings as SqliteSettingsRepository, source, endpoint, name, company, epoch, masterRuntime, ct, progress, window);
                }
                if (finance.ValueKind == JsonValueKind.Undefined)
                    financialStatus = "Masters synchronized. No voucher changes observed.";
                else
                {
                    var count = await RoutineFinancialSync.PublishAsync(backend, settings, source, endpoint, name, company,
                        masterRuntime, window, finance, ct, progress, freshlyVerified: connectedFinance, pages: initialPages);
                    financialStatus = initialFinance
                        ? $"Initial financial import complete. Published {count:N0} vouchers and reconciled ledger balances."
                        : $"Masters synchronized. Published {count:N0} verified voucher changes and reconciled their affected balances.";
                }
                if (deferredCount > 0)
                    financialStatus += $" Deferred future-dated vouchers: {deferredCount:N0}. They will be checked again when eligible.";
            }
            catch (InvalidDataException error)
            {
                _logger.Info($"Financial verification stopped: {error.Message}");
                if (!initialFinance || XmlTallyDataSource.IsProviderHeld(endpoint))
                    return "Masters synchronized. Financial publication is held because the voucher or reconciliation evidence no longer matches.";
                financialStatus = initialHold = "Initial financial import could not verify complete voucher and balance coverage.";
            }
            catch (HttpRequestException ex) when (ex.StatusCode is System.Net.HttpStatusCode.Forbidden
                or System.Net.HttpStatusCode.Conflict or System.Net.HttpStatusCode.BadRequest)
            {
                if (!initialFinance)
                    return "Masters synchronized. Financial publication requires fresh independently verified evidence.";
                financialStatus = initialHold = "Initial financial import requires a verified master catalog and complete accounting evidence.";
            }
            if (!connectedFinance)
                return financialStatus;
            if (initialHold is null)
            {
                try
                {
                    return financialStatus + await RoutineFinancialSync.PublishLedgerOutstandingsAsync(backend, settings, source,
                        endpoint, name, company, epoch, masterRuntime, ct, progress, window.LedgerRevisions);
                }
                catch (InvalidDataException) when (!XmlTallyDataSource.IsProviderHeld(endpoint))
                {
                    return financialStatus + " Outstanding is unavailable for this batch.";
                }
                catch (HttpRequestException ex) when (ex.StatusCode is System.Net.HttpStatusCode.Forbidden
                    or System.Net.HttpStatusCode.Conflict or System.Net.HttpStatusCode.BadRequest)
                {
                    return financialStatus + " Outstanding could not be published for this batch.";
                }
            }
        }
        if (runtime is not null)
        {
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            var voucherTypes = window.Components.TryGetValue("voucher_types", out var types)
                ? types.SourcePages.SelectMany(page => page.Records)
                    .Select(row => row.GetProperty("data").GetProperty("name").GetString()!).ToArray() : null;
            if (types is not null && voucherTypes!.Length != types.RecordCount)
                throw new InvalidDataException("The verified voucher type catalog is incomplete.");
            var scope = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
            {
                installation = SqliteSettingsRepository.LedgerScope(settings), settings.FleetInstallation,
                endpoint, runtime, company, epoch,
                ledgers = window.Components["ledgers"].SourcePages.SelectMany(page => page.Records)
                    .Select(row => new { identity = row.GetProperty("identity"), name = row.GetProperty("data").GetProperty("name") })
            }));
            if (_voucherBrowseCache?.Scope != scope)
                _voucherBrowseCache = (scope, new VoucherBrowseCache(TimeProvider.System));
            var vouchers = await source.ReadLedgerVouchersAsync(endpoint, name, company, ct, progress, voucherTypes,
                _voucherBrowseCache.Value.Cache);
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            var (count, uploaded) = await LedgerVoucherSync.PublishAsync(backend, settings, window, vouchers, ct, progress);
            var syncStatus = $"Synced {window.Components["ledgers"].RecordCount:N0} ledgers and {count:N0} vouchers. Uploaded {uploaded:N0} voucher details.{catalogStatus}";
            return initialHold is null ? syncStatus : $"{syncStatus} {initialHold}";
        }
        if (initialHold is not null)
            return $"Masters synchronized. {initialHold}";
        return ledgerAdditions ? $"Ledger sync complete. Verified {window.Components["ledgers"].RecordCount:N0} Tally ledgers.{catalogStatus}"
            : customersOnly ? "Verified customer and ledger baseline published. Stock and tax remain held."
            : invoiceSetup ? "Customers, ledgers, stock catalog, units and voucher types verified."
            : catalog ? "Customers, ledgers, stock items and units verified. The stock catalog is for review."
            : "Verified full XML master baseline published.";
    }

    private static async Task VerifySuccessorAsync(ConnectionSettings settings, XmlTallyDataSource source,
        string endpoint, string name, Guid company, CancellationToken ct, CustomerRefreshRuntime? requalified = null)
    {
        if (settings.SuccessorRuntime is { } successor)
        {
            if (requalified is not null)
            {
                if (successor.DataDirectory != requalified.DataDirectory)
                    throw new InvalidDataException("The compatibility evidence belongs to a different successor directory.");
                successor = successor with { ProviderVersion = requalified.ProviderVersion };
            }
            await source.ObserveSuccessorAsync(endpoint, name, company, successor, ct);
        }
    }

    private static (string Endpoint, string Name, Guid Company) ActualScope(ConnectionSettings settings, JsonElement approved)
    {
        var company = approved.GetProperty("company_guid").GetGuid();
        if (company == Guid.Empty || !Guid.TryParse(settings.TallyCompanyIdentifier, out var configured) || configured != company)
            throw new InvalidDataException("The approved provider is outside the enrolled company.");
        var endpoint = approved.GetProperty("endpoint").GetString();
        var local = ResolveXmlUrl(settings);
        if (!Uri.TryCreate(endpoint, UriKind.Absolute, out var origin)
            || origin is not { Scheme: "http", Host: "127.0.0.1" or "[::1]", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" }
            || !Uri.TryCreate(local, UriKind.Absolute, out var enrolled) || !enrolled.IsLoopback || enrolled.Port != origin.Port)
            throw new InvalidDataException("The approved provider endpoint does not match the enrolled local endpoint.");
        return (endpoint!, approved.GetProperty("company").GetString()!, company);
    }

    private async Task<string> SyncCoreAsync(ConnectionSettings? requestSettings, CancellationToken ct,
        IProgress<SyncProgress>? progress = null)
    {
        var settings = requestSettings ?? await _settings.GetAsync(ct);
        if (IsProviderHeld(settings))
            throw new InvalidOperationException(XmlTallyDataSource.ProviderHeldMessage);
        if (requestSettings is null && _client is TallyBackendClient backend)
            settings = await backend.PinWorkspaceAsync(settings, ct);
        var target = FirstNonEmpty(settings.Dsn, settings.ConnectionString);
        if (string.IsNullOrWhiteSpace(target))
            throw new InvalidOperationException("Configure Tally ODBC connection first.");
        if (string.IsNullOrWhiteSpace(settings.ApiKey) &&
            (string.IsNullOrWhiteSpace(settings.AuthToken) || string.IsNullOrWhiteSpace(settings.AgentIdentifier)))
            throw new InvalidOperationException("Add the Tally API key in Settings first.");
        if (string.IsNullOrWhiteSpace(settings.TallyCompanyIdentifier))
            throw new InvalidOperationException("Map a Tally company in Settings first.");

        // Extract from Tally BEFORE starting the sync: the backend validates the
        // declared batch/ledger totals during finalization, and an extraction
        // failure must not leave an orphaned RUNNING sync behind.
        List<LedgerGroup> groups;
        List<Ledger> ledgers;
        List<StockMaster> stockMasters;
        List<StockGroup> stockGroups = new();
        List<UnitOfMeasure> units = new();
        List<VoucherType> voucherTypes = new();
        List<GstRegistration> gstRegistrations = new();
        var vouchers = new List<Voucher>();
        var xmlUrl = ResolveXmlUrl(settings);
        progress?.Report(new("Reading Tally masters…"));
        try
        {
            var company = await _dataSource.GetCompanyAsync(target, ct)
                ?? throw new CompanyNotFoundException("No Tally company was returned.");
            var expectedCompany = FirstNonEmpty(
                settings.CompanyName,
                settings.TallyCompanyIdentifier) ?? string.Empty;
            if (!string.Equals(company.Name?.Trim(), expectedCompany.Trim(),
                    StringComparison.OrdinalIgnoreCase))
                throw new CompanyMismatchException(expectedCompany, company.Name ?? string.Empty);
            var expectedGuid = Guid.TryParse(settings.TallyCompanyIdentifier, out _)
                ? settings.TallyCompanyIdentifier : string.Empty;
            if (expectedGuid.Length > 0 &&
                !string.Equals(company.Guid, expectedGuid, StringComparison.OrdinalIgnoreCase))
                throw new CompanyMismatchException(expectedCompany, company.Name ?? string.Empty);

            var extractedGroups = await ExtractGroupsAsync(xmlUrl, expectedCompany, expectedGuid, target, ct);
            groups = DedupeById(EnsureBuiltInGroups(extractedGroups));

            var extractedLedgers = await _dataSource.GetLedgersAsync(target, ct);
            if (_xmlDataSource is not null && xmlUrl is not null)
            {
                try
                {
                    var xmlLedgers = await _xmlDataSource.GetLedgersVerifiedAsync(
                        xmlUrl, expectedCompany, expectedGuid, ct);
                    EnrichLedgerDetails(extractedLedgers, xmlLedgers);
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex) when (!settings.ManagedFleet && !XmlTallyDataSource.IsProviderHeld(xmlUrl))
                {
                    _logger.Info($"Ledger detail enrichment skipped: {ex.GetType().Name}");
                }
            }
            AssignGroupReferences(groups, extractedLedgers);
            ledgers = DedupeLedgers(extractedLedgers);
            if (_xmlDataSource is not null && xmlUrl is not null)
            {
                var inventory = await _xmlDataSource.GetStockMastersAndGroupsVerifiedAsync(
                    xmlUrl, expectedCompany, expectedGuid, ct);
                stockMasters = inventory.Masters.ToList();
                stockGroups = inventory.Groups.ToList();
                try
                {
                    units = (await _xmlDataSource.GetUnitsOfMeasureVerifiedAsync(
                        xmlUrl, expectedCompany, expectedGuid, ct)).ToList();
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex) when (!settings.ManagedFleet && !XmlTallyDataSource.IsProviderHeld(xmlUrl))
                {
                    _logger.Info($"Unit of measure extraction skipped: {ex.GetType().Name}");
                }
                try
                {
                    voucherTypes = (await _xmlDataSource.GetVoucherTypesVerifiedAsync(
                        xmlUrl, expectedCompany, expectedGuid, ct)).ToList();
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex) when (!settings.ManagedFleet && !XmlTallyDataSource.IsProviderHeld(xmlUrl))
                {
                    _logger.Info($"Voucher type extraction skipped: {ex.GetType().Name}");
                }
                try
                {
                    gstRegistrations = (await _xmlDataSource.GetGstRegistrationsVerifiedAsync(
                        xmlUrl, expectedCompany, expectedGuid, ct)).ToList();
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex) when (!settings.ManagedFleet && !XmlTallyDataSource.IsProviderHeld(xmlUrl))
                {
                    _logger.Info($"GST registration extraction skipped: {ex.GetType().Name}");
                }
            }

            else
            {
                stockMasters = ((await _dataSource.GetStockMastersAsync(target, ct))
                    ?? Array.Empty<StockMaster>()).ToList();
            }

            // Read complete accounting postings from the scoped XML voucher collection.
            if (_xmlDataSource is not null && xmlUrl is not null)
            {
                var requireVouchers = !string.IsNullOrWhiteSpace(settings.TallyXmlUrl);
                try
                {
                    var extractedVouchers = await _xmlDataSource.GetCompleteVouchersVerifiedAsync(
                        xmlUrl,
                        null,
                        null,
                        expectedCompany,
                        expectedGuid,
                        ct, progress);
                    vouchers = DedupeVouchers(extractedVouchers);
                }
                catch (OperationCanceledException) when (ct.IsCancellationRequested)
                {
                    throw;
                }
                catch (Exception ex) when (!settings.ManagedFleet && !requireVouchers && !XmlTallyDataSource.IsProviderHeld(xmlUrl))
                {
                    _logger.Info($"Voucher extraction skipped: {ex.GetType().Name}");
                }
            }
            else
            {
                _logger.Info("Financial voucher extraction is unavailable over ODBC. Configure the verified XML route.");
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            // No server-side run exists yet, but the failure still belongs in
            // the local activity history.
            await _settings.AddLogAsync(new SyncLogEntry
            {
                Action = "Sync",
                Success = false,
                RecordCount = 0,
                Message = ex.Message
            }, ct);
            throw;
        }

        var totalLedgers = ledgers.Count;
        if (IsProviderHeld(settings))
            throw new InvalidOperationException(XmlTallyDataSource.ProviderHeldMessage);
        var totalVouchers = vouchers.Count;
        var expectedBatches = Math.Max(1, (int)Math.Ceiling(totalLedgers / (double)BatchSize));
        var expectedVoucherBatches = totalVouchers == 0
            ? 0
            : Math.Max(1, (int)Math.Ceiling(totalVouchers / (double)BatchSize));

        var now = DateTime.UtcNow;
        var extras = (long)stockGroups.Count + units.Count + voucherTypes.Count + gstRegistrations.Count;
        var total = groups.Count + (long)totalLedgers + stockMasters.Count + extras + totalVouchers;
        long staged = 0;
        void ReportStaged(long count)
        {
            staged += count;
            progress?.Report(new("Uploading verified records", staged, total));
        }

        ReportStaged(0);
        var started = totalVouchers == 0
            ? await _client.StartSyncAsync(settings, now, expectedBatches, totalLedgers, ct)
            : await _client.StartSyncWithVouchersAsync(
                settings,
                now,
                expectedBatches,
                totalLedgers,
                expectedVoucherBatches,
                totalVouchers,
                ct);
        if (!started.Success || started.SyncId == Guid.Empty)
            throw new InvalidOperationException(started.Message);
        var syncId = started.SyncId;

        try
        {
            if (groups.Count > 0)
            {
                await _client.UploadGroupsAsync(settings, syncId, groups, ct);
                ReportStaged(groups.Count);
            }

            // Always upload exactly expectedBatches batches. When Tally has no
            // ledgers a single empty batch is sent so finalization's batch-set
            // validation can still pass.
            var batchIndex = 0;
            for (var i = 0; i < Math.Max(totalLedgers, 1); i += BatchSize)
            {
                var batch = ledgers.Skip(i).Take(BatchSize).ToList();
                var res = await _client.UploadLedgersAsync(settings, syncId, batchIndex++, batch, ct);
                if (!res.Success)
                    throw new InvalidOperationException(res.Message);
                ReportStaged(batch.Count);
            }
            for (var i = 0; i < stockMasters.Count; i += BatchSize)
            {
                var batch = stockMasters.Skip(i).Take(BatchSize).ToList();
                var stockResult = await _client.UploadStockMastersAsync(
                    settings,
                    syncId,
                    batch,
                    ct);
                if (!stockResult.Success)
                    throw new InvalidOperationException(stockResult.Message);
                ReportStaged(batch.Count);
            }

            // Upload additional masters (stock groups, units, voucher types) if any
            if (stockGroups.Count > 0 || units.Count > 0 || voucherTypes.Count > 0 || gstRegistrations.Count > 0)
            {
                var masterResult = await _client.UploadMasterExtrasAsync(
                    settings, syncId, stockGroups, units, voucherTypes, gstRegistrations, ct);
                if (!masterResult.Success)
                    throw new InvalidOperationException(masterResult.Message);
                ReportStaged(extras);
            }

            var voucherBatchIndex = 0;
            for (var i = 0; i < totalVouchers; i += BatchSize)
            {
                var batch = vouchers.Skip(i).Take(BatchSize).ToList();
                var res = await _client.UploadVouchersAsync(
                    settings,
                    syncId,
                    voucherBatchIndex++,
                    batch,
                    ct);
                if (!res.Success)
                    throw new InvalidOperationException(res.Message);
                ReportStaged(batch.Count);
            }

            progress?.Report(new("Confirming publication…"));
            var fin = await _client.FinalizeAsync(settings, syncId, ct);
            if (!fin.Success)
                throw new InvalidOperationException(fin.Message);
            progress?.Report(new("Publication confirmed", total, total, Published: true));

            settings.LastSyncAt = DateTime.UtcNow;
            await _settings.SaveAsync(settings, ct);
            await _settings.AddLogAsync(new SyncLogEntry
            {
                Action = "Sync",
                Success = true,
                RecordCount = totalLedgers,
                Message = $"Sync {syncId} completed"
            }, ct);
            return $"Sync {syncId} completed ({totalLedgers} ledgers, {totalVouchers} vouchers)";
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            try { await _client.FailAsync(settings, syncId, "Connector synchronization failed."); } catch { }
            await _settings.AddLogAsync(new SyncLogEntry
            {
                Action = "Sync",
                Success = false,
                RecordCount = 0,
                Message = ex.Message
            }, ct);
            throw;
        }
    }

    /// <summary>
    /// Mirrors the backend's built-in group registration: the standard groups
    /// are injected when Tally's group export omits them, so ledgers whose only
    /// parent reference is the root group name can still be classified.
    /// </summary>
    private static List<LedgerGroup> EnsureBuiltInGroups(IReadOnlyList<LedgerGroup> groups)
    {
        var result = groups.ToList();
        if (result.Count == 0)
        {
            result.Add(NewBuiltIn("Cash-in-Hand"));
            result.Add(NewBuiltIn("Bank Accounts"));
            result.Add(NewBuiltIn("Sundry Debtors"));
            result.Add(NewBuiltIn("Sundry Creditors"));
            return result;
        }

        if (!result.Any(g => string.Equals(g.Name, "Cash-in-Hand", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Cash-in-Hand", StringComparison.OrdinalIgnoreCase)))
            result.Add(NewBuiltIn("Cash-in-Hand"));
        if (!result.Any(g => string.Equals(g.Name, "Bank Accounts", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Bank Accounts", StringComparison.OrdinalIgnoreCase)))
            result.Add(NewBuiltIn("Bank Accounts"));
        if (!result.Any(g => string.Equals(g.Name, "Sundry Debtors", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Name, "Sundry Debtor", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Sundry Debtors", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Sundry Debtor", StringComparison.OrdinalIgnoreCase)))
            result.Add(NewBuiltIn("Sundry Debtors"));
        if (!result.Any(g => string.Equals(g.Name, "Sundry Creditors", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Name, "Sundry Creditor", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Sundry Creditors", StringComparison.OrdinalIgnoreCase)
                              || string.Equals(g.Path, "Sundry Creditor", StringComparison.OrdinalIgnoreCase)))
            result.Add(NewBuiltIn("Sundry Creditors"));
        return result;
    }

    private static LedgerGroup NewBuiltIn(string name) => new()
    {
        ExternalId = name,
        Name = name,
        ParentExternalId = string.Empty,
        Path = name,
        Depth = 0
    };

    /// <summary>
    /// Tally ODBC can return repeated group rows; the backend keys groups by
    /// (connection, external_id), so duplicates are collapsed here (last row
    /// wins) instead of producing conflicting upserts.
    /// </summary>
    private static List<LedgerGroup> DedupeById(IReadOnlyList<LedgerGroup> groups)
        => groups
            .Where(g => !string.IsNullOrWhiteSpace(g.ExternalId))
            .GroupBy(g => g.ExternalId, StringComparer.Ordinal)
            .Select(g => g.Last())
            .ToList();

    /// <summary>
    /// Collapses repeated ledger rows by external id (last row wins) so the
    /// declared ledger total always equals what the backend will persist.
    /// Ledgers without an external id are dropped: the backend would reject
    /// the whole batch for one malformed row.
    /// </summary>
    private static List<Ledger> DedupeLedgers(IReadOnlyList<Ledger> ledgers)
        => ledgers
            .Where(l => !string.IsNullOrWhiteSpace(l.ExternalId))
            .GroupBy(l => l.ExternalId, StringComparer.Ordinal)
            .Select(g => g.Last())
            .ToList();

    /// <summary>
    /// Resolves each ledger's group reference against the extracted groups and
    /// computes customer classification. Dictionary lookups use last-wins
    /// semantics instead of ToDictionary so duplicate group names or paths in
    /// Tally cannot crash the sync.
    /// </summary>
    // Tally's ODBC Group view can omit parent links, flattening nested Sundry
    // Debtors groups. The XML export keeps the hierarchy, so prefer it when the
    // XML endpoint is available and fall back to ODBC on failure.
    private async Task<IReadOnlyList<LedgerGroup>> ExtractGroupsAsync(
        string? xmlUrl, string expectedCompany, string expectedGuid, string target, CancellationToken ct)
    {
        if (_xmlDataSource is not null && xmlUrl is not null)
        {
            try
            {
                return await _xmlDataSource.GetGroupsVerifiedAsync(
                    xmlUrl, expectedCompany, expectedGuid, ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex) when (!XmlTallyDataSource.IsProviderHeld(xmlUrl))
            {
                _logger.Info($"Group hierarchy extraction via XML failed; using ODBC groups: {ex.GetType().Name}");
            }
        }
        return await _dataSource.GetGroupsAsync(target, ct);
    }

    private void AssignGroupReferences(IReadOnlyList<LedgerGroup> groups, IReadOnlyList<Ledger> ledgers)
    {
        var groupMapByName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var groupMapByPath = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var pathMapByName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var g in groups)
        {
            if (!string.IsNullOrWhiteSpace(g.Name))
            {
                groupMapByName[g.Name] = g.ExternalId;
                pathMapByName[g.Name] = string.IsNullOrWhiteSpace(g.Path) ? g.Name : g.Path;
            }
            if (!string.IsNullOrWhiteSpace(g.Path))
                groupMapByPath[g.Path] = g.ExternalId;
        }

        foreach (var l in ledgers)
        {
            if (string.IsNullOrWhiteSpace(l.ParentGroupExternalId))
            {
                if (!string.IsNullOrWhiteSpace(l.GroupPath) && groupMapByPath.TryGetValue(l.GroupPath, out var gidPath))
                    l.ParentGroupExternalId = gidPath;
                else if (!string.IsNullOrWhiteSpace(l.GroupPath) && groupMapByName.TryGetValue(l.GroupPath, out var gidName))
                    l.ParentGroupExternalId = gidName;
                else if (!string.IsNullOrWhiteSpace(l.GroupName) && groupMapByPath.TryGetValue(l.GroupName, out var gidFromGroupName))
                    l.ParentGroupExternalId = gidFromGroupName;
                else if (!string.IsNullOrWhiteSpace(l.GroupName) && groupMapByName.TryGetValue(l.GroupName, out var gidFromGroupName2))
                    l.ParentGroupExternalId = gidFromGroupName2;
                else if (!string.IsNullOrWhiteSpace(l.Parent) && groupMapByName.TryGetValue(l.Parent, out var gidParent))
                    l.ParentGroupExternalId = gidParent;
                else if (!string.IsNullOrWhiteSpace(l.Parent) && groupMapByPath.TryGetValue(l.Parent, out var gidParent2))
                    l.ParentGroupExternalId = gidParent2;
                else
                {
                    // try to find by last segment of any path
                    foreach (var g in groups)
                    {
                        var seg = (string.IsNullOrWhiteSpace(g.Path) ? g.Name : g.Path).Split('/').LastOrDefault() ?? g.Name;
                        if (string.Equals(seg, l.GroupPath, StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(seg, l.GroupName, StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(g.Name, l.GroupPath, StringComparison.OrdinalIgnoreCase) ||
                            string.Equals(g.Name, l.GroupName, StringComparison.OrdinalIgnoreCase))
                        {
                            l.ParentGroupExternalId = g.ExternalId;
                            break;
                        }
                    }
                }
            }
            // XML ledgers initially contain only the immediate parent name.
            // Prefer the resolved group's full ancestry even when that value is nonempty.
            var resolvedGroup = groups.FirstOrDefault(g =>
                string.Equals(g.ExternalId, l.ParentGroupExternalId, StringComparison.OrdinalIgnoreCase));
            if (resolvedGroup != null && !string.IsNullOrWhiteSpace(resolvedGroup.Path))
                l.GroupPath = resolvedGroup.Path;
            else if (string.IsNullOrWhiteSpace(l.GroupPath))
            {
                if (!string.IsNullOrWhiteSpace(l.GroupName) && pathMapByName.TryGetValue(l.GroupName, out var fromName))
                    l.GroupPath = fromName;
                else if (!string.IsNullOrWhiteSpace(l.Parent) && pathMapByName.TryGetValue(l.Parent, out var fromParent))
                    l.GroupPath = fromParent;
                else
                    l.GroupPath = l.GroupName ?? l.Parent ?? string.Empty;
            }
            l.PartyType = ClassifyParty(l.ParentGroupExternalId, groups);
            l.IsCustomer = l.PartyType == "CUSTOMER";
        }
    }

    private static string ClassifyParty(string groupId, IReadOnlyList<LedgerGroup> groups)
    {
        var byId = new Dictionary<string, LedgerGroup>(StringComparer.OrdinalIgnoreCase);
        foreach (var group in groups) byId[group.ExternalId] = group;
        return ClassifyParty(groupId, byId);
    }

    internal static string ClassifyParty(string groupId, IReadOnlyDictionary<string, LedgerGroup> byId)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        while (seen.Add(groupId) && byId.TryGetValue(groupId, out var group))
        {
            var name = string.Join(" ", group.Name.Split((char[]?)null,
                StringSplitOptions.RemoveEmptyEntries)).ToLowerInvariant();
            if (name is "sundry debtors" or "sundry debtor") return "CUSTOMER";
            if (name is "sundry creditors" or "sundry creditor") return "SUPPLIER";
            groupId = group.ParentExternalId;
        }
        return "OTHER";
    }

    private static List<Voucher> DedupeVouchers(IReadOnlyList<Voucher> vouchers)
        => vouchers
            .Where(v => !string.IsNullOrWhiteSpace(v.ExternalId))
            .GroupBy(v => v.ExternalId, StringComparer.Ordinal)
            .Select(g => g.Last())
            .ToList();

    public static bool IsProviderHeld(ConnectionSettings settings) =>
        XmlTallyDataSource.IsProviderHeld(ResolveXmlUrl(settings));

    public static bool IsReadOnlyProviderHeld(ConnectionSettings settings) =>
        XmlTallyDataSource.IsReadOnlyProviderHeld(ResolveXmlUrl(settings));

    public async Task<string?> ProcessInvoiceSetupCheckAsync(ConnectionSettings settings, CancellationToken ct)
    {
        if (_client is not TallyBackendClient backend || !settings.ManagedFleet || !settings.InvoiceSetupCheckRequested)
            return null;
        return await new FleetWorker(backend, _settings).RunAsync(settings, async scoped =>
        {
            JsonElement claim;
            try
            {
                claim = await backend.FleetAsync(scoped, new { action = "claim_invoice_setup_check", stock_location_check = true,
                    reuse_setup = true, transaction_sales_rules = true, nil_rate_source_check = true }, ct);
            }
            catch (HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.Conflict)
            {
                return "Tally verification is waiting for the current provider work to finish.";
            }
            catch (HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.Forbidden)
            {
                return "The backend declined invoice verification. Ask an administrator to check this connector's company approval.";
            }
            var check = claim.GetProperty("check");
            if (check.ValueKind == JsonValueKind.Null) return null;
            var requestId = check.GetProperty("request").GetInt64();
            var endpoint = ResolveXmlUrl(scoped);
            var partyOnly = check.TryGetProperty("party_only", out var reuse) && reuse.ValueKind == JsonValueKind.True;
            var setupTime = System.Diagnostics.Stopwatch.StartNew();
            Dictionary<string, string>? evidence = null;
            try
            {
                var expectedEndpoint = new Uri(check.GetProperty("endpoint").GetString()!);
                var company = check.GetProperty("company").GetString()!;
                var guid = check.GetProperty("company_guid").GetGuid();
                if (!Uri.TryCreate(endpoint, UriKind.Absolute, out var provider) || !provider.IsLoopback ||
                    provider.Scheme != Uri.UriSchemeHttp || provider.Port != expectedEndpoint.Port ||
                    provider.PathAndQuery != expectedEndpoint.PathAndQuery || provider.UserInfo.Length != 0 ||
                    company != scoped.CompanyName || !Guid.TryParse(scoped.TallyCompanyIdentifier, out var paired) || guid != paired)
                    throw new InvalidDataException("The approved company or loopback endpoint does not match.");
                var directory = check.GetProperty("data_directory").GetString()!;
                var version = check.GetProperty("provider_version").GetString()!;
                var listener = TallyRuntimeDirectory.ReadListener(provider);
                if (listener.Version != version) throw new InvalidOperationException("The enrolled Tally release changed.");
                TallyRuntimeDirectory.Verify(provider, directory, listener);
                using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint!);
                var source = new XmlTallyDataSource(http) { QualificationLog = _logger };
                var observed = await source.RequireInstalledOptionalCompanyAsync(endpoint!, company, guid, ct, directory);
                if (partyOnly)
                {
                    var party = await source.CaptureInvoiceLedgersAsync(endpoint!, observed,
                        [check.GetProperty("party").GetProperty("id").GetString()!], ct, companyAlreadyVerified: true);
                    evidence = new() { ["party"] = XmlTallyDataSource.MasterObjects(party, "LEDGER").Single()
                        .ToString(SaveOptions.DisableFormatting) };
                }
                else
                {
                    var accounting = check.TryGetProperty("accounting_invoice", out var mode) && mode.GetBoolean();
                    var nonGst = check.TryGetProperty("sales_rule", out var rule) &&
                        rule.GetProperty("treatment").GetString() == "NON_GST";
                    var stock = accounting ? null : check.GetProperty("stock").GetProperty("id").GetString()!;
                    var voucher = check.GetProperty("voucher").GetProperty("id").GetString()!;
                    var ledgers = check.GetProperty("taxes").EnumerateArray()
                        .Select(tax => tax.GetProperty("ledger").GetString()!)
                        .Append(check.GetProperty("sales").GetProperty("id").GetString()!).ToArray();
                    var masters = await source.CaptureInvoiceSetupEvidenceAsync(endpoint!, observed, stock, voucher, ct,
                        includeVoucherClasses: true, includeGstHistory: true, includeNonGstTreatment: nonGst,
                        companyAlreadyVerified: true);
                    var ledgerRows = await source.CaptureInvoiceLedgersAsync(endpoint!, observed, ledgers, ct,
                        setupCheckOnly: true, companyAlreadyVerified: true, includeGstDuty: accounting && ledgers.Length > 1);
                    evidence = new()
                    {
                        ["voucher"] = XmlTallyDataSource.MasterObjects(masters["invoice_voucher_type"], "VOUCHERTYPE").Single().ToString(SaveOptions.DisableFormatting),
                        ["ledgers"] = new XElement("LEDGERS", XmlTallyDataSource.MasterObjects(ledgerRows, "LEDGER")).ToString(SaveOptions.DisableFormatting),
                    };
                    if (!accounting)
                        evidence["stock"] = XmlTallyDataSource.MasterObjects(masters["invoice_stock"], "STOCKITEM").Single()
                            .ToString(SaveOptions.DisableFormatting);
                    if (check.TryGetProperty("decision", out _))
                    {
                        string Identity(string name) => check.GetProperty(name).GetProperty("id").GetString()!;
                        var parties = await source.CaptureInvoiceLedgersAsync(endpoint!, observed, [Identity("party")], ct,
                            companyAlreadyVerified: true);
                        string[] salesFields = ["Name", "GUID", "Parent", "GSTDetails", "HSNDetails"];
                        var observeNilRateSource = check.TryGetProperty("observe_nil_rate_source", out var nilRate) && nilRate.GetBoolean();
                        if (accounting || observeNilRateSource)
                            salesFields = [..salesFields, "AffectsStock", "GSTDetails.StatewiseDetails.RateDetails.GSTRate",
                                "GSTDetails.StatewiseDetails.RateDetails.GSTRatePerUnit"];
                        if (observeNilRateSource) salesFields = [..salesFields, "GSTTypeOfSupply"];
                        if (accounting && nonGst) salesFields = [..salesFields, "GSTApplicable", "IsNonGSTGoods"];
                        var sales = await source.CaptureExactInvoiceMasterAsync(endpoint!, observed, "Ledger", "LEDGER",
                            Identity("sales"), salesFields, ct);
                        var group = await source.CaptureExactInvoiceMasterAsync(endpoint!, observed, "Group", "GROUP",
                            Identity("group"), ["Name", "GUID", "Parent", "GSTDetails", "HSNDetails"], ct);
                        var supplier = await source.CaptureExactInvoiceMasterAsync(endpoint!, observed, "TaxUnit", "TAXUNIT",
                            Identity("supplier"), ["Name", "GUID", "UsedFor", "GSTRegNumber", "GSTRegistrationDetails"], ct);
                        if (check.TryGetProperty("stock_allocation", out var allocation))
                        {
                            var location = await source.CaptureExactInvoiceMasterAsync(endpoint!, observed, "Godown", "GODOWN",
                                allocation.GetProperty("godown_identity").GetString()!, ["Name", "GUID"], ct);
                            evidence["stock_location"] = location.ToString(SaveOptions.DisableFormatting);
                        }
                        if (check.TryGetProperty("discover_item_invoice", out var discovery) && discovery.GetBoolean() &&
                            XmlTallyDataSource.MasterObjects(masters["invoice_stock"], "STOCKITEM").Single()
                                .Element("ISBATCHWISEON")?.Value.Trim() == "No")
                        {
                            var selected = check.GetProperty("voucher");
                            var until = DateTime.ParseExact(check.GetProperty("date").GetString()!, "yyyy-MM-dd",
                                System.Globalization.CultureInfo.InvariantCulture);
                            check.TryGetProperty("invoice_layout_candidates", out var candidates);
                            var layout = await source.CaptureInvoiceLayoutAsync(endpoint!, observed,
                                selected.GetProperty("name").GetString()!, selected.GetProperty("class").GetString() ?? "",
                                check.GetProperty("stock").GetProperty("name").GetString()!, until, candidates, ct,
                                companyAlreadyVerified: true,
                                nilRateLedger: observeNilRateSource ? check.GetProperty("sales").GetProperty("name").GetString() : null);
                            foreach (var entry in layout) evidence.Add(entry.Key, entry.Value);
                        }
                        await source.RequireExactCompanyAsync(endpoint!, company, guid, ct);
                        evidence["party"] = XmlTallyDataSource.MasterObjects(parties, "LEDGER").Single().ToString(SaveOptions.DisableFormatting);
                        evidence["sales_tax_sources"] = new XElement("SOURCES", sales, group).ToString(SaveOptions.DisableFormatting);
                        evidence["supplier"] = supplier.ToString(SaveOptions.DisableFormatting);
                    }
                }
                TallyRuntimeDirectory.Verify(provider, directory, listener);
                if (evidence.Values.Any(xml => xml.Length > 256 * 1024))
                    evidence = null;
            }
            catch (Exception ex) when (ex is IOException or InvalidDataException or InvalidOperationException or HttpRequestException or
                OperationCanceledException or CompanyNotFoundException or CompanyMismatchException or System.Xml.XmlException)
            {
                evidence = null;
                _logger.Info($"Invoice setup read stopped ({ex.GetType().Name}).");
            }
            var busy = XmlTallyDataSource.IsProviderHeld(endpoint);
            var readHold = busy && XmlTallyDataSource.IsReadOnlyProviderHeld(endpoint);
            using var reportDeadline = new CancellationTokenSource(TimeSpan.FromSeconds(12));
            var result = await backend.FleetAsync(scoped, new { action = "report_invoice_setup_check", request = requestId,
                evidence, provider_busy = busy, provider_read_only = readHold }, reportDeadline.Token);
            _logger.Info($"Invoice setup check {requestId}: {setupTime.ElapsedMilliseconds} ms (reused setup: {partyOnly}).");
            if (busy) throw new InvalidOperationException(readHold
                ? XmlTallyDataSource.ReadOnlyProviderHeldMessage : XmlTallyDataSource.ProviderHeldMessage);
            return result.GetProperty("status").GetString() == "VERIFIED"
                ? "Invoice stock item and GST class verified. Review the result in the mobile app."
                : "Review the invoice setup verification result in the mobile app.";
        }, ct: ct);
    }

    public async Task RecoverXmlProviderAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        var source = _xmlDataSource ?? _dataSource as XmlTallyDataSource;
        var endpoint = ResolveXmlUrl(settings);
        if (source is null || endpoint is null || string.IsNullOrWhiteSpace(settings.CompanyName)
            || !Guid.TryParse(settings.TallyCompanyIdentifier, out var company) || company == Guid.Empty
            || (settings.PairedCompanyIdentifier is not null &&
                (!Guid.TryParse(settings.PairedCompanyIdentifier, out var paired) || paired != company)))
            throw new InvalidOperationException("Confirm the registered Tally company before resuming the provider.");
        if (_client is TallyBackendClient backend && settings.FleetInstallation is not null)
        {
            var pinned = await backend.PinWorkspaceAsync(settings, ct);
            if (pinned.ManagedFleet)
            {
                var status = await backend.FleetAsync(pinned, new { action = "status" }, ct);
                if (status.TryGetProperty("unassigned_provider_window", out var unused))
                {
                    if (!await CloseInterruptedInvoiceReadAsync(pinned, backend, unused, ct, operatorConfirmed: true, unassignedOnly: true))
                        throw new InvalidOperationException("Wait for the current provider operation to finish.");
                    return;
                }
                if (status.TryGetProperty("unclosed_invoice_setup_window", out var recovery))
                {
                    if (!await CloseInterruptedInvoiceReadAsync(pinned, backend, recovery, ct, operatorConfirmed: true))
                        throw new InvalidOperationException("Wait for the original invoice verification window to finish.");
                    return;
                }
            }
            await RecoverEnrolledCompanyAsync(pinned, endpoint, company, ct);
            return;
        }
        await source.ReestablishHealthAsync(endpoint, settings.CompanyName, settings.TallyCompanyIdentifier!, ct);
    }

    internal static async Task RecoverEnrolledCompanyAsync(ConnectionSettings settings, string endpoint,
        Guid company, CancellationToken ct, bool automatic = false)
    {
        if (!ConnectorSetup.IsApprovedCompany(settings, company) ||
            (settings.RegisteredCompanyName ?? settings.CompanyName) is not { Length: > 0 } name)
            throw new InvalidOperationException("Confirm the enrolled Tally company before resuming the provider.");

        using var client = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var source = new XmlTallyDataSource(client);
        if (settings.SuccessorRuntime is { } successor)
        {
            await source.ObserveSuccessorAsync(endpoint, name, company, successor, ct, healthCheck: true, automaticRecovery: automatic);
            return;
        }

        Action? verifyRuntime = null;
        if (settings.ManualDesktopRefresh is { } runtime)
        {
            var origin = new Uri(endpoint);
            var listener = TallyRuntimeDirectory.ReadListener(origin);
            // Recovering the read circuit does not qualify this release for any operation.
            verifyRuntime = () => TallyRuntimeDirectory.Verify(origin, runtime.DataDirectory, listener);
        }
        if (automatic && verifyRuntime is null)
            throw new InvalidOperationException("The installed company directory is required for automatic recovery.");
        await source.RecoverEnrolledCompanyAsync(endpoint, name, company, ct, verifyRuntime, automatic);
    }

    internal static string? ResolveXmlUrl(ConnectionSettings settings)
    {
        var configured = FirstNonEmpty(settings.TallyXmlUrl);
        if (configured is not null)
            return configured.TrimEnd('/');

        var target = FirstNonEmpty(settings.Dsn, settings.ConnectionString);
        if (target is null) return null;
        if (target.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
            || target.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            return target.TrimEnd('/');

        var match = Regex.Match(target, @"(?:port\s*=\s*)?(\d{4,5})", RegexOptions.IgnoreCase);
        return match.Success ? $"http://localhost:{match.Groups[1].Value}" : null;
    }

    private static void EnrichLedgerDetails(
        IReadOnlyList<Ledger> source,
        IReadOnlyList<Ledger> details)
    {
        var byName = details
            .Where(ledger => !string.IsNullOrWhiteSpace(ledger.Name))
            .GroupBy(ledger => ledger.Name.Trim(), StringComparer.OrdinalIgnoreCase)
            .ToDictionary(
                group => group.Key,
                group => group.First(),
                StringComparer.OrdinalIgnoreCase);

        foreach (var ledger in source)
        {
            if (!byName.TryGetValue(ledger.Name.Trim(), out var detail))
                continue;

            ledger.State = FirstNonEmpty(detail.State, ledger.State) ?? string.Empty;
            ledger.Country = FirstNonEmpty(detail.Country, ledger.Country) ?? string.Empty;
            ledger.Gstin = FirstNonEmpty(detail.Gstin, ledger.Gstin) ?? string.Empty;
            ledger.GstRegistrationType = FirstNonEmpty(
                detail.GstRegistrationType, ledger.GstRegistrationType) ?? string.Empty;
            ledger.Address = FirstNonEmpty(detail.Address, ledger.Address) ?? string.Empty;
            ledger.Pincode = FirstNonEmpty(detail.Pincode, ledger.Pincode) ?? string.Empty;
        }
    }

    private static string? FirstNonEmpty(params string?[] values)
        => values.FirstOrDefault(value => !string.IsNullOrWhiteSpace(value))?.Trim();
}

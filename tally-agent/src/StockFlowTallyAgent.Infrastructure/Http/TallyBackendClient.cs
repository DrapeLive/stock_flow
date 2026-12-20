using System.Net;
using System.Globalization;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.Logging;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

public class ConnectorContextResult
{
    public bool Success { get; set; }
    public string BusinessName { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}

public class ConnectorMapResult
{
    public bool Success { get; set; }
    public string BusinessName { get; set; } = string.Empty;
    public string Identifier { get; set; } = string.Empty;
    public string CompanyName { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}

public sealed record CompanyIdentityChallenge(Guid Id, string CompanySelector);

internal sealed class PreparedMasterVerificationPendingException()
    : HttpRequestException("The company is waiting for read-only import approval.", null, HttpStatusCode.Forbidden);

public class TallyBackendClient : ITallySyncClient, ITallyInvoiceSyncClient, ITallyLedgerSyncClient
{
    private readonly HttpClient _http;
    private readonly ILogger<TallyBackendClient> _logger;
    private static readonly JsonSerializerOptions Json = new() { PropertyNameCaseInsensitive = true };

    /// <summary>Total attempts (1 initial + 2 retries) for idempotent calls.</summary>
    public const int MaxSendAttempts = 3;

    public TallyBackendClient(HttpClient http, ILogger<TallyBackendClient> logger)
    {
        _http = http;
        _logger = logger;
    }

    private static string Url(ConnectionSettings settings, string path)
    {
        if (!Uri.TryCreate(settings.BackendUrl, UriKind.Absolute, out var origin)
            || (origin.Scheme != Uri.UriSchemeHttps && !(origin.IsLoopback && origin.Scheme == Uri.UriSchemeHttp))
            || origin.UserInfo.Length != 0 || origin.Query.Length != 0 || origin.Fragment.Length != 0)
            throw new InvalidOperationException("Configure the XL Apparals backend URL before connecting.");
        return $"{origin.AbsoluteUri.TrimEnd('/')}/{path.TrimStart('/')}";
    }

    private static string ConnectorUrlWithCompany(ConnectionSettings settings, string path)
    {
        var url = Url(settings, path);
        var identifier = settings.TallyCompanyIdentifier?.Trim() ?? "";
        return string.IsNullOrEmpty(identifier)
            ? url
            : $"{url}?tally_company_identifier={Uri.EscapeDataString(identifier)}";
    }

    // ------------------------------------------------------------------
    // Transport helpers: bounded retries + centralized error parsing.
    // ------------------------------------------------------------------

    /// <summary>
    /// Sends a request, retrying transient failures (network errors, timeouts,
    /// HTTP 408/500/502/503/504) with exponential backoff -- but only for
    /// idempotent operations, and never more than <see cref="MaxSendAttempts"/>
    /// total attempts. Non-idempotent calls (sync start, registration) are sent
    /// exactly once so a retry can never create duplicate server state.
    /// </summary>
    private async Task<HttpResponseMessage> SendWithRetryAsync(
        Func<CancellationToken, Task<HttpResponseMessage>> send,
        string operation,
        bool idempotent,
        CancellationToken ct,
        bool honorThrottle = false)
    {
        for (var attempt = 1; ; attempt++)
        {
            HttpResponseMessage response;
            try
            {
                response = await send(ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw;
            }
            catch (Exception ex)
                when (idempotent && attempt < MaxSendAttempts &&
                      ex is HttpRequestException or TaskCanceledException)
            {
                _logger.LogWarning("Transient {ErrorType} sending {Operation} (attempt {Attempt}/{Max})",
                    ex.GetType().Name, operation, attempt, MaxSendAttempts);
                await Task.Delay(Backoff(attempt), ct);
                continue;
            }

            if (honorThrottle && attempt < MaxSendAttempts && response.StatusCode == HttpStatusCode.TooManyRequests
                && response.Headers.RetryAfter?.Delta is { } delay && delay >= TimeSpan.Zero && delay <= TimeSpan.FromMinutes(1))
            {
                response.Dispose();
                await Task.Delay(delay, ct);
                continue;
            }

            if (idempotent && attempt < MaxSendAttempts && IsTransient(response.StatusCode))
            {
                _logger.LogWarning("Transient HTTP {Status} from {Operation} (attempt {Attempt}/{Max})",
                    (int)response.StatusCode, operation, attempt, MaxSendAttempts);
                response.Dispose();
                await Task.Delay(Backoff(attempt), ct);
                continue;
            }

            return response;
        }
    }

    private static bool IsTransient(HttpStatusCode status)
        => (int)status is 408 or 500 or 502 or 503 or 504;

    private static TimeSpan Backoff(int attempt)
        => TimeSpan.FromMilliseconds(250 * Math.Pow(2, attempt - 1) + Random.Shared.Next(0, 120));

    public async Task<ConnectionSettings> PinWorkspaceAsync(ConnectionSettings settings, CancellationToken ct = default,
        bool refresh = false)
    {
        if (settings.CommercialWorkspace is not null && !refresh)
            return settings;
        using var response = await GetAsync(settings, Url(settings, "/api/tally/connector/workspace/"), ct, preferAgent: true);
        if (response.StatusCode == HttpStatusCode.NotFound && !refresh)
            return settings;
        response.EnsureSuccessStatusCode();
        var body = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        var company = body.GetProperty("company_id").GetInt64();
        var workspace = body.GetProperty("workspace").GetString();
        if (company <= 0 || string.IsNullOrWhiteSpace(workspace))
            throw new InvalidOperationException("The backend did not identify the authorized workspace.");
        var intervals = body.TryGetProperty("poll_intervals", out var configured)
            ? configured.Deserialize<Dictionary<string, int?>>(Json) : null;
        var key = $"{company}:{workspace}";
        if (settings.CommercialWorkspace is { } existing && existing != key)
            throw new InvalidDataException("The XL Apparals workspace changed during the operation.");
        var pinned = settings.WithCommercialWorkspace(key, intervals);
        if (Guid.TryParse(settings.PairedCompanyIdentifier, out _) && body.TryGetProperty("connector_id", out var connector))
        {
            if (!Guid.TryParse(connector.GetString(), out var registered) || registered == Guid.Empty
                || (!string.IsNullOrEmpty(settings.AgentIdentifier)
                    && (!Guid.TryParse(settings.AgentIdentifier, out var saved) || saved != registered)))
                throw new InvalidDataException("The registered connector identity changed.");
            pinned.AgentIdentifier = registered.ToString("D");
        }
        if (body.TryGetProperty("business", out var business))
            pinned.BusinessName = business.GetString();
        if (Guid.TryParse(settings.PairedCompanyIdentifier, out var expected)
            && (!body.TryGetProperty("company_guid", out var actual) || !Guid.TryParse(actual.GetString(), out var observed)
                || observed != expected))
            throw new InvalidDataException("The paired company changed. Ask an administrator to check the XL Apparals workspace.");
        if (body.TryGetProperty("company_name", out var companyName))
            pinned.RegisteredCompanyName = companyName.GetString();
        if (ReadSuccessorRuntime(body) != settings.SuccessorRuntime)
            throw new InvalidDataException("The verified Tally source generation changed or its approval is unavailable.");
        pinned.ManagedFleet = body.TryGetProperty("managed_fleet", out var managed) && managed.ValueKind == JsonValueKind.True;
        if (body.TryGetProperty("preparation_only", out var preparation))
            pinned.PreparationOnly = preparation.GetBoolean();
        if (body.TryGetProperty("operational_company", out var operational))
            pinned.OperationalCompany = operational.GetBoolean();
        pinned.ApprovedXmlMaster = pinned.ManagedFleet && body.TryGetProperty("approved_xml_master", out var approved)
            && approved.ValueKind == JsonValueKind.True;
        pinned.MasterProfile = body.TryGetProperty("master_profile", out var profile) ? profile.GetString() : null;
        pinned.QueuedCustomerRefresh = null;
        if (body.TryGetProperty("queued_customer_refresh", out var queued)
            && queued.GetProperty("data_directory").GetString() is { Length: > 0 } directory
            && queued.GetProperty("provider_version").GetString() is { Length: > 0 } version)
            pinned.QueuedCustomerRefresh = ReadProviderRuntime(queued, directory, version);
        pinned.ManualDesktopRefresh = null;
        if (body.TryGetProperty("manual_desktop_refresh", out var manual)
            && manual.GetProperty("data_directory").GetString() is { Length: > 0 } manualDirectory
            && manual.GetProperty("provider_version").GetString() is { Length: > 0 } manualVersion)
            pinned.ManualDesktopRefresh = ReadProviderRuntime(manual, manualDirectory, manualVersion);
        pinned.ScheduledMasterRefreshDue = pinned.ApprovedXmlMaster && pinned.ManualDesktopRefresh is not null
            && body.TryGetProperty("scheduled_master_refresh_due", out var due) && due.ValueKind == JsonValueKind.True;
        pinned.InstalledOptionalSales = pinned.ManagedFleet && body.TryGetProperty("installed_optional_sales", out var optional)
            && optional.ValueKind == JsonValueKind.True;
        pinned.InstalledOptionalRequested = pinned.InstalledOptionalSales
            && body.TryGetProperty("installed_optional_requested", out var requested) && requested.ValueKind == JsonValueKind.True;
        pinned.InstalledOptionalUpdateRequired = pinned.InstalledOptionalSales
            && body.TryGetProperty("installed_optional_update_required", out var update) && update.ValueKind == JsonValueKind.True;
        pinned.InstalledOptionalObservationRequested = pinned.InstalledOptionalSales
            && body.TryGetProperty("installed_optional_observation_requested", out var observation)
            && observation.ValueKind == JsonValueKind.True;
        pinned.InterruptedOptionalObservation = pinned.InstalledOptionalSales
            && body.TryGetProperty("interrupted_optional_observation", out var interruptedObservation)
            && interruptedObservation.ValueKind == JsonValueKind.True;
        pinned.InvoiceSetupCheckRequested = pinned.ManagedFleet
            && body.TryGetProperty("invoice_setup_check_requested", out var setup) && setup.ValueKind == JsonValueKind.True;
        pinned.InvoiceSetupCheckWaiting = pinned.InvoiceSetupCheckRequested || pinned.ManagedFleet
            && body.TryGetProperty("invoice_setup_check_waiting", out var waiting) && waiting.ValueKind == JsonValueKind.True;
        pinned.FleetPause = body.TryGetProperty("fleet_pause", out var pause) ? pause.GetString() : null;
        return pinned;
    }

    private static CustomerRefreshRuntime ReadProviderRuntime(JsonElement body, string directory, string version) =>
        new(directory, version,
            body.TryGetProperty("executable_sha256", out var executable) ? executable.GetString() : null,
            body.TryGetProperty("compatibility_evidence", out var evidence) ? evidence.GetString() : null);

    internal static TallySuccessorRuntime? ReadSuccessorRuntime(JsonElement body) =>
        body.TryGetProperty("successor", out var source) && source.ValueKind == JsonValueKind.Object
            ? source.Deserialize<TallySuccessorRuntime>(Json) : null;

    internal async Task<TallySuccessorRuntime?> ReadSuccessorInvitationAsync(string origin, string code,
        Guid device, CancellationToken ct)
    {
        using var response = await PostJsonAsync(null,
            Url(new ConnectionSettings { BackendUrl = origin }, "/api/tally/connector/device-pairing/"),
            new { code, device, inspect_successor = true }, ct);
        response.EnsureSuccessStatusCode();
        return ReadSuccessorRuntime(await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct));
    }

    internal async Task<JsonElement> RedeemDeviceAsync(string origin, string code, Guid device,
        CompanyXmlObservation? observation, CancellationToken ct, TallySuccessorRuntime? successor = null)
    {
        using var response = await SendAsync(null, HttpMethod.Post,
            Url(new ConnectionSettings { BackendUrl = origin }, "/api/tally/connector/device-pairing/"),
            observation is null ? JsonContent.Create(new { code, device }) : JsonContent.Create(new
            {
                code, device, observed_guid = observation.Guid, observed_company = observation.Company,
                payload_sha256 = observation.PayloadSha256, successor_observation = successor
            }), ct);
        if (observation is not null && response.StatusCode == HttpStatusCode.Forbidden)
        {
            var error = await BackendErrorReader.ReadAsync(response, "device enrollment", ct);
            if (error.Detail.StartsWith("This Tally company ID is already registered.", StringComparison.Ordinal))
                throw new ConnectorEnrollmentException("Device enrollment",
                    "This Tally company already has a registration. Use its saved connector setup or request source review in Tally Integration.");
        }
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
    }

    internal Task<string> IssueDeviceCodeWithAdminAsync(string origin, string email, string password, Guid device,
        CancellationToken ct, LocalTallyCompany? prepareCompany = null, ConnectionSettings? existing = null) =>
        WithAdminWorkspaceAsync(origin, email, password, ct, async admin =>
        {
            if (existing is not null && (await PinWorkspaceAsync(existing, ct)).CommercialWorkspace != admin.CommercialWorkspace)
                throw new InvalidOperationException("Use an administrator account from this device's existing business.");
            return await IssueDeviceCodeAsync(admin, device, ct, prepareCompany);
        });

    internal async Task<string> IssueDeviceCodeAsync(ConnectionSettings admin, Guid device, CancellationToken ct,
        LocalTallyCompany? prepareCompany = null)
    {
        object request = prepareCompany is { } selected
            ? new { device, action = "prepare_company", company_guid = selected.Id, company_name = selected.Name }
            : new { device };
        using var issued = await EnrollmentRequestAsync("Device enrollment invitation",
            () => PostJsonAsync(admin, Url(admin, "/api/tally/device-pairing/"), request, ct, preferAgent: true), ct);
        var result = await issued.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        return result.GetProperty("code").GetString()
            ?? throw new InvalidDataException("The backend did not authorize this device.");
    }

    internal async Task<T> WithAdminWorkspaceAsync<T>(string origin, string email, string password,
        CancellationToken ct, Func<ConnectionSettings, Task<T>> action)
    {
        if (!Uri.TryCreate(origin, UriKind.Absolute, out var uri) || uri.Scheme != Uri.UriSchemeHttps)
            throw new InvalidOperationException("Use the HTTPS XL Apparals connector to sign in.");
        var admin = new ConnectionSettings { BackendUrl = origin };
        using var signIn = await EnrollmentRequestAsync("Administrator sign-in",
            () => PostJsonAsync(null, Url(admin, "/api/auth/login/"), new { email, password, session_mode = "rotating" }, ct), ct, signIn: true);
        if (signIn.StatusCode is HttpStatusCode.BadRequest or HttpStatusCode.Unauthorized)
            throw new InvalidOperationException("The admin email or password was not accepted.");
        var session = await signIn.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        if (!session.TryGetProperty("access", out var token) || string.IsNullOrWhiteSpace(token.GetString()))
            throw new InvalidOperationException("Sign in as an administrator linked to this XL Apparals workspace.");
        // The administrator session is transient. Persist only the resulting device credential.
        admin.AuthToken = token.GetString();
        try
        {
            if (!session.TryGetProperty("role", out var role) || role.GetString() != "ADMIN"
                || !session.TryGetProperty("brand_id", out var brand) || brand.ValueKind != JsonValueKind.Number
                || !brand.TryGetInt64(out var company) || company <= 0)
                throw new InvalidOperationException("Sign in as an administrator linked to this XL Apparals workspace.");
            using var state = await EnrollmentRequestAsync("Enrollment workspace lookup",
                () => GetAsync(admin, Url(admin, "/api/sync/state/"), ct, preferAgent: true), ct);
            var context = await state.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            if (context.GetProperty("company_id").GetInt64() != company
                || context.GetProperty("workspace").GetString() is not { Length: > 0 } workspace)
                throw new InvalidOperationException("The backend did not identify the administrator's workspace.");
            return await action(admin.WithCommercialWorkspace($"{company}:{workspace}"));
        }
        finally
        {
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(3));
                using var revoked = await PostJsonAsync(admin, Url(admin, "/api/auth/logout/"), new { }, timeout.Token, preferAgent: true);
                if (!revoked.IsSuccessStatusCode)
                    _logger.LogWarning("The backend did not acknowledge connector sign-in session revocation.");
            }
            catch (Exception error) when (error is HttpRequestException or OperationCanceledException)
            {
                _logger.LogWarning("The connector sign-in session could not be revoked immediately.");
            }
            admin.AuthToken = null;
        }
    }

    private static async Task<HttpResponseMessage> EnrollmentRequestAsync(string stage,
        Func<Task<HttpResponseMessage>> send, CancellationToken ct, bool signIn = false)
    {
        try
        {
            var response = await send();
            if (response.IsSuccessStatusCode || signIn && response.StatusCode is HttpStatusCode.BadRequest or HttpStatusCode.Unauthorized)
                return response;
            using (response)
                throw ConnectorEnrollmentException.Backend(stage,
                    new HttpRequestException("XL Apparals declined the request.", null, response.StatusCode));
        }
        catch (Exception ex) when (!ct.IsCancellationRequested && ex is HttpRequestException or OperationCanceledException)
        {
            throw ConnectorEnrollmentException.Backend(stage, ex);
        }
    }

    internal async Task<(string[] Evidence, int? LedgerCount, DateTimeOffset? LastSync, string? RequestState, bool InitialFinancialPending)>
        ReadSyncOverviewAsync(ConnectionSettings settings, CancellationToken ct)
    {
        var scoped = await PinWorkspaceAsync(settings, ct);
        if (scoped.CommercialWorkspace is null) return ([], null, null, null, false);
        using var response = await GetAsync(scoped, Url(scoped, "/api/tally/connector/workspace/?sync_status=true"), ct, preferAgent: true);
        response.EnsureSuccessStatusCode();
        var body = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        var evidence = body.TryGetProperty("synchronization_status", out var lines) ? lines.Deserialize<string[]>() ?? [] : [];
        if (!body.TryGetProperty("sync_summary", out var summary) || summary.ValueKind != JsonValueKind.Object)
            return (evidence, null, null, null, false);
        return (evidence,
            summary.TryGetProperty("ledger_count", out var count) && count.ValueKind == JsonValueKind.Number
                && count.TryGetInt32(out var ledgers) && ledgers >= 0 ? ledgers : null,
            summary.TryGetProperty("last_sync", out var stamp) && stamp.ValueKind == JsonValueKind.String
                && stamp.TryGetDateTimeOffset(out var sync) ? sync : null,
            summary.TryGetProperty("request_state", out var state) && state.ValueKind == JsonValueKind.String
                ? state.GetString() : null,
            summary.TryGetProperty("initial_financial_pending", out var pending) && pending.ValueKind == JsonValueKind.True);
    }

    internal async Task<JsonElement> FleetAsync(ConnectionSettings settings, object body, CancellationToken ct)
    {
        using var response = await PostJsonAsync(settings, Url(settings, "/api/tally/connector/fleet/"),
            body, ct, preferAgent: true);
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
    }

    public async Task<CompanyIdentityChallenge?> ReadIdentityChallengeAsync(ConnectionSettings settings, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(settings.AuthToken))
            return null;
        using var response = await GetAsync(settings, Url(settings, "/api/tally/connector/identity-challenges/"), ct, preferAgent: true);
        if (response.StatusCode == HttpStatusCode.NotFound)
            return null;
        response.EnsureSuccessStatusCode();
        var body = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        var challenge = body.GetProperty("challenge");
        return challenge.ValueKind == JsonValueKind.Null ? null : new CompanyIdentityChallenge(
            challenge.GetProperty("id").GetGuid(), challenge.GetProperty("company_selector").GetString() ?? "");
    }

    public async Task ReportIdentityAsync(ConnectionSettings settings, Guid id, CompanyXmlObservation observation, CancellationToken ct)
    {
        using var response = await PostJsonAsync(settings, Url(settings, $"/api/tally/connector/identity-challenges/{id}/"),
            new
            {
                observed_guid = observation.Guid,
                observed_company = observation.Company,
                payload_sha256 = observation.PayloadSha256,
            }, ct, preferAgent: true);
        response.EnsureSuccessStatusCode();
    }

    public async Task<SyncRequestResult> ClaimSyncRequestAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        try
        {

            var url = ConnectorUrlWithCompany(settings, "/api/tally/connector/sync-requests/");
            if (settings.QueuedCustomerRefresh is null)
                url += (url.Contains('?') ? "&" : "?") + "supports_master_schedule=true";
            using var response = await SendWithRetryAsync(
                token => GetAsync(settings, url, token, preferAgent: IsManaged(settings)),
                "sync request claim", idempotent: false, ct);
            if (!response.IsSuccessStatusCode)
                return new SyncRequestResult { Message = await ReadMessageAsync(response, "sync request claim", ct) };
            var json = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            if (!json.TryGetProperty("request", out var request) || request.ValueKind == JsonValueKind.Null)
                return new SyncRequestResult { Message = json.TryGetProperty("scheduling", out var state)
                    && state.TryGetProperty("action", out var action) && action.ValueKind == JsonValueKind.String
                    ? action.GetString()! : "" };
            return new SyncRequestResult
            {
                Found = true,
                RequestId = request.GetProperty("id").GetInt64(),
                Lease = request.TryGetProperty("lease", out var lease) ? lease.GetString() : null,
                Status = request.GetProperty("status").GetString() ?? ""
            };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally sync request claim failed ({ErrorType})", ex.GetType().Name);
            return new SyncRequestResult { Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<bool> ReportSyncRequestAsync(ConnectionSettings settings, long requestId, bool success, string? error = null, CancellationToken ct = default)
    {

        var body = new
        {
            status = success ? "COMPLETED" : "FAILED",
            error_message = string.IsNullOrEmpty(error) ? "" : "Connector operation unsuccessful.",
            tally_company_identifier = settings.TallyCompanyIdentifier ?? "",
            failure = error is "identity_mismatch" or "provider_unavailable" or "reference_changed" or "verification_pending" ? error : null,
            provider_finished = error is "identity_mismatch" or "provider_unavailable" or "reference_changed" or "verification_pending",
        };
        using var response = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, $"/api/tally/connector/sync-requests/{requestId}/report/"), body, token, preferAgent: IsManaged(settings)),
            "sync request report", idempotent: true, ct);
        return response.IsSuccessStatusCode;
    }

    public async Task<InvoiceSyncJobResult> ClaimInvoiceJobAsync(ConnectionSettings settings, CancellationToken ct = default)
    {

        var claimUrl = ConnectorUrlWithCompany(settings, "/api/tally/connector/invoice-sync/");
        claimUrl += (claimUrl.Contains('?') ? "&" : "?") + "supports_invoice_reconciliation=true";
        using var response = await SendWithRetryAsync(
            token => GetAsync(settings, claimUrl, token, preferAgent: true),
            "invoice job claim", idempotent: false, ct);
        if (!response.IsSuccessStatusCode)
            return new InvoiceSyncJobResult { Message = await ReadMessageAsync(response, "invoice job claim", ct) };
        var json = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        if (!json.TryGetProperty("job", out var job) || job.ValueKind == JsonValueKind.Null)
            return new InvoiceSyncJobResult();
        return new InvoiceSyncJobResult
        {
            Found = true,
            JobId = job.GetProperty("id").GetInt64(),
            ClaimAttempt = job.TryGetProperty("attempt_count", out var attempt) ? attempt.GetInt32() : 0,
            WritesEnabled = job.TryGetProperty("outbound_writes_enabled", out var enabled) && enabled.GetBoolean(),
            InvoiceNumber = job.TryGetProperty("invoice_number", out var number) ? number.GetString() ?? "" : "",
            LedgerName = job.TryGetProperty("ledger_name", out var ledger) ? ledger.GetString() ?? "" : "",
            Invoice = ParseOutboundInvoice(job),
            ReconciliationOnly = job.TryGetProperty("reconciliation_only", out var reconcile) && reconcile.GetBoolean(),
            JobType = job.TryGetProperty("job_type", out var jobType)
                ? jobType.GetString() ?? "STANDARD" : "STANDARD",
            TestImportEnabled = job.TryGetProperty("test_import_enabled", out var testEnabled)
                && testEnabled.GetBoolean(),
            TestCompanyVerified = job.TryGetProperty("test_company", out var testCompany)
                && testCompany.TryGetProperty("verified_identifier", out var verified)
                && !string.IsNullOrWhiteSpace(verified.GetString())
                && testCompany.TryGetProperty("authorized", out var authorized)
                && authorized.GetBoolean(),
            OptionalVoucherEnabled = job.TryGetProperty("optional_voucher_enabled", out var optionalEnabled)
                && optionalEnabled.GetBoolean(),
            SyncIntent = job.TryGetProperty("sync_intent", out var syncIntent)
                ? syncIntent.GetString() ?? "REGULAR" : "REGULAR",
            VoucherState = job.TryGetProperty("voucher_state", out var voucherState)
                ? voucherState.GetString() ?? "UNKNOWN" : "UNKNOWN",
            TallyVoucherIdentifier = job.TryGetProperty("tally_voucher_identifier", out var voucherIdentifier)
                ? voucherIdentifier.GetString() ?? string.Empty : string.Empty,
        };
    }

    private static string TallyRegistrationType(string value) => value.ToUpperInvariant() switch
    {
        "REGULAR" or "TAXABLE" => "Regular",
        "COMPOSITION" => "Composition",
        "UNREGISTERED" or "COMPOSITION_UNREGISTERED" => "Unregistered",
        "CONSUMER" => "Consumer",
        "OTHER" => "Others",
        _ => value,
    };

    internal static OutboundInvoice? ParseOutboundInvoice(JsonElement job)
    {
        if (!job.TryGetProperty("invoice_snapshot", out var snapshot) ||
            snapshot.ValueKind != JsonValueKind.Object)
            return null;
        var invoice = new OutboundInvoice
        {
            TallyCompanyName = snapshot.TryGetProperty("tally_company_name", out var companyName) ? companyName.GetString() ?? "" : "",
            TallyCompanyIdentifier = snapshot.TryGetProperty("tally_company_identifier", out var companyId) ? companyId.GetString() ?? "" : "",
            TallyCompanyGuid = snapshot.TryGetProperty("tally_company_guid", out var companyGuid) ? companyGuid.GetString() ?? "" : "",
            GstRegistrationType = snapshot.TryGetProperty("customer_gst_registration_type", out var registration)
                ? TallyRegistrationType(registration.GetString() ?? "") : "",
            SupplyClassification = snapshot.TryGetProperty("supply_classification", out var supply) ? supply.GetString() ?? "" : "",
            InvoiceNumber = snapshot.GetProperty("invoice_number").GetString() ?? "",
            InvoiceDate = snapshot.GetProperty("invoice_date").GetString() ?? "",
            InvoiceRepresentation = snapshot.TryGetProperty("invoice_representation", out var representation)
                ? representation.GetString() ?? "" : "",
            InvoiceTaxMode = snapshot.TryGetProperty("invoice_tax_mode", out var taxMode)
                ? taxMode.GetString() ?? "NORMAL_GST" : "NORMAL_GST",
            GstTreatment = snapshot.TryGetProperty("gst_treatment", out var treatment) ? treatment.GetString() ?? "" : "",
            SyncIntent = job.TryGetProperty("sync_intent", out var syncIntent)
                ? syncIntent.GetString() ?? "REGULAR" : "REGULAR",
            CustomerName = snapshot.GetProperty("customer_name").GetString() ?? "",
            LedgerName = snapshot.GetProperty("ledger_name").GetString() ?? "",
            ExternalReference = snapshot.GetProperty("external_reference").GetString() ?? "",
            CustomerGstin = snapshot.TryGetProperty("customer_gstin", out var gstin) ? gstin.GetString() ?? "" : "",
            PlaceOfSupply = snapshot.TryGetProperty("place_of_supply", out var pos) ? pos.GetString() ?? "" : "",
            Total = decimal.Parse(snapshot.GetProperty("total").GetString() ?? "0", CultureInfo.InvariantCulture),
        };
        if (snapshot.TryGetProperty("sales_rule", out var salesRule)
            && salesRule.GetProperty("treatment").GetString() != invoice.GstTreatment)
            throw new InvalidOperationException("The invoice GST treatment differs from the approved Sales Rule.");
        if (snapshot.TryGetProperty("bill_wise", out var explicitBillWise))
            invoice.PartyBillWise = explicitBillWise.GetBoolean();
        if (snapshot.TryGetProperty("bill_allocation_policy", out var billPolicy))
        {
            if (billPolicy.GetString() != "TALLY" || !snapshot.TryGetProperty("bill_allocations", out var allocations)
                || allocations.ValueKind != JsonValueKind.Array || allocations.GetArrayLength() != 0)
                throw new InvalidOperationException("The Tally-managed invoice must not supply a bill allocation.");
            invoice.TallyManagesBillAllocations = true;
        }
        if (snapshot.TryGetProperty("accounting_config", out var config))
        {
            invoice.VoucherClass = config.TryGetProperty("voucher_class", out var voucherClass) ? voucherClass.GetString() ?? "" : "";
            invoice.VoucherType = config.TryGetProperty("voucher_type", out var type)
                ? type.GetString() ?? "" : "";
            invoice.SalesLedger = config.TryGetProperty("sales_ledger", out var sales)
                ? sales.GetString() ?? "" : "";
            invoice.VoucherMode = config.TryGetProperty("voucher_mode", out var mode)
                ? mode.GetString() ?? "" : invoice.InvoiceRepresentation;
            invoice.Unit = config.TryGetProperty("unit", out var unit)
                ? unit.GetString() ?? "" : "";
            invoice.AccountingVoucherVerified = config.TryGetProperty("accounting_voucher_verified", out var avv)
                && avv.GetBoolean();
            invoice.TallyStockDeductionAllowed = config.TryGetProperty("tally_stock_deduction_allowed", out var tsd)
                && tsd.GetBoolean();
        }
        if (snapshot.TryGetProperty("installed_gst_item_invoice", out var contract))
        {
            var contractBillWise = contract.GetProperty("bill_wise").GetBoolean();
            if (snapshot.TryGetProperty("bill_wise", out _) && invoice.PartyBillWise != contractBillWise)
                throw new InvalidOperationException("The approved invoice has conflicting bill-wise evidence.");
            invoice.PartyBillWise = contractBillWise;
            invoice.Godown = contract.GetProperty("godown").GetString() ?? "";
            invoice.BatchName = contract.GetProperty("batch").GetString() ?? "";
            invoice.TrackingNumber = contract.GetProperty("tracking").GetString() ?? "";
        }
        if (snapshot.TryGetProperty("installed_gst_accounting_invoice", out var accounting))
        {
            var accountingBillWise = accounting.GetProperty("bill_wise").GetBoolean();
            if (invoice.InvoiceRepresentation != "ACCOUNTING" || !invoice.AccountingVoucherVerified
                || !invoice.TallyManagesBillAllocations || contract.ValueKind != JsonValueKind.Undefined
                || !snapshot.TryGetProperty("bill_wise", out _) || invoice.PartyBillWise != accountingBillWise)
                throw new InvalidOperationException("The approved Accounting Invoice has conflicting mode or bill-wise evidence.");
        }
        if (snapshot.TryGetProperty("stock_allocation", out var allocation))
        {
            if (accounting.ValueKind != JsonValueKind.Undefined &&
                (allocation.ValueKind != JsonValueKind.Object || allocation.EnumerateObject().Any()))
                throw new InvalidOperationException("An Accounting Invoice must not authorize a stock allocation.");
        }
        if (allocation.ValueKind != JsonValueKind.Undefined && accounting.ValueKind == JsonValueKind.Undefined)
        {
            var godown = allocation.GetProperty("godown").GetString() ?? "";
            var batch = allocation.GetProperty("batch").GetString() ?? "";
            var tracking = allocation.GetProperty("tracking").GetString() ?? "";
            if (new[] { godown, batch, tracking }.Any(string.IsNullOrWhiteSpace) ||
                contract.ValueKind != JsonValueKind.Undefined && (invoice.Godown, invoice.BatchName, invoice.TrackingNumber) != (godown, batch, tracking))
                throw new InvalidOperationException("The invoice has incomplete or conflicting stock allocation evidence.");
            (invoice.Godown, invoice.BatchName, invoice.TrackingNumber) = (godown, batch, tracking);
        }
        if (snapshot.TryGetProperty("grouped_lines", out var lines))
        {
            foreach (var line in lines.EnumerateArray())
                invoice.Lines.Add(new OutboundInvoiceLine
                {
                    Rate = decimal.Parse(line.GetProperty("rate").GetString() ?? "0", CultureInfo.InvariantCulture),
                    QuantityPieces = line.GetProperty("quantity_pieces").GetDecimal(),
                    Amount = decimal.Parse(line.GetProperty("amount").GetString() ?? "0", CultureInfo.InvariantCulture),
                    SalesLedger = line.TryGetProperty("sales_ledger", out var lineLedger)
                        ? lineLedger.GetString() ?? invoice.SalesLedger : invoice.SalesLedger,
                    StockItemName = line.TryGetProperty("tally_stock_item_name", out var stockName)
                        ? stockName.GetString() ?? ""
                        : line.TryGetProperty("verified_tally_stock_identity", out var stockItem)
                            ? stockItem.GetString() ?? "" : "",
                    Unit = line.TryGetProperty("unit", out var lineUnit)
                        ? lineUnit.GetString() ?? "" : invoice.Unit,
                    Hsn = line.TryGetProperty("hsn", out var hsn)
                        ? hsn.GetString() ?? "" : "",
                    GstRate = line.TryGetProperty("gst_rate", out var gstRate)
                        ? gstRate.GetString() ?? "" : "",
                });
        }
        if (snapshot.TryGetProperty("tax_allocations", out var taxes))
            foreach (var tax in taxes.EnumerateArray())
                invoice.TaxAllocations.Add(new OutboundTaxAllocation {
                    Ledger = tax.GetProperty("ledger").GetString() ?? "",
                    Rate = decimal.Parse(tax.GetProperty("rate").GetString() ?? "0", CultureInfo.InvariantCulture),
                    Amount = decimal.Parse(tax.GetProperty("amount").GetString() ?? "0", CultureInfo.InvariantCulture),
                });
        if (snapshot.TryGetProperty("round_off", out var adjustment))
        {
            if (adjustment.ValueKind != JsonValueKind.Object || adjustment.EnumerateObject().Count() != 2
                || !adjustment.TryGetProperty("ledger", out var ledger) || ledger.ValueKind != JsonValueKind.String
                || !adjustment.TryGetProperty("amount", out var amount) || amount.ValueKind != JsonValueKind.String
                || !decimal.TryParse(amount.GetString(), NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint,
                    CultureInfo.InvariantCulture, out var value))
                throw new InvalidOperationException("The approved invoice has an invalid round-off allocation.");
            invoice.RoundOff = new OutboundRoundOff(ledger.GetString()!, value);
        }
        var hasCalculation = snapshot.TryGetProperty("class_calculation", out var calculation);
        var hasPartyLocation = snapshot.TryGetProperty("party_location", out var partyLocation);
        if ((hasCalculation || hasPartyLocation) &&
            (!snapshot.TryGetProperty("execution_setup_check", out var check) || !check.TryGetInt64(out var request)
                || request <= 0 || snapshot.TryGetProperty("wire_sha256", out _)))
            throw new InvalidOperationException("Native GST details require verified setup on the current Optional invoice.");
        if (hasPartyLocation)
        {
            var country = partyLocation.GetProperty("country").GetString();
            var state = partyLocation.GetProperty("state").GetString();
            if (string.IsNullOrWhiteSpace(country) || string.IsNullOrWhiteSpace(state))
                throw new InvalidOperationException("The approved GST buyer location is incomplete.");
            invoice.PartyLocation = new(country, state);
        }
        if (hasCalculation)
        {
            var gst = calculation.GetProperty("gst_ledgers").EnumerateArray().ToDictionary(
                row => row.GetProperty("ledger").GetString()!, row => row.GetProperty("remove_zero").GetBoolean(),
                StringComparer.Ordinal);
            var rounding = calculation.GetProperty("rounding");
            invoice.ClassCalculation = new(gst, rounding.ValueKind == JsonValueKind.Null ? null :
                new(rounding.GetProperty("ledger").GetString()!,
                    decimal.Parse(rounding.GetProperty("increment").ToString(), CultureInfo.InvariantCulture)));
        }
        return invoice;
    }

    public async Task<bool> ReportInvoiceJobAsync(
        ConnectionSettings settings,
        long jobId,
        string status,
        string? error = null,
        string? voucherIdentifier = null,
        string? tallyVoucherNumber = null,
        string? tallyVoucherDate = null,
        object? reconciliationDetails = null,
        CancellationToken ct = default,
        bool? isOptional = null,
        string? voucherState = null)
    {

        var body = new
        {
            status,
            error_message = string.IsNullOrEmpty(error) ? "" : "Connector operation unsuccessful.",
            tally_voucher_identifier = voucherIdentifier ?? "",
            tally_voucher_number = tallyVoucherNumber ?? "",
            tally_voucher_date = tallyVoucherDate ?? "",
            reconciliation_details = reconciliationDetails,
            is_optional = isOptional,
            voucher_state = voucherState ?? "",
            reconciliation_status = status == "SYNCED" ? "VERIFIED" : status == "NEEDS_REVIEW" ? "REQUIRED" : "",
            error_code = status == "FAILED" ? "VALIDATION_FAILED" : status == "NEEDS_REVIEW" ? "OUTCOME_UNKNOWN" : "",
            tally_company_identifier = settings.TallyCompanyIdentifier ?? "",
        };
        using var response = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, $"/api/tally/connector/invoice-sync/{jobId}/report/"), body, token, preferAgent: true),
            "invoice job report", idempotent: true, ct);
        if (!response.IsSuccessStatusCode)
            throw new InvalidOperationException(await ReadMessageAsync(response, "invoice job report", ct));
        return true;
    }

    public async Task<LedgerSyncJobResult> ClaimLedgerJobAsync(ConnectionSettings settings, CancellationToken ct = default)
    {

        using var response = await SendWithRetryAsync(
            token => GetAsync(settings, ConnectorUrlWithCompany(settings, "/api/tally/connector/ledger-sync/"), token),
            "ledger job claim", idempotent: false, ct);
        if (!response.IsSuccessStatusCode)
            return new LedgerSyncJobResult { Message = await ReadMessageAsync(response, "ledger job claim", ct) };
        var json = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
        if (!json.TryGetProperty("job", out var job) || job.ValueKind == JsonValueKind.Null)
            return new LedgerSyncJobResult();
        return new LedgerSyncJobResult
        {
            Found = true,
            JobId = job.GetProperty("id").GetInt64(),
            BrandId = job.TryGetProperty("company_id", out var brand) && brand.TryGetInt64(out var brandId) ? brandId : 0,
            ConnectionId = job.TryGetProperty("connection", out var connection) && connection.TryGetInt64(out var connectionId) ? connectionId : 0,
            WorkspaceRevision = job.TryGetProperty("workspace_revision", out var revision) && revision.ValueKind == JsonValueKind.Number
                ? revision.GetInt64() : null,
            SnapshotDigest = job.TryGetProperty("snapshot_sha256", out var digest) ? digest.GetString() ?? "" : "",
            ClaimAttempt = job.TryGetProperty("attempt_count", out var attempt) ? attempt.GetInt32() : 0,
            WritesEnabled = job.TryGetProperty("outbound_writes_enabled", out var enabled) && enabled.GetBoolean(),
            Operation = job.TryGetProperty("operation", out var operation) ? operation.GetString() ?? "" : "",
            CustomerName = job.TryGetProperty("customer_name", out var name) ? name.GetString() ?? "" : "",
            Ledger = ParseOutboundLedger(job),
            JobType = job.TryGetProperty("job_type", out var jobType)
                ? jobType.GetString() ?? "STANDARD" : "STANDARD",
            TestImportEnabled = job.TryGetProperty("test_import_enabled", out var testEnabled)
                && testEnabled.GetBoolean(),
            TestCompanyVerified = job.TryGetProperty("test_company", out var testCompany)
                && testCompany.TryGetProperty("verified_identifier", out var verified)
                && !string.IsNullOrWhiteSpace(verified.GetString()),
        };
    }

    private static OutboundLedger? ParseOutboundLedger(JsonElement job)
    {
        if (!job.TryGetProperty("ledger_snapshot", out var snapshot) ||
            snapshot.ValueKind != JsonValueKind.Object)
            return null;
        string Str(string key) => snapshot.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String
            ? v.GetString() ?? "" : "";
        return new OutboundLedger
        {
            Name = Str("name"),
            Group = Str("group"),
            GroupGuid = Str("group_guid"),
            CompanyGuid = Str("company_guid"),
            Gstin = Str("gstin"),
            Address = Str("address"),
            State = Str("state"),
            Country = Str("country"),
            Pincode = Str("pincode"),
            Pan = Str("pan"),
            GstRegistrationType = Str("gst_registration_type"),
            ExistingIdentifier = Str("existing_identifier"),
            Overwrite = job.TryGetProperty("operation", out var op)
                && string.Equals(op.GetString(), "UPDATE", StringComparison.OrdinalIgnoreCase),
        };
    }

    public async Task<bool> ReportLedgerJobAsync(
        ConnectionSettings settings,
        long jobId,
        string status,
        string? error = null,
        string? ledgerIdentifier = null,
        CancellationToken ct = default)
    {

        var body = new
        {
            status,
            error_message = string.IsNullOrEmpty(error) ? "" : "Connector operation unsuccessful.",
            tally_ledger_identifier = ledgerIdentifier ?? "",
            snapshot_sha256 = settings.LedgerSnapshotDigest,
            error_code = status == "FAILED" ? "VALIDATION_FAILED" : status == "NEEDS_REVIEW" ? "OUTCOME_UNKNOWN" : "",
            tally_company_identifier = settings.TallyCompanyIdentifier ?? "",
        };
        using var response = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, $"/api/tally/connector/ledger-sync/{jobId}/report/"), body, token),
            "ledger job report", idempotent: true, ct);
        return response.IsSuccessStatusCode;
    }

    /// <summary>Builds a short, HTML-free, secret-redacted error message.</summary>
    private static Task<string> ReadMessageAsync(HttpResponseMessage response, string operation, CancellationToken ct)
        => Task.FromResult($"Backend {operation} failed (HTTP {(int)response.StatusCode}).");

    public async Task<ConnectorContextResult> GetContextAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        try
        {

            using var resp = await SendWithRetryAsync(
                token => GetAsync(settings, Url(settings, "/api/tally/connector/context/"), token),
                "connector context", idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
                return new ConnectorContextResult { Success = false, Message = await ReadMessageAsync(resp, "connector context", ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            string business = string.Empty;
            if (json.TryGetProperty("business", out var b) && b.ValueKind == JsonValueKind.Object &&
                b.TryGetProperty("name", out var bn))
                business = bn.GetString() ?? string.Empty;
            return new ConnectorContextResult { Success = true, BusinessName = business };
        }
        catch (JsonException)
        {
            return new ConnectorContextResult { Success = false, Message = "The backend returned an unexpected response for the connector context." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally connector context fetch failed ({ErrorType})", ex.GetType().Name);
            return new ConnectorContextResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<ConnectorMapResult> MapCompanyAsync(ConnectionSettings settings, string identifier, string name, CancellationToken ct = default)
    {
        try
        {

            var body = new
            {
                tally_company_identifier = identifier,
                tally_company_name = name
            };
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(settings, Url(settings, "/api/tally/connector/map/"), body, token),
                "company mapping", idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
                return new ConnectorMapResult { Success = false, Message = await ReadMessageAsync(resp, "company mapping", ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            string business = string.Empty;
            string cname = string.Empty;
            string cid = string.Empty;
            if (json.TryGetProperty("business", out var b) && b.ValueKind == JsonValueKind.Object &&
                b.TryGetProperty("name", out var bn))
                business = bn.GetString() ?? string.Empty;
            if (json.TryGetProperty("connection", out var c) && c.ValueKind == JsonValueKind.Object)
            {
                if (c.TryGetProperty("external_id", out var ce)) cid = ce.GetString() ?? string.Empty;
                if (c.TryGetProperty("name", out var cn)) cname = cn.GetString() ?? string.Empty;
            }
            return new ConnectorMapResult { Success = true, BusinessName = business, Identifier = cid, CompanyName = cname };
        }
        catch (JsonException)
        {
            return new ConnectorMapResult { Success = false, Message = "The backend returned an unexpected response while mapping the company." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally connector map failed ({ErrorType})", ex.GetType().Name);
            return new ConnectorMapResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<SyncRegistrationResult> RegisterAsync(ConnectionSettings settings, CancellationToken ct = default)
    {
        try
        {
            if (string.IsNullOrWhiteSpace(settings.AgentIdentifier) || string.IsNullOrWhiteSpace(settings.TallyCompanyIdentifier))
                return new SyncRegistrationResult { Success = false, Message = "Missing agent identifier or Tally company identifier." };
            var body = new
            {
                agent_identifier = settings.AgentIdentifier,
                registration_key = settings.AuthToken ?? string.Empty,
                tally_company_identifier = settings.TallyCompanyIdentifier,
                tally_company_name = settings.CompanyName ?? string.Empty,
                name = Environment.MachineName,
                machine_name = Environment.MachineName,
                app_version = settings.AppVersion ?? "1.0.0"
            };
            // Registration issues a one-time token, so it must never be retried.
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(null, Url(settings, "/api/tally/agents/register/"), body, token),
                "agent registration", idempotent: false, ct);
            if (!resp.IsSuccessStatusCode)
                return new SyncRegistrationResult { Success = false, Message = await ReadMessageAsync(resp, "agent registration", ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            var token = json.TryGetProperty("token", out var t) ? t.GetString() ?? "" : "";
            return new SyncRegistrationResult { Success = !string.IsNullOrWhiteSpace(token), Token = token, Message = token.Length > 0 ? "Registered" : "No token" };
        }
        catch (JsonException)
        {
            return new SyncRegistrationResult { Success = false, Message = "The backend returned an unexpected response during registration." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally backend registration failed ({ErrorType})", ex.GetType().Name);
            return new SyncRegistrationResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public Task<SyncStartResult> StartSyncAsync(
        ConnectionSettings settings,
        DateTime sourceSnapshotAt,
        int expectedBatches,
        int totalLedgerCount,
        CancellationToken ct = default)
        => StartSyncCoreAsync(settings, sourceSnapshotAt, expectedBatches, totalLedgerCount, 0, 0, ct);

    public Task<SyncStartResult> StartSyncWithVouchersAsync(
        ConnectionSettings settings,
        DateTime sourceSnapshotAt,
        int expectedBatches,
        int totalLedgerCount,
        int expectedVoucherBatches,
        int totalVoucherCount,
        CancellationToken ct = default)
        => StartSyncCoreAsync(
            settings,
            sourceSnapshotAt,
            expectedBatches,
            totalLedgerCount,
            expectedVoucherBatches,
            totalVoucherCount,
            ct);

    private Task<SyncStartResult> StartSyncCoreAsync(
        ConnectionSettings settings,
        DateTime sourceSnapshotAt,
        int expectedBatches,
        int totalLedgerCount,
        int expectedVoucherBatches,
        int totalVoucherCount,
        CancellationToken ct) => StartSyncPayloadAsync(settings, new
            {
                source_snapshot_at = sourceSnapshotAt.ToUniversalTime().ToString("O"),
                tally_company_identifier = settings.TallyCompanyIdentifier ?? "",
                agent_identifier = string.IsNullOrWhiteSpace(settings.AgentIdentifier)
                    ? null
                    : settings.AgentIdentifier,
                sync_request_id = settings.SyncRequestId,
                expected_batches = expectedBatches,
                total_ledger_count = totalLedgerCount,
                expected_voucher_batches = expectedVoucherBatches,
                total_voucher_count = totalVoucherCount
            }, ct);

    internal Task<SyncStartResult> StartSyntheticFinancialCaptureAsync(ConnectionSettings settings, SyntheticFinancialCapture capture,
        CancellationToken ct = default) => StartSyncPayloadAsync(settings, capture.History is { } history ? new
    {
        source_snapshot_at = capture.AsOf.ToString("O"),
        tally_company_identifier = settings.TallyCompanyIdentifier,
        expected_batches = 0,
        total_ledger_count = 0,
        expected_voucher_batches = 1,
        total_voucher_count = history.Vouchers.Length,
        financial_capture = new
        {
            protocol = "SYNTHETIC_FINANCE_V1", transport = "XML", company_guid = capture.Company,
            capture_type = capture.Type, completeness = capture.Completeness, envelope_sha256 = capture.EnvelopeSha256,
            period_start = history.PeriodStart, period_end = history.PeriodEnd, accounting_date = history.AccountingDate,
            bill_count = history.Bills.Length, voucher_categories = history.Categories,
        },
    } : (object)new
    {
        source_snapshot_at = capture.AsOf.ToString("O"),
        tally_company_identifier = settings.TallyCompanyIdentifier,
        expected_batches = 1,
        total_ledger_count = capture.Rows.Count,
        financial_capture = new
        {
            protocol = "SYNTHETIC_FINANCE_V1", transport = "XML", company_guid = capture.Company,
            capture_type = capture.Type, completeness = capture.Completeness, envelope_sha256 = capture.EnvelopeSha256,
        },
    }, ct, preferAgent: true);

    internal async Task<bool> UploadSyntheticFinancialCaptureAsync(ConnectionSettings settings, Guid syncId,
        SyntheticFinancialCapture capture, CancellationToken ct = default)
    {
        var section = capture.History is null ? "ledgers" : "vouchers";
        object body = capture.History is { } history
            ? new { batch_index = 0, company_guid = capture.Company, envelope_sha256 = capture.EnvelopeSha256,
                    vouchers = history.Vouchers, bills = history.Bills }
            : new { batch_index = 0, company_guid = capture.Company, envelope_sha256 = capture.EnvelopeSha256, rows = capture.Rows };
        using var response = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, $"/api/tally/sync/{syncId}/{section}/"), body, token, preferAgent: true),
            "financial capture", idempotent: true, ct);
        return response.IsSuccessStatusCode;
    }

    private async Task<SyncStartResult> StartSyncPayloadAsync(ConnectionSettings settings, object body,
        CancellationToken ct, bool preferAgent = false)
    {
        try
        {
            // Starting a sync creates server state, so a retry could start a
            // duplicate run: send exactly once, no retries.
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(settings, Url(settings, "/api/tally/sync/start/"), body, token, preferAgent: preferAgent),
                "sync start", idempotent: false, ct);
            if (!resp.IsSuccessStatusCode)
                return new SyncStartResult { Success = false, Message = await ReadMessageAsync(resp, "sync start", ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            var sid = json.TryGetProperty("sync_id", out var s) && Guid.TryParse(s.GetString(), out var g) ? g : Guid.Empty;
            var st = json.TryGetProperty("status", out var stp) ? stp.GetString() ?? "" : "";
            return new SyncStartResult { Success = sid != Guid.Empty, SyncId = sid, Status = st };
        }
        catch (JsonException)
        {
            return new SyncStartResult { Success = false, Message = "The backend returned an unexpected response while starting the sync." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally sync start failed ({ErrorType})", ex.GetType().Name);
            return new SyncStartResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task UploadGroupsAsync(ConnectionSettings settings, Guid syncId, IReadOnlyList<LedgerGroup> groups, CancellationToken ct = default)
    {

        var body = new
        {
            groups = groups.Select(GroupFields).ToList()
        };
        // Group uploads are upserts on the server, so retries are safe.
        using var resp = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, $"/api/tally/sync/{syncId}/groups/"), body, token),
            "group upload", idempotent: true, ct);
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException(await ReadMessageAsync(resp, "group upload", ct));
    }

    public async Task<UploadBatchResult> UploadLedgersAsync(ConnectionSettings settings, Guid syncId, int batchIndex, IReadOnlyList<Ledger> ledgers, CancellationToken ct = default)
    {
        try
        {

            var body = new
            {
                batch_index = batchIndex,
                ledgers = ledgers.Select(LedgerFields).ToList()
            };
            // The server deduplicates identical batches by payload hash, so
            // retrying the same payload cannot double-apply ledgers.
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(settings, Url(settings, $"/api/tally/sync/{syncId}/ledgers/"), body, token),
                "ledger upload", idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
                return new UploadBatchResult { Success = false, Message = await ReadMessageAsync(resp, "ledger upload", ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            return new UploadBatchResult
            {
                Success = true,
                Received = json.TryGetProperty("received", out var r) ? r.GetInt32() : ledgers.Count,
                Duplicate = json.TryGetProperty("duplicate", out var d) && d.GetBoolean()
            };
        }
        catch (JsonException)
        {
            return new UploadBatchResult { Success = false, Message = "The backend returned an unexpected response while uploading ledgers." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally ledger upload failed ({ErrorType})", ex.GetType().Name);
            return new UploadBatchResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<UploadBatchResult> UploadVouchersAsync(
        ConnectionSettings settings,
        Guid syncId,
        int batchIndex,
        IReadOnlyList<Voucher> vouchers,
        CancellationToken ct = default)
    {
        try
        {

            var body = new
            {
                batch_index = batchIndex,
                vouchers = vouchers.Select(v => new
                {
                    external_id = v.ExternalId,
                    alter_id = v.AlterId,
                    voucher_number = v.VoucherNumber,
                    voucher_date = v.Date == DateTime.MinValue ? null : v.Date.ToString("yyyy-MM-dd"),
                    voucher_type = v.VoucherType,
                    narration = v.Narration,
                    party_ledger_name = v.PartyLedgerName,
                    reference_number = v.ReferenceNumber,
                    is_cancelled = v.IsCancelled,
                    source_transport = v.SourceTransport,
                    raw_xml = v.RawXml,
                    entries = v.LedgerEntries.Select(entry => new
                    {
                        ledger_name = entry.LedgerName,
                        amount = FinancialAmount.ToWire(entry.Amount),
                        is_deemed_positive = entry.IsDeemedPositive,
                        bill_name = entry.BillName,
                        bill_credit_period = entry.BillCreditPeriod,
                        due_date = entry.DueDate == DateTime.MinValue
                            ? null
                            : entry.DueDate.ToString("yyyy-MM-dd"),
                        bill_allocations = entry.BillAllocations.Select(allocation => new
                        {
                            bill_name = allocation.BillName,
                            bill_type = allocation.BillType,
                            amount = FinancialAmount.ToWire(allocation.Amount)
                        }).ToList()
                    }).ToList()
                }).ToList()
            };
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(settings, Url(settings, $"/api/tally/sync/{syncId}/vouchers/"), body, token),
                "voucher upload", idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
                return new UploadBatchResult
                {
                    Success = false,
                    Message = await ReadMessageAsync(resp, "voucher upload", ct)
                };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            return new UploadBatchResult
            {
                Success = true,
                Received = json.TryGetProperty("received_voucher_count", out var r)
                    ? r.GetInt32()
                    : vouchers.Count,
                Duplicate = json.TryGetProperty("duplicate", out var d) && d.GetBoolean()
            };
        }

        catch (JsonException)
        {
            return new UploadBatchResult
            {
                Success = false,
                Message = "The backend returned an unexpected response while uploading vouchers."
            };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally voucher upload failed ({ErrorType})", ex.GetType().Name);
            return new UploadBatchResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<UploadBatchResult> UploadStockMastersAsync(
        ConnectionSettings settings,
        Guid syncId,
        IReadOnlyList<StockMaster> stockMasters,
        CancellationToken ct = default)
    {
        try
        {

            var body = new
            {
                stock_masters = stockMasters.Select(StockMasterFields).ToList(),
            };
            using var response = await SendWithRetryAsync(
                token => PostJsonAsync(settings, 
                    Url(settings, $"/api/tally/sync/{syncId}/stock-masters/"),
                    body, token),
                "stock master upload", idempotent: true, ct);
            if (!response.IsSuccessStatusCode)
                return new UploadBatchResult
                {
                    Success = false,
                    Message = await ReadMessageAsync(response, "stock master upload", ct),
                };
            var json = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            return new UploadBatchResult
            {
                Success = true,
                Received = json.TryGetProperty("received", out var received)
                    ? received.GetInt32()
                    : stockMasters.Count,
                Duplicate = json.TryGetProperty("duplicate", out var duplicate)
                    && duplicate.GetBoolean(),
            };
        }
        catch (JsonException)
        {
            return new UploadBatchResult
            {
                Success = false,
                Message = "The backend returned an unexpected response while uploading stock masters."
            };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally stock master upload failed ({ErrorType})", ex.GetType().Name);
            return new UploadBatchResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task<UploadBatchResult> UploadMasterExtrasAsync(
        ConnectionSettings settings,
        Guid syncId,
        IReadOnlyList<StockGroup> stockGroups,
        IReadOnlyList<UnitOfMeasure> units,
        IReadOnlyList<VoucherType> voucherTypes,
        IReadOnlyList<GstRegistration> gstRegistrations,
        CancellationToken ct = default)
    {
        try
        {

            var body = new
            {
                stock_groups = stockGroups.Select(StockGroupFields).ToList(),
                units = units.Select(UnitFields).ToList(),
                voucher_types = voucherTypes.Select(VoucherTypeFields).ToList(),
                gst_registrations = gstRegistrations.Select(GstRegistrationFields).ToList(),
            };
            using var response = await SendWithRetryAsync(
                token => PostJsonAsync(settings, 
                    Url(settings, $"/api/tally/sync/{syncId}/master-extraction/"),
                    body, token),
                "master extraction upload", idempotent: true, ct);
            if (!response.IsSuccessStatusCode)
                return new UploadBatchResult
                {
                    Success = false,
                    Message = await ReadMessageAsync(response, "master extraction upload", ct),
                };
            var json = await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            return new UploadBatchResult
            {
                Success = true,
                Received = json.TryGetProperty("received", out var received)
                    ? received.GetInt32()
                    : stockGroups.Count + units.Count + voucherTypes.Count,
                Duplicate = json.TryGetProperty("duplicate", out var duplicate)
                    && duplicate.GetBoolean(),
            };
        }
        catch (JsonException)
        {
            return new UploadBatchResult
            {
                Success = false,
                Message = "The backend returned an unexpected response while uploading master extras."
            };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally master extras upload failed ({ErrorType})", ex.GetType().Name);
            return new UploadBatchResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public Task<SyncRunResult> FinalizeAsync(ConnectionSettings settings, Guid syncId, CancellationToken ct = default)
        => FinalizeCoreAsync(settings, syncId, ct);

    internal static object GroupFields(LedgerGroup g) => new
    {
        external_id = g.ExternalId,
        name = g.Name,
        parent_external_id = g.ParentExternalId,
        path = g.Path,
        depth = g.Depth
    };

    internal static object LedgerFields(Ledger l) => new
    {
        external_id = l.ExternalId,
        name = l.Name,
        group_external_id = string.IsNullOrWhiteSpace(l.ParentGroupExternalId)
            ? (!string.IsNullOrWhiteSpace(l.GroupPath)
                ? (l.GroupPath.Split('/').LastOrDefault() ?? l.GroupPath)
                : (l.GroupName ?? l.Name))
            : l.ParentGroupExternalId,
        is_customer = l.IsCustomer,
        party_type = l.PartyType,
        signed_closing_balance = FinancialAmount.ToWire(l.SignedClosingBalance),
        opening_balance = FinancialAmount.ToWire(l.OpeningBalance),
        closing_balance = FinancialAmount.ToWire(l.ClosingBalance),
        opening_balance_status = l.OpeningBalanceStatus,
        closing_balance_status = l.ClosingBalanceStatus,
        alias = l.Alias,
        mailing_name = l.MailingName,
        address = l.Address,
        state = l.State,
        country = l.Country,
        pincode = l.Pincode,
        phone = l.Phone,
        mobile = l.Mobile,
        email = l.MailId,
        pan = l.Pan,
        gstin = l.Gstin,
        gst_registration_type = l.GstRegistrationType,
        bill_credit_period = l.BillCreditPeriod,
        bank_name = l.BankName,
        bank_branch = l.BankBranch,
        bank_account_number = l.BankAccountNumber,
        ifsc_code = l.IfscCode,
        swift_code = l.SwiftCode,
        bank_account_holder = l.BankAccountHolder,
        source_transport = l.SourceTransport,
        raw_xml = l.RawXml,
        raw_json = l.RawJson
    };

    internal static object StockMasterFields(StockMaster master) => new
    {
        external_id = master.ExternalId,
        name = master.Name,
        hsn = master.Hsn,
        hsn_source = master.HsnSource,
        unit = master.Unit,
        gst_classification = master.GstClassification,
        parent_group = master.ParentGroup,
        guid = master.Guid,
        alter_id = master.AlterId,
        opening_balance = master.OpeningBalance,
        opening_unit = master.OpeningBalanceUnit,
        closing_balance = master.ClosingBalance,
        closing_unit = master.ClosingBalanceUnit,
        gst_rates = master.GstRates.Select(rate => new
        {
            component = rate.Component,
            rate = rate.Rate,
            effective_from = rate.EffectiveFrom,
            effective_to = string.IsNullOrWhiteSpace(rate.EffectiveTo) ? null : rate.EffectiveTo,
            source = rate.Source,
            source_priority = rate.SourcePriority,
            supply_classification = rate.SupplyClassification,
            place_of_supply_code = rate.PlaceOfSupplyCode,
        }).ToList(),
        raw_xml = master.RawXml,
    };

    internal static object StockGroupFields(StockGroup g) => new
    {
        external_id = g.ExternalId,
        name = g.Name,
        parent_external_id = g.Parent,
        path = g.Path,
        depth = g.Depth,
        guid = g.Guid,
        hsn = g.Hsn,
    };

    internal static object UnitFields(UnitOfMeasure u) => new
    {
        external_id = u.ExternalId,
        name = u.Name,
        formal_name = u.FormalName,
        decimal_places = u.DecimalPlaces,
        guid = u.Guid,
    };

    internal static object VoucherTypeFields(VoucherType v) => new
    {
        external_id = v.ExternalId,
        name = v.Name,
        numbering_method = v.NumberingMethod,
        prefix = v.Prefix,
        suffix = v.Suffix,
        starting_number = v.StartNumber,
        width_of_number = v.Width,
        prevent_duplicates = v.PreventDuplicates,
        is_inventory_voucher = v.IsInventoryVoucher,
        guid = v.Guid,
    };

    internal static object GstRegistrationFields(GstRegistration r) => new
    {
        external_id = r.ExternalId,
        name = r.Name,
        gstin = r.Gstin,
        state = r.State,
        registration_type = r.RegistrationType,
        effective_from = r.EffectiveFrom?.ToString("yyyy-MM-dd"),
        is_active = r.IsActive,
        gstr1_periodicity = r.Gstr1Periodicity,
    };

    internal async Task<JsonElement> SendCaptureAsync(ConnectionSettings settings, string path, object body, CancellationToken ct,
        bool honorThrottle = false)
    {
        using var response = await SendWithRetryAsync(
            token => PostJsonAsync(settings, Url(settings, path), body, token, preferAgent: true),
            "verified synthetic synchronization", idempotent: true, ct,
            honorThrottle: honorThrottle || path == "/api/tally/sync/master-checkpoints/");
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
    }

    internal async Task<JsonElement> PreparedMastersAsync(ConnectionSettings settings, object body, CancellationToken ct)
    {
        using var response = await PostJsonAsync(settings, Url(settings, "/api/tally/connector/prepared-masters/"),
            body, ct, preferAgent: true);
        if (response.StatusCode == HttpStatusCode.Forbidden)
        {
            var error = await BackendErrorReader.ReadAsync(response, "prepared master sync", ct);
            if (error.Detail == "A verified read-only import is unavailable for this installation.")
                throw new PreparedMasterVerificationPendingException();
        }
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
    }

    internal Task<SyncRunResult> FinalizeMasterSyncAsync(ConnectionSettings settings, Guid syncId, CancellationToken ct)
        => FinalizeCoreAsync(settings, syncId, ct, preferAgent: true);

    internal Task<SyncRunResult> FinalizeSyntheticFinancialCaptureAsync(ConnectionSettings settings, Guid syncId, CancellationToken ct = default)
        => FinalizeCoreAsync(settings, syncId, ct, preferAgent: true);

    private async Task<SyncRunResult> FinalizeCoreAsync(ConnectionSettings settings, Guid syncId, CancellationToken ct, bool preferAgent = false)
    {
        const string operation = "synchronization finalization";
        try
        {

            // Finalization is idempotent server-side (re-finalizing a completed
            // run returns its final state), so transient failures are retried.
            using var resp = await SendWithRetryAsync(
                token => SendAsync(settings, HttpMethod.Post, Url(settings, $"/api/tally/sync/{syncId}/finalize/"), null, token, preferAgent),
                operation, idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
                return new SyncRunResult { Success = false, Message = await ReadMessageAsync(resp, operation, ct) };
            var json = await resp.Content.ReadFromJsonAsync<JsonElement>(Json, ct);
            return new SyncRunResult { Success = true, Status = json.TryGetProperty("status", out var s) ? s.GetString() ?? "" : "" };
        }
        catch (JsonException)
        {
            return new SyncRunResult { Success = false, Message = "The backend returned an unexpected response during finalization." };
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally finalize failed ({ErrorType})", ex.GetType().Name);
            return new SyncRunResult { Success = false, Message = "Backend request failed. See connector diagnostics." };
        }
    }

    public async Task FailAsync(ConnectionSettings settings, Guid syncId, string error, CancellationToken ct = default)
    {
        try
        {

            var body = new { errors = new[] { "Connector synchronization failed." } };
            // Failure reporting is idempotent, so transient errors are retried.
            using var resp = await SendWithRetryAsync(
                token => PostJsonAsync(settings, Url(settings, $"/api/tally/sync/{syncId}/fail/"), body, token),
                "sync failure report", idempotent: true, ct);
            if (!resp.IsSuccessStatusCode)
            {
                var message = await ReadMessageAsync(resp, "sync failure report", ct);
                _logger.LogWarning("Sync failure report rejected with HTTP {Status}: {Message}",
                    (int)resp.StatusCode, message);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError("Tally fail report failed ({ErrorType})", ex.GetType().Name);
        }
    }

    private Task<HttpResponseMessage> GetAsync(ConnectionSettings settings, string url,
        CancellationToken ct, bool preferAgent = false)
        => SendAsync(settings, HttpMethod.Get, url, null, ct, preferAgent);

    private Task<HttpResponseMessage> PostJsonAsync<T>(ConnectionSettings? settings, string url,
        T body, CancellationToken ct, bool preferAgent = false)
        => SendAsync(settings, HttpMethod.Post, url, JsonContent.Create(body), ct, preferAgent);

    private async Task<HttpResponseMessage> SendAsync(ConnectionSettings? settings, HttpMethod method,
        string url, HttpContent? content, CancellationToken ct, bool preferAgent = false)
    {
        using var request = new HttpRequestMessage(method, url) { Content = content };
        // The loopback Django WSGI service needs Content-Length to read JSON bodies.
        if (content is JsonContent && request.RequestUri?.GetLeftPart(UriPartial.Authority) == "http://127.0.0.1:8014")
            await content.LoadIntoBufferAsync();
        var agentToken = settings?.AuthToken;
        var apiKey = settings?.ApiKey;
        if ((preferAgent || (settings?.SyncRequestId is not null && IsManaged(settings))) && !string.IsNullOrWhiteSpace(agentToken))
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", agentToken.Trim());
        else if (!string.IsNullOrWhiteSpace(apiKey))
            request.Headers.Add("X-Api-Key", apiKey.Trim());
        else if (!string.IsNullOrWhiteSpace(agentToken))
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", agentToken.Trim());
        if (settings is { ClaimAttempt: > 0 })
            request.Headers.Add("X-Tally-Claim-Attempt",
                settings.ClaimAttempt.ToString(System.Globalization.CultureInfo.InvariantCulture));
        if (settings?.WorkLease is { } lease)
            request.Headers.Add("X-Tally-Work-Lease", lease);
        if (settings is { FleetInstallation: { } installation, FleetSecret: { } fleetSecret })
        {
            request.Headers.Add("X-Tally-Installation", installation);
            request.Headers.Add("X-Tally-Installation-Key", fleetSecret);
            request.Headers.Add("X-Tally-Optional-Contract", "7");
        }
        if (settings?.ProviderWindow is { } window)
            request.Headers.Add("X-Tally-Provider-Window", window);
        if (settings?.CommercialWorkspace is { } workspace)
        {
            request.Headers.Add("X-StockFlow-Commercial-Protocol", "2");
            request.Headers.Add("X-StockFlow-Workspace", workspace);
        }
        return await _http.SendAsync(request, ct);
    }

    private static bool IsManaged(ConnectionSettings? settings)
        => settings?.CommercialWorkspace?.Contains(":dataset:", StringComparison.Ordinal) == true;
}

using System.Net;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class ConnectorEnrollmentException(string stage, string message, Exception? cause = null)
    : InvalidOperationException(message, cause)
{
    public string Stage { get; } = stage;

    internal static ConnectorEnrollmentException Backend(string stage, Exception cause)
    {
        var action = cause switch
        {
            HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError } =>
                "XL Apparals could not verify the server's HTTPS certificate. Ask your administrator to check the server and connector build.",
            HttpRequestException { StatusCode: null } or OperationCanceledException =>
                "XL Apparals could not be reached. Check the backend connection and try again.",
            HttpRequestException { StatusCode: HttpStatusCode.TooManyRequests } =>
                "Too many attempts. Wait a minute and try again.",
            HttpRequestException { StatusCode: HttpStatusCode.Conflict } =>
                "Check for an existing device registration in Tally Integration and use its saved setup or approved recovery.",
            _ => "Ask your administrator to check this device and workspace in Tally Integration."
        };
        return new(stage, $"{stage} could not complete. {action}", cause);
    }
}

public sealed class ConnectorSetup(ISettingsRepository settings, TallyBackendClient backend)
{
    public const string SourceReviewRequired = "This copy shares a registered Tally company ID. Request source review in Tally Integration.";
    public const string ReenrollmentSelectionRequired = "Company selection for device enrollment";
    private SqliteSettingsRepository Journal => (SqliteSettingsRepository)settings;
    public Guid DeviceId => Journal.GetAccountingInstallation();

    public Task<ConnectionSettings> PairAsync(string origin, string code, CancellationToken ct,
        LocalTallyCompany? selected = null) => PairCoreAsync(origin, _ => Task.FromResult(code.Trim()), ct, selected);

    public Task<ConnectionSettings> SignInAsync(string origin, string email, string password, CancellationToken ct,
        LocalTallyCompany? selected = null) => PairCoreAsync(origin,
            _ => backend.IssueDeviceCodeWithAdminAsync(origin, email.Trim(), password, DeviceId, ct), ct, selected, adminEmail: email.Trim(), password: password);

    public Task<ConnectionSettings> AddCompanyAsync(string origin, string email, string password, LocalTallyCompany selected,
        CancellationToken ct) => PairCoreAsync(origin,
            existing => backend.IssueDeviceCodeWithAdminAsync(origin, email.Trim(), password, DeviceId, ct, selected, existing),
            ct, selected, addingCompany: true, adminEmail: email.Trim());

    private async Task<ConnectionSettings> PairCoreAsync(string origin, Func<ConnectionSettings?, Task<string>> authorizeDevice,
        CancellationToken ct, LocalTallyCompany? selected, bool addingCompany = false, string? adminEmail = null,
        string? password = null)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var current = await settings.GetAsync(ct);
        string? firstSetupCode = null;
        if (current.SignedOut)
        {
            if (adminEmail is null || password is null || addingCompany)
                throw new InvalidOperationException("Sign in as an administrator to resume this connector.");
            var parked = await Journal.ReadParkedEnrollmentAsync(ct);
            if (parked.AuthToken is not null)
            {
                if (parked.BackendUrl.TrimEnd('/') != origin)
                    throw new InvalidOperationException("Use the backend that authorized this saved enrollment.");
                var verified = await backend.WithAdminWorkspaceAsync<ConnectionSettings?>(origin, adminEmail, password, ct, async admin =>
                {
                    ConnectionSettings enrolled;
                    try { enrolled = await backend.PinWorkspaceAsync(parked, ct); }
                    catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
                    {
                        if (parked.LastSyncAt is not null || parked.SuccessorRuntime is not null
                            || parked.InitialCompanyDirectory is not null
                            || await Journal.HasRetainedEnrollmentHistoryAsync(ct))
                            throw new ConnectorEnrollmentException("Saved device enrollment",
                                "Administrator sign-in succeeded. The server declined the saved enrollment. Use approved recovery to preserve its history.", ex);
                        if (selected is null)
                            throw new ConnectorEnrollmentException(ReenrollmentSelectionRequired,
                                "Administrator sign-in succeeded. Find and select the saved Tally company, then sign in to connect it again.", ex);
                        RequireApprovedSelection(parked, selected);
                        firstSetupCode = await backend.IssueDeviceCodeAsync(admin, DeviceId, ct);
                        if (!firstSetupCode.StartsWith("sfp2.", StringComparison.Ordinal))
                            throw new ConnectorEnrollmentException("Saved device enrollment",
                                "The server did not authorize a fresh company setup. Use its approved device recovery.", ex);
                        return null;
                    }
                    if (!enrolled.ManagedFleet || enrolled.CommercialWorkspace != admin.CommercialWorkspace)
                        throw new InvalidOperationException("This administrator does not have access to the saved company workspace.");
                    return enrolled;
                });
                if (verified is not null)
                {
                    verified.AdministratorEmail = adminEmail;
                    await Journal.ActivateEnrollmentAsync(verified, CancellationToken.None);
                    return verified;
                }
            }
            current = new ConnectionSettings();
        }
        ConnectionSettings? existingCompany = null;
        var reconnecting = false;
        if (addingCompany)
        {
            if (selected is null || selected.Id == Guid.Empty || current.BackendUrl.TrimEnd('/') != origin
                || !Guid.TryParse(current.PairedCompanyIdentifier, out _))
                throw new InvalidOperationException("Select a different company to connect to this backend.");
            if (await HasSavedCompanyAsync(origin, selected, ct))
                throw new InvalidOperationException("This device already has a setup for this company. Use its saved setup.");
            await settings.SaveAsync(current, ct);
            existingCompany = current;
            current = new ConnectionSettings();
        }
        else if (!string.IsNullOrEmpty(current.AuthToken) || !string.IsNullOrEmpty(current.ApiKey)
                 || !string.IsNullOrEmpty(current.TallyCompanyIdentifier) || current.FleetInstallation is not null)
        {
            if (!CanReconnectUnconfirmedPairing(current, origin))
                throw new InvalidOperationException("This installation already has a binding or credentials. Use its approved recovery.");
            try
            {
                await ReadWorkspaceAsync(origin, ct);
                throw new InvalidOperationException("This device is already paired. Find and confirm your company.");
            }
            catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.Unauthorized)
            {
                // Replace the revoked enrollment only after the new administrator code is redeemed.
                current = new ConnectionSettings();
                reconnecting = true;
            }
        }
        var code = firstSetupCode ?? await authorizeDevice(existingCompany);
        if (reconnecting && !code.StartsWith("sfp1.", StringComparison.Ordinal))
            throw new InvalidOperationException("Connect this device from an active Tally workspace.");
        if (addingCompany && !code.StartsWith("sfp2.", StringComparison.Ordinal))
            throw new InvalidOperationException("The backend did not authorize preparation of the selected company.");
        CompanyXmlObservation? observation = null;
        TallySuccessorRuntime? successor = null;
        if (code.StartsWith("sfp2.", StringComparison.Ordinal))
        {
            if (selected is null)
                throw new InvalidOperationException("Find and select the Tally company you want to pair first.");
            if (existingCompany is not null && IsApprovedCompany(existingCompany, selected.Id))
            {
                successor = await backend.ReadSuccessorInvitationAsync(origin, code, DeviceId, ct)
                    ?? throw new InvalidOperationException(SourceReviewRequired);
            }
            try
            {
                using var http = XmlTallyDataSource.LocalReadOnlyClient(selected.Endpoint);
                var source = new XmlTallyDataSource(http);
                XmlTallyDataSource.RequireUnambiguousOpenCompany(
                    await source.ReadOpenCompaniesAsync(selected.Endpoint, ct), selected.Name, selected.Id);
                observation = successor is null
                    ? await source.ObserveCompanyAsync(selected.Endpoint, selected.Name, ct)
                    : await source.ObserveSuccessorAsync(selected.Endpoint, selected.Name, selected.Id, successor, ct);
            }
            catch (Exception ex) when (!ct.IsCancellationRequested && ex is HttpRequestException or InvalidDataException
                or OperationCanceledException or InvalidOperationException or CompanyMismatchException)
            {
                var message = XmlTallyDataSource.IsProviderHeld(selected.Endpoint)
                    ? XmlTallyDataSource.ProviderHeldMessage
                    : ex is AmbiguousTallyCompanyException ? ex.Message
                    : "Open the selected company in TallyPrime, then refresh the company list.";
                throw new ConnectorEnrollmentException("Tally company verification", $"Tally company verification stopped. {message}", ex);
            }
            if (observation.Guid != selected.Id)
                throw new InvalidOperationException("The selected company changed. Find the company again before pairing.");
        }

        System.Text.Json.JsonElement result;
        try { result = await backend.RedeemDeviceAsync(origin, code, DeviceId, observation, ct, successor); }
        catch (Exception ex) when (adminEmail is not null && !ct.IsCancellationRequested && ex is HttpRequestException
            or OperationCanceledException or System.Text.Json.JsonException)
        {
            throw ConnectorEnrollmentException.Backend("Device enrollment after administrator sign-in", ex);
        }
        var company = result.GetProperty("company_guid").GetGuid();
        var token = result.GetProperty("token").GetString();
        if (company == Guid.Empty || string.IsNullOrEmpty(token))
            throw new InvalidDataException("XL Apparals did not return a scoped installation.");
        if (TallyBackendClient.ReadSuccessorRuntime(result) != successor)
            throw new InvalidDataException("XL Apparals did not return the verified source generation.");
        current.SuccessorRuntime = successor;
        if (observation is not null && selected is not null)
        {
            if (!result.GetProperty("preparation_only").GetBoolean() || company != observation.Guid)
                throw new InvalidDataException("XL Apparals did not verify the selected company.");
            current.PreparationOnly = true;
            current.TallyCompanyIdentifier = company.ToString("D");
            current.TallyXmlUrl = selected.Endpoint;
            current.LastTestedAt = DateTime.UtcNow;
        }
        if (result.TryGetProperty("installation", out var enrolled) || observation is null)
        {
            var installation = enrolled.GetGuid();
            var secret = result.GetProperty("secret").GetString();
            if (installation == Guid.Empty || string.IsNullOrEmpty(secret))
                throw new InvalidDataException("XL Apparals did not return a scoped installation.");
            current.FleetInstallation = installation.ToString("D");
            current.FleetSecret = secret;
        }
        current.BackendUrl = origin;
        current.CompanyName = result.GetProperty("company").GetString();
        current.BusinessName = result.GetProperty("business").GetString();
        current.AdministratorEmail = adminEmail;
        current.PairedCompanyIdentifier = company.ToString("D");
        current.AuthToken = token;
        current.AutoSyncEnabled = false;
        current.LedgerClaimsPaused = current.InvoiceClaimsPaused = true;
        // The code has been consumed. Persist the credential before querying the backend again.
        await Journal.ActivateEnrollmentAsync(current, CancellationToken.None);
        return current;
    }

    public async Task<bool> HasSavedCompanyAsync(string origin, Guid company, CancellationToken ct)
    {
        var saved = await Journal.ReadCompanyAsync(company, ct);
        return saved.BackendUrl.TrimEnd('/') == origin && IsApprovedCompany(saved, company)
            && !string.IsNullOrWhiteSpace(saved.AuthToken);
    }

    public async Task<bool> HasSavedCompanyAsync(string origin, LocalTallyCompany selected, CancellationToken ct) =>
        await ReadSavedSelectionAsync(origin, selected, ct) is not null;

    private async Task<ConnectionSettings?> ReadSavedSelectionAsync(string origin, LocalTallyCompany selected,
        CancellationToken ct)
    {
        var matches = (await Journal.ReadCompanyProfilesAsync(ct)).Where(saved =>
            saved.BackendUrl.TrimEnd('/') == origin && !string.IsNullOrWhiteSpace(saved.AuthToken)
            && IsApprovedSelection(saved, selected)).Take(2).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }

    public async Task<ConnectionSettings> UseSavedCompanyAsync(string origin, LocalTallyCompany selected, CancellationToken ct)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var saved = await ReadSavedSelectionAsync(origin, selected, ct)
            ?? throw new InvalidOperationException("This company has no saved setup for this backend.");
        var active = await settings.GetAsync(ct);
        saved.AdministratorEmail = active.AdministratorEmail;
        if (!saved.PreparationOnly || saved.FleetInstallation is not null)
        {
            saved = await backend.PinWorkspaceAsync(saved, ct);
            if (!saved.ManagedFleet)
                throw new InvalidOperationException("The saved company is outside the current authorized workspace.");
        }
        RequireApprovedSelection(saved, selected);
        using var http = XmlTallyDataSource.LocalReadOnlyClient(selected.Endpoint);
        await VerifySelectedAsync(new XmlTallyDataSource(http), saved, selected, ct);
        saved.TallyCompanyIdentifier = selected.Id.ToString("D");
        saved.CompanyName = selected.Name;
        saved.TallyXmlUrl = selected.Endpoint;
        saved.LastTestedAt = DateTime.UtcNow;
        await settings.SaveAsync(saved, ct);
        return saved;
    }

    public async Task ConfirmAsync(string origin, LocalTallyCompany selected, CancellationToken ct)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var current = await ReadWorkspaceAsync(origin, ct);
        RequireApprovedSelection(current, selected);
        using var http = XmlTallyDataSource.LocalReadOnlyClient(selected.Endpoint);
        await VerifySelectedAsync(new XmlTallyDataSource(http), current, selected, ct);
        current.TallyCompanyIdentifier = selected.Id.ToString("D");
        current.CompanyName = selected.Name;
        current.TallyXmlUrl = selected.Endpoint;
        current.LastTestedAt = DateTime.UtcNow;
        await settings.SaveAsync(current, ct);
    }

    public async Task<LocalTallyCompany> RecoverDiscoveryAsync(string origin, string endpoint, CancellationToken ct)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var workspace = await ReadWorkspaceAsync(origin, ct);
        var name = workspace.RegisteredCompanyName ?? workspace.CompanyName;
        if (string.IsNullOrWhiteSpace(name)
            || !Guid.TryParse(workspace.PairedCompanyIdentifier, out var company) || !IsApprovedCompany(workspace, company))
            throw new InvalidOperationException("Check the company paired to this device before resuming Tally discovery.");
        if (workspace.SuccessorRuntime is { } successor)
        {
            using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
            await new XmlTallyDataSource(http).ObserveSuccessorAsync(endpoint, name, company, successor, ct, healthCheck: true);
            return new(name, company, endpoint);
        }
        if (workspace.ManualDesktopRefresh is not null)
        {
            await TallySyncService.RecoverEnrolledCompanyAsync(workspace, endpoint, company, ct);
            return new(name, company, endpoint);
        }
        return await LocalTallyDiscovery.RecoverCompanyAsync(endpoint, name, company,
            XmlTallyDataSource.LocalReadOnlyClient, ct);
    }

    public async Task<ConnectionSettings> ReadWorkspaceAsync(string origin, CancellationToken ct)
    {
        var current = await settings.GetAsync(ct);
        if (current.BackendUrl.TrimEnd('/') != origin || string.IsNullOrWhiteSpace(current.AuthToken))
            throw new InvalidOperationException("Pair this device with XL Apparals first.");
        var pinned = await backend.PinWorkspaceAsync(current, ct);
        if (!pinned.ManagedFleet || pinned.CommercialWorkspace is null)
            throw new InvalidOperationException("The approved fleet workspace is unavailable.");
        return pinned;
    }

    public async Task<LocalTallyCompany?> ReconnectAsync(ConnectionSettings current, CancellationToken ct)
    {
        if (!Guid.TryParse(current.TallyCompanyIdentifier, out var company))
            return null;
        var result = await LocalTallyDiscovery.ScanAsync(current.TallyXmlUrl, company, current.CompanyName, ct);
        return result.Companies.FirstOrDefault(row => IsApprovedSelection(current, row));
    }

    public static bool IsApprovedSelection(ConnectionSettings current, LocalTallyCompany selected) =>
        IsApprovedCompany(current, selected.Id)
        && string.Equals(current.RegisteredCompanyName ?? current.CompanyName, selected.Name,
            StringComparison.OrdinalIgnoreCase)
        && (current.SuccessorRuntime is not { } successor
            || string.Equals(successor.Endpoint.TrimEnd('/'), selected.Endpoint.TrimEnd('/'), StringComparison.OrdinalIgnoreCase));

    private static async Task VerifySelectedAsync(XmlTallyDataSource source, ConnectionSettings settings,
        LocalTallyCompany selected, CancellationToken ct)
    {
        if (settings.SuccessorRuntime is { } successor)
            await source.ObserveSuccessorAsync(selected.Endpoint, selected.Name, selected.Id, successor, ct);
        else
            await source.RequireExactCompanyAsync(selected.Endpoint, selected.Name, selected.Id, ct);
    }

    internal static void RequireApprovedSelection(ConnectionSettings current, LocalTallyCompany selected)
    {
        if (!IsApprovedCompany(current, selected.Id))
            throw new InvalidOperationException("Select the company approved by your XL Apparals administrator.");
        if (!IsApprovedSelection(current, selected))
            throw new InvalidOperationException(SourceReviewRequired);
    }

    public static bool IsApprovedCompany(ConnectionSettings current, Guid selected) =>
        selected != Guid.Empty
        && Guid.TryParse(current.PairedCompanyIdentifier ?? current.TallyCompanyIdentifier, out var approved) && approved == selected
        && (current.TallyCompanyIdentifier is null || Guid.TryParse(current.TallyCompanyIdentifier, out var bound) && bound == selected);

    public static bool HasConfirmedPairedCompany(ConnectionSettings current) =>
        !current.PreparationOnly && current.PairedCompanyIdentifier is not null
        && Guid.TryParse(current.TallyCompanyIdentifier, out var company)
        && IsApprovedCompany(current, company);

    public static bool CanReconnectUnconfirmedPairing(ConnectionSettings current, string origin) =>
        !current.PreparationOnly && current.BackendUrl.TrimEnd('/') == origin
        && string.IsNullOrEmpty(current.TallyCompanyIdentifier) && string.IsNullOrEmpty(current.ApiKey)
        && Guid.TryParse(current.PairedCompanyIdentifier, out var company) && company != Guid.Empty
        && Guid.TryParse(current.FleetInstallation, out var installation) && installation != Guid.Empty
        && !string.IsNullOrWhiteSpace(current.AuthToken) && !string.IsNullOrWhiteSpace(current.FleetSecret);
}

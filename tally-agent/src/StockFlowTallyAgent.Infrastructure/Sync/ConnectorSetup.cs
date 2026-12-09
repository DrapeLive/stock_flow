using System.Net;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class ConnectorSetup(ISettingsRepository settings, TallyBackendClient backend)
{
    private SqliteSettingsRepository Journal => (SqliteSettingsRepository)settings;
    public Guid DeviceId => Journal.GetAccountingInstallation();

    public Task<ConnectionSettings> PairAsync(string origin, string code, CancellationToken ct,
        LocalTallyCompany? selected = null) => PairCoreAsync(origin, () => Task.FromResult(code.Trim()), ct, selected);

    public Task<ConnectionSettings> SignInAsync(string origin, string email, string password, CancellationToken ct,
        LocalTallyCompany? selected = null) => PairCoreAsync(origin,
            () => backend.IssueDeviceCodeWithAdminAsync(origin, email.Trim(), password, DeviceId, ct), ct, selected);

    private async Task<ConnectionSettings> PairCoreAsync(string origin, Func<Task<string>> authorizeDevice,
        CancellationToken ct, LocalTallyCompany? selected)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var current = await settings.GetAsync(ct);
        var reconnecting = false;
        if (!string.IsNullOrEmpty(current.AuthToken) || !string.IsNullOrEmpty(current.ApiKey)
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
        var code = await authorizeDevice();
        if (reconnecting && !code.StartsWith("sfp1.", StringComparison.Ordinal))
            throw new InvalidOperationException("Connect this device from an active Tally workspace.");
        CompanyXmlObservation? observation = null;
        if (code.StartsWith("sfp2.", StringComparison.Ordinal))
        {
            if (selected is null)
                throw new InvalidOperationException("Find and select the Tally company you want to pair first.");
            using var http = XmlTallyDataSource.LocalReadOnlyClient(selected.Endpoint);
            observation = await new XmlTallyDataSource(http).ObserveCompanyAsync(selected.Endpoint, selected.Name, ct);
            if (observation.Guid != selected.Id)
                throw new InvalidOperationException("The selected company changed. Find the company again before pairing.");
        }

        var result = await backend.RedeemDeviceAsync(origin, code, DeviceId, observation, ct);
        var company = result.GetProperty("company_guid").GetGuid();
        var token = result.GetProperty("token").GetString();
        if (company == Guid.Empty || string.IsNullOrEmpty(token))
            throw new InvalidDataException("XL Apparals did not return a scoped installation.");
        if (observation is not null && selected is not null)
        {
            if (!result.GetProperty("preparation_only").GetBoolean() || company != observation.Guid)
                throw new InvalidDataException("XL Apparals did not verify the selected company.");
            current.PreparationOnly = true;
            current.TallyCompanyIdentifier = company.ToString("D");
            current.TallyXmlUrl = selected.Endpoint;
            current.LastTestedAt = DateTime.UtcNow;
        }
        else
        {
            var installation = result.GetProperty("installation").GetGuid();
            var secret = result.GetProperty("secret").GetString();
            if (installation == Guid.Empty || string.IsNullOrEmpty(secret))
                throw new InvalidDataException("XL Apparals did not return a scoped installation.");
            current.FleetInstallation = installation.ToString("D");
            current.FleetSecret = secret;
        }
        current.BackendUrl = origin;
        current.CompanyName = result.GetProperty("company").GetString();
        current.BusinessName = result.GetProperty("business").GetString();
        current.PairedCompanyIdentifier = company.ToString("D");
        current.AuthToken = token;
        current.AutoSyncEnabled = false;
        current.LedgerClaimsPaused = current.InvoiceClaimsPaused = true;
        // The code has been consumed. Persist the credential before querying the backend again.
        await settings.SaveAsync(current, CancellationToken.None);
        return current;
    }

    public async Task ConfirmAsync(string origin, LocalTallyCompany selected, CancellationToken ct)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var current = await ReadWorkspaceAsync(origin, ct);
        if (!IsApprovedCompany(current, selected.Id))
            throw new InvalidOperationException("Select the company approved by your XL Apparals administrator.");
        using var http = XmlTallyDataSource.LocalReadOnlyClient(selected.Endpoint);
        await new XmlTallyDataSource(http).RequireExactCompanyAsync(selected.Endpoint, selected.Name, selected.Id, ct);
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
        if (string.IsNullOrWhiteSpace(workspace.CompanyName)
            || !Guid.TryParse(workspace.PairedCompanyIdentifier, out var company) || !IsApprovedCompany(workspace, company))
            throw new InvalidOperationException("Check the company paired to this device before resuming Tally discovery.");
        return await LocalTallyDiscovery.RecoverCompanyAsync(endpoint, workspace.CompanyName, company,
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
        return result.Companies.FirstOrDefault(row => row.Id == company);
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

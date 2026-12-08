using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class ConnectorSetup(ISettingsRepository settings, TallyBackendClient backend)
{
    private SqliteSettingsRepository Journal => (SqliteSettingsRepository)settings;
    public Guid DeviceId => Journal.GetAccountingInstallation();

    public async Task<ConnectionSettings> PairAsync(string origin, string code, CancellationToken ct)
    {
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Wait for the current connector operation to finish.");
        var current = await settings.GetAsync(ct);
        if (!string.IsNullOrEmpty(current.AuthToken) || !string.IsNullOrEmpty(current.ApiKey)
            || !string.IsNullOrEmpty(current.TallyCompanyIdentifier) || current.FleetInstallation is not null)
            throw new InvalidOperationException("This installation already has a binding or credentials. Use its approved recovery.");
        var result = await backend.RedeemDeviceAsync(origin, code.Trim(), DeviceId, ct);
        var company = result.GetProperty("company_guid").GetGuid();
        var installation = result.GetProperty("installation").GetGuid();
        var secret = result.GetProperty("secret").GetString();
        var token = result.GetProperty("token").GetString();
        if (company == Guid.Empty || installation == Guid.Empty || string.IsNullOrEmpty(secret) || string.IsNullOrEmpty(token))
            throw new InvalidDataException("XL Apparals did not return a scoped installation.");
        current.BackendUrl = origin;
        current.CompanyName = result.GetProperty("company").GetString();
        current.BusinessName = result.GetProperty("business").GetString();
        current.PairedCompanyIdentifier = company.ToString("D");
        current.AuthToken = token;
        current.FleetInstallation = installation.ToString("D");
        current.FleetSecret = secret;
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
        current.PairedCompanyIdentifier is not null
        && Guid.TryParse(current.TallyCompanyIdentifier, out var company)
        && IsApprovedCompany(current, company);
}

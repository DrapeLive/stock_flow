using System.Text.Json;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class FleetWorker(TallyBackendClient backend, ISettingsRepository settings)
{
    private SqliteSettingsRepository Journal => settings as SqliteSettingsRepository
        ?? throw new InvalidOperationException("Managed fleet work requires the protected SQLite journal.");

    public async Task EnrollAsync(ConnectionSettings current, string invitation, CancellationToken ct = default)
    {
        var parts = invitation.Split(':', 2);
        if (parts.Length != 2 || !Guid.TryParse(parts[0], out var enrollment))
            throw new InvalidOperationException("Enter the complete installation invitation.");
        using var held = Journal.TryEnterFleetWorker()
            ?? throw new InvalidOperationException("Stop the current installation worker before enrolling.");
        var scoped = await backend.PinWorkspaceAsync(current, ct);
        if (!scoped.ManagedFleet)
            throw new InvalidOperationException("The XL Apparals workspace has no managed fleet.");
        var result = await backend.FleetAsync(scoped, new { action = "enroll", enrollment,
            installation = Journal.GetAccountingInstallation(), invitation = parts[1], protocol = 1 }, ct);
        current.FleetInstallation = result.GetProperty("installation").GetString();
        current.FleetSecret = result.GetProperty("secret").GetString();
        if (result.TryGetProperty("company_guid", out var company))
            current.TallyCompanyIdentifier = company.GetGuid().ToString();
        await settings.SaveAsync(current, ct);
    }

    private object Summary(ConnectionSettings current)
        => new { provider_idle = !XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(current)),
            ledger = JournalState(Journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(current))),
            invoice = JournalState(Journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(current))) };

    internal static string JournalState(LedgerAttempt? attempt) => attempt switch
    {
        null => "CLEAR",
        { MayHaveSent: true, Stage: LedgerStage.PossibleSend or LedgerStage.Review } => "POSSIBLE_SEND",
        { Stage: LedgerStage.ReportPending or LedgerStage.Verified } => "REPORT_PENDING",
        _ => "OPEN"
    };

    public async Task<string?> RunAsync(ConnectionSettings current, Func<ConnectionSettings, Task<string?>> work,
        Func<ConnectionSettings, Task>? recoverReports = null, CancellationToken ct = default, bool recoverSyntheticMaster = false,
        bool recoverSyntheticAccounting = false, bool recoverActualMaster = false,
        Func<CancellationToken, Task>? beforeOpen = null)
    {
        if (XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(current)))
            return XmlTallyDataSource.ProviderHeldMessage;
        if (!current.ManagedFleet)
            return current.FleetInstallation is null ? await work(current) : "The enrolled fleet workspace is unavailable.";
        if (string.IsNullOrWhiteSpace(current.FleetInstallation) || string.IsNullOrWhiteSpace(current.FleetSecret))
            return "Enroll this installation for the current XL Apparals workspace.";
        using var held = Journal.TryEnterFleetWorker();
        if (held is null)
            return "Another worker owns this installation's provider boundary.";
        var recovery = recoverActualMaster ? "recover_actual_master" : recoverSyntheticAccounting ? "recover_accounting_capture" :
            recoverSyntheticMaster ? "recover_master_capture" : null;
        if (current.FleetPause is { } pause)
        {
            if (recoverReports is not null)
                await recoverReports(current);
            if (recovery is not null)
                await RecoverCaptureAsync(current, recovery, ct);
            var response = await backend.FleetAsync(current,
                new { action = "ack", pause, completion = Summary(current), recover_published = true }, ct);
            return response.GetProperty("state").GetString() == "DRAINED"
                ? "Server pause. The fleet has acknowledged drain." : "Server pause. Review missing acknowledgments or retained work in XL Apparals.";
        }
        if (recovery is not null)
            await RecoverCaptureAsync(current, recovery, ct);
        if (beforeOpen is not null)
            await beforeOpen(ct);
        var opened = await backend.FleetAsync(current, new { action = "open" }, ct);
        current.ProviderWindow = opened.GetProperty("window").GetString();
        try
        {
            var result = await work(current);
            if (XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(current)))
                return XmlTallyDataSource.ProviderHeldMessage;
            await CloseAsync(current, ct);
            return result;
        }
        catch (Exception ex) when (ex is CompanyMismatchException or CompanyNotFoundException)
        {
            await CloseAsync(current, ct);
            throw;
        }
        // An uncertain provider outcome retains the original server window.
    }

    internal Task<JsonElement> CloseAsync(ConnectionSettings current, CancellationToken ct, bool unassignedOnly = false)
        => backend.FleetAsync(current, new { action = "close", window = current.ProviderWindow,
            unassigned_only = unassignedOnly, completion = Summary(current) }, ct);

    // The caller holds the installation worker lock throughout identity verification and close.
    internal async Task RecoverWindowAsync(ConnectionSettings current, JsonElement recovery,
        bool healthCheck, bool unassignedOnly, CancellationToken ct, bool automaticRecovery = false)
    {
        if (unassignedOnly && (Journal.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(current)) is not null
            || Journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(current)) is not null))
            throw new InvalidOperationException("Resolve the protected accounting journal before resuming synchronization.");
        var endpoint = TallySyncService.ResolveXmlUrl(current)!;
        if (!Guid.TryParse(current.PairedCompanyIdentifier, out var paired) || paired == Guid.Empty
            || !Guid.TryParse(current.TallyCompanyIdentifier, out var company) || paired != company
            || string.IsNullOrWhiteSpace(current.CompanyName))
            throw new InvalidOperationException("Confirm the enrolled Tally company before resuming the provider.");
        var directory = recovery.GetProperty("data_directory").GetString()!;
        var version = recovery.GetProperty("provider_version").GetString()!;
        TallyRuntimeDirectory.Verify(new Uri(endpoint), directory, version);
        using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var source = new XmlTallyDataSource(http);
        if (current.SuccessorRuntime is { } successor)
            await source.ObserveSuccessorAsync(endpoint, current.CompanyName, company, successor, ct, healthCheck, automaticRecovery);
        else if (healthCheck)
            await source.RecoverEnrolledCompanyAsync(endpoint, current.CompanyName, company, ct,
                () => TallyRuntimeDirectory.Verify(new Uri(endpoint), directory, version), automaticRecovery);
        else
            await source.RequireExactCompanyAsync(endpoint, current.CompanyName, company, ct);
        TallyRuntimeDirectory.Verify(new Uri(endpoint), directory, version);
        var closing = current.WithCommercialWorkspace(current.CommercialWorkspace!);
        closing.ProviderWindow = recovery.GetProperty("window").GetString();
        await CloseAsync(closing, ct, unassignedOnly);
    }

    private async Task RecoverCaptureAsync(ConnectionSettings current, string action, CancellationToken ct)
    {
        try
        {
            await backend.FleetAsync(current, new { action, completion = Summary(current) }, ct);
        }
        catch (HttpRequestException ex) when (action == "recover_actual_master"
            && ex.StatusCode == System.Net.HttpStatusCode.Conflict)
        {
            var status = await backend.FleetAsync(current, new { action = "status" }, ct);
            if (!status.TryGetProperty("unassigned_provider_window", out var window)
                || XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(current)))
                throw;
            await RecoverWindowAsync(current, window, healthCheck: false, unassignedOnly: true, ct);
        }
    }
}

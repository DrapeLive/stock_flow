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
        bool recoverSyntheticAccounting = false, bool recoverActualMaster = false)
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
        var opened = await backend.FleetAsync(current, new { action = "open" }, ct);
        current.ProviderWindow = opened.GetProperty("window").GetString();
        try
        {
            var result = await work(current);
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

    internal Task<JsonElement> CloseAsync(ConnectionSettings current, CancellationToken ct)
        => backend.FleetAsync(current, new { action = "close", window = current.ProviderWindow, completion = Summary(current) }, ct);

    private Task<JsonElement> RecoverCaptureAsync(ConnectionSettings current, string action, CancellationToken ct)
        => backend.FleetAsync(current, new { action, completion = Summary(current) }, ct);
}

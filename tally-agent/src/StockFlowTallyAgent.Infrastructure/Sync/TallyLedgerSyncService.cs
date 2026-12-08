using System.Xml.Linq;
using System.Xml;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

/// <summary>
/// Processes ledger validation claims while the Phase 0 write hold is active.
/// </summary>
public sealed class TallyLedgerSyncService
{
    private readonly ITallyLedgerSyncClient _client;
    private readonly ISettingsRepository _settings;
    private readonly TallyLedgerXmlBuilder _builder;
    private readonly SqliteSettingsRepository? _journal;
    private readonly Func<string, CancellationToken, Task<XDocument>>? _mockedExchange;
    private readonly Action<LedgerStage>? _rehearsalCheckpoint;

    public TallyLedgerSyncService(
        ITallyLedgerSyncClient client,
        ISettingsRepository settings,
        TallyLedgerXmlBuilder? builder = null)
    {
        _client = client;
        _settings = settings;
        _builder = builder ?? new TallyLedgerXmlBuilder();
        _journal = settings as SqliteSettingsRepository;
        if (client is TallyBackendClient && _journal is null)
            throw new ArgumentException("The connector requires durable ledger storage.", nameof(settings));
    }

    internal TallyLedgerSyncService(ITallyLedgerSyncClient mockedClient, SqliteSettingsRepository settings,
        Func<string, CancellationToken, Task<XDocument>> mockedExchange,
        Action<LedgerStage>? checkpoint = null, string? rehearsalWorkspace = null) : this(mockedClient, settings)
    {
        if (mockedClient is TallyBackendClient)
            throw new ArgumentException("Ledger rehearsal requires an isolated backend client.", nameof(mockedClient));
        _mockedExchange = mockedExchange;
        _rehearsalCheckpoint = checkpoint;
        _rehearsalWorkspace = rehearsalWorkspace;
    }

    private readonly string? _rehearsalWorkspace;

    public async Task<bool> ProcessNextAsync(CancellationToken ct = default, bool allowNewClaim = true,
        ConnectionSettings? pinnedSettings = null)
    {
        using var worker = _journal?.TryEnterLedgerWorker();
        if (_journal is not null && worker is null) return false;
        var settings = pinnedSettings ?? await _settings.GetAsync(ct);
        if (_client is TallyBackendClient backend)
            settings = await backend.PinWorkspaceAsync(settings, ct);
        if (_rehearsalWorkspace is not null)
            settings = settings.WithCommercialWorkspace(_rehearsalWorkspace);
        string? scope = null;
        if (_journal is not null)
        {
            if (settings.CommercialWorkspace is null) return false;
            scope = SqliteSettingsRepository.LedgerScope(settings);
            var pending = _journal.OpenLedgerAttempt(scope);
            if (pending?.Stage == LedgerStage.Review) return false;
            if (pending is not null)
            {
                await RecoverReportAsync(settings, pending, ct);
                return true;
            }
        }
        if (!allowNewClaim || settings.LedgerClaimsPaused) return false;
        var job = await _client.ClaimLedgerJobAsync(settings, ct);
        if (!job.Found)
            return false;
        settings = settings.WithClaimAttempt(job.ClaimAttempt);

        LedgerAttempt? attempt = null;
        if (scope is not null)
        {
            var workspace = settings.CommercialWorkspace!;
            if (job.JobId <= 0 || job.BrandId <= 0 || job.ConnectionId <= 0 || job.ClaimAttempt <= 0
                || job.SnapshotDigest.Length != 64 || job.SnapshotDigest.Any(c => !Uri.IsHexDigit(c))
                || !workspace.StartsWith($"{job.BrandId}:", StringComparison.Ordinal)
                || (job.WorkspaceRevision is long revision
                    ? !workspace.EndsWith($"@{revision}", StringComparison.Ordinal)
                    : workspace != $"{job.BrandId}:legacy"))
                throw new IOException("The ledger claim is missing durable workspace provenance.");
            attempt = _journal!.StartLedgerAttempt(scope, workspace, job);
            if (attempt is null) return false;
            _rehearsalCheckpoint?.Invoke(LedgerStage.Claimed);
        }

        async Task Report(string status, string? message = null)
        {
            if (attempt is null)
            {
                await _client.ReportLedgerJobAsync(settings, job.JobId, status, message, ct: ct);
                return;
            }
            attempt = Transition(attempt, attempt with { Stage = LedgerStage.ReportPending, ReportStatus = status });
            await RecoverReportAsync(settings, attempt, ct);
        }

        if (job.Ledger is null)
        {
            await Report("NEEDS_REVIEW", "The backend did not provide an immutable ledger payload.");
            return true;
        }

        if (job.Operation != "CREATE" || job.JobType != "STANDARD")
        {
            await Report("NEEDS_REVIEW", "Only standard ledger CREATE validation is supported.");
            return true;
        }

        string xml;
        try
        {
            xml = _builder.Build(
                job.Ledger,
                settings.CompanyName ?? settings.TallyCompanyIdentifier ?? string.Empty);
        }
        catch (Exception ex) when (ex is InvalidOperationException or FormatException)
        {
            await Report("FAILED", "Tally operation failed.");
            return true;
        }

        if (_mockedExchange is not null && attempt is not null && job.WritesEnabled)
        {
            try
            {
                await XmlTallyDataSource.RehearseLedgerCreateAsync(job.Ledger,
                    settings.CompanyName ?? "", Guid.Parse(job.Ledger.CompanyGuid), job.ClaimAttempt, _mockedExchange, ct,
                    (stage, master, guid) => attempt = Transition(attempt, attempt with
                    {
                        Stage = stage, MayHaveSent = attempt.MayHaveSent || stage == LedgerStage.PossibleSend,
                        MasterId = master ?? attempt.MasterId, LedgerGuid = guid ?? attempt.LedgerGuid,
                    }));
            }
            catch (Exception error) when (error is InvalidOperationException or FormatException or HttpRequestException or XmlException)
            {
                await Report("NEEDS_REVIEW");
                return true;
            }
            await Report("SYNCED");
            return true;
        }

        await Report("VALIDATION_ONLY", $"Validation succeeded. Outbound Tally writes are held. XML length: {xml.Length}.");
        return true;
    }

    private LedgerAttempt Transition(LedgerAttempt current, LedgerAttempt next)
    {
        var persisted = _journal!.MoveLedgerAttempt(current, next);
        _rehearsalCheckpoint?.Invoke(persisted.Stage);
        return persisted;
    }

    private async Task RecoverReportAsync(ConnectionSettings settings, LedgerAttempt current, CancellationToken ct)
    {
        if (current.Stage != LedgerStage.ReportPending)
            current = Transition(current, current with { Stage = LedgerStage.ReportPending,
                ReportStatus = current.Stage == LedgerStage.Verified ? "SYNCED" : "NEEDS_REVIEW" });
        var scoped = settings.ForLedgerReport(current.Attempt, current.SnapshotDigest, current.LedgerGuid is null ? null : current.MasterId);
        // Only the isolated backend seam can accept a synthetic verified report.
        if (current.ReportStatus == "SYNCED" && _mockedExchange is null) return;
        if (!await _client.ReportLedgerJobAsync(scoped, current.JobId, current.ReportStatus!,
                ledgerIdentifier: current.LedgerGuid, ct: ct)) return;
        Transition(current, current with { BackendAcknowledged = true,
            Stage = current.MayHaveSent && current.ReportStatus != "SYNCED" ? LedgerStage.Review : LedgerStage.Acknowledged });
    }
}

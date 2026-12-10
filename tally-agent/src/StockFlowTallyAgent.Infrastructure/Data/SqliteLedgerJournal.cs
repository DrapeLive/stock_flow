using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Data;

internal enum LedgerStage
{
    Claimed, Preflight, PossibleSend, Receipt, Verified, ReportPending, Acknowledged, Review
}

internal sealed record LedgerAttempt(
    string Scope, Guid InstallationId, string Workspace, long BrandId, long ConnectionId, long? WorkspaceRevision,
    long JobId, int Attempt, string SnapshotDigest, LedgerStage Stage = LedgerStage.Claimed,
    bool MayHaveSent = false, int? MasterId = null, string? LedgerGuid = null,
    string? ReportStatus = null, bool BackendAcknowledged = false,
    string? InvoiceScopeJson = null, string? InvoiceReceiptJson = null, string? InvoiceReportJson = null,
    string? InvoiceStockBefore = null);

public partial class SqliteSettingsRepository
{
    internal FileStream? TryEnterLedgerWorker()
        => TryEnterWorker(".ledger.lock");

    internal FileStream? TryEnterFleetWorker()
        => TryEnterWorker(".provider.lock");

    private FileStream? TryEnterWorker(string suffix)
    {
        try
        {
            return File.Open(_databasePath + suffix, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        }
        catch (IOException error) when ((error.HResult & 0xffff) is 32 or 33)
        {
            return null;
        }
    }

    private static void InitializeLedgerJournal(SqliteConnection connection, SqliteTransaction transaction)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            CREATE TABLE IF NOT EXISTS ledger_execution (
                scope TEXT NOT NULL, job_id INTEGER NOT NULL, attempt INTEGER NOT NULL,
                stage INTEGER NOT NULL, evidence TEXT NOT NULL,
                PRIMARY KEY (scope, job_id, attempt));
            CREATE UNIQUE INDEX IF NOT EXISTS ledger_execution_one_open ON ledger_execution(scope) WHERE stage <> 6;
            """;
        command.ExecuteNonQuery();
    }

    internal static string LedgerScope(ConnectionSettings settings) => Convert.ToHexString(SHA256.HashData(
        JsonSerializer.SerializeToUtf8Bytes(new[] {settings.BackendUrl.TrimEnd('/'), settings.CommercialWorkspace,
            settings.TallyCompanyIdentifier?.Trim().ToLowerInvariant(), settings.AgentIdentifier?.Trim()})));

    internal static string InvoiceScope(ConnectionSettings settings) => "invoice:" + LedgerScope(settings);

    internal LedgerAttempt? OpenLedgerAttempt(string scope)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT job_id, attempt, stage, evidence FROM ledger_execution WHERE scope = $scope AND stage <> $ack";
        command.Parameters.AddWithValue("$scope", scope);
        command.Parameters.AddWithValue("$ack", (int)LedgerStage.Acknowledged);
        using var reader = command.ExecuteReader();
        if (!reader.Read()) return null;
        var decoded = Unprotect(reader.GetString(3));
        var record = decoded.Length > 0 ? JsonSerializer.Deserialize<LedgerAttempt>(decoded) : null;
        if (record is null || record.Scope != scope || record.JobId != reader.GetInt64(0)
            || record.Attempt != reader.GetInt32(1) || (int)record.Stage != reader.GetInt32(2))
            throw new IOException("The durable ledger evidence cannot be authenticated.");
        reader.Close();
        if (record.InstallationId != ReadLedgerInstallation(connection, null))
            throw new IOException("The ledger evidence belongs to a different installation.");
        return record;
    }

    private static Guid ReadLedgerInstallation(SqliteConnection connection, SqliteTransaction? transaction)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = "SELECT value FROM settings WHERE key = 'ledger_installation_id'";
        if (command.ExecuteScalar() is not string value || !Guid.TryParse(value, out var installation) || installation == Guid.Empty)
            throw new IOException("The ledger installation identity is missing or invalid.");
        return installation;
    }

    internal LedgerAttempt? StartLedgerAttempt(string scope, string workspace, LedgerSyncJobResult claim)
    {
        return StartAccountingAttempt(new LedgerAttempt(scope, Guid.Empty, workspace, claim.BrandId,
            claim.ConnectionId, claim.WorkspaceRevision, claim.JobId, claim.ClaimAttempt, claim.SnapshotDigest));
    }

    internal Guid GetAccountingInstallation()
    {
        using var connection = Open();
        using var transaction = connection.BeginTransaction(deferred: false);
        var installation = EnsureAccountingInstallation(connection, transaction);
        transaction.Commit();
        return installation;
    }

    private static Guid EnsureAccountingInstallation(SqliteConnection connection, SqliteTransaction transaction)
    {
        using var initialize = connection.CreateCommand();
        initialize.Transaction = transaction;
        initialize.CommandText = "INSERT OR IGNORE INTO settings (key, value) VALUES ('ledger_installation_id', $installation)";
        initialize.Parameters.AddWithValue("$installation", Guid.NewGuid().ToString("D"));
        initialize.ExecuteNonQuery();
        return ReadLedgerInstallation(connection, transaction);
    }

    internal LedgerAttempt? StartAccountingAttempt(LedgerAttempt claim)
    {
        using var connection = Open();
        using var transaction = connection.BeginTransaction(deferred: false);
        var installation = EnsureAccountingInstallation(connection, transaction);
        if (claim.InstallationId != Guid.Empty && claim.InstallationId != installation)
            throw new IOException("The claim belongs to a different installation.");
        var record = claim with { InstallationId = installation };
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = """
            INSERT INTO ledger_execution (scope, job_id, attempt, stage, evidence)
            VALUES ($scope, $job, $attempt, $stage, $evidence) ON CONFLICT DO NOTHING;
            """;
        BindLedgerAttempt(command, record);
        var recorded = command.ExecuteNonQuery() == 1;
        transaction.Commit();
        return recorded ? record : null;
    }

    internal LedgerAttempt MoveLedgerAttempt(LedgerAttempt current, LedgerAttempt next)
    {
        if ((current.Stage, next.Stage) is not (
                (LedgerStage.Claimed, LedgerStage.Preflight or LedgerStage.ReportPending)
                or (LedgerStage.Preflight, LedgerStage.PossibleSend or LedgerStage.ReportPending)
                or (LedgerStage.PossibleSend, LedgerStage.Receipt or LedgerStage.ReportPending)
                or (LedgerStage.Receipt, LedgerStage.Verified or LedgerStage.ReportPending)
                or (LedgerStage.Verified, LedgerStage.ReportPending)
                or (LedgerStage.ReportPending, LedgerStage.Acknowledged or LedgerStage.Review)
                or (LedgerStage.Review, LedgerStage.Acknowledged))
            || (current.Stage == LedgerStage.Review &&
                (current.InvoiceReceiptJson is null || current.InvoiceScopeJson is null || !current.MayHaveSent ||
                 !current.BackendAcknowledged || current.ReportStatus != "NEEDS_REVIEW" ||
                 !next.BackendAcknowledged || next.ReportStatus != "OPTIONAL_PENDING" || string.IsNullOrEmpty(next.LedgerGuid)))
            || next with { Stage = current.Stage, MayHaveSent = current.MayHaveSent, MasterId = current.MasterId,
                LedgerGuid = current.LedgerGuid, ReportStatus = current.ReportStatus,
                BackendAcknowledged = current.BackendAcknowledged,
                InvoiceReceiptJson = current.InvoiceReceiptJson, InvoiceReportJson = current.InvoiceReportJson,
                InvoiceStockBefore = current.InvoiceStockBefore } != current
            || (next.InvoiceStockBefore != current.InvoiceStockBefore &&
                (current.InvoiceScopeJson is null || current.InvoiceStockBefore is not null
                 || next.Stage != LedgerStage.Preflight || string.IsNullOrWhiteSpace(next.InvoiceStockBefore)))
            || (next.InvoiceReceiptJson != current.InvoiceReceiptJson &&
                (current.InvoiceScopeJson is null || current.InvoiceReceiptJson is not null || next.Stage != LedgerStage.Receipt))
            || (next.InvoiceReportJson != current.InvoiceReportJson &&
                (current.InvoiceScopeJson is null || current.InvoiceReportJson is not null ||
                 next.Stage is not (LedgerStage.Verified or LedgerStage.ReportPending))))
            throw new IOException("Invalid durable ledger stage transition.");

        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            UPDATE ledger_execution SET stage = $stage, evidence = $evidence
            WHERE scope = $scope AND job_id = $job AND attempt = $attempt AND stage = $expected;
            """;
        BindLedgerAttempt(command, next);
        command.Parameters.AddWithValue("$expected", (int)current.Stage);
        if (command.ExecuteNonQuery() != 1)
            throw new IOException("The durable ledger stage changed in another worker.");
        return next;
    }

    private static void BindLedgerAttempt(SqliteCommand command, LedgerAttempt record)
    {
        command.Parameters.AddWithValue("$scope", record.Scope);
        command.Parameters.AddWithValue("$job", record.JobId);
        command.Parameters.AddWithValue("$attempt", record.Attempt);
        command.Parameters.AddWithValue("$stage", (int)record.Stage);
        command.Parameters.AddWithValue("$evidence", Protect(JsonSerializer.Serialize(record)));
    }
}

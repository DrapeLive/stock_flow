using System.Xml.Linq;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Logging;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public partial class LedgerSafetyTests
{
    private const string Workspace = "7:dataset:9@4";
    private static readonly string SnapshotDigest = new('a', 64);
    private sealed class SimulatedRestart : Exception;

    private sealed class LedgerStorage : IDisposable
    {
        private readonly string _directory = Path.Combine(Path.GetTempPath(), "StockFlowTallyAgentTests", Guid.NewGuid().ToString("N"));
        private string Db => Path.Combine(_directory, "agent.db");
        private static ConnectionSettings Settings => new()
        {
            BackendUrl = "https://fixture.invalid", CompanyName = "Tally-A", TallyCompanyIdentifier = "Tally-A",
            AgentIdentifier = "test-installation", ApiKey = "synthetic-credential",
        };
        public SqliteSettingsRepository Repository() => new(Db, new FileLogger(Path.Combine(_directory, "logs", "fixture.log")));
        public async Task<SqliteSettingsRepository> Initialize()
        {
            var repository = Repository();
            await repository.SaveAsync(Settings);
            return repository;
        }

        public LedgerAttempt Open(SqliteSettingsRepository repository) =>
            Assert.IsType<LedgerAttempt>(repository.OpenLedgerAttempt(SqliteSettingsRepository.LedgerScope(Settings.WithCommercialWorkspace(Workspace))));

        public TallyLedgerSyncService Worker(RehearsalBackend backend, SqliteSettingsRepository repository,
            Func<string, CancellationToken, Task<XDocument>> exchange, Action<LedgerStage>? checkpoint = null,
            string workspace = Workspace) => new(backend, repository, exchange, checkpoint, workspace);

        public object? Sql(string statement)
        {
            Directory.CreateDirectory(_directory);
            using var connection = ConnectorDatabase.OpenProfile(Db);
            using var command = connection.CreateCommand();
            command.CommandText = statement;
            return command.ExecuteScalar();
        }

        public object? LegacySql(string statement)
        {
            Directory.CreateDirectory(_directory);
            using var connection = new SqliteConnection($"Data Source={Db};Pooling=False");
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = statement;
            return command.ExecuteScalar();
        }

        public void Dispose()
        {
            SqliteConnection.ClearAllPools();
            if (Directory.Exists(_directory)) Directory.Delete(_directory, true);
        }
    }

    private sealed class RehearsalBackend : ITallyLedgerSyncClient
    {
        public bool LoseClaimResponse;
        public bool DropAcknowledgment;
        public bool RejectReports;
        public int Claims;
        public int Reports;
        public int AcceptedReports;
        public bool WritesEnabled = true;
        public string ExpectedLedgerGuid = LedgerGuid.ToString("D");
        public string? AcceptedStatus;

        public Task<LedgerSyncJobResult> ClaimLedgerJobAsync(ConnectionSettings settings, CancellationToken ct = default)
        {
            Claims++;
            if (Claims > 1) return Task.FromResult(new LedgerSyncJobResult());
            if (LoseClaimResponse) throw new SimulatedRestart();
            return Task.FromResult(new LedgerSyncJobResult { Found = true, JobId = 18, BrandId = 7, ConnectionId = 11,
                WorkspaceRevision = 4, ClaimAttempt = 1, Operation = "CREATE", SnapshotDigest = SnapshotDigest,
                Ledger = Ledger(), WritesEnabled = WritesEnabled });
        }

        public Task<bool> ReportLedgerJobAsync(ConnectionSettings settings, long jobId, string status, string? error = null,
            string? ledgerIdentifier = null, CancellationToken ct = default)
        {
            Reports++;
            Assert.Equal(18, jobId);
            Assert.Equal(1, settings.ClaimAttempt);
            Assert.Equal(Workspace, settings.CommercialWorkspace);
            Assert.Equal(SnapshotDigest, settings.LedgerSnapshotDigest);
            if (status == "SYNCED")
            {
                Assert.Equal(ExpectedLedgerGuid, ledgerIdentifier);
                Assert.Equal(55, settings.LedgerReceiptMasterId);
            }
            else
            {
                Assert.Null(ledgerIdentifier);
                Assert.Null(settings.LedgerReceiptMasterId);
            }
            if (RejectReports || (AcceptedStatus is not null && AcceptedStatus != status)) return Task.FromResult(false);
            if (AcceptedStatus is null) { AcceptedReports++; AcceptedStatus = status; }
            return Task.FromResult(!DropAcknowledgment || Reports > 1);
        }
    }

    [Theory]
    [InlineData("claim not recorded", null, false, 0, null)]
    [InlineData("claimed", LedgerStage.Claimed, false, 0, "NEEDS_REVIEW")]
    [InlineData("preflight", LedgerStage.Preflight, false, 0, "NEEDS_REVIEW")]
    [InlineData("possible-send persistence failed", LedgerStage.Preflight, false, 0, "NEEDS_REVIEW")]
    [InlineData("possible-send before transport", LedgerStage.PossibleSend, true, 0, "NEEDS_REVIEW")]
    [InlineData("transport sent", LedgerStage.PossibleSend, true, 1, "NEEDS_REVIEW")]
    [InlineData("receipt persistence failed", LedgerStage.PossibleSend, true, 1, "NEEDS_REVIEW")]
    [InlineData("receipt committed", LedgerStage.Receipt, true, 1, "NEEDS_REVIEW")]
    [InlineData("verified before report", LedgerStage.Verified, true, 1, "SYNCED")]
    [InlineData("report pending", LedgerStage.ReportPending, true, 1, "SYNCED")]
    [InlineData("acknowledgment persistence failed", LedgerStage.ReportPending, true, 1, "SYNCED")]
    public async Task SqliteRestartNeverSendsAnotherCreate(string scenario, object? expectedStage, bool possibleSend,
        int sends, string? report)
    {
        using var storage = new LedgerStorage();
        var repository = await storage.Initialize();
        var backend = new RehearsalBackend { LoseClaimResponse = expectedStage is null };
        var transport = new LedgerTransport("success");
        var failingStage = scenario switch
        {
            "possible-send persistence failed" => LedgerStage.PossibleSend,
            "receipt persistence failed" => LedgerStage.Receipt,
            "acknowledgment persistence failed" => LedgerStage.Acknowledged,
            _ => (LedgerStage?)null,
        };
        if (failingStage is not null)
            storage.Sql($"CREATE TRIGGER fail_checkpoint BEFORE UPDATE ON ledger_execution WHEN NEW.stage = {(int)failingStage} BEGIN SELECT RAISE(ABORT, 'synthetic disk failure'); END;");
        void CrashAt(LedgerStage stage)
        {
            if ((scenario, stage) is ("claimed", LedgerStage.Claimed) or ("preflight", LedgerStage.Preflight)
                or ("possible-send before transport", LedgerStage.PossibleSend) or ("receipt committed", LedgerStage.Receipt)
                or ("verified before report", LedgerStage.Verified) or ("report pending", LedgerStage.ReportPending))
                throw new SimulatedRestart();
        }
        async Task<XDocument> Send(string request, CancellationToken token)
        {
            var response = await transport.Exchange(request, token);
            if (scenario == "transport sent" && request.Contains("Import Data")) throw new SimulatedRestart();
            return response;
        }
        var failure = await Record.ExceptionAsync(() => storage.Worker(backend, repository, Send, CrashAt).ProcessNextAsync());
        if (failingStage is null) Assert.IsType<SimulatedRestart>(failure);
        else Assert.IsType<SqliteException>(failure);
        Assert.Equal(sends, transport.Imports);

        if (expectedStage is LedgerStage stage)
        {
            var pending = storage.Open(storage.Repository());
            Assert.Equal(stage, pending.Stage);
            Assert.Equal(possibleSend, pending.MayHaveSent);
            Assert.Equal(7, pending.BrandId);
            Assert.Equal(11, pending.ConnectionId);
            Assert.Equal(4, pending.WorkspaceRevision);
            Assert.Equal(SnapshotDigest, pending.SnapshotDigest);
            Assert.NotEqual(Guid.Empty, pending.InstallationId);
            var protectedEvidence = Assert.IsType<string>(storage.Sql("SELECT evidence FROM ledger_execution;"));
            Assert.DoesNotContain(SnapshotDigest, protectedEvidence);
            Assert.DoesNotContain(LedgerGuid.ToString(), protectedEvidence);
        }
        else Assert.Equal(0L, storage.Sql("SELECT count(*) FROM ledger_execution;"));
        if (failingStage is not null) storage.Sql("DROP TRIGGER fail_checkpoint;");

        await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync();
        Assert.Equal(sends, transport.Imports);
        Assert.Equal(report, backend.AcceptedStatus);
        Assert.Equal(report is null ? 0 : 1, backend.AcceptedReports);
        Assert.Equal(report is null ? 2 : 1, backend.Claims);
        if (possibleSend && report == "NEEDS_REVIEW")
            Assert.Equal(LedgerStage.Review, storage.Open(storage.Repository()).Stage);
    }

    [Fact]
    public async Task ExpiredReportRemainsDurableAndPausedWorkerRecoversBeforeClaimingAgain()
    {
        using var storage = new LedgerStorage();
        var repository = await storage.Initialize();
        var backend = new RehearsalBackend { RejectReports = true };
        var transport = new LedgerTransport("success");
        await storage.Worker(backend, repository, transport.Exchange).ProcessNextAsync();
        var pending = storage.Open(repository);
        Assert.Equal(LedgerStage.ReportPending, pending.Stage);
        Assert.Equal(LedgerGuid.ToString("D"), pending.LedgerGuid);
        var settings = await repository.GetAsync();
        settings.LedgerClaimsPaused = true;
        await repository.SaveAsync(settings);
        await storage.Worker(backend, storage.Repository(), transport.Exchange, workspace: "7:dataset:9@5").ProcessNextAsync();
        Assert.Equal(1, backend.Reports);
        await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync();
        Assert.Equal(2, backend.Reports);
        Assert.Equal(pending, storage.Open(repository));
        backend.RejectReports = false;
        await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync();
        Assert.Equal(1, backend.AcceptedReports);
        Assert.Equal(1, backend.Claims);
        Assert.Equal(1, transport.Imports);
        Assert.False(await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync());
    }

    [Fact]
    public async Task JournalUpgradeRollsBackAndPreservesOldSettingsAndProgress()
    {
        using var storage = new LedgerStorage();
        storage.LegacySql("""
            CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO settings VALUES ('connection', '{"LastSyncAt":"2026-06-01T12:00:00","CompanyName":"Old fixture"}');
            CREATE VIEW ledger_execution AS SELECT 1;
            """);
        Assert.Throws<SqliteException>(storage.Repository);
        Assert.Equal(0L, storage.Sql("SELECT count(*) FROM settings WHERE key='ledger_installation_id';"));
        Assert.Equal(0L, storage.Sql("SELECT count(*) FROM sqlite_master WHERE name='sync_logs';"));
        storage.Sql("DROP VIEW ledger_execution;");
        var repository = storage.Repository();
        var upgraded = await repository.GetAsync();
        Assert.Equal("Old fixture", upgraded.CompanyName);
        Assert.Equal(2026, upgraded.LastSyncAt!.Value.Year);
        Assert.Equal(0L, storage.Sql("SELECT count(*) FROM settings WHERE key='ledger_installation_id';"));
        var entry = repository.StartLedgerAttempt("synthetic scope", Workspace, new LedgerSyncJobResult
        {
            JobId = 18, BrandId = 7, ConnectionId = 11, WorkspaceRevision = 4, ClaimAttempt = 1, SnapshotDigest = SnapshotDigest,
        });
        var installation = Assert.IsType<string>(storage.Sql("SELECT value FROM settings WHERE key='ledger_installation_id';"));
        Assert.Equal(installation, entry!.InstallationId.ToString("D"));
        Assert.Equal(entry, storage.Repository().OpenLedgerAttempt("synthetic scope"));
    }

    [Fact]
    public async Task SecondWorkerCannotRecoverAnAttemptOwnedByAnActiveProcess()
    {
        using var storage = new LedgerStorage();
        var repository = await storage.Initialize();
        using var held = Assert.IsType<FileStream>(repository.TryEnterLedgerWorker());
        var backend = new RehearsalBackend();
        var transport = new LedgerTransport("success");
        Assert.False(await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync());
        Assert.Equal(0, backend.Claims);
        Assert.Equal(0, transport.Imports);
    }

    [Fact]
    public async Task CorruptProtectedReportBlocksRecoveryAndNewClaims()
    {
        using var storage = new LedgerStorage();
        var repository = await storage.Initialize();
        var backend = new RehearsalBackend { RejectReports = true };
        var transport = new LedgerTransport("success");
        await storage.Worker(backend, repository, transport.Exchange).ProcessNextAsync();
        storage.Sql("UPDATE ledger_execution SET evidence = 'corrupt-fixture';");
        await Assert.ThrowsAsync<IOException>(() => storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync());
        Assert.Equal(1, backend.Claims);
        Assert.Equal(1, backend.Reports);
        Assert.Equal(1, transport.Imports);
    }
}

using System.Text.Json;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class ConnectorPollScheduleTests
{
    [Fact]
    public void ACompletedRoutineCheckReleasesTheReservedTurn()
    {
        var schedule = new ConnectorPollSchedule();
        schedule.CompleteInvoiceTurn();
        schedule.CompleteInvoiceTurn();
        Assert.False(schedule.RoutineSyncHasTurn);
        schedule.CompleteInvoiceTurn();
        Assert.True(schedule.RoutineSyncHasTurn);
        schedule.CompleteMasterCheck();
        Assert.False(schedule.RoutineSyncHasTurn);
    }

    [Fact]
    public void ACommercialSwitchDoesNotAdvanceTheCompanyMasterSchedule()
    {
        var now = DateTimeOffset.UtcNow;
        var companyA = new ConnectorPollSchedule(() => now);
        var companyB = new ConnectorPollSchedule(() => now);
        companyA.SelectWorkspace("8:dataset:9@1");
        companyA.CompleteMasterCheck();

        companyB.SelectWorkspace("8:dataset:10@3", preserveMasterCheck: true);
        companyA.SelectWorkspace("8:dataset:9@5", preserveMasterCheck: true);
        Assert.False(companyA.IsMasterCheckDue(30));
        Assert.True(companyB.IsMasterCheckDue(30));
        now = now.AddMinutes(30);
        Assert.True(companyA.IsMasterCheckDue(30));
    }

    [Fact]
    public async Task WorkerCyclePrioritizesRecoveryAndDuePollsBeforeLongManualWork()
    {
        var now = DateTimeOffset.UnixEpoch;
        var schedule = new ConnectorPollSchedule(() => now);
        var intervals = new Dictionary<string, int?> { ["invoice_poll"] = 30, ["ledger_poll"] = 90 };
        var calls = new List<string>();
        var pending = true;
        var identityUnavailable = true;
        var masterStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        Task Cycle() => schedule.RunCycleAsync(intervals,
            () => { calls.Add("recovery"); return Task.FromResult(pending); },
            () =>
            {
                calls.Add("identity");
                return identityUnavailable
                    ? Task.FromException(new InvalidOperationException("Synthetic identity failure"))
                    : Task.CompletedTask;
            },
            operation => { calls.Add(operation); return Task.CompletedTask; },
            () => { calls.Add("manual"); masterStarted.TrySetResult(); return release.Task; });

        await Cycle();
        Assert.Equal(new[] { "recovery" }, calls);
        pending = false;
        await Assert.ThrowsAsync<InvalidOperationException>(Cycle);
        Assert.Equal(new[] { "recovery", "recovery", "identity" }, calls);
        var failedIdentityCycle = calls.ToArray();
        calls.Clear();
        identityUnavailable = false;
        var timer = System.Diagnostics.Stopwatch.StartNew();
        var busy = Cycle();
        await masterStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
        Assert.Equal(new[] { "recovery", "identity", "invoice_poll", "ledger_poll", "manual" }, calls);
        Assert.False(busy.IsCompleted);
        now = now.AddSeconds(30);
        release.SetResult();
        await busy;
        timer.Stop();
        await Cycle();
        Assert.Equal("invoice_poll", calls[^2]);
        Assert.Equal(1, calls.Count(call => call == "ledger_poll"));
        now = now.AddSeconds(60);
        await Cycle();
        Assert.Equal(2, calls.Count(call => call == "ledger_poll"));
        Console.WriteLine("PHASE10C_WINDOWS_CYCLE " + JsonSerializer.Serialize(new
        {
            failedIdentityCycle, calls, simulatedMasterDurationSeconds = 30, testWallMilliseconds = timer.Elapsed.TotalMilliseconds
        }));
    }

    [Fact]
    public void IntervalsAndOfflineRecoveryUseTheInjectedClock()
    {
        var now = new DateTimeOffset(2026, 11, 30, 0, 0, 0, TimeSpan.Zero);
        var schedule = new ConnectorPollSchedule(() => now);
        var options = new Dictionary<string, int?> { ["invoice_poll"] = 30, ["ledger_poll"] = 90 };
        schedule.SelectWorkspace("8:dataset:9@1");
        Assert.True(schedule.IsDue("invoice_poll", options));
        Assert.True(schedule.IsDue("ledger_poll", options));
        schedule.CompletePoll("invoice_poll");
        schedule.CompletePoll("ledger_poll");
        now = now.AddSeconds(30);
        Assert.True(schedule.IsDue("invoice_poll", options));
        Assert.False(schedule.IsDue("ledger_poll", options));
        options["ledger_poll"] = 30;
        Assert.True(schedule.IsDue("ledger_poll", options));
        options["invoice_poll"] = null;
        Assert.False(schedule.IsDue("invoice_poll", options));
        schedule.SelectWorkspace("8:dataset:9@2");
        Assert.True(schedule.IsDue("ledger_poll", options));

        var delays = new List<int>();
        for (var i = 0; i < 6; i++)
        {
            var delay = schedule.BackendUnavailable();
            delays.Add(delay);
            Assert.False(schedule.CanConnect);
            now = now.AddSeconds(delay);
            Assert.True(schedule.CanConnect);
        }
        Assert.Equal(new[] { 15, 30, 60, 120, 120, 120 }, delays);
        schedule.BackendReached();
        Assert.Equal(15, schedule.BackendUnavailable());
        schedule.SelectConfiguration("original");
        schedule.ConfigurationRejected();
        now = now.AddDays(1);
        Assert.False(schedule.CanConnect);
        schedule.SelectConfiguration("replacement");
        Assert.True(schedule.CanConnect);
        Console.WriteLine("PHASE10A_DESKTOP " + JsonSerializer.Serialize(new
        {
            offlineDelays = delays, resetDelay = 15, changedInterval = 30,
            disabledInvoice = !schedule.IsDue("invoice_poll", options),
            connectorRecovered = schedule.CanConnect
        }));
    }

    [Fact]
    public void MasterChecksRespectTheSavedIntervalWithoutDelayingAccountingPolls()
    {
        var now = DateTimeOffset.UnixEpoch;
        var schedule = new ConnectorPollSchedule(() => now);
        var intervals = new Dictionary<string, int?> { ["invoice_poll"] = 30 };
        schedule.SelectConfiguration("paired device");
        schedule.SelectWorkspace("8:dataset:9@1");
        Assert.False(schedule.IsMasterCheckDue(4));
        Assert.True(schedule.IsMasterCheckDue(30));
        schedule.CompleteMasterCheck();
        schedule.CompletePoll("invoice_poll");
        now = now.AddMinutes(5).AddSeconds(-1);
        Assert.False(schedule.IsMasterCheckDue(5));
        Assert.True(schedule.IsDue("invoice_poll", intervals));
        now = now.AddSeconds(1);
        Assert.True(schedule.IsMasterCheckDue(5));
        Assert.False(schedule.IsMasterCheckDue(30));
        schedule.SelectWorkspace("8:dataset:9@2");
        Assert.True(schedule.IsMasterCheckDue(30));
    }

    [Fact]
    public async Task ProviderExtractionWaitsForAnIssuedWorkspaceLease()
    {
        var configuration = new ConnectionSettings { Dsn = "Tally", AuthToken = "fixture", TallyCompanyIdentifier = "Test" }
            .WithCommercialWorkspace("8:dataset:9@2");
        var provider = new Mock<ITallyDataSource>(MockBehavior.Strict);
        var backend = new Mock<ITallySyncClient>();
        backend.SetupSequence(x => x.ClaimSyncRequestAsync(configuration, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new SyncRequestResult())
            .ReturnsAsync(new SyncRequestResult { Found = true, RequestId = 7 });
        var service = new TallySyncService(provider.Object, backend.Object,
            Mock.Of<ISettingsRepository>(), Mock.Of<IFileLogger>());
        Assert.Null(await service.ProcessRefreshAsync(configuration));
        await Assert.ThrowsAsync<InvalidOperationException>(() => service.ProcessRefreshAsync(configuration));
        provider.VerifyNoOtherCalls();
    }
}

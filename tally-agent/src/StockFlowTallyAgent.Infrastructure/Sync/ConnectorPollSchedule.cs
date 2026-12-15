using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class ConnectorPollSchedule(Func<DateTimeOffset>? clock = null)
{
    private static readonly int[] RetrySeconds = [15, 30, 60, 120];
    private static readonly string[] OperationOrder = ["invoice_poll", "ledger_poll"];
    private const string MasterCheck = "master_check";
    private readonly Func<DateTimeOffset> _now = clock ?? (() => DateTimeOffset.UtcNow);
    private readonly Dictionary<string, DateTimeOffset> _lastCompleted = new();
    private string? _workspace;
    private string? _configuration;
    private int _failures;
    private DateTimeOffset _retryAt;
    private bool _configurationRejected;
    private int _invoiceTurns;

    public bool CanConnect => !_configurationRejected && _now() >= _retryAt;

    public void SelectConfiguration(string configuration)
    {
        if (_configuration == configuration) return;
        _configuration = configuration;
        _configurationRejected = false;
        _lastCompleted.Remove(MasterCheck);
        BackendReached();
    }

    public void ConfigurationRejected() => _configurationRejected = true;

    public void SelectWorkspace(string? workspace, bool preserveMasterCheck = false)
    {
        if (_workspace == workspace) return;
        _workspace = workspace;
        _invoiceTurns = 0;
        var hadMasterCheck = _lastCompleted.TryGetValue(MasterCheck, out var lastMasterCheck);
        _lastCompleted.Clear();
        if (preserveMasterCheck && hadMasterCheck)
            _lastCompleted[MasterCheck] = lastMasterCheck;
    }

    public bool IsDue(string operation, IReadOnlyDictionary<string, int?> intervals)
    {
        if (!intervals.TryGetValue(operation, out var seconds))
            return true; // Established worker polling, without any new operation authority.
        return seconds is >= 30 and <= 604800 && IsDue(operation, TimeSpan.FromSeconds(seconds.Value));
    }

    private bool IsDue(string operation, TimeSpan interval) =>
        !_lastCompleted.TryGetValue(operation, out var last) || _now() >= last + interval;

    public bool IsMasterCheckDue(int intervalMinutes) =>
        intervalMinutes is >= ConnectionSettings.MinimumAutoSyncIntervalMinutes and <= ConnectionSettings.MaximumAutoSyncIntervalMinutes
        && IsDue(MasterCheck, TimeSpan.FromMinutes(intervalMinutes));

    public bool RoutineSyncHasTurn => _invoiceTurns >= 3;
    public void CompleteInvoiceTurn() => _invoiceTurns = Math.Min(_invoiceTurns + 1, 3);

    public void CompleteMasterCheck()
    {
        _invoiceTurns = 0;
        CompletePoll(MasterCheck);
    }

    public void CompletePoll(string operation) => _lastCompleted[operation] = _now();

    public async Task RunCycleAsync(IReadOnlyDictionary<string, int?> intervals, Func<Task<bool>> recover,
        Func<Task> observe, Func<string, Task> poll, Func<Task> refresh)
    {
        if (await recover())
            return;
        await observe();
        foreach (var operation in OperationOrder)
        {
            if (!IsDue(operation, intervals))
                continue;
            try { await poll(operation); }
            finally { CompletePoll(operation); }
        }
        await refresh();
    }

    public int BackendUnavailable()
    {
        var delay = RetrySeconds[Math.Min(_failures, RetrySeconds.Length - 1)];
        _failures = Math.Min(_failures + 1, RetrySeconds.Length);
        _retryAt = _now().AddSeconds(delay);
        return delay;
    }

    public void BackendReached()
    {
        _failures = 0;
        _retryAt = default;
    }
}

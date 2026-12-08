namespace StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
public interface ISettingsRepository
{
    Task<ConnectionSettings> GetAsync(CancellationToken ct = default);
    Task SaveAsync(ConnectionSettings settings, CancellationToken ct = default);
    Task SaveAutoSyncPreferencesAsync(bool enabled, int intervalMinutes, CancellationToken ct = default);
    Task AddLogAsync(SyncLogEntry entry, CancellationToken ct = default);
    Task<IReadOnlyList<SyncLogEntry>> GetLogsAsync(int limit = 100, CancellationToken ct = default);
}

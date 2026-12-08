namespace StockFlowTallyAgent.Core.Models;

public sealed record SyncProgress(string Message, long? Records = null, long? TotalRecords = null, bool Published = false);

namespace StockFlowTallyAgent.Core.Models;  
public class SyncLogEntry { public long Id { get; set; } public DateTime Timestamp { get; set; } = DateTime.UtcNow; public string Action { get; set; } = string.Empty; public bool Success { get; set; } public int RecordCount { get; set; } public string Message { get; set; } = string.Empty; } 

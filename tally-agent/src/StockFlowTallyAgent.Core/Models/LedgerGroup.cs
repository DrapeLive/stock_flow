namespace StockFlowTallyAgent.Core.Models;

public class LedgerGroup
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string ParentExternalId { get; set; } = string.Empty;
    public string Path { get; set; } = string.Empty;
    public int Depth { get; set; }
}
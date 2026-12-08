namespace StockFlowTallyAgent.Core.Models;

public sealed class UnitOfMeasure
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string FormalName { get; set; } = string.Empty;
    public int DecimalPlaces { get; set; }
    public string Guid { get; set; } = string.Empty;
    public string RawXml { get; set; } = string.Empty;
}
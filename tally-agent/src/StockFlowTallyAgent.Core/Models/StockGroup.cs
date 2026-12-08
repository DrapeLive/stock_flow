namespace StockFlowTallyAgent.Core.Models;

public sealed class StockGroup
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string Parent { get; set; } = string.Empty;
    public string ParentExternalId { get; set; } = string.Empty;
    public string Path { get; set; } = string.Empty;
    public int Depth { get; set; }
    public string Guid { get; set; } = string.Empty;
    public string Hsn { get; set; } = string.Empty;
    public IReadOnlyList<GstRateInfo> GstRates { get; set; } = Array.Empty<GstRateInfo>();
    public string RawXml { get; set; } = string.Empty;
}

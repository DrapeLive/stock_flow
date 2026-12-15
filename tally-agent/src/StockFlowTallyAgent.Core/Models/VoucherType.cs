namespace StockFlowTallyAgent.Core.Models;

public sealed class VoucherType
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string NativeParent { get; set; } = string.Empty;
    public string NumberingMethod { get; set; } = string.Empty;
    public string Prefix { get; set; } = string.Empty;
    public string Suffix { get; set; } = string.Empty;
    public int StartNumber { get; set; }
    public int Width { get; set; }
    public bool PreventDuplicates { get; set; }
    public bool? IsInventoryVoucher { get; set; }
    public string Guid { get; set; } = string.Empty;
    public string RawXml { get; set; } = string.Empty;
}

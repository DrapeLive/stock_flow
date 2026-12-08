namespace StockFlowTallyAgent.Core.Models;

public sealed class OutboundLedger
{
    public string Name { get; set; } = string.Empty;
    public string Group { get; set; } = string.Empty;
    public string GroupGuid { get; set; } = string.Empty;
    public string CompanyGuid { get; set; } = string.Empty;
    public string Gstin { get; set; } = string.Empty;
    public string Address { get; set; } = string.Empty;
    public string State { get; set; } = string.Empty;
    public string Country { get; set; } = string.Empty;
    public string Pincode { get; set; } = string.Empty;
    public string Pan { get; set; } = string.Empty;
    public string GstRegistrationType { get; set; } = string.Empty;
    public string ExistingIdentifier { get; set; } = string.Empty;
    public bool Overwrite { get; set; }
}

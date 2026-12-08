namespace StockFlowTallyAgent.Core.Models;

public class GstRegistration
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string Gstin { get; set; } = string.Empty;
    public string State { get; set; } = string.Empty;
    public string RegistrationType { get; set; } = string.Empty;
    public DateTime? EffectiveFrom { get; set; }
    public bool IsActive { get; set; } = true;
    public string Gstr1Periodicity { get; set; } = string.Empty;
}

namespace StockFlowTallyAgent.Core.Models;

public sealed class StockMaster
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string Hsn { get; set; } = string.Empty;
    public string HsnSource { get; set; } = "NONE";
    public string Unit { get; set; } = string.Empty;
    public string GstClassification { get; set; } = string.Empty;
    public string ParentGroup { get; set; } = string.Empty;
    public string Guid { get; set; } = string.Empty;
    public string AlterId { get; set; } = string.Empty;
    // Null means Tally did not report the balance; 0 means a real zero balance.
    public decimal? OpeningBalance { get; set; }
    public string OpeningBalanceUnit { get; set; } = string.Empty;
    public decimal? ClosingBalance { get; set; }
    public string ClosingBalanceUnit { get; set; } = string.Empty;
    public IReadOnlyList<GstRateInfo> GstRates { get; set; } = Array.Empty<GstRateInfo>();
    public string GstHistoryEvidence { get; set; } = string.Empty;
    public string RawXml { get; set; } = string.Empty;
}

/// <summary>
/// Structured GST rate extracted from Tally GSTDETAILS.LIST or inherited
/// from a stock group. Carries effective date, tax component, rate, source,
/// source priority, and supply context.
/// </summary>
public sealed class GstRateInfo
{
    public string Component { get; set; } = string.Empty; // CGST, SGST, IGST, UTGST, UGST, CESS
    public decimal Rate { get; set; }
    public string? EffectiveFrom { get; set; } // Tally date format yyyyMMdd, null if not reported
    public string? EffectiveTo { get; set; }
    public string Source { get; set; } = string.Empty; // StockItem, StockGroup, GSTClassification, Config
    public int SourcePriority { get; set; } = 100; // lower wins on conflict
    public string SupplyClassification { get; set; } = string.Empty; // DOMESTIC, INTER_STATE, empty=any
    public string PlaceOfSupplyCode { get; set; } = string.Empty;
}

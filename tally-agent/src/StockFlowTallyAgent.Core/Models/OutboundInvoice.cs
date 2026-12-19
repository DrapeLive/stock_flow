namespace StockFlowTallyAgent.Core.Models;

public sealed class OutboundInvoice
{
    public string TallyCompanyName { get; set; } = string.Empty;
    public string TallyCompanyIdentifier { get; set; } = string.Empty;
    public string TallyCompanyGuid { get; set; } = string.Empty;
    public string InvoiceNumber { get; set; } = string.Empty;
    public string InvoiceDate { get; set; } = string.Empty;
    public string CustomerName { get; set; } = string.Empty;
    public string LedgerName { get; set; } = string.Empty;
    public string ExternalReference { get; set; } = string.Empty;
    public string VoucherType { get; set; } = string.Empty;
    public string VoucherClass { get; set; } = string.Empty;
    public string SalesLedger { get; set; } = string.Empty;
    public string VoucherMode { get; set; } = string.Empty;
    public string InvoiceRepresentation { get; set; } = string.Empty;
    public string InvoiceTaxMode { get; set; } = "NORMAL_GST";
    public string GstTreatment { get; set; } = string.Empty;
    public bool AccountingVoucherVerified { get; set; }
    public bool TallyStockDeductionAllowed { get; set; }
    public bool TallyOptionalStockVerified { get; set; }
    public string SyncIntent { get; set; } = "REGULAR";
    public string Unit { get; set; } = string.Empty;
    public string Hsn { get; set; } = string.Empty;
    public string CustomerGstin { get; set; } = string.Empty;
    public string PlaceOfSupply { get; set; } = string.Empty;
    public OutboundPartyLocation? PartyLocation { get; set; }
    public string SupplyClassification { get; set; } = string.Empty;
    public string GstRegistrationType { get; set; } = string.Empty;
    public bool IntraState { get; set; }
    public bool PartyBillWise { get; set; } = true;
    public bool TallyManagesBillAllocations { get; set; }
    public string Godown { get; set; } = string.Empty;
    public string BatchName { get; set; } = string.Empty;
    public string TrackingNumber { get; set; } = string.Empty;
    public List<OutboundTaxAllocation> TaxAllocations { get; set; } = new();
    public OutboundRoundOff? RoundOff { get; set; }
    public OutboundClassCalculation? ClassCalculation { get; set; }
    public decimal Total { get; set; }
    public List<OutboundInvoiceLine> Lines { get; set; } = new();
}

public sealed record OutboundRoundOff(string Ledger, decimal Amount);

public sealed record OutboundPartyLocation(string Country, string State);

public sealed record OutboundClassRounding(string Ledger, decimal Increment);

public sealed record OutboundClassCalculation(IReadOnlyDictionary<string, bool> GstLedgers, OutboundClassRounding? Rounding);

public sealed class OutboundInvoiceLine
{
    public decimal Rate { get; set; }
    public decimal QuantityPieces { get; set; }
    public decimal Amount { get; set; }
    public string SalesLedger { get; set; } = string.Empty;
    public string StockItemName { get; set; } = string.Empty;
    public string Unit { get; set; } = string.Empty;
    public string Hsn { get; set; } = string.Empty;
    public string GstRate { get; set; } = string.Empty;
}

public sealed class OutboundTaxAllocation
{
    public string Ledger { get; set; } = string.Empty;
    public decimal Rate { get; set; }
    public decimal Amount { get; set; }
}

namespace StockFlowTallyAgent.Core.Models;

public class Voucher
{
    public string ExternalId { get; set; } = string.Empty;
    public long AlterId { get; set; }
    public string VoucherNumber { get; set; } = string.Empty;
    public DateTime Date { get; set; }
    public string VoucherType { get; set; } = string.Empty;
    public string Narration { get; set; } = string.Empty;
    public string PartyLedgerName { get; set; } = string.Empty;
    public string ReferenceNumber { get; set; } = string.Empty;
    public bool IsCancelled { get; set; }
    public bool? IsOptional { get; set; }
    public string SourceTransport { get; set; } = string.Empty;
    public string RawXml { get; set; } = string.Empty;
    public List<VoucherLedgerEntry> LedgerEntries { get; set; } = new();
}

public class VoucherLedgerEntry
{
    public string LedgerName { get; set; } = string.Empty;
    public decimal? Amount { get; set; }
    public bool IsDeemedPositive { get; set; }
    public string BillName { get; set; } = string.Empty;
    public string BillCreditPeriod { get; set; } = string.Empty;
    public DateTime DueDate { get; set; }
    public List<BillAllocation> BillAllocations { get; set; } = new();
}

public class BillAllocation
{
    public string BillId { get; set; } = string.Empty;
    public DateOnly? BillDate { get; set; }
    public DateOnly? DueDate { get; set; }
    public string BillName { get; set; } = string.Empty;
    public string BillType { get; set; } = string.Empty;
    public decimal? Amount { get; set; }
}

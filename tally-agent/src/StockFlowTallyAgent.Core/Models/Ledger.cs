namespace StockFlowTallyAgent.Core.Models;

public class Ledger
{
    public string ExternalId { get; set; } = string.Empty;
    public string Name { get; set; } = string.Empty;
    public string Parent { get; set; } = string.Empty;
    public string ParentGroupExternalId { get; set; } = string.Empty;
    public string GroupName { get; set; } = string.Empty;
    public string GroupPath { get; set; } = string.Empty;
    public string PartyType { get; set; } = "OTHER";
    public bool IsCustomer { get; set; }
    public decimal? OpeningBalance { get; set; }
    public decimal? ClosingBalance { get; set; }
    public decimal? SignedClosingBalance { get; set; }
    public string OpeningBalanceStatus { get; set; } = "MISSING";
    public string ClosingBalanceStatus { get; set; } = "MISSING";
    public string Guid { get; set; } = string.Empty;
    public string Alias { get; set; } = string.Empty;
    public string MailingName { get; set; } = string.Empty;
    public string Address { get; set; } = string.Empty;
    public string State { get; set; } = string.Empty;
    public string Country { get; set; } = string.Empty;
    public string Pincode { get; set; } = string.Empty;
    public string Phone { get; set; } = string.Empty;
    public string Mobile { get; set; } = string.Empty;
    public string MailId { get; set; } = string.Empty;
    public string Pan { get; set; } = string.Empty;
    public string Gstin { get; set; } = string.Empty;
    public string GstRegistrationType { get; set; } = string.Empty;
    public string BillCreditPeriod { get; set; } = string.Empty;
    public string BankName { get; set; } = string.Empty;
    public string BankBranch { get; set; } = string.Empty;
    public string BankAccountNumber { get; set; } = string.Empty;
    public string IfscCode { get; set; } = string.Empty;
    public string SwiftCode { get; set; } = string.Empty;
    public string BankAccountHolder { get; set; } = string.Empty;
    public string SourceTransport { get; set; } = string.Empty;
    public string RawXml { get; set; } = string.Empty;
    public string? RawJson { get; set; }
} 

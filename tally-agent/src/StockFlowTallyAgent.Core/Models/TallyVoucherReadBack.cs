namespace StockFlowTallyAgent.Core.Models;

public sealed record TallyVoucherReadBack(string Identifier, string VoucherNumber, string VoucherDate, bool? IsOptional);

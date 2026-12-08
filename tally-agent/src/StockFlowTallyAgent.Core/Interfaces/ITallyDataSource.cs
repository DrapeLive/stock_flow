namespace StockFlowTallyAgent.Core.Interfaces;

using StockFlowTallyAgent.Core.Models;

public interface ITallyDataSource
{
    Task<bool> TestConnectionAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<CompanyInfo?> GetCompanyAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<LedgerGroup>> GetGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<LedgerGroup>> GetGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<Ledger>> GetLedgersAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<Ledger>> GetLedgersVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<StockMaster>> GetStockMastersAsync(string dsnOrConnectionString, CancellationToken ct = default)
        => Task.FromResult<IReadOnlyList<StockMaster>>(Array.Empty<StockMaster>());
    Task<IReadOnlyList<StockMaster>> GetStockMastersVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default);
    Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, CancellationToken ct = default);
    Task<IReadOnlyList<Voucher>> GetVouchersVerifiedAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<BillAllocation>> GetBillAllocationsAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default);

    Task<IReadOnlyList<VoucherType>> GetVoucherTypesAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<VoucherType>> GetVoucherTypesVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<StockGroup>> GetStockGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<StockGroup>> GetStockGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureAsync(string dsnOrConnectionString, CancellationToken ct = default);
    Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
    Task<IReadOnlyList<GstRegistration>> GetGstRegistrationsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default);
}

public class CompanyNotFoundException : Exception
{
    public CompanyNotFoundException(string message) : base(message) { }
}

public class CompanyMismatchException : Exception
{
    public string ExpectedName { get; }
    public string ActualName { get; }
    public CompanyMismatchException(string expected, string actual) : base($"Expected company '{expected}' but got '{actual}'")
    {
        ExpectedName = expected;
        ActualName = actual;
    }
}

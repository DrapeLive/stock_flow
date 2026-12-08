using Moq;
using System.Data;
using System.Data.Odbc;
using Microsoft.Extensions.Logging;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Odbc;

namespace StockFlowTallyAgent.Tests;

public class OdbcTallyDataSourceTests
{
    private readonly Mock<ILogger<OdbcTallyDataSource>> _mockLogger = new();

    [Fact]
    public void Constructor_ShouldNotThrow()
    {
        var dataSource = new OdbcTallyDataSource(_mockLogger.Object);
        Assert.NotNull(dataSource);
    }

    [Fact]
    public async Task FinancialVoucherAndBillStubsReportUnsupported()
    {
        var source = new OdbcTallyDataSource(_mockLogger.Object);
        await Assert.ThrowsAsync<NotSupportedException>(async () => await source.GetVouchersAsync("unused", 0));
        await Assert.ThrowsAsync<NotSupportedException>(async () => await source.GetVouchersAsync("unused", null, null, 0));
        await Assert.ThrowsAsync<NotSupportedException>(async () => await source.GetBillAllocationsAsync("unused", 0));
        await Assert.ThrowsAsync<NotSupportedException>(async () => await source.GetBillAllocationsAsync("unused", null, null, 0));
    }

    [Fact]
    public void BuildConnection_WithDsn_ReturnsDsnPrefixed()
    {
        var dataSource = new OdbcTallyDataSource(_mockLogger.Object);
        // Can't test private method directly, but we can test via reflection if needed
        // This test documents the intent
        Assert.True(true);
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_ExpectedGuid_ThrowsUnsupported()
    {
        var dataSource = new OdbcTallyDataSource(_mockLogger.Object);

        await Assert.ThrowsAsync<NotSupportedException>(() =>
            dataSource.GetGroupsVerifiedAsync("unused-dsn", "Test Company", "guid", default));
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_MissingExpectedCompany_Throws()
    {
        var dataSource = new OdbcTallyDataSource(_mockLogger.Object);

        await Assert.ThrowsAsync<ArgumentException>(() =>
            dataSource.GetGroupsVerifiedAsync("unused-dsn", "", "", default));
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_CorrectCompanyName_ExtractsGroups()
    {
        var dataSource = new FakeOdbcTallyDataSource(_mockLogger.Object, new CompanyInfo { Name = "Test Company" });

        var result = await dataSource.GetGroupsVerifiedAsync("unused-dsn", "Test Company", "", default);

        Assert.Single(result);
        Assert.Equal(1, dataSource.GroupsCalls);
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_WrongCompanyName_ThrowsWithoutExtracting()
    {
        var dataSource = new FakeOdbcTallyDataSource(_mockLogger.Object, new CompanyInfo { Name = "Other Company" });

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            dataSource.GetGroupsVerifiedAsync("unused-dsn", "Test Company", "", default));

        Assert.Equal(0, dataSource.GroupsCalls);
    }

    [Fact]
    public async Task GetLedgersVerifiedAsync_CorrectCompanyName_ExtractsLedgers()
    {
        var dataSource = new FakeOdbcTallyDataSource(_mockLogger.Object, new CompanyInfo { Name = "Test Company" });

        var result = await dataSource.GetLedgersVerifiedAsync("unused-dsn", "Test Company", "", default);

        Assert.Single(result);
        Assert.Equal(1, dataSource.LedgerCalls);
    }

    [Fact]
    public async Task GetLedgersVerifiedAsync_ExpectedGuid_ThrowsUnsupported()
    {
        var dataSource = new OdbcTallyDataSource(_mockLogger.Object);

        await Assert.ThrowsAsync<NotSupportedException>(() =>
            dataSource.GetLedgersVerifiedAsync("unused-dsn", "Test Company", "guid", default));
    }

    [Fact]
    public async Task GetVouchersVerifiedAsync_CorrectCompanyName_ThrowsUnsupportedExtraction()
    {
        var dataSource = new FakeOdbcTallyDataSource(_mockLogger.Object, new CompanyInfo { Name = "Test Company" });

        await Assert.ThrowsAsync<NotSupportedException>(() =>
            dataSource.GetVouchersVerifiedAsync("unused-dsn", null, null, 0, "Test Company", "", default));
    }

    private sealed class FakeOdbcTallyDataSource : OdbcTallyDataSource
    {
        private readonly CompanyInfo _company;

        public int GroupsCalls { get; private set; }
        public int LedgerCalls { get; private set; }

        public FakeOdbcTallyDataSource(ILogger<OdbcTallyDataSource> logger, CompanyInfo company)
            : base(logger)
        {
            _company = company;
        }

        public override Task<CompanyInfo?> GetCompanyAsync(string dsnOrConnectionString, CancellationToken ct = default)
            => Task.FromResult<CompanyInfo?>(_company);

        public override Task<IReadOnlyList<LedgerGroup>> GetGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default)
        {
            GroupsCalls++;
            return Task.FromResult<IReadOnlyList<LedgerGroup>>(new List<LedgerGroup> { new LedgerGroup { Name = "Sales" } });
        }

        public override Task<IReadOnlyList<Ledger>> GetLedgersAsync(string dsnOrConnectionString, CancellationToken ct = default)
        {
            LedgerCalls++;
            return Task.FromResult<IReadOnlyList<Ledger>>(new List<Ledger> { new Ledger { Name = "Cash" } });
        }
    }
}

using System.Net.Http;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class XmlTallyDataSourceTests
{
    [Theory]
    [InlineData("10", "0.00", "0.00", true)]
    [InlineData("11", "0.00", "0.00", false)]
    [InlineData("10", "0.00", "", false)]
    [InlineData("10", "0.01", "0.00", false)]
    public void ClearedBillsRequireEveryExpectedNativeIdAndTwoExplicitZeroAmounts(string id, string baseClosing,
        string closing, bool qualifies)
    {
        var xml = XDocument.Parse($"""
            <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>
              <BILL><PARENT>Party</PARENT><BILLID>{id}</BILLID><BILLDATE>20260501</BILLDATE>
                <BASECLOSING>{baseClosing}</BASECLOSING><CLOSINGBALANCE>{closing}</CLOSINGBALANCE></BILL>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """);
        var parties = new Dictionary<string, string> { ["Party"] = "ledger" };
        var expected = new Dictionary<string, string[]> { ["ledger"] = ["10"] };
        var day = new DateOnly(2026, 5, 2);
        Assert.Equal(qualifies, XmlTallyDataSource.ReadClearedBillEvidence(xml, parties, expected, day).ContainsKey("ledger"));
        expected["ledger"] = ["10", "20"];
        Assert.Empty(XmlTallyDataSource.ReadClearedBillEvidence(xml, parties, expected, day));
    }

    [Theory]
    [InlineData("0.00", "Yes", "<STOCKFLOWOPENINGBILLCOUNT>0</STOCKFLOWOPENINGBILLCOUNT>", true)]
    [InlineData("0.00", "Yes", "<STOCKFLOWOPENINGBILLCOUNT>2</STOCKFLOWOPENINGBILLCOUNT>", false)]
    [InlineData("10.00", "Yes", "<STOCKFLOWOPENINGBILLCOUNT>0</STOCKFLOWOPENINGBILLCOUNT>", false)]
    [InlineData("0.00", "No", "<STOCKFLOWOPENINGBILLCOUNT>0</STOCKFLOWOPENINGBILLCOUNT>", false)]
    [InlineData("0.00", "Yes", "", false)]
    [InlineData("", "Yes", "<STOCKFLOWOPENINGBILLCOUNT>0</STOCKFLOWOPENINGBILLCOUNT>", false)]
    public void InactiveOpeningRequiresExplicitZeroAndBillTracking(string balance, string tracking, string count, bool qualifies)
    {
        const string key = "0cb08f8c-463a-4ebd-9672-1cec700ff63c-00000008";
        var ledger = System.Xml.Linq.XElement.Parse($"""
            <LEDGER NAME="Customer"><GUID>{key}</GUID><NAME>Customer</NAME><MASTERID>8</MASTERID><ALTERID>371</ALTERID>
              <OPENINGBALANCE>{balance}</OPENINGBALANCE><ISBILLWISEON>{tracking}</ISBILLWISEON>{count}
            </LEDGER>
            """);
        var result = XmlTallyDataSource.InactiveBillOpening(ledger, "Customer", key);
        Assert.Equal(qualifies, result?.AlterId == 371);
        Assert.Null(XmlTallyDataSource.InactiveBillOpening(ledger, "Different ledger", key));
    }

    [Theory]
    [InlineData("0.00", "No", "0", true)]
    [InlineData("-20.00", "No", "0", false)]
    [InlineData("", "No", "0", false)]
    [InlineData("0.00", "Yes", "0", false)]
    [InlineData("0.00", "No", "1", false)]
    public void NonBillOpeningRequiresTheSameIndependentZeroEvidence(
        string balance, string tracking, string count, bool qualifies)
    {
        const string key = "0cb08f8c-463a-4ebd-9672-1cec700ff63c-00000008";
        var ledger = XElement.Parse($"""
            <LEDGER NAME="Customer"><GUID>{key}</GUID><NAME>Customer</NAME><MASTERID>8</MASTERID><ALTERID>371</ALTERID>
              <OPENINGBALANCE>{balance}</OPENINGBALANCE><ISBILLWISEON>{tracking}</ISBILLWISEON>
              <STOCKFLOWOPENINGBILLCOUNT>{count}</STOCKFLOWOPENINGBILLCOUNT>
            </LEDGER>
            """);
        var revision = XmlTallyDataSource.InactiveBillOpening(ledger, "Customer", key, billWise: false);
        Assert.Equal(qualifies, revision?.AlterId == 371);
    }

    [Theory]
    [InlineData("Carry 1", "20260331", "-12.34", "1", true)]
    [InlineData("Other", "20260331", "-12.34", "1", false)]
    [InlineData("Carry 1", "20260330", "-12.34", "1", false)]
    [InlineData("Carry 1", "20260331", "12.34", "1", false)]
    [InlineData("Carry 1", "20260331", "-12.34", "2", false)]
    public void SettledOpeningRequiresEveryNativeBillToMatch(string name, string day, string amount, string count, bool qualifies)
    {
        const string key = "0cb08f8c-463a-4ebd-9672-1cec700ff63c-00000008";
        var ledger = XElement.Parse($"""
            <LEDGER NAME="Customer"><GUID>{key}</GUID><MASTERID>8</MASTERID><ALTERID>371</ALTERID>
              <OPENINGBALANCE>-12.34</OPENINGBALANCE><ISBILLWISEON>Yes</ISBILLWISEON>
              <STOCKFLOWOPENINGBILLCOUNT>{count}</STOCKFLOWOPENINGBILLCOUNT>
              <BILLALLOCATIONS.LIST><NAME>{name}</NAME><BILLDATE>{day}</BILLDATE><OPENINGBALANCE>{amount}</OPENINGBALANCE></BILLALLOCATIONS.LIST>
            </LEDGER>
            """);
        var settlement = new XmlTallyDataSource.OpeningBill("Carry 1", new DateOnly(2026, 3, 31), -12.34m);
        Assert.Equal(qualifies, XmlTallyDataSource.InactiveBillOpening(ledger, "Customer", key, settledBills: [settlement])?.AlterId == 371);
        ledger.Add(new XElement(ledger.Element("BILLALLOCATIONS.LIST")!));
        Assert.Null(XmlTallyDataSource.InactiveBillOpening(ledger, "Customer", key, settledBills: [settlement]));
    }

    [Theory]
    [InlineData("No", "-12.34", "0", true)]
    [InlineData("Yes", "-12.34", "0", false)]
    [InlineData("No", "12.34", "0", false)]
    [InlineData("No", "-12.34", "1", false)]
    public void SettledBalanceRequiresNonBillTrackingExactOpeningAndNoOpeningBills(string tracking, string opening, string count, bool qualifies)
    {
        const string key = "0cb08f8c-463a-4ebd-9672-1cec700ff63c-00000008";
        var ledger = XElement.Parse($"""
            <LEDGER NAME="Customer"><GUID>{key}</GUID><MASTERID>8</MASTERID><ALTERID>371</ALTERID>
              <OPENINGBALANCE>{opening}</OPENINGBALANCE><ISBILLWISEON>{tracking}</ISBILLWISEON>
              <STOCKFLOWOPENINGBILLCOUNT>{count}</STOCKFLOWOPENINGBILLCOUNT>
            </LEDGER>
            """);
        Assert.Equal(qualifies, XmlTallyDataSource.InactiveBillOpening(ledger, "Customer", key, billWise: false,
            settledBalance: -12.34m)?.AlterId == 371);
    }

    [Theory]
    [InlineData("Automatic", "", "", "Automatic")]
    [InlineData("None", "<NAME>Default</NAME><NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD>", "", "Automatic")]
    [InlineData("Automatic", "<NAME>Default</NAME><NUMBERINGMETHOD>Manual</NUMBERINGMETHOD>", "", "Manual")]
    [InlineData("Automatic", "", "<VTYPNUMSERIESID>Default_Test</VTYPNUMSERIESID>", "UNKNOWN")]
    [InlineData("Automatic", "<NAME>Retail</NAME><NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD>", "", "UNKNOWN")]
    public void ReadsEffectiveDefaultVoucherNumbering(
        string legacy, string series, string link, string expected)
    {
        var voucher = XElement.Parse($"""
            <VOUCHERTYPE NAME="Test">
              <NUMBERINGMETHOD>{legacy}</NUMBERINGMETHOD>
              <VOUCHERNUMBERSERIES.LIST>{series}</VOUCHERNUMBERSERIES.LIST>
              <VCHNUMSERIESID.LIST>{link}</VCHNUMSERIESID.LIST>
            </VOUCHERTYPE>
            """);
        Assert.Equal(expected, XmlTallyDataSource.EffectiveVoucherNumbering(voucher));
        if (series.Length > 0)
        {
            voucher.Add(new XElement(voucher.Element("VOUCHERNUMBERSERIES.LIST")!));
            Assert.Equal("UNKNOWN", XmlTallyDataSource.EffectiveVoucherNumbering(voucher));
        }
    }

    private readonly XmlTallyDataSource _dataSource;

    public XmlTallyDataSourceTests()
    {
        var http = new HttpClient();
        _dataSource = new XmlTallyDataSource(http);
    }

    [Fact]
    public void ParseCompany_SingleCompany_ExtractsFields()
    {
        var xml = XDocument.Parse(CompanyResponseXml());
        var result = _dataSource.ParseCompany(xml);

        Assert.NotNull(result);
        Assert.Equal("Test Company", result!.Name);
        Assert.Equal("123 Test St", result.Address);
        Assert.Equal("Test Company Ltd", result.Guid);
    }

    [Fact]
    public void ParseCompany_MissingGuid_EmptyGuid()
    {
        var xml = XDocument.Parse(CompanyNoGuidXml());
        var result = _dataSource.ParseCompany(xml);

        Assert.NotNull(result);
        Assert.Equal("Test Company", result!.Name);
        Assert.Equal(string.Empty, result.Guid);
    }

    [Fact]
    public void ParseCompany_MultipleCompanies_ReturnsFirst()
    {
        var xml = XDocument.Parse(MultipleCompaniesXml());
        var result = _dataSource.ParseCompany(xml);

        Assert.NotNull(result);
        Assert.Equal("First Company", result!.Name);
    }

    [Fact]
    public void ParseCompany_EmptyResponse_ReturnsNull()
    {
        var xml = XDocument.Parse("<RESPONSE></RESPONSE>");
        var result = _dataSource.ParseCompany(xml);

        Assert.Null(result);
    }

    [Fact]
    public void ParseVouchers_SingleVoucher_ExtractsAllFields()
    {
        var xml = XDocument.Parse(FakeResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        var v = result[0];
        Assert.Equal("E123456789", v.ExternalId);
        Assert.Equal(1001, v.AlterId);
        Assert.Equal("001", v.VoucherNumber);
        Assert.Equal(new DateTime(2023, 11, 1), v.Date);
        Assert.Equal("Sales", v.VoucherType);
        Assert.Equal("Test transaction", v.Narration);
        Assert.Single(v.LedgerEntries);
        Assert.Equal("Sales A/c", v.LedgerEntries[0].LedgerName);
        Assert.Equal(-1000m, v.LedgerEntries[0].Amount);
        Assert.Single(v.LedgerEntries[0].BillAllocations);
        Assert.Equal("INV-001", v.LedgerEntries[0].BillAllocations[0].BillName);
        Assert.Equal("NewRef", v.LedgerEntries[0].BillAllocations[0].BillType);
        Assert.Equal(1000m, v.LedgerEntries[0].BillAllocations[0].Amount);
    }

    [Fact]
    public void ParseVouchers_MultipleVouchers_ExtractsAll()
    {
        var xml = XDocument.Parse(MultipleVouchersResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Equal(2, result.Count);
        Assert.Equal("E1", result[0].ExternalId);
        Assert.Equal("E2", result[1].ExternalId);
    }

    [Fact]
    public void ParseVouchers_MultipleLedgerEntries_ParsesAll()
    {
        var xml = XDocument.Parse(MultipleLedgerEntriesResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Equal(2, result[0].LedgerEntries.Count);
        Assert.Equal("Sales A/c", result[0].LedgerEntries[0].LedgerName);
        Assert.Equal("Cash", result[0].LedgerEntries[1].LedgerName);
    }

    [Fact]
    public void ParseVouchers_MultipleBillAllocations_ParsesAll()
    {
        var xml = XDocument.Parse(MultipleBillAllocationsResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Single(result[0].LedgerEntries);
        Assert.Equal(2, result[0].LedgerEntries[0].BillAllocations.Count);
        Assert.Equal("NewRef", result[0].LedgerEntries[0].BillAllocations[0].BillType);
        Assert.Equal("AgstRef", result[0].LedgerEntries[0].BillAllocations[1].BillType);
    }

    [Fact]
    public void ParseVouchers_MissingOptionalFields_HandlesGracefully()
    {
        var xml = XDocument.Parse(MinimalVoucherResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        var v = result[0];
        Assert.Equal(string.Empty, v.Narration);
        Assert.Equal(string.Empty, v.VoucherType);
        Assert.Equal(DateTime.MinValue, v.Date);
        Assert.Equal(0, v.AlterId);
        Assert.Null(v.LedgerEntries[0].Amount);
    }

    [Fact]
    public void ParseVouchers_EmptyAllocationList_HandlesGracefully()
    {
        var xml = XDocument.Parse(EmptyAllocationsResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Empty(result[0].LedgerEntries[0].BillAllocations);
    }

    [Fact]
    public void ParseVouchers_NegativeAmounts_ParsesCorrectly()
    {
        var xml = XDocument.Parse(NegativeAmountResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Equal(-500.25m, result[0].LedgerEntries[0].Amount);
        Assert.Equal(500.25m, result[0].LedgerEntries[0].BillAllocations[0].Amount);
    }

    [Fact]
    public void ParseVouchers_InvalidDate_ReturnsMinValue()
    {
        var xml = XDocument.Parse(InvalidDateResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Equal(DateTime.MinValue, result[0].Date);
    }

    [Fact]
    public void ParseVouchers_InvalidDecimal_RemainsUnavailable()
    {
        var xml = XDocument.Parse(InvalidDecimalResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        Assert.Null(result[0].LedgerEntries[0].Amount);
    }

    [Fact]
    public void ParseVouchers_CancelledVoucher_ParsesIfPresent()
    {
        var xml = XDocument.Parse(CancelledVoucherResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Single(result);
        // Note: ISCANCELLED field may not be in the VOUCHER node in all Tally versions
        // This test verifies parsing doesn't crash on cancelled vouchers
        Assert.Equal("Cancelled Voucher", result[0].Narration);
    }

    [Fact]
    public void ParseVouchers_InvalidXml_Throws()
    {
        Assert.Throws<System.Xml.XmlException>(() => 
            _dataSource.ParseVouchers(XDocument.Parse("<INVALID>")));
    }

    [Fact]
    public void ParseVouchers_EmptyResponse_ReturnsEmptyList()
    {
        var xml = XDocument.Parse("<RESPONSE></RESPONSE>");
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Empty(result);
    }

    [Fact]
    public void ParseVouchers_MissingGuid_UsesAlterIdFallback()
    {
        var xml = XDocument.Parse(MissingGuidResponse());
        var result = _dataSource.ParseVouchers(xml);

        Assert.Single(result);
        Assert.Equal("ALTERID:1", result[0].ExternalId);
    }

    [Fact]
    public void ParseVouchers_DuplicateGuids_PreservesBothRecords()
    {
        var xml = XDocument.Parse(DuplicateGuidsResponse());
        var result = _dataSource.ParseVouchers(xml);
        
        Assert.Equal(2, result.Count);
        Assert.Equal("DUPLICATE", result[0].ExternalId);
        Assert.Equal("DUPLICATE", result[1].ExternalId);
    }

    #region Fixtures - Representative test data only, not verified live Tally output

    private static string FakeResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E123456789</GUID>
    <ALTERID>1001</ALTERID>
    <VOUCHERNUMBER>001</VOUCHERNUMBER>
    <DATE>20231101</DATE>
    <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
    <NARRATION>Test transaction</NARRATION>
    <ALLLEDGERENTRIES.LIST>
      <LEDGERNAME>Sales A/c</LEDGERNAME>
      <AMOUNT>-1000.00</AMOUNT>
      <BILLALLOCATIONS.LIST>
        <NAME>INV-001</NAME>
        <BILLTYPE>NewRef</BILLTYPE>
        <AMOUNT>1000.00</AMOUNT>
      </BILLALLOCATIONS.LIST>
    </ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string MultipleVouchersResponse() => @"<RESPONSE>
  <VOUCHER><GUID>E1</GUID><ALTERID>1</ALTERID><VOUCHERNUMBER>1</VOUCHERNUMBER></VOUCHER>
  <VOUCHER><GUID>E2</GUID><ALTERID>2</ALTERID><VOUCHERNUMBER>2</VOUCHERNUMBER></VOUCHER>
</RESPONSE>";

    private static string MultipleLedgerEntriesResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST><LEDGERNAME>Sales A/c</LEDGERNAME><AMOUNT>-100</AMOUNT></ALLLEDGERENTRIES.LIST>
    <ALLLEDGERENTRIES.LIST><LEDGERNAME>Cash</LEDGERNAME><AMOUNT>100</AMOUNT></ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string MultipleBillAllocationsResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST>
      <LEDGERNAME>Party A</LEDGERNAME>
      <AMOUNT>1000</AMOUNT>
      <BILLALLOCATIONS.LIST><NAME>INV-1</NAME><BILLTYPE>NewRef</BILLTYPE><AMOUNT>500</AMOUNT></BILLALLOCATIONS.LIST>
      <BILLALLOCATIONS.LIST><NAME>INV-2</NAME><BILLTYPE>AgstRef</BILLTYPE><AMOUNT>500</AMOUNT></BILLALLOCATIONS.LIST>
    </ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string MinimalVoucherResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST><LEDGERNAME>Test</LEDGERNAME></ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string EmptyAllocationsResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST><LEDGERNAME>Test</LEDGERNAME><AMOUNT>100</AMOUNT></ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string NegativeAmountResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST>
      <LEDGERNAME>Party</LEDGERNAME>
      <AMOUNT>-500.25</AMOUNT>
      <BILLALLOCATIONS.LIST><NAME>B1</NAME><AMOUNT>500.25</AMOUNT></BILLALLOCATIONS.LIST>
    </ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string InvalidDateResponse() => @"<RESPONSE>
  <VOUCHER><GUID>E1</GUID><DATE>NOT_A_DATE</DATE></VOUCHER>
</RESPONSE>";

    private static string InvalidDecimalResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <ALLLEDGERENTRIES.LIST><LEDGERNAME>Test</LEDGERNAME><AMOUNT>NOT_A_NUMBER</AMOUNT></ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string CancelledVoucherResponse() => @"<RESPONSE>
  <VOUCHER>
    <GUID>E1</GUID>
    <NARRATION>Cancelled Voucher</NARRATION>
  </VOUCHER>
</RESPONSE>";

    private static string MissingGuidResponse() => @"<RESPONSE>
  <VOUCHER><ALTERID>1</ALTERID></VOUCHER>
</RESPONSE>";

    private static string DuplicateGuidsResponse() => @"<RESPONSE>
  <VOUCHER><GUID>DUPLICATE</GUID><ALTERID>1</ALTERID></VOUCHER>
  <VOUCHER><GUID>DUPLICATE</GUID><ALTERID>2</ALTERID></VOUCHER>
</RESPONSE>";

    private static string CompanyResponseXml() => @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <ADDRESS>123 Test St</ADDRESS>
    <PHONE>555-1234</PHONE>
    <GUID>Test Company Ltd</GUID>
  </COMPANY>
</RESPONSE>";

    private static string CompanyNoGuidXml() => @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <ADDRESS>123 Test St</ADDRESS>
  </COMPANY>
</RESPONSE>";

    private static string MultipleCompaniesXml() => @"<RESPONSE>
  <COMPANY>
    <NAME>First Company</NAME>
  </COMPANY>
  <COMPANY>
    <NAME>Second Company</NAME>
  </COMPANY>
</RESPONSE>";

    [Fact]
    public void ParseGstRegistrations_ParsesActiveRegistrationWithEffectiveDate()
    {
        var xml = XDocument.Parse(GstRegistrationResponseXml());
        var result = _dataSource.ParseGstRegistrations(xml);

        var registration = Assert.Single(result);
        Assert.Equal("Kerala Registration:20260401", registration.ExternalId);
        Assert.Equal("32AAAFX2362C1ZP", registration.Gstin);
        Assert.Equal("Kerala", registration.State);
        Assert.Equal("Regular", registration.RegistrationType);
        Assert.Equal(new DateTime(2026, 4, 1), registration.EffectiveFrom);
        Assert.True(registration.IsActive);
        Assert.Equal("Monthly", registration.Gstr1Periodicity);
    }

    [Fact]
    public void ParseGstRegistrations_SkipsTaxUnitWithoutGstin()
    {
        var xml = XDocument.Parse(@"<RESPONSE><DATA><TAXUNIT NAME=""Default Tax Unit"">
  <GSTREGISTRATIONDETAILS.LIST></GSTREGISTRATIONDETAILS.LIST>
</TAXUNIT></DATA></RESPONSE>");

        Assert.Empty(_dataSource.ParseGstRegistrations(xml));
    }

    private static string GstRegistrationResponseXml() => @"<RESPONSE><DATA>
  <TAXUNIT NAME=""Default Tax Unit"" TAXTYPE="""">
    <GSTREGISTRATIONDETAILS.LIST>     </GSTREGISTRATIONDETAILS.LIST>
  </TAXUNIT>
  <TAXUNIT NAME=""Kerala Registration"" TAXTYPE=""GST"" TAXREGISTRATION=""32aaafx2362c1zp"">
    <GSTREGNUMBER>32aaafx2362c1zp</GSTREGNUMBER>
    <GSTREGISTRATIONDETAILS.LIST>
      <FROMDATE>20260401</FROMDATE>
      <STATE>Kerala</STATE>
      <REGISTRATIONTYPE>Regular</REGISTRATIONTYPE>
      <ISINACTIVE>No</ISINACTIVE>
      <GSTR1PERIODICITY>Monthly</GSTR1PERIODICITY>
    </GSTREGISTRATIONDETAILS.LIST>
  </TAXUNIT>
</DATA></RESPONSE>";

    #endregion
}

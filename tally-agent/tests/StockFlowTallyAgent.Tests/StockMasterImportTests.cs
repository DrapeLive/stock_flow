using System.Net;
using System.Net.Http;
using System.Text;
using System.Xml.Linq;
using Moq;
using Moq.Protected;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Infrastructure.Http;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class StockMasterImportTests
{
    private readonly Mock<HttpMessageHandler> _mockHandler = new();
    private readonly HttpClient _httpClient;
    private readonly XmlTallyDataSource _dataSource;

    public StockMasterImportTests()
    {
        XmlTallyDataSource.ResetTestEndpoints();
        _httpClient = new HttpClient(_mockHandler.Object);
        _dataSource = new XmlTallyDataSource(_httpClient);
    }

    [Fact]
    public async Task StockExport_UsesCompanyScopedStockItemCollection()
    {
        var requests = SetupResponses(Fixture("company_response.xml"),
            Fixture("stock_groups_empty_response.xml"), Fixture("stock_items_response.xml"));

        await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        Assert.Equal(3, requests.Count);
        var groupCollection = Assert.Single(XDocument.Parse(requests[1]).Descendants("COLLECTION"));
        Assert.Equal("Stock Group", groupCollection.Element("TYPE")!.Value);
        Assert.Equal("Stock_flow", XDocument.Parse(requests[1])
            .Descendants("SVCURRENTCOMPANY").Single().Value);
        Assert.Contains("GSTHSNCODE", groupCollection.Elements("NATIVEMETHOD").Select(node => node.Value));
        Assert.Contains("HSNDETAILS.LIST", groupCollection.Elements("NATIVEMETHOD").Select(node => node.Value));
        var collection = Assert.Single(XDocument.Parse(requests[2]).Descendants("COLLECTION"));
        Assert.Equal("StockItem", collection.Element("TYPE")!.Value);
        Assert.Equal("Stock_flow", XDocument.Parse(requests[2])
            .Descendants("SVCURRENTCOMPANY").Single().Value);
        var methods = collection.Elements("NATIVEMETHOD").Select(node => node.Value).ToList();
        Assert.Contains("GSTHSNCODE", methods);
        Assert.Contains("PARENT", methods);
        Assert.Contains("BASEUNITS", methods);
        Assert.Contains("OPENINGBALANCE", methods);
        Assert.Contains("CLOSINGBALANCE", methods);
        Assert.Contains("GSTDETAILS.LIST", methods);
        Assert.Contains("HSNDETAILS.LIST", methods);
        Assert.Contains("ALTERID", methods);
        Assert.DoesNotContain("REPORTNAME", requests[1]);
    }

    [Fact]
    public async Task StockExport_UnknownRequestResponse_Throws()
    {
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"),
            Fixture("unknown_request_response.xml"));

        var error = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            _dataSource.GetStockMastersVerifiedAsync(
                "http://localhost:9000", "Stock_flow", "", default));

        Assert.Contains("Tally returned an error", error.Message);
        Assert.DoesNotContain("Unknown Request", error.Message);
    }

    [Fact]
    public async Task StockExport_ValidEmptyCollection_ReturnsEmpty()
    {
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"),
            Fixture("stock_items_empty_response.xml"));

        var result = await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        Assert.Empty(result);
    }

    [Fact]
    public async Task StockExport_ParsesHsnSentinelsNamesUnitsAndBalances()
    {
        SetupResponses(Fixture("company_response.xml"),
            Fixture("stock_groups_empty_response.xml"), Fixture("stock_items_response.xml"));

        var result = await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        Assert.Equal(3, result.Count);

        var sentinel = result.Single(master => master.Name == "Juniour Shirt");
        Assert.Equal("0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7", sentinel.ExternalId);
        Assert.Equal("0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7", sentinel.Guid);
        Assert.Equal("9", sentinel.AlterId);
        Assert.Equal("62052000", sentinel.Hsn);
        Assert.Equal("GST_DETAILS", sentinel.HsnSource);
        Assert.Equal("pcs", sentinel.Unit);
        Assert.Equal("Primary", sentinel.ParentGroup);
        Assert.Equal(1000m, sentinel.OpeningBalance);
        Assert.Equal("pcs", sentinel.OpeningBalanceUnit);
        Assert.Equal(1000m, sentinel.ClosingBalance);
        Assert.Equal("pcs", sentinel.ClosingBalanceUnit);

        var itemWithHsn = result.Single(master => master.Name == "Finished Shirt");
        Assert.Equal("62052000", itemWithHsn.Hsn);
        Assert.Equal("STOCK_ITEM", itemWithHsn.HsnSource);
        Assert.Equal("nos", itemWithHsn.Unit);
        Assert.Equal("Finished Goods", itemWithHsn.ParentGroup);
        Assert.Equal(5m, itemWithHsn.OpeningBalance);
        Assert.Equal("nos", itemWithHsn.OpeningBalanceUnit);
        Assert.Equal(7m, itemWithHsn.ClosingBalance);

        var blankUnit = result.Single(master => master.Name == "Blank Unit Item");
        Assert.Equal(string.Empty, blankUnit.Hsn);
        Assert.Equal(string.Empty, blankUnit.Unit);
        Assert.Equal(string.Empty, blankUnit.AlterId);
        Assert.Equal(0m, blankUnit.OpeningBalance);
        Assert.Null(blankUnit.ClosingBalance);
    }

    [Fact]
    public async Task StockExport_UsesHsnFromNestedGstDetails()
    {
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION><STOCKITEM NAME="Junior Shirt">
              <GUID>junior-guid</GUID><PARENT>Primary</PARENT><BASEUNITS>pcs</BASEUNITS>
              <GSTHSNCODE>&#4; Not Found</GSTHSNCODE>
              <GSTDETAILS.LIST><HSNDETAILS.LIST><HSNCODE>61091000</HSNCODE></HSNDETAILS.LIST>
                <TAXABILITY>Taxable</TAXABILITY></GSTDETAILS.LIST>
            </STOCKITEM></COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"), stockItems);

        var item = Assert.Single(await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default));

        Assert.Equal("61091000", item.Hsn);
        Assert.Equal("GST_DETAILS", item.HsnSource);
        Assert.Equal("Taxable", item.GstClassification);
        Assert.Equal("pcs", item.Unit);
    }

    [Fact]
    public async Task StockExport_UsesDirectHsnCodeAndTopLevelHsnDetails()
    {
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION>
              <STOCKITEM NAME="Juniour Shirt"><GUID>junior-guid</GUID><BASEUNITS>pcs</BASEUNITS>
                <GSTHSNCODE>62052000</GSTHSNCODE>
                <HSNDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
                  <HSNCODE>62052000</HSNCODE></HSNDETAILS.LIST>
              </STOCKITEM>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"), stockItems);

        var item = Assert.Single(await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default));
        Assert.Equal("62052000", item.Hsn);
        Assert.Equal("STOCK_ITEM", item.HsnSource);
        Assert.Equal("pcs", item.Unit);
    }

    [Fact]
    public async Task StockExport_UsesTopLevelHsnDetailsWhenCalculatedCodeIsMissing()
    {
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION>
              <STOCKITEM NAME="Juniour Shirt"><GUID>junior-guid</GUID><BASEUNITS>pcs</BASEUNITS>
                <GSTHSNCODE>&#4; Not Found</GSTHSNCODE>
                <HSNDETAILS.LIST><HSNCODE>62052000</HSNCODE></HSNDETAILS.LIST>
              </STOCKITEM>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"), stockItems);

        var item = Assert.Single(await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default));
        Assert.Equal("62052000", item.Hsn);
        Assert.Equal("GST_DETAILS", item.HsnSource);
    }

    [Fact]
    public async Task StockExport_InheritsHsnFromImportedStockGroup()
    {
        const string stockGroups = """
            <ENVELOPE><BODY><DATA><COLLECTION><STOCKGROUP NAME="Shirts">
              <NAME>Shirts</NAME><GUID>shirts-group</GUID><PARENT>Primary</PARENT>
              <GSTHSNCODE>62052000</GSTHSNCODE>
            </STOCKGROUP></COLLECTION></DATA></BODY></ENVELOPE>
            """;
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION><STOCKITEM NAME="Junior Shirt">
              <GUID>junior-guid</GUID><PARENT>Shirts</PARENT><BASEUNITS>pcs</BASEUNITS>
              <GSTHSNCODE>&#4; Not Found</GSTHSNCODE>
            </STOCKITEM></COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), stockGroups, stockItems);

        var item = Assert.Single(await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default));

        Assert.Equal("62052000", item.Hsn);
        Assert.Equal("STOCK_GROUP", item.HsnSource);
        Assert.Equal("pcs", item.Unit);
    }

    [Fact]
    public async Task StockExport_RejectsWrongCompanyGuidBeforeReadingGroupsOrItems()
    {
        var requests = SetupResponses(Fixture("company_response.xml"));

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetStockMastersVerifiedAsync(
                "http://localhost:9000", "Stock_flow", "a4bc3e90-0425-43b8-99a4-00d8ff1e58c1", default));

        Assert.Single(requests);
    }

    [Fact]
    public async Task VoucherTypes_OmittedInventoryFlag_RemainsUnknown()
    {
        SetupResponses(Fixture("voucher_types_response.xml"));

        var result = await _dataSource.GetVoucherTypesAsync("http://localhost:9000");

        var sales = result.Single(type => type.Name == "Sales");
        Assert.Null(sales.IsInventoryVoucher);
        Assert.Equal("Default", sales.NumberingMethod);
    }

    [Fact]
    public async Task VoucherTypes_ExplicitInventoryFlag_Parses()
    {
        SetupResponses(Fixture("voucher_types_response.xml"));

        var result = await _dataSource.GetVoucherTypesAsync("http://localhost:9000");

        var manual = result.Single(type => type.Name == "Manual Sales");
        Assert.True(manual.IsInventoryVoucher);
        Assert.Equal("Manual", manual.NumberingMethod);
    }

    [Fact]
    public async Task StockExport_HsnDetailsAtStockItemLevel_LiveStructure_ExtractsHsn()
    {
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION>
              <STOCKITEM NAME="Juniour Shirt" RESERVEDNAME="">
               <GUID TYPE="String">0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7</GUID>
               <PARENT TYPE="String">&#4; Primary</PARENT>
               <BASEUNITS TYPE="String">pcs</BASEUNITS>
               <ALTERID TYPE="Number"> 275</ALTERID>
               <CLOSINGBALANCE TYPE="Quantity"> 925 pcs</CLOSINGBALANCE>
               <OPENINGBALANCE TYPE="Quantity"> 1000 pcs</OPENINGBALANCE>
               <GSTHSNCODE TYPE="String">&#4; Not Found</GSTHSNCODE>
               <GSTDETAILS.LIST>
                <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
                <SRCOFGSTDETAILS TYPE="String">Specify Details Here</SRCOFGSTDETAILS>
                <STATEWISEDETAILS.LIST>
                  <STATENAME TYPE="String">&#4; Any</STATENAME>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>CGST</GSTRATEDUTYHEAD></RATEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>SGST/UTGST</GSTRATEDUTYHEAD></RATEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>IGST</GSTRATEDUTYHEAD></RATEDETAILS.LIST>
                </STATEWISEDETAILS.LIST>
               </GSTDETAILS.LIST>
               <HSNDETAILS.LIST>
                <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
                <HSNCODE TYPE="String">62052000</HSNCODE>
                <SRCOFHSNDETAILS TYPE="String">Specify Details Here</SRCOFHSNDETAILS>
               </HSNDETAILS.LIST>
               <LANGUAGENAME.LIST>
                 <NAME.LIST TYPE="String"><NAME>Juniour Shirt</NAME></NAME.LIST>
                 <LANGUAGEID TYPE="Number"> 1033</LANGUAGEID>
               </LANGUAGENAME.LIST>
              </STOCKITEM>
              <STOCKITEM NAME="001" RESERVEDNAME="">
               <GUID TYPE="String">0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000e2</GUID>
               <PARENT TYPE="String">&#4; Primary</PARENT>
               <BASEUNITS TYPE="String">no.</BASEUNITS>
               <ALTERID TYPE="Number"> 242</ALTERID>
               <CLOSINGBALANCE TYPE="Quantity">-30.00 no.</CLOSINGBALANCE>
               <OPENINGBALANCE TYPE="Quantity"></OPENINGBALANCE>
               <GSTHSNCODE TYPE="String">&#4; Not Found</GSTHSNCODE>
               <GSTDETAILS.LIST>
                <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
                <SRCOFGSTDETAILS TYPE="String">As per Company/Stock Group</SRCOFGSTDETAILS>
               </GSTDETAILS.LIST>
               <HSNDETAILS.LIST>
                <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
                <SRCOFHSNDETAILS TYPE="String">As per Company/Stock Group</SRCOFHSNDETAILS>
               </HSNDETAILS.LIST>
              </STOCKITEM>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"), stockItems);

        var result = await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        Assert.Equal(2, result.Count);

        var juniorShirt = result.Single(m => m.Name == "Juniour Shirt");
        Assert.Equal("62052000", juniorShirt.Hsn);
        Assert.Equal("GST_DETAILS", juniorShirt.HsnSource);
        Assert.Equal("pcs", juniorShirt.Unit);
        Assert.Equal(1000m, juniorShirt.OpeningBalance);
        Assert.Equal(925m, juniorShirt.ClosingBalance);

        var item001 = result.Single(m => m.Name == "001");
        Assert.Equal(string.Empty, item001.Hsn);
        Assert.Equal("NONE", item001.HsnSource);
        Assert.Equal("no.", item001.Unit);
    }

    [Fact]
    public async Task StockExport_RateDetailsList_ExtractsComponentRates()
    {
        const string stockItems = """
            <ENVELOPE><BODY><DATA><COLLECTION>
              <STOCKITEM NAME="Juniour Shirt" RESERVEDNAME="">
               <GUID TYPE="String">0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7</GUID>
               <PARENT TYPE="String">&#4; Primary</PARENT>
               <BASEUNITS TYPE="String">pcs</BASEUNITS>
               <GSTHSNCODE TYPE="String">62052000</GSTHSNCODE>
               <GSTDETAILS.LIST>
                <APPLICABLEFROM TYPE="Date">20260401</APPLICABLEFROM>
                <STATEWISEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>CGST</GSTRATEDUTYHEAD><GSTRATE TYPE="Number"> 2.50</GSTRATE></RATEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>SGST/UTGST</GSTRATEDUTYHEAD><GSTRATE TYPE="Number"> 2.50</GSTRATE></RATEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>IGST</GSTRATEDUTYHEAD><GSTRATE TYPE="Number"> 5</GSTRATE></RATEDETAILS.LIST>
                  <RATEDETAILS.LIST><GSTRATEDUTYHEAD>Cess</GSTRATEDUTYHEAD><GSTRATEVALUATIONTYPE> Not Applicable</GSTRATEVALUATIONTYPE></RATEDETAILS.LIST>
                </STATEWISEDETAILS.LIST>
               </GSTDETAILS.LIST>
              </STOCKITEM>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """;
        SetupResponses(Fixture("company_response.xml"), Fixture("stock_groups_empty_response.xml"), stockItems);

        var result = await _dataSource.GetStockMastersVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        var item = Assert.Single(result);
        Assert.Equal(3, item.GstRates.Count);
        Assert.Contains(item.GstRates, rate =>
            rate.Component == "CGST" && rate.Rate == 2.50m && rate.EffectiveFrom == "20260401");
        Assert.Contains(item.GstRates, rate =>
            rate.Component == "SGST" && rate.Rate == 2.50m && rate.EffectiveFrom == "20260401");
        Assert.Contains(item.GstRates, rate =>
            rate.Component == "IGST" && rate.Rate == 5m && rate.EffectiveFrom == "20260401");
    }

    private List<string> SetupResponses(params string[] contents)
    {
        var requests = new List<string>();
        var responses = new Queue<string>(contents);
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>(
                "SendAsync",
                ItExpr.IsAny<HttpRequestMessage>(),
                ItExpr.IsAny<CancellationToken>())
            .Returns(async (HttpRequestMessage request, CancellationToken ct) =>
            {
                requests.Add(request.Content is null
                    ? string.Empty
                    : await request.Content.ReadAsStringAsync(ct));
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(responses.Dequeue(), Encoding.UTF8, "text/xml")
                };
            });
        return requests;
    }

    private static string Fixture(string name) =>
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", name));

    [Fact]
    public async Task VoucherTypes_OmittedNumberingMethod_DefaultsToUnknown()
    {
        SetupResponses(Fixture("voucher_types_omitted_numbering.xml"));

        var result = await _dataSource.GetVoucherTypesAsync("http://localhost:9000");

        var gstSale = result.Single(type => type.Name == "Gst Sale");
        Assert.Equal("UNKNOWN", gstSale.NumberingMethod);
    }
}

public sealed class LocalTallyReadOnlyFactAttribute : FactAttribute
{
    public LocalTallyReadOnlyFactAttribute()
    {
        if (!string.Equals(
                Environment.GetEnvironmentVariable("STOCKFLOW_RUN_LOCAL_TALLY_READONLY"),
                "1",
                StringComparison.Ordinal))
            Skip = "Set STOCKFLOW_RUN_LOCAL_TALLY_READONLY=1 to run the read-only local Tally export check.";
    }
}

public sealed class LocalTallyStockHsnReadbackTests
{
    [LocalTallyReadOnlyFact]
    public async Task JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails()
    {
        using var http = new HttpClient();
        var source = new XmlTallyDataSource(http);
        var masters = await source.GetStockMastersVerifiedAsync(
            "http://127.0.0.1:9000",
            "Stock_flow",
            "0d8bda67-9326-4c3a-8ce4-8c60862bbd4a");

        var juniorShirt = Assert.Single(masters, master =>
            master.ExternalId == "0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7");
        Assert.Equal("Juniour Shirt", juniorShirt.Name);
        Assert.NotEmpty(juniorShirt.Hsn);
        Assert.Equal("pcs", juniorShirt.Unit);
        Assert.Equal("Taxable", juniorShirt.GstClassification);
        Assert.Contains("<GSTHSNCODE", juniorShirt.RawXml);
        Assert.Contains("Not Found", juniorShirt.RawXml);
        Assert.Contains("<GSTDETAILS.LIST>", juniorShirt.RawXml);
        Assert.Contains("<TAXABILITY TYPE=\"String\">Taxable</TAXABILITY>", juniorShirt.RawXml);
        Assert.Contains("<GSTRATE TYPE=\"Number\"> 2.50</GSTRATE>", juniorShirt.RawXml);
        Assert.Contains("HSNDETAILS.LIST", juniorShirt.RawXml);
        Assert.Contains("62052000", juniorShirt.RawXml);
    }
}

using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using Moq;
using Moq.Protected;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class XmlTallyDataSourceHttpTests
{
    private readonly Mock<HttpMessageHandler> _mockHandler;
    private readonly HttpClient _httpClient;
    private readonly XmlTallyDataSource _dataSource;

    public XmlTallyDataSourceHttpTests()
    {
        XmlTallyDataSource.ResetTestEndpoints();
        _mockHandler = new Mock<HttpMessageHandler>();
        _httpClient = new HttpClient(_mockHandler.Object);
        _dataSource = new XmlTallyDataSource(_httpClient);
    }

    [Theory]
    [InlineData("http://localhost:9000")]
    [InlineData("http://192.0.2.1:9000")]
    [InlineData("http://127.0.0.1:9000/export")]
    public void ActualQualificationRejectsUnapprovedTransportOrigins(string endpoint) =>
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.LocalReadOnlyClient(endpoint));

    [Fact]
    public async Task ActualQualificationRejectsSameNameWithADifferentCompanyGuid()
    {
        SetupMockResponse(HttpStatusCode.OK,
            $"<RESPONSE><COMPANY><NAME>Test Company</NAME><GUID>{Guid.NewGuid()}</GUID></COMPANY></RESPONSE>");
        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.RequireExactCompanyAsync("http://127.0.0.1:9000", "Test Company", Guid.NewGuid(), default));
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(false, true)]
    [InlineData(true, true)]
    public async Task ActualMasterExtractorRequiresIndependentDigests(bool altered, bool customersOnly)
    {
        var company = Guid.NewGuid();
        var anchor = Guid.NewGuid();
        string companyResponse = $"<RESPONSE><COMPANY><NAME>Local Fixture</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var group = new
        {
            identity = anchor, marker = 0, operation = "UPSERT",
            data = new { external_id = anchor, name = "Sundry Debtors", parent_external_id = "", path = "Sundry Debtors", depth = 0 },
        };
        var empty = "<RESPONSE><DATA><COLLECTION /></DATA></RESPONSE>";
        var groupResponse = $"<RESPONSE><GROUP RESERVEDNAME='Sundry Debtors'><NAME>Sundry debtors</NAME><GUID>{anchor}</GUID></GROUP></RESPONSE>";
        var responses = customersOnly ? new[] { companyResponse, groupResponse, empty, companyResponse }
            : new[] { companyResponse, groupResponse, empty, empty, empty, empty, empty, empty, companyResponse };
        SetupMockMultiResponse(responses.Select(response => Tuple.Create(HttpStatusCode.OK, response)).ToArray());
        var parts = new[] { "ledger_groups", "ledgers", "stock_groups", "stock_masters", "units", "voucher_types", "gst_registrations" }
            .Take(customersOnly ? 2 : 7)
            .ToDictionary(key => key, key => new
            {
                count = key == "ledger_groups" ? 1 : 0,
                digest = MasterCaptureSync.Hash(key == "ledger_groups" && !altered
                    ? JsonSerializer.SerializeToElement(new[] { group }) : JsonSerializer.SerializeToElement(Array.Empty<int>())),
            });
        Task<MasterSourceWindow> Read() => _dataSource.ReadFullMastersAsync(
            "http://127.0.0.1:9000", "Local Fixture", company, Guid.NewGuid(), JsonSerializer.SerializeToElement(parts), default,
            customersOnly: customersOnly);
        if (altered)
            await Assert.ThrowsAsync<MasterReferenceMismatchException>(Read);
        else
        {
            var window = await Read();
            Assert.Equal(parts.Count, window.Components.Count);
            Assert.Equal(1, window.Components["ledger_groups"].RecordCount);
            Assert.All(window.Components.Values, component => Assert.Equal(0, component.Upper));
            if (customersOnly)
            {
                Assert.Equal(new[] { "ledger_groups", "ledgers" }, window.Components.Keys);
                await Assert.ThrowsAsync<InvalidDataException>(() => _dataSource.ReadFullMastersAsync(
                    "http://127.0.0.1:9000", "Local Fixture", company, Guid.NewGuid(), JsonSerializer.SerializeToElement(parts), default));
                return;
            }
            var export = XDocument.Parse("<ENVELOPE><TALLYMESSAGE>" +
                $"<GROUP><NAME>Sundry Debtors</NAME><GUID>{anchor}</GUID></GROUP>" +
                "</TALLYMESSAGE></ENVELOPE>");
            var counts = JsonSerializer.SerializeToElement(parts.ToDictionary(pair => pair.Key, pair => pair.Value.count));
            var independent = JsonSerializer.SerializeToElement(
                await _dataSource.NormalizeIndependentMasterReferenceAsync(export, counts));
            Assert.Equal(parts["ledger_groups"].digest,
                independent.GetProperty("ledger_groups").GetProperty("digest").GetString());
            await Assert.ThrowsAsync<InvalidDataException>(() => _dataSource.NormalizeIndependentMasterReferenceAsync(
                export, JsonSerializer.SerializeToElement(parts.ToDictionary(pair => pair.Key, _ => 0))));
        }
    }

    [Fact]
    public async Task LedgerAdditionRequiresMatchingCensusesBeforeAndAfterDetail()
    {
        var company = Guid.NewGuid();
        var group = Guid.NewGuid();
        var ledger = $"{company:D}-00000021";
        var companyXml = $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var censusXml = $"<RESPONSE><LEDGER><GUID>{ledger}</GUID></LEDGER></RESPONSE>";
        var groupsXml = $"<RESPONSE><GROUP><NAME>Sundry Debtors</NAME><GUID>{group}</GUID></GROUP></RESPONSE>";
        var detailsXml = $"<RESPONSE><LEDGER><NAME>New buyer</NAME><GUID>{ledger}</GUID><PARENT>Sundry Debtors</PARENT></LEDGER></RESPONSE>";
        var groupReference = new[] { new { identity = group, marker = 0, operation = "UPSERT",
            data = new { external_id = group, name = "Sundry Debtors", parent_external_id = "", path = "Sundry Debtors", depth = 0 } } };
        var reference = JsonSerializer.SerializeToElement(new
        {
            ledger_groups = new { count = 1, digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(groupReference)) },
            ledgers = new { count = 0, digest = "old baseline" },
        });
        var endpoint = "http://127.0.0.1:9000";
        SetupMockMultiResponse(new[] { companyXml, censusXml, groupsXml, detailsXml, censusXml, companyXml }
            .Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray());
        var window = await _dataSource.ReadFullMastersAsync(endpoint, "Fixture", company, Guid.NewGuid(), reference, default,
            ledgerAdditions: true);
        Assert.Equal(1, window.Components["ledgers"].RecordCount);
        Assert.Equal(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new[] { ledger })), window.LedgerCensusDigest);

        SetupMockMultiResponse(new[] { companyXml, censusXml, groupsXml, detailsXml, "<RESPONSE />" }
            .Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray());
        await Assert.ThrowsAsync<InvalidDataException>(() => _dataSource.ReadFullMastersAsync(endpoint, "Fixture", company,
            Guid.NewGuid(), reference, default, ledgerAdditions: true));
    }

    [Fact]
    public async Task ActualMasterNormalizerKeepsCompoundIdsAndReservedLedgerAtRoot()
    {
        var company = Guid.NewGuid();
        var group = $"{company:D}-00000001";
        var buyer = $"{company:D}-00000002";
        var root = $"{company:D}-00000003";
        var scope = new CompanyXmlObservation(company, "Local Fixture", "");
        var groups = XDocument.Parse($"<RESPONSE><CMPINFO><GROUP /></CMPINFO><GROUP><GUID>{group}</GUID>"
            + "<NAME>Sundry Debtors</NAME><PARENT>Primary</PARENT></GROUP></RESPONSE>");
        Dictionary<string, XDocument> Export(string rootParent, string id) => new()
        {
            ["ledger_groups"] = groups,
            ["ledgers"] = XDocument.Parse($"<RESPONSE><LEDGER NAME='Buyer'><GUID>{buyer.ToUpperInvariant()}</GUID>"
                + "<PARENT>Sundry Debtors</PARENT><OPENINGBALANCE>12</OPENINGBALANCE></LEDGER>"
                + $"<LEDGER NAME='Reserved result' RESERVEDNAME='Profit &amp; Loss A/c'><GUID>{id}</GUID>"
                + $"{rootParent}</LEDGER></RESPONSE>"),
        };
        var saved = await _dataSource.InspectMasterDocumentsAsync(scope, Export("<PARENT>Primary</PARENT>", root), (_, _) => { });
        var reference = await _dataSource.InspectMasterDocumentsAsync(scope, Export("<PARENT />", root), (_, _) => { });
        Assert.Equal(reference["ledgers"].DetailDigest, saved["ledgers"].DetailDigest);
        var rows = saved["ledgers"].SourcePages.Single().Records;
        Assert.Equal(buyer, rows[0].GetProperty("identity").GetString());
        Assert.Equal(group, rows[0].GetProperty("data").GetProperty("group_external_id").GetString());
        Assert.False(rows[0].GetProperty("data").TryGetProperty("opening_balance", out _));
        Assert.Equal("", rows[1].GetProperty("data").GetProperty("group_external_id").GetString());
        Assert.False(rows[1].GetProperty("data").GetProperty("is_customer").GetBoolean());
        var window = new MasterSourceWindow(company, Guid.NewGuid(), Guid.NewGuid(), DateTimeOffset.UtcNow, saved);
        var checkpoints = JsonSerializer.SerializeToElement(new { });
        Assert.Equal(2, MasterCaptureSync.Prepare(window, checkpoints, actualFull: true).Pages.Count);
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(window, checkpoints));

        foreach (var export in new[] { Export("", root), Export("<PARENT />", $"{Guid.NewGuid():D}-00000003"),
                     Export("<PARENT />", buyer), Export("<PARENT />", $"{company:D}-0000000g") })
        {
            var issues = new Dictionary<string, string>();
            var invalid = await _dataSource.InspectMasterDocumentsAsync(scope, export, issues.Add);
            Assert.False(invalid.ContainsKey("ledgers"));
            Assert.Equal("unsupported_or_incomplete_detail", issues["ledgers"]);
        }
    }

    [Fact]
    public async Task VerifiedMasterDetailsUseDatedPrimaryProfilesAndExplicitItemHsn()
    {
        var company = Guid.NewGuid();
        var group = $"{company:D}-00000001";
        var ledger = $"{company:D}-00000002";
        var item = $"{company:D}-00000003";
        var scope = new CompanyXmlObservation(company, "Local Fixture", "");
        var documents = new Dictionary<string, XDocument>
        {
            ["ledger_groups"] = XDocument.Parse($"<RESPONSE><GROUP><GUID>{group}</GUID><NAME>Sundry Debtors</NAME></GROUP></RESPONSE>"),
            ["ledgers"] = XDocument.Parse($"""
                <RESPONSE><LEDGER NAME="Buyer"><GUID>{ledger}</GUID><PARENT>Sundry Debtors</PARENT>
                <STATENAME>Tax jurisdiction</STATENAME><MAILINGNAME>Computed label</MAILINGNAME>
                <LEDMAILINGDETAILS.LIST><APPLICABLEFROM>20200101</APPLICABLEFROM><STATE>Latest state</STATE>
                <MAILINGNAME>Primary mailing name</MAILINGNAME><ADDRESS.LIST><ADDRESS>Primary road</ADDRESS></ADDRESS.LIST>
                </LEDMAILINGDETAILS.LIST>
                <LEDMAILINGDETAILS.LIST><APPLICABLEFROM>20190101</APPLICABLEFROM><STATE>Old state</STATE></LEDMAILINGDETAILS.LIST>
                <LEDMULTIADDRESSLIST.LIST><ADDRESS.LIST><ADDRESS>Secondary road</ADDRESS></ADDRESS.LIST></LEDMULTIADDRESSLIST.LIST>
                <BILLALLOCATIONS.LIST><BILLCREDITPERIOD>Old bill term</BILLCREDITPERIOD></BILLALLOCATIONS.LIST>
                <LEDGSTREGDETAILS.LIST><APPLICABLEFROM>20200101</APPLICABLEFROM><GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE></LEDGSTREGDETAILS.LIST>
                <CONTACTDETAILS.LIST><PHONENUMBER>5550001</PHONENUMBER></CONTACTDETAILS.LIST>
                <PAYMENTDETAILS.LIST><SETASDEFAULT>Yes</SETASDEFAULT><BANKNAME>Fixture Bank</BANKNAME></PAYMENTDETAILS.LIST>
                </LEDGER></RESPONSE>
                """),
            ["stock_masters"] = XDocument.Parse($"""
                <RESPONSE><STOCKITEM NAME="Stock"><GUID>{item}</GUID><GSTHSNCODE>1234</GSTHSNCODE>
                <HSNDETAILS.LIST><APPLICABLEFROM>20190101</APPLICABLEFROM><SRCOFHSNDETAILS>Specify Details Here</SRCOFHSNDETAILS><HSNCODE>5678</HSNCODE></HSNDETAILS.LIST>
                <HSNDETAILS.LIST><APPLICABLEFROM>20200101</APPLICABLEFROM><SRCOFHSNDETAILS>Specify Details Here</SRCOFHSNDETAILS><HSNCODE>1234</HSNCODE></HSNDETAILS.LIST>
                </STOCKITEM></RESPONSE>
                """),
        };
        var proofs = await _dataSource.InspectMasterDocumentsAsync(scope, documents, (_, _) => { });
        var projected = proofs["ledgers"].SourcePages.Single().Records.Single().GetProperty("data");
        Assert.Equal("Latest state", projected.GetProperty("state").GetString());
        Assert.Equal("Primary mailing name", projected.GetProperty("mailing_name").GetString());
        Assert.Equal("Primary road", projected.GetProperty("address").GetString());
        Assert.Equal("Regular", projected.GetProperty("gst_registration_type").GetString());
        Assert.Equal("", projected.GetProperty("bill_credit_period").GetString());
        Assert.Equal("5550001", projected.GetProperty("phone").GetString());
        Assert.Equal("Fixture Bank", projected.GetProperty("bank_name").GetString());
        var stock = proofs["stock_masters"].SourcePages.Single().Records.Single().GetProperty("data");
        Assert.Equal("1234", stock.GetProperty("hsn").GetString());
        Assert.Equal("GST_DETAILS", stock.GetProperty("hsn_source").GetString());
        documents["stock_masters"].Descendants("GSTHSNCODE").Single().Remove();
        var exported = await _dataSource.InspectMasterDocumentsAsync(scope, documents, (_, _) => { });
        Assert.Equal(proofs["stock_masters"].DetailDigest, exported["stock_masters"].DetailDigest);
        documents["stock_masters"].Descendants("SRCOFHSNDETAILS").Last().Value = "As per Company/Stock Group";
        documents["stock_masters"].Descendants("HSNCODE").Last().Remove();
        var inferred = await _dataSource.InspectMasterDocumentsAsync(scope, documents, (_, _) => { });
        Assert.Equal("NONE", inferred["stock_masters"].SourcePages.Single().Records.Single().GetProperty("data")
            .GetProperty("hsn_source").GetString());
    }

    [Fact]
    public async Task GroupsPreserveBuiltInParentWhenRootIsOmitted()
    {
        SetupMockResponse(HttpStatusCode.OK,
            "<RESPONSE><GROUP><GUID>local</GUID><NAME>Chennai</NAME>" +
            "<PARENT>Sundry Debtors</PARENT></GROUP></RESPONSE>");
        var groups = await _dataSource.GetGroupsAsync("http://localhost:9000");
        Assert.Single(groups);
        Assert.Equal("Sundry Debtors", groups[0].ParentExternalId);
    }

    [Fact]
    public async Task GetCompanyAsync_HttpSuccess_ReturnsCompany()
    {
        var xml = CompanyResponseXml();
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.GetCompanyAsync("http://localhost:9000");

        Assert.NotNull(result);
        Assert.Equal("Test Company", result!.Name);
        Assert.Equal("123 Test St", result.Address);
    }

    [Fact]
    public async Task CompanyLookupExportsCollectionInsteadOfRenderingCompanyForm()
    {
        XDocument? request = null;
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Returns(async (HttpRequestMessage message, CancellationToken ct) =>
            {
                request = XDocument.Parse(await message.Content!.ReadAsStringAsync(ct));
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(CompanyResponseXml(), Encoding.UTF8, "text/xml")
                };
            });

        await _dataSource.GetCompanyAsync("http://localhost:9000");

        var header = request!.Root!.Element("HEADER")!;
        Assert.Equal("Export", header.Element("TALLYREQUEST")!.Value);
        Assert.Equal("Collection", header.Element("TYPE")!.Value);
        var collection = Assert.Single(request.Descendants("COLLECTION"));
        Assert.Equal(header.Element("ID")!.Value, collection.Attribute("NAME")!.Value);
        Assert.Equal("Company", collection.Element("TYPE")!.Value);
        Assert.Contains(collection.Elements("NATIVEMETHOD"), field => field.Value == "Name");
        Assert.Contains(collection.Elements("NATIVEMETHOD"), field => field.Value == "GUID");
        Assert.Empty(request.Descendants("FORM"));
    }

    [Fact]
    public async Task GetCompanyAsync_HttpFailure_ThrowsException()
    {
        SetupMockResponse(HttpStatusCode.InternalServerError, "Server Error");

        await Assert.ThrowsAsync<HttpRequestException>(() => _dataSource.GetCompanyAsync("http://localhost:9000"));
    }

    [Fact]
    public async Task GetCompanyAsync_Timeout_ThrowsException()
    {
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .ThrowsAsync(new TaskCanceledException("Timeout"));

        await Assert.ThrowsAsync<TaskCanceledException>(() => _dataSource.GetCompanyAsync("http://localhost:9000"));
    }

    [Fact]
    public async Task GetCompanyAsync_Cancellation_ThrowsException()
    {
        var cts = new CancellationTokenSource();
        cts.Cancel();

        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .ThrowsAsync(new TaskCanceledException("Cancelled"));

        await Assert.ThrowsAsync<TaskCanceledException>(() => _dataSource.GetCompanyAsync("http://localhost:9000", cts.Token));
    }

    [Fact]
    public async Task GetGroupsAsync_HttpSuccess_ReturnsGroups()
    {
        var xml = GroupsResponseXml();
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.GetGroupsAsync("http://localhost:9000");

        Assert.Equal(2, result.Count);
        Assert.Equal("Sales", result[0].Name);
        Assert.Equal("Purchase", result[1].Name);
    }

    [Fact]
    public async Task GetLedgersAsync_HttpSuccess_ReturnsLedgers()
    {
        var xml = LedgersResponseXml();
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.GetLedgersAsync("http://localhost:9000");

        Assert.Equal(2, result.Count);
        Assert.Equal("Cash", result[0].Name);
        Assert.Equal("Bank", result[1].Name);
    }

    [Fact]
    public async Task GetVouchersAsync_HttpSuccess_ReturnsVouchers()
    {
        var xml = VouchersResponseXml();
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.GetVouchersAsync("http://localhost:9000", 0);

        Assert.Equal(2, result.Count);
        Assert.Equal("V1", result[0].ExternalId);
        Assert.Equal("V2", result[1].ExternalId);
        Assert.False(result[0].IsCancelled);
        Assert.True(result[1].IsCancelled);
    }

    [Fact]
    public async Task GetVouchersAsync_EmptyResponse_ReturnsEmptyList()
    {
        var xml = "<RESPONSE></RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.GetVouchersAsync("http://localhost:9000", 0);
        Assert.Empty(result);
    }

    [Fact]
    public async Task GetVouchersAsync_TallyErrorResponse_Throws()
    {
        SetupMockResponse(HttpStatusCode.OK, TallyErrorResponseXml());

        await Assert.ThrowsAsync<InvalidOperationException>(() => _dataSource.GetVouchersAsync("http://localhost:9000", 0));
    }

    [Fact]
    public async Task GetVouchersAsync_MalformedXml_ThrowsException()
    {
        var xml = "<INVALID XML";
        SetupMockResponse(HttpStatusCode.OK, xml);

        await Assert.ThrowsAsync<InvalidOperationException>(() => _dataSource.GetVouchersAsync("http://localhost:9000", 0));
    }

    [Fact]
    public async Task GetVouchersAsync_WithUnqualifiedAlterIdDoesNotExport()
    {
        await Assert.ThrowsAsync<NotSupportedException>(() => _dataSource.GetVouchersAsync("http://localhost:9000", 12345));
        _mockHandler.VerifyNoOtherCalls();
    }

    [Fact]
    public async Task TestConnectionAsync_Success_ReturnsTrue()
    {
        var xml = CompanyResponseXml();
        SetupMockResponse(HttpStatusCode.OK, xml);

        var result = await _dataSource.TestConnectionAsync("http://localhost:9000");

        Assert.True(result);
    }

    [Fact]
    public async Task TestConnectionAsync_Failure_ReturnsFalse()
    {
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .ThrowsAsync(new HttpRequestException("Network error"));

        var result = await _dataSource.TestConnectionAsync("http://localhost:9000");

        Assert.False(result);
    }

    [Fact]
    public async Task GetVouchersAsync_WithDateRange_IncludesDateFilter()
    {
        var xml = VouchersResponseXml();
        string capturedRequest = "";

        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>(async (req, ct) =>
            {
                capturedRequest = await req.Content.ReadAsStringAsync();
            })
            .ReturnsAsync(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(xml, Encoding.UTF8, "text/xml")
            });

        var fromDate = new DateTime(2023, 11, 1);
        var toDate = new DateTime(2023, 11, 30);
        await _dataSource.GetVouchersAsync("http://localhost:9000", fromDate, toDate, 0);

        Assert.Contains("<TYPE>Voucher</TYPE>", capturedRequest);
        Assert.Contains("<SVFROMDATE>20231101</SVFROMDATE>", capturedRequest);
        Assert.Contains("<SVTODATE>20231130</SVTODATE>", capturedRequest);
        Assert.DoesNotContain("StockFlowVoucherFilter", capturedRequest);
    }

    [Fact]
    public async Task GetVouchersAsync_InvalidDateRange_Throws()
    {
        var fromDate = new DateTime(2023, 11, 30);
        var toDate = new DateTime(2023, 11, 1);

        await Assert.ThrowsAsync<ArgumentException>(() => 
            _dataSource.GetVouchersAsync("http://localhost:9000", fromDate, toDate, 0));
    }

    [Fact]
    public async Task GetVouchersAsync_SameDayRange_IncludesDateFilter()
    {
        var xml = VouchersResponseXml();
        string capturedRequest = "";

        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>(async (req, ct) =>
            {
                capturedRequest = await req.Content.ReadAsStringAsync();
            })
            .ReturnsAsync(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(xml, Encoding.UTF8, "text/xml")
            });

        var singleDate = new DateTime(2023, 11, 15);
        await _dataSource.GetVouchersAsync("http://localhost:9000", singleDate, singleDate, 0);

        Assert.Contains("20231115", capturedRequest);
    }

    [Fact]
    public async Task GetVouchersAsync_DateRangeWithoutCursor_IncludesDates()
    {
        var xml = VouchersResponseXml();
        string capturedRequest = "";

        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>(async (req, ct) =>
            {
                capturedRequest = await req.Content.ReadAsStringAsync();
            })
            .ReturnsAsync(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(xml, Encoding.UTF8, "text/xml")
            });

        var fromDate = new DateTime(2023, 11, 1);
        var toDate = new DateTime(2023, 11, 30);
        await _dataSource.GetVouchersAsync("http://localhost:9000", fromDate, toDate, 0);

        Assert.Contains("<SVFROMDATE>20231101</SVFROMDATE>", capturedRequest);
        Assert.Contains("<SVTODATE>20231130</SVTODATE>", capturedRequest);
        Assert.DoesNotContain("$AlterID", capturedRequest);
    }

    [Fact]
    public async Task GetVouchersAsync_NullDateRange_NoDateFilter()
    {
        var xml = VouchersResponseXml();
        string capturedRequest = "";

        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>(async (req, ct) =>
            {
                capturedRequest = await req.Content.ReadAsStringAsync();
            })
            .ReturnsAsync(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(xml, Encoding.UTF8, "text/xml")
            });

        await _dataSource.GetVouchersAsync("http://localhost:9000", null, null, 0);

        Assert.DoesNotContain("StockFlowVoucherFilter", capturedRequest);
        Assert.DoesNotContain("SVFROMDATE", capturedRequest);
        Assert.DoesNotContain("SVTODATE", capturedRequest);
    }

    [Fact]
    public async Task GetVouchersAsync_FromDateOnly_IncludesInclusiveFromDateFilter()
    {
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK, VouchersResponseXml(), requests);

        await _dataSource.GetVouchersAsync("http://localhost:9000", new DateTime(2023, 11, 1), null, 0);

        Assert.Contains("<SVFROMDATE>20231101</SVFROMDATE>", requests[0]);
        Assert.DoesNotContain("<SVTODATE", requests[0]);
        Assert.Contains("<TYPE>Voucher</TYPE>", requests[0]);
    }

    [Fact]
    public async Task GetVouchersAsync_ToDateOnly_IncludesInclusiveToDateFilter()
    {
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK, VouchersResponseXml(), requests);

        await _dataSource.GetVouchersAsync("http://localhost:9000", null, new DateTime(2023, 11, 30), 0);

        Assert.Contains("<SVTODATE>20231130</SVTODATE>", requests[0]);
        Assert.DoesNotContain("<SVFROMDATE", requests[0]);
        Assert.Contains("<TYPE>Voucher</TYPE>", requests[0]);
    }

    [Fact]
    public async Task GetGroupsAsync_UsesOfficialCollectionEnvelope()
    {
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK, GroupsResponseXml(), requests);

        var result = await _dataSource.GetGroupsAsync("http://localhost:9000");

        Assert.Equal(2, result.Count);
        Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", requests[0]);
        Assert.Contains("<TYPE>Group</TYPE>", requests[0]);
        Assert.Contains("<TDLMESSAGE>", requests[0]);
        Assert.Contains("StockFlowGroups", requests[0]);
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_TargetsVerifiedCompanyInExtractionRequest()
    {
        var requests = new List<string>();
        SetupCapturedMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, CompanyResponseXml()),
            Tuple.Create(HttpStatusCode.OK, GroupsResponseXml())
        }, requests);

        var result = await _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "", default);

        Assert.Equal(2, result.Count);
        Assert.DoesNotContain("SVCURRENTCOMPANY", requests[0]);
        Assert.Contains("<SVCURRENTCOMPANY>Test Company</SVCURRENTCOMPANY>", requests[1]);
        Assert.Contains("<TYPE>Group</TYPE>", requests[1]);
    }

    [Fact]
    public async Task TestConnectionAsync_TallyErrorResponse_ReturnsFalse()
    {
        SetupMockResponse(HttpStatusCode.OK, TallyErrorResponseXml());

        var result = await _dataSource.TestConnectionAsync("http://localhost:9000");

        Assert.False(result);
    }

    [Fact]
    public async Task CompanyVerification_EmptyCompanyName_ThrowsMismatch()
    {
        SetupMockResponse(HttpStatusCode.OK, @"<ENVELOPE>
  <COMPANY>
    <NAME></NAME>
  </COMPANY>
</ENVELOPE>");

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "", default));
    }

    [Fact]
    public async Task CompanyVerification_MultipleCompanies_ThrowsMismatch()
    {
        SetupMockResponse(HttpStatusCode.OK, @"<ENVELOPE>
  <COMPANY><NAME>Company A</NAME></COMPANY>
  <COMPANY><NAME>Company B</NAME></COMPANY>
</ENVELOPE>");

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Company C", "", default));
    }

    [Fact]
    public async Task CompanyVerification_MultipleCompanies_SelectsExpectedCompany()
    {
        const string xml = @"<ENVELOPE>
  <COMPANY><NAME>Unknown</NAME></COMPANY>
  <COMPANY><NAME>Stock_flow</NAME></COMPANY>
</ENVELOPE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, xml),
            Tuple.Create(HttpStatusCode.OK, xml),
        });

        var result = await _dataSource.GetGroupsVerifiedAsync(
            "http://localhost:9000", "Stock_flow", "", default);

        Assert.Empty(result);
    }

    [Fact]
    public async Task LedgerParsing_MapsCommonTallyLocationAndGstTags()
    {
        const string companyXml = @"<ENVELOPE>
  <COMPANY><NAME>Test Company</NAME></COMPANY>
</ENVELOPE>";
        const string ledgerXml = @"<ENVELOPE>
  <LEDGER>
    <NAME>Customer One</NAME>
    <PARENT>Sundry Debtors</PARENT>
    <STATE>Maharashtra</STATE>
    <COUNTRYOFRESIDENCE>India</COUNTRYOFRESIDENCE>
    <GSTINUIN>27ABCDE1234F1Z5</GSTINUIN>
  </LEDGER>
</ENVELOPE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, ledgerXml),
        });

        var result = await _dataSource.GetLedgersVerifiedAsync(
            "http://localhost:9000", "Test Company", "", default);

        var ledger = Assert.Single(result);
        Assert.Equal("Maharashtra", ledger.State);
        Assert.Equal("India", ledger.Country);
        Assert.Equal("27ABCDE1234F1Z5", ledger.Gstin);
    }

    [Fact]
    public async Task LedgerParsing_ReadsCollectionAttributeNameAndGstRegistrationList()
    {
        const string companyXml = @"<ENVELOPE>
  <COMPANY><NAME>Test Company</NAME></COMPANY>
</ENVELOPE>";
        const string ledgerXml = @"<ENVELOPE>
  <BODY>
    <DATA>
      <COLLECTION>
        <LEDGER NAME=""Family Weddings"">
          <GUID>G1</GUID>
          <PARENT>Sundry Debtors</PARENT>
          <LANGUAGENAME.LIST>
            <NAME.LIST><NAME>Family Weddings</NAME></NAME.LIST>
          </LANGUAGENAME.LIST>
          <LEDGSTREGDETAILS.LIST>
            <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <GSTIN>ABCDE1234F</GSTIN>
          </LEDGSTREGDETAILS.LIST>
        </LEDGER>
      </COLLECTION>
    </DATA>
  </BODY>
</ENVELOPE>";
        var requests = new List<string>();
        SetupCapturedMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, ledgerXml),
        }, requests);

        var result = await _dataSource.GetLedgersVerifiedAsync(
            "http://localhost:9000", "Test Company", "", default);

        var ledger = Assert.Single(result);
        Assert.Equal("Family Weddings", ledger.Name);
        Assert.Equal("G1", ledger.ExternalId);
        Assert.Equal("Sundry Debtors", ledger.Parent);
        Assert.Equal("ABCDE1234F", ledger.Gstin);
        Assert.Equal("Regular", ledger.GstRegistrationType);
        Assert.Contains(requests, request =>
            request.Contains("<TYPE>Ledger</TYPE>") &&
            request.Contains("<NATIVEMETHOD>LedGSTRegDetails</NATIVEMETHOD>"));
    }

    [Fact]
    public async Task CompanyVerification_MissingGuidWhenExpected_ThrowsUnsupported()
    {
        SetupMockResponse(HttpStatusCode.OK, @"<ENVELOPE>
  <COMPANY><NAME>Test Company</NAME></COMPANY>
</ENVELOPE>");

        await Assert.ThrowsAsync<NotSupportedException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "12345678-1234-1234-1234-123456789012", default));
    }

    [Fact]
    public async Task ObserveCompanyExportsOnlyTheSelectedCompanyAndReturnsParsedEvidence()
    {
        var guid = Guid.Parse("12345678-1234-1234-1234-123456789012");
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK,
            "<ENVELOPE><BODY><DESC><CMPINFO><COMPANY>1</COMPANY></CMPINFO></DESC><DATA><TALLYMESSAGE>" +
            $"<COMPANY><NAME>Test Company</NAME><GUID>{guid}</GUID></COMPANY></TALLYMESSAGE></DATA></BODY></ENVELOPE>", requests);

        var evidence = await _dataSource.ObserveCompanyAsync("http://localhost:9000", "Test Company");

        Assert.Equal(guid, evidence.Guid);
        Assert.Equal("Test Company", evidence.Company);
        Assert.Matches("^[0-9a-f]{64}$", evidence.PayloadSha256);
        var request = Assert.Single(requests);
        Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", request);
        Assert.Contains("<SVCURRENTCOMPANY>Test Company</SVCURRENTCOMPANY>", request);
        Assert.Contains("<TYPE>Object</TYPE>", request);
        Assert.Contains("<ID TYPE=\"Name\">Test Company</ID>", request);
        Assert.DoesNotContain("<TALLYREQUEST>Import</TALLYREQUEST>", request);
    }

    [Theory]
    [InlineData("<COMPANY><NAME>Test Company</NAME></COMPANY>")]
    [InlineData("<COMPANY><NAME>Test Company</NAME><GUID>malformed</GUID></COMPANY>")]
    [InlineData("<COMPANY><NAME>Test Company</NAME><GUID>00000000-0000-0000-0000-000000000000</GUID></COMPANY>")]
    [InlineData("<COMPANY><NAME>Different Company</NAME><GUID>12345678-1234-1234-1234-123456789012</GUID></COMPANY>")]
    [InlineData("<COMPANY><NAME>Test Company</NAME><GUID>12345678-1234-1234-1234-123456789012</GUID><GUID>12345678-1234-1234-1234-123456789012</GUID></COMPANY>")]
    [InlineData("<COMPANY><NAME>Test Company</NAME><GUID>12345678-1234-1234-1234-123456789012</GUID></COMPANY><COMPANY />")]
    public async Task ObserveCompanyRejectsUnusableCompanyResponses(string response)
    {
        SetupMockResponse(HttpStatusCode.OK, $"<ENVELOPE>{response}</ENVELOPE>");
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            _dataSource.ObserveCompanyAsync("http://localhost:9000", "Test Company"));
    }

    [Fact]
    public void CompareLedgerEvidenceKeepsCompoundIdentityAndMissingBalanceDistinct()
    {
        var company = Guid.Parse("12345678-1234-1234-1234-123456789012");
        var proof = new CompanyXmlObservation(company, "Test Company", "");
        var reference = XDocument.Parse("<ENVELOPE><SVCURRENTCOMPANY>Test Company</SVCURRENTCOMPANY>" +
            $"<LEDGER NAME='Fixture'><GUID>{company}-00000001</GUID><PARENT>Sundry Debtors</PARENT>" +
            "<OPENINGBALANCE>0</OPENINGBALANCE></LEDGER></ENVELOPE>");
        var live = XDocument.Parse($"<ENVELOPE><LEDGER NAME='Fixture'><GUID>{company}-00000001</GUID>" +
            "<PARENT>Sundry Debtors</PARENT><OPENINGBALANCE>0</OPENINGBALANCE>" +
            "<CLOSINGBALANCE>0</CLOSINGBALANCE></LEDGER></ENVELOPE>");
        var groups = XDocument.Parse($"<ENVELOPE><GROUP NAME='Sundry Debtors'><GUID>{company}-00000002</GUID>" +
            "</GROUP></ENVELOPE>");

        var result = JsonSerializer.SerializeToElement(_dataSource.CompareLedgerEvidence(proof, reference, live, groups));

        Assert.Equal(1, result.GetProperty("matched_native_identities").GetInt32());
        Assert.Equal(1, result.GetProperty("customer_ledgers").GetInt32());
        Assert.Equal(result.GetProperty("reference_digest").GetString(), result.GetProperty("actual_digest").GetString());
        Assert.Equal(1, result.GetProperty("opening").GetProperty("comparable").GetInt32());
        Assert.Equal(0, result.GetProperty("closing").GetProperty("comparable").GetInt32());
    }

    [Fact]
    public async Task DiscoveryReadsOnlyIdentityAndPreservesSameNameWithDifferentGuids()
    {
        var first = Guid.NewGuid();
        var second = Guid.NewGuid();
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK,
            $"<ENVELOPE><CMPINFO><COMPANY>2</COMPANY></CMPINFO><COMPANY><NAME>Test Company</NAME><GUID>{first}</GUID></COMPANY>" +
            $"<COMPANY><NAME>Test Company</NAME><GUID>{second}</GUID></COMPANY></ENVELOPE>", requests);
        var result = await _dataSource.DiscoverCompaniesAsync("http://127.0.0.1:9099", default);
        Assert.Equal(new[] { first, second }, result.Select(row => row.Guid));
        var request = Assert.Single(requests);
        Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", request);
        Assert.Contains("<NATIVEMETHOD>GUID</NATIVEMETHOD>", request);
        Assert.DoesNotContain("Address", request);
        Assert.DoesNotContain("<TYPE>Ledger</TYPE>", request);
    }

    [Fact]
    public void DiscoveryPrioritizesVerifiedLocalPortsAndCompatibleDrivers()
    {
        var endpoints = new[] { "http://127.0.0.1:9001", "http://127.0.0.1:9000", "http://127.0.0.1:9200" };
        Assert.Equal(new[] { endpoints[2], endpoints[1], endpoints[0] },
            LocalTallyDiscovery.Prioritize(endpoints, endpoints[2]));
        Assert.Empty(LocalTallyDiscovery.Prioritize([], endpoints[2]));
        var sources = new[] { ("32-bit", (string?)"Tally 32"), ("64-bit", (string?)"Tally 64") };
        Assert.Equal(new[] { "64-bit" }, LocalTallyDiscovery.CompatibleSources(sources, ["Tally 64"]));
        Assert.Empty(LocalTallyDiscovery.CompatibleSources(sources, []));
    }

    private void SetupMockResponse(HttpStatusCode statusCode, string content)
    {
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .ReturnsAsync(new HttpResponseMessage(statusCode)
            {
                Content = new StringContent(content, Encoding.UTF8, "text/xml")
            });
    }

    private void SetupCapturedSingleResponse(HttpStatusCode statusCode, string content, List<string> requests)
    {
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>((req, ct) =>
                requests.Add(req.Content?.ReadAsStringAsync().GetAwaiter().GetResult() ?? string.Empty))
            .ReturnsAsync(new HttpResponseMessage(statusCode)
            {
                Content = new StringContent(content, Encoding.UTF8, "text/xml")
            });
    }

    private void SetupCapturedMultiResponse(Tuple<HttpStatusCode, string>[] responses, List<string> requests)
    {
        var queue = new Queue<Tuple<HttpStatusCode, string>>(responses);
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Callback<HttpRequestMessage, CancellationToken>((req, ct) =>
                requests.Add(req.Content?.ReadAsStringAsync().GetAwaiter().GetResult() ?? string.Empty))
            .ReturnsAsync(() =>
            {
                var (status, content) = queue.Dequeue();
                return new HttpResponseMessage(status)
                {
                    Content = new StringContent(content, Encoding.UTF8, "text/xml")
                };
            });
    }

    private void SetupMockMultiResponse(Tuple<HttpStatusCode, string>[] responses)
    {
        var queue = new Queue<Tuple<HttpStatusCode, string>>(responses);
        _mockHandler.Protected()
            .Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .ReturnsAsync(() =>
            {
                var (status, content) = queue.Dequeue();
                return new HttpResponseMessage(status)
                {
                    Content = new StringContent(content, Encoding.UTF8, "text/xml")
                };
            });
    }

    #region Fixtures - Representative test data only, not verified live Tally output

    private static string CompanyResponseXml() => @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <ADDRESS>123 Test St</ADDRESS>
    <PHONE>555-1234</PHONE>
    <EMAIL>test@test.com</EMAIL>
    <GSTIN>29ABCDE1234F1Z5</GSTIN>
  </COMPANY>
</RESPONSE>";

    private static string GroupsResponseXml() => @"<RESPONSE>
  <GROUP>
    <GUID>G1</GUID>
    <NAME>Sales</NAME>
    <PARENT>Primary</PARENT>
  </GROUP>
  <GROUP>
    <GUID>G2</GUID>
    <NAME>Purchase</NAME>
    <PARENT>Primary</PARENT>
  </GROUP>
</RESPONSE>";

    private static string LedgersResponseXml() => @"<RESPONSE>
  <LEDGER>
    <GUID>L1</GUID>
    <NAME>Cash</NAME>
    <PARENT>Cash-in-Hand</PARENT>
    <OPENINGBALANCE>1000</OPENINGBALANCE>
    <CLOSINGBALANCE>2000</CLOSINGBALANCE>
    <EMAIL></EMAIL>
    <GSTIN></GSTIN>
  </LEDGER>
  <LEDGER>
    <GUID>L2</GUID>
    <NAME>Bank</NAME>
    <PARENT>Bank Accounts</PARENT>
    <OPENINGBALANCE>5000</OPENINGBALANCE>
    <CLOSINGBALANCE>6000</CLOSINGBALANCE>
    <EMAIL></EMAIL>
    <GSTIN></GSTIN>
  </LEDGER>
</RESPONSE>";

    private static string VouchersResponseXml() => @"<RESPONSE>
  <VOUCHER>
    <GUID>V1</GUID>
    <ALTERID>100</ALTERID>
    <VOUCHERNUMBER>001</VOUCHERNUMBER>
    <DATE>20231101</DATE>
    <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
    <NARRATION>Test sale</NARRATION>
    <PARTYLEDGERNAME>Customer A</PARTYLEDGERNAME>
    <REFERENCE>INV-001</REFERENCE>
    <ISCANCELLED>No</ISCANCELLED>
    <ALLLEDGERENTRIES.LIST>
      <LEDGERNAME>Sales A/c</LEDGERNAME>
      <AMOUNT>-1000</AMOUNT>
      <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
      <BILLNAME>INV-001</BILLNAME>
      <BILLCREDITPERIOD>30</BILLCREDITPERIOD>
      <DUEDATE>20231201</DUEDATE>
      <BILLALLOCATIONS.LIST>
        <NAME>INV-001</NAME>
        <BILLTYPE>NewRef</BILLTYPE>
        <AMOUNT>1000</AMOUNT>
      </BILLALLOCATIONS.LIST>
    </ALLLEDGERENTRIES.LIST>
  </VOUCHER>
  <VOUCHER>
    <GUID>V2</GUID>
    <ALTERID>101</ALTERID>
    <VOUCHERNUMBER>002</VOUCHERNUMBER>
    <DATE>20231102</DATE>
    <VOUCHERTYPENAME>Receipt</VOUCHERTYPENAME>
    <NARRATION>Cancelled receipt</NARRATION>
    <ISCANCELLED>Yes</ISCANCELLED>
    <ALLLEDGERENTRIES.LIST>
      <LEDGERNAME>Cash</LEDGERNAME>
      <AMOUNT>500</AMOUNT>
      <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
    </ALLLEDGERENTRIES.LIST>
  </VOUCHER>
</RESPONSE>";

    private static string TallyErrorResponseXml() => @"<ENVELOPE>
  <HEADER>
    <STATUS>0</STATUS>
  </HEADER>
  <BODY>
    <DATA>
      <LINEERROR>Could not find Report 'CompanyCollection'!</LINEERROR>
    </DATA>
  </BODY>
</ENVELOPE>";

[Fact]
    public async Task GetGroupsVerifiedAsync_CorrectCompanyGuid_ReturnsGroups()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>12345678-1234-1234-1234-123456789012</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, GroupsResponseXml())
        });

        var result = await _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "12345678-1234-1234-1234-123456789012", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_IncorrectCompanyGuid_ThrowsMismatch()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>WRONG-GUID</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, companyXml);

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "12345678-1234-1234-1234-123456789012", default));
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_CorrectCompanyName_ReturnsGroups()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>12345678-1234-1234-1234-123456789012</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, GroupsResponseXml())
        });

        var result = await _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task GetGroupsVerifiedAsync_IncorrectCompanyName_ThrowsMismatch()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Wrong Company</NAME>
  </COMPANY>
</RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, companyXml);

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "", default));
    }

    [Fact]
    public async Task GetLedgersVerifiedAsync_CorrectCompanyGuid_ReturnsLedgers()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>12345678-1234-1234-1234-123456789012</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, LedgersResponseXml())
        });

        var result = await _dataSource.GetLedgersVerifiedAsync("http://localhost:9000", "Test Company", "12345678-1234-1234-1234-123456789012", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task GetLedgersVerifiedAsync_WrongCompanyGuid_ThrowsMismatch()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>WRONG-GUID</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, companyXml);

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetLedgersVerifiedAsync("http://localhost:9000", "Test Company", "12345678-1234-1234-1234-123456789012", default));
    }

    [Fact]
    public async Task GetVouchersVerifiedAsync_CorrectCompanyGuid_ReturnsVouchers()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>12345678-1234-1234-1234-123456789012</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, VouchersResponseXml())
        });

        var result = await _dataSource.GetVouchersVerifiedAsync("http://localhost:9000", null, null, 0, "Test Company", "12345678-1234-1234-1234-123456789012", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task GetVouchersVerifiedAsync_WrongCompanyGuid_ThrowsMismatch()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
    <GUID>WRONG-GUID</GUID>
  </COMPANY>
</RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, companyXml);

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetVouchersVerifiedAsync("http://localhost:9000", null, null, 0, "Test Company", "12345678-1234-1234-1234-123456789012", default));
    }

    [Fact]
    public async Task GetVouchersVerifiedAsync_WrongCompanyName_ThrowsMismatch()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, VouchersResponseXml())
        });

        await Assert.ThrowsAsync<CompanyMismatchException>(() =>
            _dataSource.GetVouchersVerifiedAsync("http://localhost:9000", null, null, 0, "Wrong Company", "", default));
    }

    [Fact]
    public async Task GetLedgersVerifiedAsync_MissingCompanyGuid_ReturnsLedgers()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, LedgersResponseXml())
        });

        var result = await _dataSource.GetLedgersVerifiedAsync("http://localhost:9000", "Test Company", "", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task GetVouchersVerifiedAsync_MissingCompanyGuid_ReturnsVouchers()
    {
        var companyXml = @"<RESPONSE>
  <COMPANY>
    <NAME>Test Company</NAME>
  </COMPANY>
</RESPONSE>";
        SetupMockMultiResponse(new[]
        {
            Tuple.Create(HttpStatusCode.OK, companyXml),
            Tuple.Create(HttpStatusCode.OK, VouchersResponseXml())
        });

        var result = await _dataSource.GetVouchersVerifiedAsync("http://localhost:9000", null, null, 0, "Test Company", "", default);

        Assert.Equal(2, result.Count);
    }

    [Fact]
    public async Task CompanyVerification_NoCompanyInResponse_ThrowsNotFoundException()
    {
        var emptyXml = @"<RESPONSE></RESPONSE>";
        SetupMockResponse(HttpStatusCode.OK, emptyXml);

        await Assert.ThrowsAsync<CompanyNotFoundException>(() =>
            _dataSource.GetGroupsVerifiedAsync("http://localhost:9000", "Test Company", "some-guid", default));
    }

    #endregion
}

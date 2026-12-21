using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using Moq;
using Moq.Protected;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class XmlTallyDataSourceHttpTests
{
    [Fact]
    public void StatisticsRequiresOneAdjacentCountForEachCustomerMaster()
    {
        const string groups = "<STATNAME>Groups</STATNAME><STATVALUE>58</STATVALUE>";
        const string ledgers = "<STATNAME>Ledgers</STATNAME><STATVALUE>2123</STATVALUE>";
        Assert.Equal((58, 2123), XmlTallyDataSource.ReadCustomerStatistics(XDocument.Parse(
            $"<ENVELOPE>{groups}<STATNAME>Stock Groups</STATNAME><STATVALUE>2</STATVALUE>{ledgers}</ENVELOPE>")));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadCustomerStatistics(
            XDocument.Parse($"<ENVELOPE>{groups}{ledgers}{ledgers}</ENVELOPE>")));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadCustomerStatistics(
            XDocument.Parse($"<ENVELOPE>{groups}<STATNAME>Ledgers</STATNAME></ENVELOPE>")));
    }

    private readonly Mock<HttpMessageHandler> _mockHandler;
    private readonly HttpClient _httpClient;
    private readonly XmlTallyDataSource _dataSource;

    [Fact]
    public void CleanXmlKeepsItsOriginalBufferAndLegacyControlsAreRemoved()
    {
        var clean = new string("<ENVELOPE>\tA&#9; ₹\r\n</ENVELOPE>".ToCharArray());
        Assert.Same(clean, XmlTallyDataSource.StripInvalidXmlCharacters(clean));
        Assert.Equal(clean, XmlTallyDataSource.StripInvalidXmlCharacters(
            clean.Replace("A", "A\u0000&#4;\u000b&#11;\u001f", StringComparison.Ordinal)));
    }

    [Theory]
    [InlineData(true, true)]
    [InlineData(false, true)]
    [InlineData(true, false)]
    public async Task OneCompanyReadVerifiesBothIdentityAndBooksOpening(bool companyMatches, bool periodMatches)
    {
        const string endpoint = "http://127.0.0.1:9000";
        var expected = Guid.NewGuid();
        var observed = companyMatches ? expected : Guid.NewGuid();
        var date = periodMatches ? "20260401" : "20260901";
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).ReturnsAsync(() => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent($"<ENVELOPE><COMPANY><NAME>Books</NAME><GUID>{observed:D}</GUID>"
                    + $"<BOOKSFROM>{date}</BOOKSFROM></COMPANY></ENVELOPE>")
            });
        Task<CompanyXmlObservation> Read() => _dataSource.RequireFinancialBooksAsync(endpoint, "Books", expected,
            new DateOnly(2026, 4, 1), default);
        if (!companyMatches)
            await Assert.ThrowsAsync<CompanyMismatchException>(Read);
        else if (!periodMatches)
            await Assert.ThrowsAsync<InvalidDataException>(Read);
        else
            Assert.Equal(expected, (await Read()).Guid);
        _mockHandler.Protected().Verify("SendAsync", Times.Once(), ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>());
    }

    public XmlTallyDataSourceHttpTests()
    {
        XmlTallyDataSource.ResetTestEndpoints();
        _mockHandler = new Mock<HttpMessageHandler>();
        _httpClient = new HttpClient(_mockHandler.Object);
        _dataSource = new XmlTallyDataSource(_httpClient);
    }

    [Fact]
    public async Task VoucherBatchKeepsOnlyDetailsThatMatchDayBook()
    {
        const string endpoint = "http://127.0.0.1:9000";
        var company = Guid.NewGuid();
        var date = new DateTime(2026, 4, 1);
        VoucherCensusRow Row(long id) => new(new(id + 10, $"{company:D}-{id:x8}"), id, date, false, false, "Sales");
        XElement Detail(VoucherCensusRow row) => XElement.Parse($"""
            <VOUCHER><GUID>{row.Key.Identity}</GUID><MASTERID>{row.MasterId}</MASTERID><ALTERID>{row.Key.Marker}</ALTERID>
              <DATE>20260401</DATE><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME><ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED>
              <PARTYGSTIN>Fixture GSTIN</PARTYGSTIN>
              <ALLLEDGERENTRIES.LIST><LEDGERNAME>Party</LEDGERNAME><AMOUNT>-20</AMOUNT><ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
                <BILLALLOCATIONS.LIST><NAME>REF1</NAME><BILLTYPE>New Ref</BILLTYPE><AMOUNT>-20</AMOUNT></BILLALLOCATIONS.LIST>
              </ALLLEDGERENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><BILLEDQTY>2 Nos</BILLEDQTY>
                <RATE>10/Nos</RATE><GSTHSNNAME>6205</GSTHSNNAME><AMOUNT>20</AMOUNT>
              </ALLINVENTORYENTRIES.LIST>
            </VOUCHER>
            """);
        var rows = new[] { Row(11), Row(12) };
        var book = rows.ToDictionary(row => row.MasterId, Detail);
        var alternate = book[11].Element("ALLLEDGERENTRIES.LIST")!;
        alternate.Name = "LEDGERENTRIES.LIST";
        var bothViews = new XElement(book[11]);
        bothViews.Add(new XElement("ALLLEDGERENTRIES.LIST", alternate.Elements()));
        bothViews.Element("LEDGERENTRIES.LIST")!.Add(new XElement("GSTTAXRATE", "0"));
        bothViews.Element("ALLINVENTORYENTRIES.LIST")!.Add(new XElement("DISCOUNT", "0"));
        var incomplete = Detail(rows[1]);
        incomplete.Element("PARTYGSTIN")!.Remove();
        var calls = 0;
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).Returns(async (HttpRequestMessage request, CancellationToken ct) =>
        {
            var query = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            Assert.Equal("$MasterID = 11 OR $MasterID = 12", query.Descendants("SYSTEM").Single().Value);
            Assert.Equal("3", query.Descendants("MAX").Single().Value);
            Assert.Contains(query.Descendants("NATIVEMETHOD"), node => node.Value == "AllLedgerEntries.BillAllocations.Amount");
            Assert.Contains(query.Descendants("NATIVEMETHOD"), node => node.Value == "AllInventoryEntries.GstHsnName");
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent($"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>"
                    + (++calls == 1 ? "" : $"{bothViews}{incomplete}") + "</COLLECTION></DATA></BODY></ENVELOPE>")
            };
        });
        var unsupported = new HashSet<string>();
        var sizes = new Dictionary<string, int>();
        Assert.Empty(await _dataSource.ReadDayBookVoucherBatchesAsync(endpoint, "Books", rows, book, unsupported, sizes, default));
        var result = await _dataSource.ReadDayBookVoucherBatchesAsync(endpoint, "Books", rows, book, unsupported, sizes, default);
        var kept = Assert.Single(result);
        Assert.Equal(11, kept.Key);
        Assert.Equal("REF1", Assert.Single(Assert.Single(kept.Value.LedgerEntries).BillAllocations).BillName);
        Assert.Contains("<DISCOUNT>0</DISCOUNT>", kept.Value.RawXml);
        Assert.Contains("<GSTTAXRATE>0</GSTTAXRATE>", kept.Value.RawXml);
        Assert.DoesNotContain("ALLLEDGERENTRIES.LIST", kept.Value.RawXml);
    }

    [Fact]
    public async Task VoucherDetailWindowsReuseTheQualifiedBatchSizeForTheSameType()
    {
        const string endpoint = "http://127.0.0.1:9000";
        var company = Guid.NewGuid();
        var rows = Enumerable.Range(1, 24).Select(id => new VoucherCensusRow(
            new(id, $"{company:D}-{id:x8}"), id, new DateTime(2026, 4, id <= 12 ? 1 : 2), false, false, "Journal"))
            .ToArray();
        var book = rows.ToDictionary(row => row.MasterId, row => XElement.Parse($"""
            <VOUCHER><GUID>{row.Key.Identity}</GUID><MASTERID>{row.MasterId}</MASTERID><ALTERID>{row.Key.Marker}</ALTERID>
              <DATE>{row.Date:yyyyMMdd}</DATE><VOUCHERTYPENAME>Journal</VOUCHERTYPENAME>
              <ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED>
              <LEDGERENTRIES.LIST><LEDGERNAME>Expense</LEDGERNAME><AMOUNT>-25</AMOUNT><ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE></LEDGERENTRIES.LIST>
              <LEDGERENTRIES.LIST><LEDGERNAME>Capital</LEDGERNAME><AMOUNT>25</AMOUNT><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE></LEDGERENTRIES.LIST>
            </VOUCHER>
            """));
        var requests = new List<long[]>();
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).Returns(async (HttpRequestMessage request, CancellationToken ct) =>
        {
            var query = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var ids = query.Descendants("SYSTEM").Single().Value.Split(" OR ")
                .Select(clause => long.Parse(clause["$MasterID = ".Length..])).ToArray();
            requests.Add(ids);
            var reply = new XElement("ENVELOPE", new XElement("HEADER", new XElement("STATUS", "1")),
                new XElement("BODY", new XElement("DATA",
                    new XElement("COLLECTION", ids.Select(id => book[id])))));
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(reply.ToString()) };
        });
        var sizes = new Dictionary<string, int> { ["Journal"] = 12 };
        foreach (var day in rows.Chunk(12))
        {
            var observed = await _dataSource.ReadDayBookVoucherBatchesAsync(endpoint, "Books", day, book,
                new HashSet<string>(), sizes, default);
            Assert.Equal(day.Select(row => row.MasterId), observed.Keys);
        }
        Assert.Equal(2, requests.Count);
        Assert.All(requests, ids => Assert.Equal(12, ids.Length));
    }

    [Theory]
    [InlineData("9.00", 1)]
    [InlineData("", 2)]
    public async Task FirstLedgerMonthlyReadNeedsAnExplicitMonetaryAnchor(string closing, int expectedRequests)
    {
        const string endpoint = "http://127.0.0.1:9000";
        var id = $"{Guid.NewGuid():D}-00000012";
        var posted = closing.Length == 0 ? Array.Empty<LedgerMonthlyMovement>() : [new(new DateOnly(2026, 4, 1), -1)];
        var calls = 0;
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).Returns(async (HttpRequestMessage request, CancellationToken ct) =>
        {
            calls++;
            var query = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var first = calls == 1;
            Assert.Equal(first ? "Data" : "Object", query.Root!.Element("HEADER")!.Element("TYPE")!.Value);
            var debit = posted.Length == 0 ? "" : "-1";
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(first
                    ? $"<ENVELOPE><DSPPERIOD>April</DSPPERIOD><DSPACCINFO><DSPDRAMT><DSPDRAMTA>{debit}</DSPDRAMTA></DSPDRAMT>"
                        + $"<DSPCRAMT><DSPCRAMTA/></DSPCRAMT><DSPCLAMT><DSPCLAMTA>{closing}</DSPCLAMTA></DSPCLAMT></DSPACCINFO></ENVELOPE>"
                    : $"<ENVELOPE><LEDGER NAME=\"Ledger\"><GUID>{id}</GUID><OPENINGBALANCE>0</OPENINGBALANCE></LEDGER></ENVELOPE>")
            };
        });
        var result = await _dataSource.ReadVerifiedLedgerMonthlySummaryAsync(endpoint, "Books", "Ledger", id,
            new(2026, 4, 1), new(2026, 4, 30), posted, default);
        Assert.Equal(expectedRequests, calls);
        Assert.Equal(posted.Length == 0 ? "0.00" : "10.00", result.opening);
    }

    [Theory]
    [InlineData("11", null, null, true, 2)]
    [InlineData("2", "2", "11", true, 4)]
    [InlineData("2", "3", "11", false, 3)]
    [InlineData("2", "2", "12", false, 4)]
    [InlineData("2", null, null, false, 3)]
    public async Task MultiYearLedgerReadReconcilesAcrossBoundedReports(
        string nextClosing, string? trialClosing, string? wholeClosing, bool reconciled, int expectedRequests)
    {
        var from = new DateOnly(2025, 4, 15);
        var firstEnd = new DateOnly(2026, 3, 31);
        var nextStart = firstEnd.AddDays(1);
        var to = nextStart.AddDays(29);
        var identity = $"{Guid.NewGuid():D}-00000012";
        var requests = new List<(string From, string To)>();
        static string Month(string month, string debit, string credit, string closing) =>
            $"<DSPPERIOD>{month}</DSPPERIOD><DSPACCINFO><DSPDRAMT><DSPDRAMTA>{debit}</DSPDRAMTA></DSPDRAMT>"
            + $"<DSPCRAMT><DSPCRAMTA>{credit}</DSPCRAMTA></DSPCRAMT><DSPCLAMT><DSPCLAMTA>{closing}</DSPCLAMTA></DSPCLAMT></DSPACCINFO>";
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).Returns(async (HttpRequestMessage request, CancellationToken ct) =>
        {
            var xml = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            requests.Add((xml.Descendants("SVFROMDATE").Single().Value, xml.Descendants("SVTODATE").Single().Value));
            var rows = requests.Count == 1
                ? string.Concat(Enumerable.Range(0, 12).Select(index =>
                    Month(from.AddMonths(index).ToString("MMMM", System.Globalization.CultureInfo.InvariantCulture),
                        index == 0 ? "-1" : "", "", "9")))
                : Month("April", "", "2", nextClosing);
            var reply = requests.Count < 3 ? $"<ENVELOPE>{rows}</ENVELOPE>"
                : $"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION><LEDGER NAME=\"Ledger\">"
                    + $"<GUID>{identity}</GUID><MASTERID>18</MASTERID><TBALOPENING>{(requests.Count == 3 ? 0 : 10)}</TBALOPENING>"
                    + $"<TBALCLOSING>{(requests.Count == 3 ? trialClosing : wholeClosing)}</TBALCLOSING>"
                    + "</LEDGER></COLLECTION></DATA></BODY></ENVELOPE>";
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(reply) };
        });
        Task<ReviewedLedgerBalance> ReadAsync() => _dataSource.ReadVerifiedLedgerMonthlySummaryAsync(
            "http://127.0.0.1:9000", "Books", "Ledger", identity, from, to,
            [new(from, -1), new(nextStart, 2)], default);
        if (reconciled)
        {
            var result = await ReadAsync();
            Assert.Equal("10.00", result.opening);
            Assert.Equal(13, result.months.Count);
            Assert.Equal(nextClosing + ".00", result.months[^1].closing);
            if (wholeClosing is not null)
            {
                Assert.Equal("0.00", Assert.Single(result.reported_openings!).amount);
                Assert.Equal("11.00", result.whole_period_balance!.closing);
                Assert.Equal(("20250415", "20260430"), requests[^1]);
            }
            else
                Assert.Null(result.reported_openings);
        }
        else
            await Assert.ThrowsAsync<InvalidDataException>(ReadAsync);
        Assert.Equal(new[] { ("20250415", "20260331"), ("20260401", "20260430") }, requests.Take(2));
        Assert.Equal(expectedRequests, requests.Count);
    }

    [Theory]
    [InlineData(true, 1)]
    [InlineData(false, 2)]
    public async Task FirstBalanceRetryReusesOnlyReconciledMonthlyEvidence(bool current, int requests)
    {
        var identity = $"{Guid.NewGuid():D}-00000012";
        var calls = 0;
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).ReturnsAsync(() => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(++calls == 1
                    ? $"<ENVELOPE><LEDGER NAME=\"Ledger\"><GUID>{identity}</GUID><OPENINGBALANCE>10</OPENINGBALANCE></LEDGER></ENVELOPE>"
                    : "<ENVELOPE><DSPPERIOD>April</DSPPERIOD><DSPACCINFO>"
                      + "<DSPDRAMT><DSPDRAMTA>-1</DSPDRAMTA></DSPDRAMT><DSPCRAMT><DSPCRAMTA/></DSPCRAMT>"
                      + "<DSPCLAMT><DSPCLAMTA>9</DSPCLAMTA></DSPCLAMT></DSPACCINFO></ENVELOPE>")
            });
        var from = new DateOnly(2026, 4, 1);
        var saved = new ReviewedLedgerBalance(identity, "10.00", [current ? new("-1.00", "0.00", "9.00")
            : new("-5.00", "0.00", "5.00")], new string('a', 64));
        var result = await _dataSource.ReadVerifiedLedgerMonthlySummaryAsync("http://127.0.0.1:9000", "Books",
            "Ledger", identity, from, from.AddDays(29), [new(from, -1)], default, saved);
        Assert.Equal(requests, calls);
        Assert.Equal("9.00", Assert.Single(result.months).closing);
    }

    [Theory]
    [InlineData("0.00", 2)]
    [InlineData("9.00", 3)]
    [InlineData("", 3)]
    public async Task BatchedLedgerOpeningRequiresExplicitAmountAndMonthlyReconciliation(string opening, int expectedRequests)
    {
        const string endpoint = "http://127.0.0.1:9000";
        var identity = $"{Guid.NewGuid():D}-00000012";
        var from = new DateOnly(2026, 4, 1);
        var calls = 0;
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).Returns(async (HttpRequestMessage request, CancellationToken ct) =>
        {
            calls++;
            var xml = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            var kind = xml.Root!.Element("HEADER")!.Element("TYPE")!.Value;
            var row = $"<LEDGER NAME=\"Ledger\"><GUID>{identity}</GUID><MASTERID> 18 </MASTERID>";
            var reply = kind switch
            {
                "Collection" => "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>"
                    + row + $"<TBALOPENING>{opening}</TBALOPENING></LEDGER></COLLECTION></DATA></BODY></ENVELOPE>",
                "Object" => "<ENVELOPE>" + row + "<OPENINGBALANCE>0.00</OPENINGBALANCE></LEDGER></ENVELOPE>",
                "Data" => "<ENVELOPE><DSPPERIOD>April</DSPPERIOD><DSPACCINFO>"
                    + "<DSPDRAMT><DSPDRAMTA/></DSPDRAMT><DSPCRAMT><DSPCRAMTA/></DSPCRAMT>"
                    + "<DSPCLAMT><DSPCLAMTA/></DSPCLAMT></DSPACCINFO></ENVELOPE>",
                _ => throw new InvalidOperationException("Unexpected Tally request."),
            };
            if (kind == "Collection")
            {
                Assert.Equal("20260430", xml.Descendants("SVCURRENTDATE").Single().Value);
                Assert.Equal("$MasterID = 18", xml.Descendants("SYSTEM").Single().Value);
                Assert.Equal("2", xml.Descendants("MAX").Single().Value);
                Assert.Contains(xml.Descendants("NATIVEMETHOD"), field => field.Value == "TBalOpening");
                Assert.DoesNotContain(xml.Descendants("NATIVEMETHOD"), field => field.Value == "OpeningBalance");
            }
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(reply) };
        });
        var batch = await _dataSource.ReadLedgerTrialOpeningsAsync(endpoint, "Books", from, from.AddDays(29), [identity], default);
        var result = await _dataSource.ReadVerifiedLedgerMonthlySummaryAsync(endpoint, "Books", "Ledger", identity,
            from, from.AddDays(29), [], default, candidate: batch[identity]);
        Assert.Equal(expectedRequests, calls);
        Assert.Equal("0.00", result.opening);
        Assert.Equal("0.00", Assert.Single(result.months).closing);
    }

    [Theory]
    [InlineData("0", "2", true)]
    [InlineData("", "2", false)]
    [InlineData("0", "", false)]
    [InlineData("0", "3", false)]
    public void GroupReportRequiresBothExplicitAnchorsAndBothSignedMovementTotals(string opening, string closing, bool verified)
    {
        var report = XElement.Parse($"""
            <DSPACCINFO>
              <DSPOPAMT><DSPOPAMTA>{opening}</DSPOPAMTA></DSPOPAMT>
              <DSPDRAMT><DSPDRAMTA>-3</DSPDRAMTA></DSPDRAMT>
              <DSPCRAMT><DSPCRAMTA>5</DSPCRAMTA></DSPCRAMT>
              <DSPCLAMT><DSPCLAMTA>{closing}</DSPCLAMTA></DSPCLAMT>
            </DSPACCINFO>
            """);
        var from = new DateOnly(2026, 4, 1);
        var to = new DateOnly(2026, 5, 31);
        var balance = XmlTallyDataSource.ReconcileLedgerGroupBalance(report, "Customer Group", "ledger",
            from, to, [new(from, -3), new(to, 5)]);
        if (verified)
        {
            Assert.NotNull(balance);
            Assert.Equal(new[] { "-3.00", "2.00" }, balance.months.Select(month => month.closing));
        }
        else
            Assert.Null(balance);
    }

    [Theory]
    [InlineData("0", "ledger", false, true)]
    [InlineData("", "ledger", false, false)]
    [InlineData("1", "ledger", false, false)]
    [InlineData("0", "different-ledger", false, false)]
    [InlineData("0", "ledger", true, false)]
    public void InactiveBalanceRequiresAnExactExplicitBooksZeroAndNoPostedMovement(string opening,
        string identity, bool posted, bool valid)
    {
        var ledger = XElement.Parse($"<LEDGER><NAME>Fixture</NAME><GUID>{identity}</GUID><OPENINGBALANCE>{opening}</OPENINGBALANCE></LEDGER>");
        var from = new DateOnly(2026, 4, 1);
        var through = new DateOnly(2026, 5, 31);
        var balance = XmlTallyDataSource.ReconcileInactiveLedger(ledger, "Fixture", "ledger", from, through,
            posted ? [new(from, -1), new(from, 1)] : []);
        Assert.Equal(valid, balance is not null);
        if (balance is not null)
        {
            Assert.Equal("0.00", balance.opening);
            Assert.Equal(2, balance.months.Count);
            Assert.All(balance.months, row => Assert.Equal(new ReviewedLedgerMonth("0.00", "0.00", "0.00"), row));
        }
    }

    [Theory]
    [InlineData("", "2", true)]
    [InlineData("-2", "", true)]
    [InlineData("", "", false)]
    [InlineData("", "5", false)]
    [InlineData("invalid", "2", false)]
    public void LedgerWiseTrialReconcilesOneNumericAnchorAndBothSignedMovements(string opening, string closing, bool valid)
    {
        var row = XElement.Parse($"""
            <DSPACCINFO><DSPOPAMT><DSPOPAMTA>{opening}</DSPOPAMTA></DSPOPAMT>
            <DSPDRAMT><DSPDRAMTA>-3</DSPDRAMTA></DSPDRAMT><DSPCRAMT><DSPCRAMTA>5</DSPCRAMTA></DSPCRAMT>
            <DSPCLAMT><DSPCLAMTA>{closing}</DSPCLAMTA></DSPCLAMT></DSPACCINFO>
            """);
        var date = new DateOnly(2026, 4, 1);
        ReviewedLedgerBalance? Reconcile() => XmlTallyDataSource.ReconcileLedgerGroupBalance(row, null, "ledger", date, date,
            [new(date, -3), new(date, 5)]);
        Assert.Equal(valid, Reconcile() is not null);
        row.Element("DSPDRAMT")!.Remove();
        Assert.Null(Reconcile());
    }

    [Theory]
    [InlineData("Customer", "0", "2", true)]
    [InlineData("Other customer", "0", "2", false)]
    [InlineData("Customer", "", "2", false)]
    [InlineData("Customer", "0", "", false)]
    [InlineData("Customer", "1", "2", false)]
    public void GroupReportCanUseAnExactTrialOpeningWithIndependentClosingAndMovements(
        string name, string trialOpening, string closing, bool verified)
    {
        var report = XElement.Parse($"""
            <DSPACCINFO>
              <DSPOPAMT><DSPOPAMTA /></DSPOPAMT>
              <DSPDRAMT><DSPDRAMTA>-3</DSPDRAMTA></DSPDRAMT>
              <DSPCRAMT><DSPCRAMTA>5</DSPCRAMTA></DSPCRAMT>
              <DSPCLAMT><DSPCLAMTA>{closing}</DSPCLAMTA></DSPCLAMT>
            </DSPACCINFO>
            """);
        var trial = XElement.Parse($"<LEDGER><NAME>{name}</NAME><GUID>ledger</GUID><TBALOPENING>{trialOpening}</TBALOPENING></LEDGER>");
        var from = new DateOnly(2026, 4, 1);
        var to = new DateOnly(2026, 5, 31);
        var balance = XmlTallyDataSource.ReconcileLedgerGroupBalance(report, "Customer Group", "ledger", from, to,
            [new(from, -3), new(to, 5)], "Customer", trial);
        Assert.Equal(verified, balance is not null);
    }

    [Theory]
    [InlineData("<ENVELOPE>\r\n</ENVELOPE>", true)]
    [InlineData("<ENVELOPE>", false)]
    public async Task CompleteEmptyGroupReportsDoNotHoldTheProvider(string response, bool complete)
    {
        const string endpoint = "http://127.0.0.1:9000";
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).ReturnsAsync(() => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(response)
                {
                    Headers = { ContentLength = System.Text.Encoding.UTF8.GetByteCount(response) }
                }
            });
        Task<IReadOnlyDictionary<string, XElement>> Read() => _dataSource.ReadLedgerGroupBalanceReportAsync(
            endpoint, "Books", "Group", new(2026, 4, 1), new(2026, 12, 12), default);
        if (complete)
            Assert.Empty(await Read());
        else
            await Assert.ThrowsAsync<InvalidOperationException>(Read);
        Assert.Equal(!complete, XmlTallyDataSource.IsProviderHeld(endpoint));
    }

    [Theory]
    [InlineData(50, true)]
    [InlineData(51, false)]
    public async Task NamedLedgerEvidenceRequiresTheSameNativeRevision(int observedRevision, bool verified)
    {
        var company = Guid.NewGuid();
        var identity = $"{company:D}-00000012";
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync", ItExpr.IsAny<HttpRequestMessage>(),
            ItExpr.IsAny<CancellationToken>()).ReturnsAsync(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StringContent($"""
                <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA>
                <LEDGER NAME="Fixture renamed"><GUID>{identity}</GUID><MASTERID>18</MASTERID><ALTERID>{observedRevision}</ALTERID>
                <PARENT>Sundry Debtors</PARENT><LEDGERMOBILE>0000000102</LEDGERMOBILE></LEDGER></DATA></BODY></ENVELOPE>
                """),
        });
        var candidate = JsonSerializer.SerializeToElement(new { name = "Fixture renamed", mobile = "0000000102", email = "" });
        var result = await _dataSource.ReadNamedLedgerAsync("http://127.0.0.1:9000", "Fixture", company, identity,
            candidate, new LedgerRevision(18, 50), new HashSet<string> { "mobile", "name", "group_external_id", "email" }, default);
        if (!verified)
        {
            Assert.Null(result);
            return;
        }
        Assert.Equal("0000000102", result!.fields["mobile"]);
        Assert.Equal("Sundry Debtors", result.fields["group_external_id"]);
        Assert.DoesNotContain("email", result.fields.Keys);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task InvoiceSetupRegistrationCensusRejectsAmbiguousTaxUnits(bool ambiguous)
    {
        var company = Guid.NewGuid();
        var defaultDetails = ambiguous ? "<GSTREGNUMBER>32ABCDE1234F1Z5</GSTREGNUMBER>" : "";
        var captures = new Dictionary<string, XDocument>
        {
            ["gst_registrations"] = XDocument.Parse($"""
                <RESPONSE>
                  <TAXUNIT NAME="Default Tax Unit"><GUID>{company:D}-00000001</GUID>{defaultDetails}</TAXUNIT>
                  <TAXUNIT NAME="Fixture GST"><GUID>{company:D}-00000002</GUID><USEDFOR>GST</USEDFOR>
                    <GSTREGNUMBER>32ABCDE1234F1Z5</GSTREGNUMBER><STATENAME>Kerala</STATENAME>
                    <GSTREGISTRATIONDETAILS.LIST><FROMDATE>20260401</FROMDATE><REGISTRATIONTYPE>Regular</REGISTRATIONTYPE>
                      <ISINACTIVE>No</ISINACTIVE><STATE>Kerala</STATE></GSTREGISTRATIONDETAILS.LIST>
                  </TAXUNIT>
                </RESPONSE>
                """),
        };
        var errors = new Dictionary<string, string>();
        var result = await _dataSource.InspectMasterDocumentsAsync(new CompanyXmlObservation(company, "Fixture", ""),
            captures, (key, error) => errors.Add(key, error), catalog: true, invoiceRegistrations: true);
        if (ambiguous)
        {
            Assert.False(result.ContainsKey("gst_registrations"));
            Assert.Equal("unsupported_or_incomplete_detail", errors["gst_registrations"]);
            return;
        }
        Assert.Equal(1, result["gst_registrations"].RecordCount);
        Assert.EndsWith("-00000002", Assert.Single(Assert.Single(result["gst_registrations"].SourcePages).Records)
            .GetProperty("identity").GetString());
    }

    [Fact]
    public void InitialImportDistinguishesAnIncompleteGstRegistrationFromNoGstRegistration()
    {
        var company = Guid.NewGuid();
        var defaultUnit = XElement.Parse($"<TAXUNIT><GUID>{company:D}-00000001</GUID></TAXUNIT>");
        var incomplete = XElement.Parse($"""
            <TAXUNIT><GUID>{company:D}-00000002</GUID><USEDFOR>GST</USEDFOR>
                <GSTREGISTRATIONDETAILS.LIST><FROMDATE>20260401</FROMDATE><REGISTRATIONTYPE>Regular</REGISTRATIONTYPE>
                    <ISINACTIVE>No</ISINACTIVE><STATE>Kerala</STATE></GSTREGISTRATIONDETAILS.LIST>
            </TAXUNIT>
            """);

        Assert.Empty(XmlTallyDataSource.InvoiceRegistrationUnits([defaultUnit], company, allowEmpty: true));
        var error = Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.InvoiceRegistrationUnits(
            [defaultUnit, incomplete], company, allowEmpty: true));
        Assert.Equal(XmlTallyDataSource.GstRegistrationIncomplete, error.Data[XmlTallyDataSource.InitialMasterProblemCode]);

        Assert.Same(incomplete, Assert.Single(XmlTallyDataSource.InvoiceRegistrationUnits(
            [defaultUnit, incomplete], company, allowEmpty: true, retainIncomplete: true)));
        var export = new XDocument(new XElement("RESPONSE", incomplete));
        Assert.Empty(_dataSource.ParseGstRegistrations(export));
        var observed = Assert.Single(_dataSource.ParseGstRegistrations(export, retainIncomplete: true));
        Assert.Equal("", observed.Gstin);
        Assert.Equal("Regular", observed.RegistrationType);
        Assert.True(observed.IsActive);

        var malformed = new XElement(incomplete);
        malformed.Add(new XElement("GSTREGNUMBER", "invalid"));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.InvoiceRegistrationUnits(
            [malformed], company, allowEmpty: true, retainIncomplete: true));

        incomplete.Add(new XElement("GSTREGNUMBER", "32ABCDE1234F1Z5"));
        Assert.Same(incomplete, Assert.Single(XmlTallyDataSource.InvoiceRegistrationUnits(
            [defaultUnit, incomplete], company, allowEmpty: true)));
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
    [InlineData(false)]
    [InlineData(true)]
    public async Task InstalledInvoiceRejectsAnIdenticalNameWithADifferentCompanyGuid(bool includeOriginal)
    {
        var company = Guid.NewGuid();
        string Row(Guid id) => $"<COMPANY><NAME>Fixture</NAME><GUID>{id:D}</GUID></COMPANY>";
        SetupMockResponse(HttpStatusCode.OK,
            $"<RESPONSE>{Row(Guid.NewGuid())}{(includeOriginal ? Row(company) : "")}</RESPONSE>");
        await Assert.ThrowsAsync<OptionalInvoiceCompanyUnavailableException>(() =>
            _dataSource.RequireInstalledOptionalCompanyAsync("http://127.0.0.1:9000", "Fixture", company, default));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task InstalledInvoiceRequiresAnUnambiguousTargetWhenOtherCompaniesAreOpen(bool duplicateGuid)
    {
        var company = Guid.NewGuid();
        var other = duplicateGuid ? company : Guid.NewGuid();
        SetupMockResponse(HttpStatusCode.OK, $"""
            <RESPONSE><COMPANY><NAME>Other Company</NAME><GUID>{other:D}</GUID></COMPANY>
            <COMPANY><NAME>Fixture</NAME><GUID>{company:D}</GUID></COMPANY></RESPONSE>
            """);
        Task Check() => _dataSource.RequireInstalledOptionalCompanyAsync("http://127.0.0.1:9000", "Fixture", company, default);
        if (duplicateGuid) await Assert.ThrowsAsync<OptionalInvoiceCompanyUnavailableException>(Check);
        else await Check();
    }

    [Theory]
    [InlineData("100010", true)]
    [InlineData("100011", false)]
    [InlineData("", false)]
    public async Task InstalledInvoiceMatchesTheReportedCompanyNumberToTheEnrolledDirectory(string number, bool matches)
    {
        var company = Guid.NewGuid();
        string row = $"<COMPANY><NAME>Fixture</NAME><GUID>{company:D}</GUID>";
        SetupMockMultiResponse([
            Tuple.Create(HttpStatusCode.OK, $"<RESPONSE>{row}</COMPANY>"
                + $"<COMPANY><NAME>Other</NAME><GUID>{Guid.NewGuid():D}</GUID></COMPANY></RESPONSE>"),
            Tuple.Create(HttpStatusCode.OK, $"<RESPONSE>{row}<COMPANYNUMBER>{number}</COMPANYNUMBER></COMPANY></RESPONSE>")]);
        Task Check() => _dataSource.RequireInstalledOptionalCompanyAsync("http://127.0.0.1:9000", "Fixture", company,
            default, Path.Combine(Path.GetTempPath(), "100010"));
        if (matches) await Check();
        else await Assert.ThrowsAsync<OptionalInvoiceCompanyUnavailableException>(Check);
    }

    [Fact]
    public void InstalledInvoiceBindsTheCompanyInTheTallyImportRequestDescription()
    {
        var target = "<SVCURRENTCOMPANY>Fixture</SVCURRENTCOMPANY>";
        var xml = "<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER><BODY><IMPORTDATA>"
            + $"<REQUESTDESC><STATICVARIABLES>{target}</STATICVARIABLES></REQUESTDESC>"
            + "<REQUESTDATA/></IMPORTDATA></BODY></ENVELOPE>";
        Assert.True(XmlTallyDataSource.HasExactInvoiceCompany(XDocument.Parse(xml), "Fixture"));
        Assert.False(XmlTallyDataSource.HasExactInvoiceCompany(XDocument.Parse(xml), "Other Company"));
        Assert.False(XmlTallyDataSource.HasExactInvoiceCompany(XDocument.Parse(xml.Replace("<REQUESTDATA/>",
            $"<REQUESTDATA>{target}</REQUESTDATA>")), "Fixture"));
        Assert.False(XmlTallyDataSource.HasExactInvoiceCompany(XDocument.Parse(xml.Replace(target, "").Replace(
            "<REQUESTDATA/>", $"<REQUESTDATA>{target}</REQUESTDATA>")), "Fixture"));
    }

    [Fact]
    public async Task InvoiceLayoutReadsTheSynchronizedCandidateInsteadOfScanningRecentInvoices()
    {
        var company = Guid.NewGuid();
        var voucher = $"{company:D}-00000011";
        var location = $"{company:D}-00000059";
        var companyXml = $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var godown = $"<GODOWN NAME='Depot'><GUID>{location}</GUID></GODOWN>";
        var doc = $"""
            <RESPONSE><COLLECTION><VOUCHER><GUID>{voucher}</GUID><MASTERID>17</MASTERID><DATE>20260823</DATE>
              <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME><CLASSNAME>Standard</CLASSNAME><VCHENTRYMODE>Item Invoice</VCHENTRYMODE>
              <ISINVOICE>Yes</ISINVOICE><ISCANCELLED>No</ISCANCELLED><ISDELETED>No</ISDELETED>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Other</STOCKITEMNAME></ALLINVENTORYENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Selected</STOCKITEMNAME><ACTUALQTY>1 Nos</ACTUALQTY>
                <BILLEDQTY>1 Nos</BILLEDQTY><AMOUNT>100</AMOUNT><BATCHALLOCATIONS.LIST><GODOWNNAME>Depot</GODOWNNAME>
                <BATCHNAME>Primary Batch</BATCHNAME><TRACKINGNUMBER>Not Applicable</TRACKINGNUMBER>
                <ACTUALQTY>1 Nos</ACTUALQTY><BILLEDQTY>1 Nos</BILLEDQTY><AMOUNT>100</AMOUNT>
                </BATCHALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST>
            </VOUCHER></COLLECTION></RESPONSE>
            """;
        string[] responses = [companyXml, doc,
            companyXml, $"<RESPONSE><COLLECTION>{godown}</COLLECTION></RESPONSE>"];
        SetupMockMultiResponse(responses.Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray());
        var result = await _dataSource.CaptureInvoiceLayoutAsync("http://127.0.0.1:9000", new(company, "Fixture", ""),
            "Sales", "Standard", "Selected", new DateTime(2026, 12, 19),
            JsonSerializer.SerializeToElement(new[] { new { guid = voucher, master = 17, date = "2026-08-23" } }), default);
        Assert.Contains(voucher, result["item_invoice_example"]);
        Assert.Contains(location, result["example_stock_location"]);
    }

    [Fact]
    public async Task InvoiceLayoutCanVerifyOneStorageLocationWithoutVoucherHistory()
    {
        var company = Guid.NewGuid();
        var location = $"{company:D}-00000059";
        SetupMockMultiResponse([Tuple.Create(HttpStatusCode.OK, $"""
            <RESPONSE><COLLECTION><GODOWN NAME='Depot'><GUID>{location}</GUID><HASNOSPACE>No</HASNOSPACE>
            <ISINTERNAL>No</ISINTERNAL><ISEXTERNAL>No</ISEXTERNAL></GODOWN></COLLECTION></RESPONSE>
            """)]);
        var result = await _dataSource.CaptureInvoiceLayoutAsync("http://127.0.0.1:9000", new(company, "Fixture", ""),
            "Sales", "Standard", "New stock", new DateTime(2026, 12, 19),
            JsonSerializer.SerializeToElement(Array.Empty<object>()), default);
        Assert.Contains(location, result["invoice_godowns"]);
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

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public async Task InvoiceSetupRefreshStagesClassesAndOnlyMatchingStockEvidence(bool routine, bool stockChanged)
    {
        var company = Guid.NewGuid();
        var voucher = $"{company:D}-00000019";
        var companyXml = $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var empty = "<RESPONSE><DATA><COLLECTION /></DATA></RESPONSE>";
        var voucherXml = $"""
            <RESPONSE><VOUCHERTYPE><GUID>{voucher}</GUID><NAME>GST Sales</NAME><PARENT>Sales</PARENT>
            <NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD>
            <VOUCHERCLASSLIST.LIST><CLASSNAME>12%</CLASSNAME>
            <LEDGERFORINVENTORYLIST.LIST><NAME>Sales at 12%</NAME><CLASSRATE>100</CLASSRATE></LEDGERFORINVENTORYLIST.LIST>
            <LEDGERENTRIESLIST.LIST><NAME>Output IGST</NAME><METHODTYPE>GST</METHODTYPE></LEDGERENTRIESLIST.LIST>
            </VOUCHERCLASSLIST.LIST><VOUCHERCLASSLIST.LIST><CLASSNAME>Needs review</CLASSNAME></VOUCHERCLASSLIST.LIST>
            <VOUCHERCLASSLIST.LIST><CLASSNAME>Non-GST goods</CLASSNAME>
            <LEDGERFORINVENTORYLIST.LIST><NAME>Ex-VAT Sales</NAME><CLASSRATE>100</CLASSRATE></LEDGERFORINVENTORYLIST.LIST>
            </VOUCHERCLASSLIST.LIST>
            </VOUCHERTYPE></RESPONSE>
            """;
        string[] responses = routine
            ? [companyXml, empty, empty, empty, empty, empty, empty, voucherXml, empty, companyXml]
            : [companyXml, empty, empty, empty, empty, empty, voucherXml, companyXml];
        SetupMockMultiResponse(responses.Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray());
        var sealedRow = new
        {
            identity = voucher, marker = 0, operation = "UPSERT",
            data = TallyBackendClient.VoucherTypeFields(new VoucherType
            {
                ExternalId = voucher, Guid = voucher, Name = "GST Sales", NumberingMethod = "Automatic",
            }),
        };
        var reference = new[] { "ledger_groups", "ledgers", "stock_groups", "units", "stock_masters", "voucher_types" }
            .ToDictionary(component => component, component => new
            {
                count = component == "voucher_types" ? 1 : 0,
                digest = stockChanged && component == "stock_masters" ? new string('0', 64)
                    : MasterCaptureSync.Hash(component == "voucher_types"
                    ? JsonSerializer.SerializeToElement(new[] { sealedRow })
                    : JsonSerializer.SerializeToElement(Array.Empty<object>())),
            });
        var window = await _dataSource.ReadFullMastersAsync("http://127.0.0.1:9000", "Fixture", company, Guid.NewGuid(),
            JsonSerializer.SerializeToElement(reference), default, catalog: true, invoiceSetup: true,
            observeVoucherClasses: true, ledgerAdditions: routine, refreshInvoiceCatalog: routine);
        foreach (var component in new[] { "stock_groups", "units", "stock_masters" })
            Assert.Equal(!stockChanged, window.Components.ContainsKey(component));
        var (_, pages) = MasterCaptureSync.Prepare(window, JsonSerializer.SerializeToElement(new { }), actualFull: true);
        var voucherPage = Assert.Single(pages, page => page.GetProperty("component").GetString() == "voucher_types");
        var classes = voucherPage.GetProperty("voucher_classes").GetProperty(voucher);
        Assert.Equal("Sales at 12%", classes.GetProperty("12%").GetProperty("sales_ledger").GetString());
        Assert.Equal("Output IGST", classes.GetProperty("12%").GetProperty("tax_ledgers")[0].GetString());
        Assert.Equal(JsonValueKind.Null, classes.GetProperty("Needs review").ValueKind);
        Assert.Equal("Ex-VAT Sales", classes.GetProperty("Non-GST goods").GetProperty("sales_ledger").GetString());
        Assert.Empty(classes.GetProperty("Non-GST goods").GetProperty("tax_ledgers").EnumerateArray());
    }

    [Fact]
    public async Task LedgerAdditionRequiresMatchingCensusesBeforeAndAfterDetail()
    {
        var company = Guid.NewGuid();
        var group = Guid.NewGuid();
        var ledger = $"{company:D}-00000021";
        var companyXml = $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{company}</GUID><BOOKSFROM>20260401</BOOKSFROM></COMPANY></RESPONSE>";
        var censusXml = $"<RESPONSE><LEDGER><GUID>{ledger}</GUID></LEDGER></RESPONSE>";
        var groupsXml = $"<RESPONSE><GROUP><NAME>Sundry Debtors</NAME><GUID>{group}</GUID></GROUP></RESPONSE>";
        var detailsXml = $"""
            <RESPONSE><LEDGER><NAME>New buyer</NAME><GUID>{ledger}</GUID><PARENT>Sundry Debtors</PARENT>
            <MASTERID>33</MASTERID><ALTERID>71</ALTERID><ISBILLWISEON>No</ISBILLWISEON>
            <OPENINGBALANCE>-125.00</OPENINGBALANCE></LEDGER></RESPONSE>
            """;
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
            ledgerAdditions: true, readBooksOpening: true, readLedgerRevisions: true);
        Assert.Equal(1, window.Components["ledgers"].RecordCount);
        Assert.Equal(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new[] { ledger })), window.LedgerCensusDigest);
        Assert.NotNull(window.BooksOpening);
        Assert.Equal(new DateOnly(2026, 4, 1), window.BooksOpening.AsOf);
        Assert.Equal("-125.00", window.BooksOpening.Amounts[ledger]);
        Assert.Equal(new LedgerRevision(33, 71), window.LedgerRevisions![ledger]);
        Assert.False(window.Components["ledgers"].SourcePages.Single().Records.Single()
            .GetProperty("data").TryGetProperty("opening_balance", out _));

        SetupMockMultiResponse(new[] { companyXml, censusXml, groupsXml, detailsXml, censusXml,
                companyXml.Replace("20260401", "20260501", StringComparison.Ordinal) }
            .Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray());
        var changed = await _dataSource.ReadFullMastersAsync(endpoint, "Fixture", company, Guid.NewGuid(), reference, default,
            ledgerAdditions: true, readBooksOpening: true);
        Assert.Null(changed.BooksOpening);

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

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task LedgerVoucherReadUsesBoundedDetailsAndRejectsChangedClosingCensus(bool changed)
    {
        var company = Guid.NewGuid();
        var identity = $"<RESPONSE><COMPANY><NAME>Test Company</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        string Voucher(int id, int alter) => $"<VOUCHER><GUID>{company}-{id:x8}</GUID><MASTERID>{id}</MASTERID>" +
            $"<ALTERID>{alter}</ALTERID><DATE>20261002</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL>" +
            "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>";
        string Reply(int first, int count, bool change = false) => "<RESPONSE>" +
            string.Concat(Enumerable.Range(first, count).Select(i => Voucher(i, i + (change && i == 5 ? 20 : 0)))) + "</RESPONSE>";
        var requests = new List<string>();
        SetupCapturedMultiResponse(new[] { identity, Reply(1, 5), Reply(1, 4), Reply(5, 1), Reply(1, 5, changed), identity }
            .Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray(), requests);
        Task<IReadOnlyList<Voucher>> Read() => _dataSource.ReadLedgerVouchersAsync("http://127.0.0.1:9099", "Test Company",
            company, default, null);
        if (changed)
            await Assert.ThrowsAsync<InvalidDataException>(Read);
        else
            Assert.Equal(5, (await Read()).Count);
        Assert.DoesNotContain("AllLedgerEntries", requests[1]);
        Assert.Contains("<NATIVEMETHOD>VchEntryMode</NATIVEMETHOD>", requests[2]);
        Assert.Contains("$MasterID = 1 OR $MasterID = 2 OR $MasterID = 3 OR $MasterID = 4", requests[2]);
        Assert.Contains("$MasterID = 5", requests[3]);
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(false, true)]
    [InlineData(true, false)]
    public async Task LedgerBrowseChecksEachVerifiedVoucherTypeAndTerminalPage(bool wrongType, bool incompleteReport)
    {
        var company = Guid.NewGuid();
        var identity = $"<RESPONSE><COMPANY><NAME>Test Company</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var row = $"<VOUCHER><GUID>{company}-00000001</GUID><MASTERID>1</MASTERID><ALTERID>3</ALTERID>" +
            "<DATE>20261211</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL>" +
            "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>";
        var detail = row.Replace("</VOUCHER>", "<VCHENTRYMODE>Item Invoice</VCHENTRYMODE>" +
            "<ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><BILLEDQTY>2 pcs</BILLEDQTY></ALLINVENTORYENTRIES.LIST></VOUCHER>");
        string Page(string rows) => $"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>{rows}</COLLECTION></DATA></BODY></ENVELOPE>";
        var requests = new List<string>();
        var dayBook = $"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DESC><STATICVARIABLES>" +
            "<SVCURRENTCOMPANY>Test Company</SVCURRENTCOMPANY></STATICVARIABLES></DESC>" +
            $"<DATA><TALLYMESSAGE>{(incompleteReport ? row : detail)}</TALLYMESSAGE></DATA></BODY></ENVELOPE>";
        string[] replies = [identity, Page(wrongType ? row.Replace(">Sales<", ">Receipt<") : row),
            Page(""), dayBook, ..(incompleteReport ? new[] { Page(detail) } : []), Page(row), Page(""), identity,
            identity, Page(row), Page(""), Page(row), Page(""), identity];
        SetupCapturedMultiResponse(replies.Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray(), requests);
        var cache = new VoucherBrowseCache(TimeProvider.System);
        Task<IReadOnlyList<Voucher>> Read() => _dataSource.ReadLedgerVouchersAsync("http://127.0.0.1:9099",
            "Test Company", company, default, null, ["Sales", "Receipt"], cache);
        if (wrongType)
            await Assert.ThrowsAsync<InvalidDataException>(Read);
        else
        {
            var voucher = Assert.Single(await Read());
            Assert.Contains("Shirt", voucher.RawXml);
            Assert.Contains("Receipt", requests[2]);
            Assert.Contains("<ID>Day Book</ID>", requests[3]);
            Assert.Contains("Vouchers : VoucherType", requests[1]);
            Assert.Single(await Read());
            Assert.Single(requests.Where(request => request.Contains("<ID>Day Book</ID>")));
            Assert.Equal(incompleteReport ? 1 : 0, requests.Count(request => request.Contains("<SUBTYPE>Voucher</SUBTYPE>")));
        }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task TerminalTypedRangeSplitsAtCapacityAndRejectsUnsupportedMarkers(bool oversizedMarker)
    {
        var company = Guid.NewGuid();
        var day = new DateTime(2026, 12, 11);
        string Row(int id, long marker) => $"<VOUCHER><GUID>{company}-{id:x8}</GUID><MASTERID>{id}</MASTERID>" +
            $"<ALTERID>{marker}</ALTERID><DATE>20261211</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL>" +
            "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>";
        string Page(IEnumerable<string> rows) => "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>" +
            string.Concat(rows) + "</COLLECTION></DATA></BODY></ENVELOPE>";
        var records = Enumerable.Range(1, 96).Select(id => Row(id, id)).ToArray();
        var requests = new List<string>();
        var pages = oversizedMarker
            ? new[] { Page([Row(1, (long)int.MaxValue + 1)]) }
            : new[] { Page(records), Page(records[..49]), Page(records[49..]) };
        SetupCapturedMultiResponse(pages.Select(xml => Tuple.Create(HttpStatusCode.OK, xml)).ToArray(), requests);
        Task<Dictionary<long, VoucherCensusRow>> Read() => _dataSource.ReadTypedVoucherCensusAsync(
            "http://127.0.0.1:9099", "Test Company", company, day, day, ["Sales"], default);
        if (oversizedMarker)
        {
            await Assert.ThrowsAsync<InvalidDataException>(Read);
            Assert.Single(requests);
        }
        else
        {
            Assert.Equal(96, (await Read()).Count);
            Assert.Equal(3, requests.Count);
            Assert.Contains("$AlterID > 49", System.Xml.Linq.XDocument.Parse(requests[2]).Root!.Value);
        }
        Assert.DoesNotContain("2147483647", requests[0]);
    }

    [Fact]
    public async Task QualificationUnionKeepsTypedChildrenAndExplicitDates()
    {
        var company = Guid.NewGuid();
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK,
            "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>" +
            $"<VOUCHER><GUID>{company}-00000001</GUID><MASTERID>1</MASTERID><ALTERID>2</ALTERID>" +
            "<DATE>20250401</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>Yes</ISOPTIONAL>" +
            "<VOUCHERTYPENAME>Sales &amp; Returns</VOUCHERTYPENAME></VOUCHER></COLLECTION></DATA></BODY></ENVELOPE>", requests);
        var rows = await _dataSource.ReadTypedVoucherCensusAsync("http://127.0.0.1:9099", "Books",
            company, new(2025, 4, 1), new(2026, 12, 21), ["Sales & Returns", "Empty Type"],
            default, anchorPageSize: 224, qualifyGroupedUnion: true);
        Assert.True(Assert.Single(rows).Value.Optional);
        var request = System.Xml.Linq.XDocument.Parse(Assert.Single(requests));
        Assert.Equal("Export", request.Descendants("TALLYREQUEST").Single().Value);
        Assert.Equal("Date", request.Descendants("SVFROMDATE").Single().Attribute("TYPE")?.Value);
        Assert.Equal("256", request.Descendants("MAX").Single().Value);
        Assert.Equal(new[] { "\"Empty Type\"", "\"Sales & Returns\"" },
            request.Descendants("CHILDOF").Select(row => row.Value).Order(StringComparer.Ordinal));
        Assert.Equal(2, request.Descendants("TYPE").Count(row => row.Value == "Vouchers : VoucherType"));
        Assert.Equal(3, request.Descendants("FILTER").Count());

        await Assert.ThrowsAsync<InvalidDataException>(() => _dataSource.ReadTypedVoucherCensusAsync(
            "http://127.0.0.1:9099", "Books", company, new(2025, 4, 1), new(2026, 12, 21),
            ["Sales\"Invalid"], default, qualifyGroupedUnion: true));
        Assert.Single(requests);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task RoutineVoucherCensusOnlyFallsBackWhenGroupedRetainedCoverageIsMissing(bool omitRetained)
    {
        var company = Guid.NewGuid();
        var from = new DateTime(2026, 12, 11);
        var prior = new VoucherCensusRow(new(2, $"{company}-00000001"), 1, from, false, false, "Sales");
        var calls = new List<string>();
        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync",
            ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Returns(async (HttpRequestMessage request, CancellationToken ct) =>
            {
                var xml = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                var maximum = xml.Descendants("MAX").SingleOrDefault()?.Value;
                var method = maximum switch { "256" => "grouped", "96" => "typed", _ => "day book" };
                calls.Add(method);
                var body = method == "day book"
                    ? "<DESC><STATICVARIABLES><SVCURRENTCOMPANY>Books</SVCURRENTCOMPANY></STATICVARIABLES></DESC><DATA/>"
                    : "<DATA><COLLECTION>" + (method == "grouped" && omitRetained ? "" :
                        $"<VOUCHER><GUID>{company}-00000001</GUID><MASTERID>1</MASTERID><ALTERID>2</ALTERID>" +
                        "<DATE>20261211</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL>" +
                        "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>") + "</COLLECTION></DATA>";
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent($"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY>{body}</BODY></ENVELOPE>")
                };
            });
        var result = await _dataSource.ReadRoutineVoucherCensusAsync("http://127.0.0.1:9099", "Books", company, from,
            from.AddDays(1), ["Sales"], [prior], useGrouped: true, default);
        Assert.Equal(prior, Assert.Single(result.Rows).Value);
        Assert.Equal(!omitRetained, result.Grouped);
        Assert.Equal(omitRetained ? ["grouped", "day book", "typed", "day book"] : new[] { "grouped", "day book" }, calls);
    }

    [Fact]
    public async Task ShortRetainedVoucherRangeIncludesNewerRowsInOneRequest()
    {
        var company = Guid.NewGuid();
        var day = new DateTime(2026, 12, 11);
        var prior = new VoucherCensusRow(new(1, $"{company}-00000001"), 1, day, false, false, "Sales");
        string Row(int id) => $"<VOUCHER><GUID>{company}-{id:x8}</GUID><MASTERID>{id}</MASTERID><ALTERID>{id}</ALTERID>"
            + "<DATE>20261211</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>";
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK, "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>"
            + Row(1) + Row(2) + "</COLLECTION></DATA></BODY></ENVELOPE>", requests);
        var result = await _dataSource.ReadTypedVoucherCensusAsync("http://127.0.0.1:9099", "Books",
            company, day, day, ["Sales"], default, [prior]);
        Assert.Equal(2, result.Count);
        var xml = System.Xml.Linq.XDocument.Parse(Assert.Single(requests));
        Assert.Equal("StockFlowExactMaster", Assert.Single(xml.Descendants("FILTER")).Value);
        var rangeFilter = xml.Descendants("SYSTEM").Single(formula => (string?)formula.Attribute("NAME") == "StockFlowExactMaster");
        Assert.Equal("$AlterID > 0 AND $Date >= $$Date:\"11-Dec-2026\" AND $Date <= $$Date:\"11-Dec-2026\"", rangeFilter.Value);
        Assert.Equal("20261211", xml.Descendants("SVFROMDATE").Single().Value);
        Assert.Equal("20261211", xml.Descendants("SVTODATE").Single().Value);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(1)]
    [InlineData(10)]
    [InlineData(100)]
    [InlineData(1000)]
    public async Task GroupedCensusMatchesTypedCoverageForMultiYearChangeVolumes(int count)
    {
        const string endpoint = "http://127.0.0.1:9099";
        var company = Guid.NewGuid();
        var from = new DateTime(2025, 4, 1);
        var to = new DateTime(2026, 12, 20);
        string[] types = ["Sales", "Receipt", "Journal", "Empty"];
        VoucherCensusRow Row(int id) => new(new(id, $"{company:D}-{id:x8}"), id,
            from.AddDays(id % 600), false, id % 6 == 3, types[id % 3]);
        var retained = Enumerable.Range(1, 7775).Select(Row).ToArray();
        var current = retained.ToDictionary(row => row.MasterId);
        for (var i = 0; i < count; i++)
        {
            var prior = retained[i];
            switch (i % 6)
            {
                case 0: current[prior.MasterId] = prior with { Date = from, Optional = !prior.Optional }; break;
                case 1: current[prior.MasterId] = prior with { Cancelled = true }; break;
                case 2: current[prior.MasterId] = prior with { Optional = false }; break;
                case 3: current.Remove(prior.MasterId); break;
                case 4:
                    var added = Row(8000 + i) with { Date = from, VoucherType = "Empty" };
                    current.Add(added.MasterId, added);
                    break;
                case 5: current[prior.MasterId] = prior with { Key = prior.Key with { Marker = 10000 + i } }; break;
            }
        }

        _mockHandler.Protected().Setup<Task<HttpResponseMessage>>("SendAsync",
            ItExpr.IsAny<HttpRequestMessage>(), ItExpr.IsAny<CancellationToken>())
            .Returns(async (HttpRequestMessage request, CancellationToken ct) =>
            {
                var xml = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                var schema = xml.Descendants("SYSTEM").Single().Value;
                var bounds = System.Text.RegularExpressions.Regex.Matches(schema, @"\$AlterID (?:>|<=) (\d+)")
                    .Select(match => long.Parse(match.Groups[1].Value)).ToArray();
                var accepted = xml.Descendants("CHILDOF").Select(row => row.Value.Trim('"')).ToHashSet();
                var maximum = int.Parse(xml.Descendants("MAX").Single().Value);
                var rows = current.Values.Where(row => accepted.Contains(row.VoucherType!)
                        && row.Key.Marker > bounds[0] && (bounds.Length == 1 || row.Key.Marker <= bounds[1]))
                    .OrderBy(row => row.Key.Marker).Take(maximum).Select(row => new XElement("VOUCHER",
                        new XElement("GUID", row.Key.Identity), new XElement("MASTERID", row.MasterId),
                        new XElement("ALTERID", row.Key.Marker), new XElement("DATE", $"{row.Date:yyyyMMdd}"),
                        new XElement("VOUCHERTYPENAME", row.VoucherType),
                        new XElement("ISCANCELLED", row.Cancelled ? "Yes" : "No"),
                        new XElement("ISOPTIONAL", row.Optional ? "Yes" : "No")));
                var response = new XElement("ENVELOPE", new XElement("HEADER", new XElement("STATUS", "1")),
                    new XElement("BODY", new XElement("DATA", new XElement("COLLECTION", rows))));
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(response.ToString()) };
            });

        var typed = await _dataSource.ReadTypedVoucherCensusAsync(endpoint, "Books", company, from, to,
            types, default, retained);
        var grouped = await _dataSource.ReadTypedVoucherCensusAsync(endpoint, "Books", company, from, to,
            types, default, retained, anchorPageSize: 224, qualifyGroupedUnion: true);
        var expected = current.Values.OrderBy(row => row.MasterId);
        Assert.Equal(expected, typed.Values.OrderBy(row => row.MasterId));
        Assert.Equal(expected, grouped.Values.OrderBy(row => row.MasterId));
        Assert.Equal(count, retained.Count(row => !current.TryGetValue(row.MasterId, out var next) || next != row)
            + current.Keys.Count(id => id >= 8000));
    }

    [Fact]
    public async Task TypedCensusRejectsAnOutOfPeriodReplyEvenWithItsNativeDateFilter()
    {
        var company = Guid.NewGuid();
        var day = new DateTime(2026, 10, 26);
        var requests = new List<string>();
        SetupCapturedSingleResponse(HttpStatusCode.OK,
            "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>" +
            $"<VOUCHER><GUID>{company}-00000001</GUID><MASTERID>1</MASTERID><ALTERID>1</ALTERID>" +
            "<DATE>20260401</DATE><ISCANCELLED>No</ISCANCELLED><ISOPTIONAL>No</ISOPTIONAL>" +
            "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER></COLLECTION></DATA></BODY></ENVELOPE>", requests);

        var error = await Assert.ThrowsAsync<InvalidDataException>(() =>
            _dataSource.ReadTypedVoucherCensusAsync("http://127.0.0.1:9099", "Books",
                company, day, day, ["Sales"], default));

        Assert.Contains("2026-04-01", error.Message);
        Assert.Single(requests);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task VoucherDetailUsesOneNamedObjectAndChecksItsCompany(bool wrongCompany)
    {
        var company = Guid.NewGuid();
        var source = wrongCompany ? Guid.NewGuid() : company;
        var requests = new List<string>();
        SetupCapturedMultiResponse(
            [Tuple.Create(HttpStatusCode.OK, $"<RESPONSE><COMPANY><NAME>Test Company</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>"),
             Tuple.Create(HttpStatusCode.OK, $"<RESPONSE><VOUCHER /><VOUCHER><GUID>{source}-00000017</GUID>" +
                "<MASTERID> 23</MASTERID><ALTERID> 77</ALTERID><DATE>20261002</DATE><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>" +
                "</VOUCHER></RESPONSE>")], requests);
        Task<Voucher> Read() => _dataSource.GetVoucherDetailVerifiedAsync("http://127.0.0.1:9099", 23,
            "Test Company", company.ToString());
        if (wrongCompany)
            await Assert.ThrowsAsync<InvalidOperationException>(Read);
        else
            Assert.Equal(77, (await Read()).AlterId);
        Assert.Contains("<TYPE>Object</TYPE>", requests[1]);
        Assert.Contains("<ID TYPE=\"Name\">ID:23</ID>", requests[1]);
    }

    [Fact]
    public void LedgerVoucherUploadsCompactProofsOnlyForUnchangedRows()
    {
        const string fingerprint = "d1c1a61328b095a8bda070e4534c8293c8d0bb91d95c27d4345e3207bcad0e4d";
        var original = JsonSerializer.SerializeToElement(new
            { voucher_guid = "existing", narration = "\u20b9 \U0001f642", master_id = 73, amount = "5.00" });
        var edited = JsonSerializer.SerializeToElement(new
            { voucher_guid = "edited", narration = "Updated", master_id = 74, amount = "10.00" });
        var added = JsonSerializer.SerializeToElement(new
            { voucher_guid = "added", narration = "New", master_id = 75, amount = "8.00" });
        var prior = JsonSerializer.SerializeToElement(new Dictionary<string, string>
            { ["existing"] = fingerprint, ["edited"] = new string('0', 64) });

        var (rows, uploaded) = LedgerVoucherSync.UploadRows([original, edited, added], prior);
        Assert.Equal(2, uploaded);
        var proof = JsonSerializer.SerializeToElement(rows[0]);
        Assert.Equal(2, proof.EnumerateObject().Count());
        Assert.Equal("existing", proof.GetProperty("voucher_guid").GetString());
        Assert.Equal(fingerprint, proof.GetProperty("wire_sha256").GetString());
        Assert.Equal("10.00", ((JsonElement)rows[1]).GetProperty("amount").GetString());
        Assert.Equal("8.00", ((JsonElement)rows[2]).GetProperty("amount").GetString());
        Assert.Equal(3, LedgerVoucherSync.UploadRows([original, edited, added], default).FullCount);
    }

    [Fact]
    public void LedgerVoucherInventoryKeepsNativeRowOrderAndMeasures()
    {
        var source = XElement.Parse("""
            <VOUCHER>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Sample Shirt</STOCKITEMNAME><BILLEDQTY>2.50 Box = 25 pcs</BILLEDQTY>
                <ACTUALQTY>3.00 Box = 30 pcs</ACTUALQTY><RATE>459.125/Box</RATE><AMOUNT>1147.81</AMOUNT>
                <GSTHSNNAME>62052000</GSTHSNNAME></ALLINVENTORYENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Sample Shirt</STOCKITEMNAME><BILLEDQTY>1 Box</BILLEDQTY>
                <RATE>500.00/Box</RATE><AMOUNT>500.00</AMOUNT></ALLINVENTORYENTRIES.LIST>
              <INVENTORYENTRIES.LIST><STOCKITEMNAME>Duplicate layout alias</STOCKITEMNAME></INVENTORYENTRIES.LIST>
            </VOUCHER>
            """);
        var rows = LedgerVoucherSync.ReadItemLines(source);
        Assert.Equal(new[] { "459.125/Box", "500.00/Box" }, rows.Select(row => row.source_rate));
        Assert.Equal("2.50 Box = 25 pcs", rows[0].billed_quantity);
        Assert.Equal("3.00 Box = 30 pcs", rows[0].actual_quantity);
        Assert.Equal("1147.81", rows[0].source_amount);
        Assert.Equal("62052000", rows[0].hsn);
        Assert.Empty(LedgerVoucherSync.ReadItemLines(XElement.Parse("<VOUCHER><LEDGERENTRIES.LIST/></VOUCHER>")));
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

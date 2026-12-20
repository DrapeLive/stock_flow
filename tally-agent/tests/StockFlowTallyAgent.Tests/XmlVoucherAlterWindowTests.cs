using System.Net;
using System.Net.Http;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class XmlVoucherAlterWindowTests
{
    private static readonly Guid Company = Guid.Parse("81000000-0000-0000-0000-000000000001");
    private static readonly DateTime Date = new(2026, 10, 31);
    private const string Endpoint = "http://voucher-window-fixture:9000";

    private static string Header(int id, long marker = 12) =>
        $"<GUID>{Company:D}-{id:x8}</GUID><MASTERID>{id}</MASTERID><ALTERID>{marker}</ALTERID><DATE>20261031</DATE>";

    private static string Whole(int id, string amount = "65.00", long marker = 12, bool optional = false) =>
        $"<VOUCHER>{Header(id, marker)}<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>" +
        $"<ISOPTIONAL>{(optional ? "Yes" : "No")}</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED>" +
        "<LEDGERENTRIES.LIST><LEDGERNAME>Buyer</LEDGERNAME><AMOUNT>-65</AMOUNT>" +
        "<BILLALLOCATIONS.LIST><NAME>DUMMY</NAME><BILLTYPE>New Ref</BILLTYPE><AMOUNT>-65</AMOUNT>" +
        "</BILLALLOCATIONS.LIST></LEDGERENTRIES.LIST><ALLINVENTORYENTRIES.LIST><ACCOUNTINGALLOCATIONS.LIST>" +
        $"<LEDGERNAME>Sales</LEDGERNAME><AMOUNT>{amount}</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST></VOUCHER>";

    private static VoucherAlterRecord Reference(int id) => new(new(12, $"{Company:D}-{id:x8}"), id, Date,
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Whole(id)))));

    private static VoucherAlterWindow Window(params VoucherAlterRecord[] records) =>
        new("Fixture", Company, Company, Date, Date, 10, 12, null, records);

    private static string Collection(string rows) =>
        $"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>{rows}</COLLECTION></DATA></BODY></ENVELOPE>";

    private sealed class Transport(params string[] responses) : HttpMessageHandler
    {
        internal List<XDocument> Requests { get; } = [];
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(Endpoint, request.RequestUri!.GetLeftPart(UriPartial.Authority));
            Requests.Add(XDocument.Parse(await request.Content!.ReadAsStringAsync(ct)));
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(responses[Requests.Count - 1]) };
        }
    }

    private static readonly string Identity = $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{Company}</GUID></COMPANY></RESPONSE>";

    public XmlVoucherAlterWindowTests() => XmlTallyDataSource.ResetTestEndpoints();

    [Fact]
    public async Task FinancialCensusRequestsTypedDatesAcrossFinancialYears()
    {
        var historical = Whole(1).Replace("20261031", "20250401");
        var transport = new Transport(Collection(historical + Whole(2)));
        var source = new XmlTallyDataSource(new HttpClient(transport));

        var rows = await source.ReadTypedVoucherCensusAsync(Endpoint, "Fixture", Company, new(2025, 4, 1),
            Date, ["Sales"], default);
        var request = Assert.Single(transport.Requests);
        var from = request.Descendants("SVFROMDATE").Single();
        var to = request.Descendants("SVTODATE").Single();
        Assert.Equal(("20250401", "Date"), (from.Value, from.Attribute("TYPE")?.Value));
        Assert.Equal(("20261031", "Date"), (to.Value, to.Attribute("TYPE")?.Value));
        Assert.Equal(new DateTime(2025, 4, 1), rows[1].Date);
        Assert.Equal(Date, rows[2].Date);
    }

    [Theory]
    [InlineData("2", false, true)]
    [InlineData("3", false, false)]
    [InlineData("2", true, false)]
    public void DayBookInventoryProofAcceptsOnlyAnExactNonPostingMirror(
        string combinedQuantity, bool withAccounting, bool matches)
    {
        static XElement Line(string source, string qty, string batch) => XElement.Parse(
            $"<{source}><STOCKITEMNAME>Fixture item</STOCKITEMNAME><ACTUALQTY>{qty} Nos</ACTUALQTY>"
            + $"<BATCHALLOCATIONS.LIST><BATCHNAME>{batch}</BATCHNAME><ACTUALQTY>{qty} Nos</ACTUALQTY>"
            + $"</BATCHALLOCATIONS.LIST></{source}>");
        var reference = new XElement("VOUCHER", Line("INVENTORYENTRIESIN.LIST", "2", "First"),
            Line("INVENTORYENTRIESOUT.LIST", "-2", "Second"));
        if (withAccounting)
            reference.Add(XElement.Parse("<ALLLEDGERENTRIES.LIST><LEDGERNAME>Fixture account</LEDGERNAME><AMOUNT>5</AMOUNT></ALLLEDGERENTRIES.LIST>"));
        var detail = new XElement(reference);
        detail.AddFirst(Line("ALLINVENTORYENTRIES.LIST", "-2", "Second"),
            Line("ALLINVENTORYENTRIES.LIST", combinedQuantity, "First"));
        if (matches)
            XmlTallyDataSource.VerifyDayBookVoucher(reference, detail);
        else
            Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyDayBookVoucher(reference, detail));
    }

    [Fact]
    public void LedgerOutstandingsKeepReportOpeningAndOnAccountSeparate()
    {
        var report = XDocument.Parse("""
            <ENVELOPE>
              <BILLFIXED><BILLDATE>12-Dec-26</BILLDATE><BILLREF>SF-FA-ADV</BILLREF></BILLFIXED>
              <BILLOP>500.00</BILLOP><BILLCL>200.00</BILLCL><BILLDUE>12-Dec-26</BILLDUE><BILLOVERDUE>0</BILLOVERDUE>
              <BILLFIXED><BILLDATE>12-Dec-26</BILLDATE><BILLREF>On Account</BILLREF></BILLFIXED>
              <BILLOP>750.00</BILLOP><BILLCL>750.00</BILLCL><BILLDUE/><BILLOVERDUE/>
            </ENVELOPE>
            """);
        var asOf = new DateOnly(2026, 12, 12);
        var rows = XmlTallyDataSource.ReadOutstandingReport(report, asOf);
        Assert.Equal(new OutstandingReportRow("SF-FA-ADV", asOf, 500m, 200m, asOf, 0), rows[0]);
        Assert.Equal(new OutstandingReportRow("On Account", asOf, 750m, 750m, null, null), rows[1]);
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadOutstandingReport(report, asOf.AddDays(1)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadOutstandingReport(new(new XElement("ENVELOPE")), asOf));
        report.Root!.Elements("BILLCL").Last().Value = "";
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadOutstandingReport(report, asOf, out _));
        report.Root.Elements("BILLOP").Last().Value = "";
        var partial = XmlTallyDataSource.ReadOutstandingReport(report, asOf, out var namedOnly);
        Assert.True(namedOnly);
        Assert.Equal(rows[0], Assert.Single(partial));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadOutstandingReport(report, asOf));
    }

    [Fact]
    public void BrowsingDetailsExpireAndNeverCarryAcrossAnAlterIdChange()
    {
        var clock = new BrowseClock();
        var cache = new VoucherBrowseCache(clock);
        var header = new VoucherCensusRow(Reference(2).Key, 2, Date, false, false, "Sales");
        cache.Remember(header, new Voucher { RawXml = Whole(2) });
        Assert.True(XNode.DeepEquals(XElement.Parse(Whole(2)), VoucherBrowseCache.Read(cache.Find(header)!)));
        clock.Stamp += TimeSpan.FromHours(1).Ticks;
        Assert.Null(cache.Find(header));
        cache.Remember(header, new Voucher { RawXml = Whole(2) });
        Assert.Null(cache.Find(header with { Key = header.Key with { Marker = 13 } }));
    }

    private sealed class BrowseClock : TimeProvider
    {
        public long Stamp { get; set; }
        public override long TimestampFrequency => TimeSpan.TicksPerSecond;
        public override long GetTimestamp() => Stamp;
    }

    [Fact]
    public async Task DailyReferenceRejectsForeignDatesWhileCompactDetailsCanBatchExactIdsAcrossDays()
    {
        var end = Date.AddDays(1);
        var second = Whole(3, optional: true).Replace("20261031", "20261101");
        var expected = new VoucherCensusRow[]
        {
            new(Reference(2).Key, 2, Date, false, false, "Sales"),
            new(Reference(3).Key, 3, end, false, true, "Sales")
        };
        string Report(string vouchers) => "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY>" +
            "<DESC><STATICVARIABLES><SVCURRENTCOMPANY>Fixture</SVCURRENTCOMPANY></STATICVARIABLES></DESC>" +
            $"<DATA><TALLYMESSAGE>{vouchers}</TALLYMESSAGE></DATA></BODY></ENVELOPE>";
        var transport = new Transport(Report(Whole(2) + second));
        var source = new XmlTallyDataSource(new HttpClient(transport));
        await Assert.ThrowsAsync<InvalidDataException>(() =>
            source.ReadDayBookAsync(Endpoint, "Fixture", Date, expected, default));
        Assert.Equal("20261031", transport.Requests[0].Descendants("SVTODATE").Single().Value);
        var bulk = XDocument.Parse(XmlTallyDataSource.BuildDayBookVoucherBatch("Fixture", "Sales", expected));
        var dates = bulk.Descendants("STATICVARIABLES").Single();
        Assert.Equal("20261031", dates.Element("SVFROMDATE")?.Value);
        Assert.Equal("20261101", dates.Element("SVTODATE")?.Value);
        Assert.Equal("Date", dates.Element("SVFROMDATE")?.Attribute("TYPE")?.Value);
        Assert.Equal("Date", dates.Element("SVTODATE")?.Attribute("TYPE")?.Value);
        Assert.Contains("$MasterID = 2 OR $MasterID = 3", bulk.Descendants("SYSTEM").Single().Value);
    }

    [Fact]
    public async Task TerminalDayBookSuppliesAnOmittedOptionalVoucherAndRejectsDifferentRevisions()
    {
        var report = "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY>" +
            "<DESC><STATICVARIABLES><SVCURRENTCOMPANY>Fixture</SVCURRENTCOMPANY></STATICVARIABLES></DESC>" +
            $"<DATA><TALLYMESSAGE>{Whole(3, optional: true)}</TALLYMESSAGE></DATA></BODY></ENVELOPE>";
        var source = new XmlTallyDataSource(new HttpClient(new Transport(report, report)));
        var expected = new Dictionary<long, VoucherCensusRow>();
        await source.CompleteTerminalVoucherCensusAsync(Endpoint, "Fixture", Company, Date, ["Sales"], expected, default);
        var recovered = Assert.Single(expected).Value;
        Assert.Equal(3, recovered.MasterId);
        Assert.True(recovered.Optional);
        expected[3] = recovered with { Optional = false };
        await Assert.ThrowsAsync<InvalidDataException>(() =>
            source.CompleteTerminalVoucherCensusAsync(Endpoint, "Fixture", Company, Date, ["Sales"], expected, default));
    }

    [Theory]
    [InlineData(250, 20, 16000, 50)]
    [InlineData(150, 20, 16000, 40)]
    [InlineData(250, 175, 240000, 100)]
    [InlineData(150, 175, 240000, 60)]
    [InlineData(250, 301, 8000, 250)]
    [InlineData(250, 20, 524289, 250)]
    [InlineData(1000, 10, 8000, 1000)]
    public void ProviderIntervalUsesCompletedExportCostAndPreservesExplicitLongDelays(
        int configured, int responseMs, int responseBytes, int expected)
    {
        Assert.Equal(expected, XmlTallyDataSource.ProviderIntervalMs(configured, responseMs, responseBytes));
    }

    [Fact]
    public void FinanceDayBookOnlyAllowsOmissionOfAnExpectedOptionalVoucher()
    {
        var reply = XDocument.Parse("<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY>" +
            "<DESC><STATICVARIABLES><SVCURRENTCOMPANY>Fixture</SVCURRENTCOMPANY></STATICVARIABLES></DESC>" +
            $"<DATA><TALLYMESSAGE>{Whole(2)}</TALLYMESSAGE></DATA></BODY></ENVELOPE>");
        var first = new VoucherCensusRow(Reference(2).Key, 2, Date, false, false, "Sales");
        var omitted = new VoucherCensusRow(Reference(3).Key, 3, Date, false, true, "Sales");
        Assert.Single(XmlTallyDataSource.VerifyDayBookCoverage(reply, "Fixture", Date, [first, omitted],
            allowMissingOptional: true));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyDayBookCoverage(reply, "Fixture", Date,
            [first, omitted with { Optional = false }], allowMissingOptional: true));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyDayBookCoverage(reply, "Fixture", Date,
            [first, omitted with { Cancelled = true }], allowMissingOptional: true));
    }

    [Fact]
    public void InitialCurrencyRequiresTheExactFormalNameOnBothProviderObjects()
    {
        var company = new CompanyXmlObservation(Company, "Fixture", new string('a', 64))
            { CurrencyFormalName = "Indian Rupees", CurrencySymbol = "?" };
        XDocument Reply(string currency) => XDocument.Parse($"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER>" +
            $"<BODY><DATA><COLLECTION>{currency}</COLLECTION></DATA></BODY></ENVELOPE>");
        const string confirmed = "<CURRENCY><NAME>?</NAME><MAILINGNAME>Indian Rupees</MAILINGNAME></CURRENCY>";
        Assert.Equal("INR", XmlTallyDataSource.VerifyInitialCurrency(company, Reply(confirmed)).CurrencyCode);
        const string withOriginal = "<CURRENCY><NAME>?</NAME><MAILINGNAME>Indian Rupees</MAILINGNAME><ORIGINALNAME>?</ORIGINALNAME></CURRENCY>";
        var original = XmlTallyDataSource.VerifyInitialCurrency(company, Reply(withOriginal));
        var alias = withOriginal.Replace("<NAME>?</NAME>", "<NAME>I?</NAME>", StringComparison.Ordinal);
        Assert.Equal(original, XmlTallyDataSource.VerifyInitialCurrency(company, Reply(alias)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(company, Reply(alias + withOriginal)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(company,
            Reply(alias.Replace("<ORIGINALNAME>?</ORIGINALNAME>", "<ORIGINALNAME>!</ORIGINALNAME>"))));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(company, Reply(confirmed + confirmed)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(company with { CurrencyFormalName = "" },
            Reply(confirmed)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(company,
            Reply(confirmed.Replace("Indian Rupees", "Unverified currency"))));
        var explicitInr = company with { CurrencyFormalName = "INR" };
        var inrMaster = alias.Replace("Indian Rupees", "INR", StringComparison.Ordinal);
        Assert.Equal("INR", XmlTallyDataSource.VerifyInitialCurrency(explicitInr, Reply(inrMaster)).CurrencyCode);
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.VerifyInitialCurrency(explicitInr,
            Reply(inrMaster.Replace("</CURRENCY>", "<ISOCODE>USD</ISOCODE></CURRENCY>", StringComparison.Ordinal))));
    }

    [Theory]
    [InlineData("-1000.00", true)]
    [InlineData("0.00", false)]
    [InlineData("", false)]
    public void MonthlySummaryRequiresTheExactSignedClosing(string observedClosing, bool matches)
    {
        var report = XDocument.Parse($"""
            <ENVELOPE><DSPPERIOD>October</DSPPERIOD><DSPACCINFO>
              <DSPDRAMT><DSPDRAMTA>-1000.00</DSPDRAMTA></DSPDRAMT>
              <DSPCRAMT><DSPCRAMTA /></DSPCRAMT>
              <DSPCLAMT><DSPCLAMTA>{observedClosing}</DSPCLAMTA></DSPCLAMT>
            </DSPACCINFO></ENVELOPE>
            """);
        var end = DateOnly.FromDateTime(Date);
        decimal Read() => XmlTallyDataSource.VerifyLedgerMonthlySummary(report, new(2026, 10, 1), end, 0, [new(end, -1000)]);
        if (matches)
            Assert.Equal(-1000m, Read());
        else
            Assert.Throws<InvalidDataException>(() => Read());
    }

    [Theory]
    [InlineData("match")]
    [InlineData("changed amount")]
    [InlineData("changed bill")]
    [InlineData("wrong day membership")]
    public async Task NativeDayBookVerifiesChangedDetailsWithoutPerVoucherManifest(string scenario)
    {
        var key = Reference(2).Key;
        var current = new VoucherCensusRow(key, 2, Date, false, false, "Sales");
        var prior = new VoucherCensus(Company, Company, 10, [], []);
        var obs = new VoucherCoverageObservation(Company, Company, 12, [current], ["Sales"]);
        var page = Collection(Whole(2));
        var report = scenario switch
        {
            "changed amount" => Whole(2, "66.00"),
            "changed bill" => Whole(2).Replace(">DUMMY<", ">OTHER<"),
            "wrong day membership" => Whole(1),
            _ => Whole(2)
        };
        var day = "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DESC><STATICVARIABLES>" +
            $"<SVCURRENTCOMPANY>Fixture</SVCURRENTCOMPANY></STATICVARIABLES></DESC><DATA><TALLYMESSAGE>{report}" +
            "</TALLYMESSAGE></DATA></BODY></ENVELOPE>";
        var transport = new Transport(Identity, page, Collection(""), day, page, page, Collection(""), Identity);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        Task<HybridVoucherCapture> Read() => source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date,
            prior, _ => Task.FromResult(obs), null, default);
        if (scenario == "match")
        {
            Assert.Single((await Read()).Changes);
            var reportVariables = transport.Requests[3].Descendants("STATICVARIABLES").Single();
            Assert.All(new[] { "SVCURRENTDATE", "SVFROMDATE", "SVTODATE" },
                field => Assert.Equal("20261031", reportVariables.Element(field)?.Value));
            Assert.Equal("ID:2", transport.Requests[4].Descendants("ID").Single().Value);
        }
        else
            await Assert.ThrowsAsync<InvalidDataException>(Read);
    }

    [Fact]
    public async Task ExactCompoundResumeReadsWholePostingAndAllocation()
    {
        var headers = Collection($"<VOUCHER>{Header(2)}</VOUCHER>");
        var transport = new Transport(Identity, headers, Collection(Whole(2)), headers, Identity);
        var window = Window(Reference(2)) with { After = Reference(1).Key };
        var voucher = Assert.Single(await new XmlTallyDataSource(new HttpClient(transport))
            .ReadVoucherAlterWindowAsync(Endpoint, window, default));

        var metadata = transport.Requests[1];
        Assert.Equal("Collection", metadata.Root!.Element("HEADER")!.Element("TYPE")!.Value);
        Assert.Equal($"$AlterID > 10 AND $AlterID <= 12 AND ($AlterID > 12 OR ($AlterID = 12 AND $GUID > \"{Reference(1).Key.Identity}\"))",
            metadata.Descendants("SYSTEM").Single().Value);
        Assert.Equal("Default : $AlterID, $GUID", metadata.Descendants("SORT").Single().Value);
        Assert.Equal("2", metadata.Descendants("MAX").Single().Value);
        Assert.Equal("Object", transport.Requests[2].Descendants("TYPE").Single().Value);
        Assert.Equal("ID:2", transport.Requests[2].Descendants("ID").Single().Value);
        Assert.Equal(new[] { "GUID", "MasterID", "AlterID", "Date", "IsOptional", "IsCancelled" },
            metadata.Descendants("NATIVEMETHOD").Select(x => x.Value));
        Assert.True(XNode.DeepEquals(metadata, transport.Requests[3]));
        Assert.Equal(new decimal?[] { -65, 65 }, voucher.LedgerEntries.Select(x => x.Amount));
        Assert.Equal("DUMMY", Assert.Single(voucher.LedgerEntries[0].BillAllocations).BillName);
    }

    [Fact]
    public async Task IndependentlyEmptySliceRequiresAcknowledgedCollection()
    {
        var good = new Transport(Identity, Collection(""), Collection(""), Identity);
        Assert.Empty(await new XmlTallyDataSource(new HttpClient(good))
            .ReadVoucherAlterWindowAsync(Endpoint, Window() with { Lower = 12 }, default));
        var ambiguous = new Transport(Identity, "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY /></ENVELOPE>");
        await Assert.ThrowsAsync<InvalidDataException>(() => new XmlTallyDataSource(new HttpClient(ambiguous))
            .ReadVoucherAlterWindowAsync(Endpoint, Window(), default));
    }

    [Theory]
    [InlineData("")]
    [InlineData("changed-status")]
    public async Task RejectsWindowThatChangesAfterWholeDetail(string change)
    {
        var before = Collection($"<VOUCHER>{Header(1)}</VOUCHER>");
        var after = change == "" ? Collection("") : Collection($"<VOUCHER>{Header(1)}<ISCANCELLED>Yes</ISCANCELLED></VOUCHER>");
        var transport = new Transport(Identity, before, Collection(Whole(1)), after);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        var error = await Assert.ThrowsAsync<InvalidDataException>(() =>
            source.ReadVoucherAlterWindowAsync(Endpoint, Window(Reference(1)), default));
        Assert.Contains("changed during traversal", error.Message);
    }

    [Fact]
    public void ReconciliationRequiresStableIndependentCompanyWideCoverage()
    {
        var first = new VoucherCensusRow(Reference(1).Key, 1, Date, false, false);
        var moved = new VoucherCensusRow(Reference(2).Key, 2, Date, false, false);
        var cancelled = new VoucherCensusRow(Reference(3).Key, 3, Date, false, true);
        var prior = new VoucherCensus(Company, Company, 12, [first, moved, cancelled], [cancelled, moved, first]);
        moved = moved with { Date = Date.AddMonths(1), Key = moved.Key with { Marker = 13 } };
        cancelled = cancelled with { Cancelled = true, Optional = false, Key = cancelled.Key with { Marker = 14 } };
        var opening = new VoucherCensus(Company, Company, 14, [moved, cancelled], [cancelled, moved]);
        Assert.Equal(first, Assert.Single(XmlTallyDataSource.ReconcileVoucherRetirementCandidates(prior, opening, opening)));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReconcileVoucherRetirementCandidates(prior,
            opening with { IndependentCompanyWide = [moved, cancelled, first] }, opening));
        var later = opening with { Candidate = [cancelled], IndependentCompanyWide = [cancelled] };
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReconcileVoucherRetirementCandidates(prior, opening, later));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReconcileVoucherRetirementCandidates(prior,
            opening, opening with { Epoch = Guid.NewGuid() }));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task HybridNoChangeAndMissingIdentityUseMetadataOnly(bool missing)
    {
        var row = new VoucherCensusRow(Reference(1).Key, 1, Date, false, false);
        var prior = new VoucherCensus(Company, Company, 12, [row], [row]);
        VoucherCensusRow[] current = missing ? [] : [row];
        var reference = new VoucherCoverageObservation(Company, Company, 12, current);
        var page = Collection($"<VOUCHER>{Header(1)}<ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED></VOUCHER>");
        var empty = Collection("");
        var transport = missing ? new Transport(Identity, empty, empty, Identity)
            : new Transport(Identity, page, empty, page, empty, Identity);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        var result = await source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date, prior,
            _ => Task.FromResult(reference), new Dictionary<string, string>(), default, pageSize: 1);
        Assert.Empty(result.Changes);
        Assert.Equal(missing ? 1 : 0, result.RetirementCandidates.Count);
        Assert.All(transport.Requests.Where(item => item.Descendants("MAX").Any()),
            request => Assert.Equal("1", request.Descendants("MAX").Single().Value));
        Assert.DoesNotContain(transport.Requests, item => item.Descendants("NATIVEMETHOD").Any(el => el.Value == "AllLedgerEntries"));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task TypedCensusChecksEmptyTypesAndUnexpectedTail(bool extra)
    {
        var row = new VoucherCensusRow(Reference(1).Key, 1, Date, false, false, "Sales");
        var prior = new VoucherCensus(Company, Company, 12, [row], [row]);
        var reference = new VoucherCoverageObservation(Company, Company, 12, [row], ["Sales", "Credit Note"]);
        var page = Collection($"<VOUCHER>{Header(1)}<ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED>" +
            "<VOUCHERTYPENAME>Sales</VOUCHERTYPENAME></VOUCHER>");
        var empty = Collection("");
        var transport = new Transport(Identity, page, empty, extra ? page : empty, page, empty, empty, Identity);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        Task<HybridVoucherCapture> Capture() => source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date,
            prior, _ => Task.FromResult(reference), new Dictionary<string, string>(), default, pageSize: 1);
        if (extra)
            await Assert.ThrowsAsync<InvalidDataException>(Capture);
        else
            Assert.Empty((await Capture()).Changes);
        var request = transport.Requests[1];
        Assert.Equal("Vouchers : VoucherType", request.Descendants("COLLECTION").Single().Element("TYPE")?.Value);
        Assert.Equal("\"Sales\"", request.Descendants("CHILDOF").Single().Value);
        Assert.Equal("\"Credit Note\"", transport.Requests[3].Descendants("CHILDOF").Single().Value);
    }

    [Theory]
    [InlineData("short page")]
    [InlineData("unexpected tail")]
    [InlineData("restore")]
    [InlineData("advanced anchor")]
    public async Task HybridFailsClosedOnCoverageOrContinuityChanges(string fault)
    {
        var row = new VoucherCensusRow(Reference(1).Key, 1, Date, false, false);
        var prior = new VoucherCensus(Company, Company, 12, [row], [row]);
        var reference = new VoucherCoverageObservation(Company, Company, 12, [row]);
        var page = Collection($"<VOUCHER>{Header(1)}<ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED></VOUCHER>");
        var empty = Collection("");
        var transport = new Transport(Identity, fault == "short page" ? empty : page,
            fault == "unexpected tail" ? page : empty);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        var observations = new Queue<VoucherCoverageObservation>([
            fault == "restore" ? reference with { Upper = 11 } : reference,
            fault == "advanced anchor" ? reference with { Upper = 13 } : reference,
        ]);
        await Assert.ThrowsAsync<InvalidDataException>(() => source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date,
            prior, _ => Task.FromResult(observations.Dequeue()), new Dictionary<string, string>(), default, pageSize: 1));
    }

    [Fact]
    public async Task HybridSeparatesCompoundPagesAndReadsOnlyChangedWholeRecords()
    {
        VoucherCensusRow Row(int id, long marker) => new(new(marker, $"{Company:D}-{id:x8}"), id, Date, false, false);
        var kept = Row(1, 12);
        var first = Row(2, 13);
        var second = Row(3, 13);
        var prior = new VoucherCensus(Company, Company, 12, [kept], [kept]);
        var observed = new VoucherCoverageObservation(Company, Company, 13, [second, kept, first]);
        string Page(int id, long marker) => Collection($"<VOUCHER>{Header(id, marker)}<ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED></VOUCHER>");
        var stable = Page(1, 12);
        var one = Page(2, 13);
        var two = Page(3, 13);
        var empty = Collection("");
        var firstWhole = Whole(2, marker: 13);
        var secondWhole = Whole(3, marker: 13);
        var transport = new Transport(Identity, stable, one, two, empty,
            Identity, one, Collection(firstWhole), one, Identity,
            Identity, two, Collection(secondWhole), two, Identity,
            stable, one, two, empty, Identity);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        var result = await source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date, prior,
            _ => Task.FromResult(observed), new Dictionary<string, string>
            {
                [first.Key.Identity] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(firstWhole))),
                [second.Key.Identity] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(secondWhole))),
            }, default, pageSize: 1);
        Assert.Equal(new[] { first.Key.Identity, second.Key.Identity }, result.Changes.Select(voucher => voucher.ExternalId));
        Assert.Empty(result.RetirementCandidates);
        Assert.Equal("ID:2", transport.Requests[7].Descendants("ID").Single().Value);
        Assert.Equal("ID:3", transport.Requests[12].Descendants("ID").Single().Value);
        Assert.Contains($"$GUID <= \"{first.Key.Identity}\"", transport.Requests[6].Descendants("SYSTEM").Single().Value);
        Assert.Contains($"$GUID > \"{first.Key.Identity}\"", transport.Requests[11].Descendants("SYSTEM").Single().Value);
    }

    [Theory]
    [InlineData(12, true, false)]
    [InlineData(13, true, false)]
    [InlineData(13, false, false)]
    [InlineData(13, true, true)]
    public async Task HybridChecksIndependentlyDetectedChangesBelowTheCompanyCursor(int marker, bool proved, bool optional)
    {
        var retained = new VoucherCensusRow(Reference(1).Key, 1, Date, false, false);
        var anchor = new VoucherCensusRow(Reference(2).Key with { Marker = 14 }, 2, Date, false, false);
        var prior = new VoucherCensus(Company, Company, 14, [retained, anchor], [retained, anchor]);
        var revised = retained with { Key = retained.Key with { Marker = marker } };
        var observation = new VoucherCoverageObservation(Company, Company, 14, [revised, anchor]);
        var headers = Collection(string.Concat(new[] { Header(1, marker), Header(2, 14) }
            .Select(row => $"<VOUCHER>{row}<ISOPTIONAL>No</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED></VOUCHER>")));
        var whole = Whole(1, marker: marker, optional: optional);
        var transport = new Transport(Identity, headers, Collection(""), Collection(whole), headers, Collection(""), Identity);
        var source = new XmlTallyDataSource(new HttpClient(transport));
        var hashes = proved ? new Dictionary<string, string>
        {
            [revised.Key.Identity] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(whole))),
        } : new Dictionary<string, string>();
        Task<HybridVoucherCapture> Read() => source.ReadHybridVoucherWindowAsync(Endpoint, "Fixture", Date, Date, prior,
            _ => Task.FromResult(observation), hashes, default);
        if (!proved)
        {
            await Assert.ThrowsAsync<InvalidDataException>(Read);
            Assert.Equal(3, transport.Requests.Count);
            return;
        }
        if (optional)
        {
            await Assert.ThrowsAsync<InvalidDataException>(Read);
            Assert.Equal(4, transport.Requests.Count);
            return;
        }
        Assert.Equal(revised.Key.Identity, Assert.Single((await Read()).Changes).ExternalId);
        Assert.Equal("ID:1", transport.Requests[3].Descendants("ID").Single().Value);
    }

    [Fact]
    public void MeasureLargeIdentityCensusWhenRequested()
    {
        if (Environment.GetEnvironmentVariable("STOCKFLOW_13B2C_CENSUS_BENCHMARK") is null) return;
        const int count = 100_000;
        var records = Enumerable.Range(1, count).Select(id =>
            new VoucherCensusRow(new(id, $"{Company:D}-{id:x8}"), id, Date, false, false)).ToArray();
        var previous = new VoucherCensus(Company, Company, count, records, records.Reverse().ToArray());
        foreach (var changed in new[] { 0, 1_000, 10_000 })
        {
            var current = records.Select((row, index) => index < changed
                ? row with { Key = row.Key with { Marker = count + index + 1 } } : row).ToArray();
            var verified = new VoucherCensus(Company, Company, count + changed, current, current.Reverse().ToArray());
            var watch = System.Diagnostics.Stopwatch.StartNew();
            Assert.Empty(XmlTallyDataSource.ReconcileVoucherRetirementCandidates(previous, verified, verified));
            Console.WriteLine($"PHASE13B2C_CENSUS records={count} changed={changed} ms={watch.Elapsed.TotalMilliseconds:F1}");
        }
    }

    [Theory]
    [InlineData("missing")]
    [InlineData("duplicate")]
    [InlineData("out-of-order")]
    [InlineData("changed-revision")]
    [InlineData("conflicting-detail")]
    public async Task RejectsIncompleteOrConflictingWindows(string fault)
    {
        var header1 = $"<VOUCHER>{Header(1)}</VOUCHER>";
        var header2 = $"<VOUCHER>{Header(2)}</VOUCHER>";
        var metadata = fault switch { "missing" => header1, "duplicate" => header1 + header1,
            "out-of-order" => header2 + header1, _ => header1 + header2 };
        var detail = fault == "changed-revision" ? Whole(2, marker: 13) : Whole(2, "64.00");
        var transport = new Transport(Identity, Collection(metadata), Collection(Whole(1)), Collection(detail));
        var source = new XmlTallyDataSource(new HttpClient(transport));
        Task Read() => source.ReadVoucherAlterWindowAsync(Endpoint, Window(Reference(1), Reference(2)), default);
        await Assert.ThrowsAsync<InvalidDataException>(Read);
        Assert.Equal(fault is "changed-revision" or "conflicting-detail" ? 4 : 2, transport.Requests.Count);
    }

    [Fact]
    public async Task LegacyCursorCannotSilentlyStartAFullRead()
    {
        var transport = new Transport();
        var source = new XmlTallyDataSource(new HttpClient(transport));
        await Assert.ThrowsAsync<NotSupportedException>(() => source.GetVouchersVerifiedAsync(Endpoint,
            Date, Date, 12, "Fixture", Company.ToString()));
        Assert.Empty(transport.Requests);
    }

    [Fact]
    public void MasterMetadataQueryUsesTheSameCompanyBoundOrdering()
    {
        foreach (var (component, type) in XmlTallyDataSource.MasterObjectTypes)
        {
            var xml = XDocument.Parse(XmlTallyDataSource.BuildMasterAlterWindowRequest(component, "Fixture", Company, Company,
                10, 14, Reference(2).Key, limit: 2));
            Assert.Equal(type, xml.Descendants("COLLECTION").Single().Element("TYPE")!.Value);
            Assert.Equal("2", xml.Descendants("COLLECTION").Single().Element("MAX")!.Value);
            Assert.Equal(new[] { "GUID", "AlterID" }, xml.Descendants("NATIVEMETHOD").Select(n => n.Value));
            Assert.Contains($"$GUID > \"{Reference(2).Key.Identity}\"", xml.Descendants("SYSTEM").Single().Value);
            Assert.Equal("Fixture", xml.Descendants("SVCURRENTCOMPANY").Single().Value);
        }
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.BuildMasterAlterWindowRequest("ledgers", "Fixture",
            Guid.NewGuid(), Company, 10, 14, Reference(2).Key));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.BuildMasterAlterWindowRequest("ledgers", "Fixture",
            Company, Company, 10, 14, limit: 501));
    }

    [Fact]
    public async Task ReplaySavedVoucherEvidenceWhenSupplied()
    {
        var archive = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE13B2_SAVED_VOUCHERS");
        if (archive is null) return;
        var source = XDocument.Load(archive);
        var original = source.Descendants("VOUCHER").First(row => row.Element("GUID")?.Value.Trim().Length == 45
            && row.Elements("ALLLEDGERENTRIES.LIST").Any(posting => posting.HasElements)
            && row.Descendants("BILLALLOCATIONS.LIST").Any(posting => posting.HasElements));
        var identity = original.Element("GUID")!.Value.Trim().ToLowerInvariant();
        var company = Guid.Parse(identity[..36]);
        var marker = long.Parse(original.Element("ALTERID")!.Value, CultureInfo.InvariantCulture);
        var master = long.Parse(original.Element("MASTERID")!.Value, CultureInfo.InvariantCulture);
        var date = DateTime.ParseExact(original.Element("DATE")!.Value, "yyyyMMdd", CultureInfo.InvariantCulture);
        var detail = original.ToString(SaveOptions.DisableFormatting);
        var header = new XElement("VOUCHER", original.Elements().Where(n => n.Name.LocalName is "DATE" or "GUID" or "MASTERID" or "ALTERID"));
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(detail)));
        var companyReply = $"<RESPONSE><COMPANY><NAME>Saved capture fixture</NAME><GUID>{company}</GUID></COMPANY></RESPONSE>";
        var metadataReply = Collection(header.ToString());
        var transport = new Transport(companyReply, metadataReply, Collection(detail), metadataReply, companyReply);
        var window = new VoucherAlterWindow("Saved capture fixture", company, Company, date, date, marker - 1, marker, null,
            [new(new(marker, identity), master, date, digest)]);
        var result = Assert.Single(await new XmlTallyDataSource(new HttpClient(transport))
            .ReadVoucherAlterWindowAsync(Endpoint, window, default));
        Assert.Equal(marker, result.AlterId);
        Assert.NotEmpty(result.LedgerEntries.SelectMany(row => row.BillAllocations));
        Console.WriteLine("PHASE13B2_SAVED_WHOLE_VOUCHER exact XML detail, posting and allocation replay passed");
    }
}

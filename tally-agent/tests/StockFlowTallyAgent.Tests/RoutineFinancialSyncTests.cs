using System.Text.Json;
using System.Xml.Linq;
using Microsoft.Data.Sqlite;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class RoutineFinancialSyncTests
{
    [Fact]
    public void StreamingDayBookDigestMatchesPersistedCanonicalHash()
    {
        var rows = new[]
        {
            "<VOUCHER />",
            "<VOUCHER NAME=\"Café &amp; छ\">₹🙂\\\n\t</VOUCHER>",
            new string('a', 3000) + "\u0000\u007f\r\b\f",
        };
        foreach (var values in new[] { Array.Empty<string>(), [""], rows, rows.Reverse().ToArray() })
            Assert.Equal(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(values)),
                MasterCaptureSync.HashStringArray(values));
        Assert.NotEqual(MasterCaptureSync.HashStringArray(rows), MasterCaptureSync.HashStringArray(rows.Reverse()));
    }

    [Fact]
    public void DeferralRequiresANewerExactVoucherAndAnEmptyNonPostingAnchor()
    {
        var day = new DateTime(2026, 11, 6);
        var key = new TallyAlterKey(10, "voucher-1");
        var retained = JsonSerializer.SerializeToElement(new { accounting_effect = "NON_ACCOUNTING", postings = Array.Empty<object>() });
        var anchor = new VoucherCensusRow(key, 1, day, false, true, "Sales");
        var detail = new Voucher { ExternalId = key.Identity, AlterId = 11, Date = day.AddDays(1),
            VoucherType = "Sales", IsOptional = false, RawXml = "<VOUCHER/>" };
        var proof = LiveFinancialVerification.ReadFutureVoucher(anchor, detail, retained, day);
        Assert.Equal((11L, DateOnly.FromDateTime(detail.Date), "REGULAR"), (proof.AlterId, proof.VoucherDate, proof.State));
        Assert.Equal(key.Marker, anchor.Key.Marker);
        var posted = JsonSerializer.SerializeToElement(new { accounting_effect = "POSTED", postings = new[] { "10.00" } });
        Assert.Throws<InvalidDataException>(() => LiveFinancialVerification.ReadFutureVoucher(anchor, detail, posted, day));
        Assert.Throws<InvalidDataException>(() => LiveFinancialVerification.ReadFutureVoucher(anchor, detail, retained, day.AddDays(1)));
        detail.AlterId = key.Marker;
        Assert.Throws<InvalidDataException>(() => LiveFinancialVerification.ReadFutureVoucher(anchor, detail, retained, day));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void FinancialPagesResumeOnlyForTheSameScopeAndFreshDayBook(bool delta)
    {
        var path = Path.Combine(Path.GetTempPath(), $"first-finance-{Guid.NewGuid():N}.db");
        try
        {
            var settings = new ConnectionSettings { BackendUrl = "https://fixture.invalid", FleetInstallation = "fixture" };
            var day = new DateOnly(2026, 12, 12);
            var basis = new LiveFinancialBasis(Guid.NewGuid(), Guid.NewGuid(), delta ? Guid.NewGuid() : Guid.Empty,
                day, day, "INR", [], new Dictionary<string, string>(), [], Initial: !delta, InitialPaged: !delta, DeltaPaged: delta);
            var saved = new InitialFinancialPages(new SqliteSettingsRepository(path, Mock.Of<IFileLogger>()), settings);
            saved.Bind(basis, "same-census", "same-company", "same-types");
            saved.SaveDay(day.ToDateTime(TimeOnly.MinValue), "same-book", Enumerable.Range(1, 101)
                .Select(id => JsonSerializer.SerializeToElement(new { master_id = id })).ToArray());
            saved.AddBalance(new("ledger-a", "0.00", [new("0.00", "0.00", "0.00")], new string('b', 64)));
            saved.Finish(101, 1);

            var restarted = new InitialFinancialPages(new SqliteSettingsRepository(path, Mock.Of<IFileLogger>()), settings);
            if (delta)
            {
                restarted.Bind(basis with { Publication = Guid.NewGuid() }, "same-census", "same-company", "same-types");
                Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "same-book"));
                Assert.Null(restarted.PreviousBalance("ledger-a"));
            }
            restarted.Bind(basis, "different-census", "same-company", "same-types");
            Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "same-book"));
            Assert.Null(restarted.PreviousBalance("ledger-a"));
            restarted.Bind(basis, "same-census", "same-company", "different-types");
            Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "same-book"));
            restarted.Bind(basis, "same-census", "same-company", "same-types");
            Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "changed-book"));
            Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), null));
            Assert.Equal(101, restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "same-book")!.Count);
            Assert.Null(restarted.PreviousBalance("different-ledger"));
            Assert.Equal("0.00", restarted.PreviousBalance("ledger-a")!.opening);
            Assert.Equal(new[] { 100, 1 }, restarted.Vouchers().Select(page => page.Length));
            restarted.Finish(101, 0);
            restarted.Complete();
            Assert.Null(restarted.RestoreDay(day.ToDateTime(TimeOnly.MinValue), "same-book"));
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            File.Delete(path);
        }
    }

    [Fact]
    public void InitialVoucherPagesSurviveMidnightWithTheSameSourceEvidence()
    {
        var path = Path.Combine(Path.GetTempPath(), $"first-finance-{Guid.NewGuid():N}.db");
        try
        {
            var store = new SqliteSettingsRepository(path, Mock.Of<IFileLogger>());
            var settings = new ConnectionSettings { FleetInstallation = "fixture" };
            var cutoff = new DateOnly(2026, 12, 12);
            var basis = new LiveFinancialBasis(Guid.NewGuid(), Guid.NewGuid(), Guid.Empty, cutoff.AddMonths(-1), cutoff,
                "INR", [], new Dictionary<string, string>(), [], Initial: true, InitialPaged: true);
            var prior = new InitialFinancialPages(store, settings);
            prior.Bind(basis, "census", "company", "types");
            var day = cutoff.ToDateTime(TimeOnly.MinValue);
            var companyScope = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
            {
                settings.BackendUrl, settings.FleetInstallation, settings.CommercialWorkspace, basis.Company, basis.Epoch
            }));
            var legacyScope = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
            {
                basis.From, basis.To, basis.Currency, basis.Ledgers,
                census = "census", companyProof = "company", typesProof = "types", version = 1
            }));
            var legacyDay = $"{companyScope}:{legacyScope}:20261212:book";
            store.WriteInitialFinancePage($"{legacyDay}:0", new[] { JsonSerializer.SerializeToElement(new { master_id = 1 }) });
            store.WriteInitialFinancePage($"{legacyDay}:receipt", new { Pages = 1 });
            prior.AddBalance(new("ledger", "0.00", [], new string('a', 64)));
            prior.SavePendingBalances();

            var resumed = new InitialFinancialPages(store, settings);
            resumed.Bind(basis with { To = cutoff.AddDays(1) }, "census", "company", "types");
            Assert.Single(resumed.RestoreDay(day, "book")!);
            Assert.Null(resumed.PreviousBalance("ledger"));

            var nextDay = new InitialFinancialPages(store, settings);
            nextDay.Bind(basis with { To = cutoff.AddDays(2) }, "census", "company", "types");
            Assert.Single(nextDay.RestoreDay(day, "book")!);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            File.Delete(path);
        }
    }

    [Fact]
    public void InterruptedLedgerRetryPreservesTheLongestVerifiedPartialPage()
    {
        var path = Path.Combine(Path.GetTempPath(), $"first-finance-{Guid.NewGuid():N}.db");
        try
        {
            var store = new SqliteSettingsRepository(path, Mock.Of<IFileLogger>());
            var date = new DateOnly(2026, 12, 12);
            var basis = new LiveFinancialBasis(Guid.NewGuid(), Guid.NewGuid(), Guid.Empty, date, date, "INR", [],
                new Dictionary<string, string>(), [], Initial: true, InitialPaged: true);
            InitialFinancialPages Open()
            {
                var pages = new InitialFinancialPages(store, new ConnectionSettings { FleetInstallation = "fixture" });
                pages.Bind(basis, "census", "company", "types");
                return pages;
            }
            ReviewedLedgerBalance Balance(string ledger) => new(ledger, "0.00", [], new string('a', 64));

            var first = Open();
            first.AddBalance(Balance("a"));
            first.AddBalance(Balance("b"));
            first.SavePendingBalances();

            var restarted = Open();
            Assert.Equal("a", restarted.PreviousBalance("a")?.ledger_guid);
            restarted.AddBalance(Balance("a"));
            restarted.SavePendingBalances();

            var next = Open();
            Assert.Equal("a", next.PreviousBalance("a")?.ledger_guid);
            next.AddBalance(Balance("a"));
            Assert.Equal("b", next.PreviousBalance("b")?.ledger_guid);
            next.AddBalance(Balance("b"));
            Assert.Null(next.PreviousBalance("c"));
            next.AddBalance(Balance("c"));
            next.SavePendingBalances();
            next.Finish(0, 3);
            Assert.Equal(3, Assert.Single(next.Ledgers()).Length);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            File.Delete(path);
        }
    }

    [Theory]
    [InlineData(100, 100, 161)]
    [InlineData(250, 250, 11)]
    public void VoucherTransportFillsPagesAcrossSavedDaysWithinBothLimits(int limit, int firstCount, int remaining)
    {
        var days = new[] { Enumerable.Range(1, 24), Enumerable.Range(25, 237) };
        var rows = days.SelectMany(day => day.Select(id => JsonSerializer.SerializeToElement(new { master_id = id })));
        var transport = InitialFinancialPages.PackUploadPages(rows, limit).ToArray();
        Assert.Equal(firstCount, transport[0].Length);
        Assert.Equal(remaining, transport.Skip(1).Sum(page => page.Length));
        Assert.All(transport, page => Assert.InRange(page.Length, 1, limit));
        Assert.Equal(Enumerable.Range(1, 261), transport.SelectMany(page => page.Select(row => row.GetProperty("master_id").GetInt32())));
        var large = JsonSerializer.SerializeToElement(new string('x', 270 * 1024));
        Assert.Equal(new[] { 1, 1 }, InitialFinancialPages.PackUploadPages([large, large], limit).Select(page => page.Length));
    }

    [Fact]
    public void BulkBillsRequirePartySideAndDateAndDoNotProduceZeroRows()
    {
        const string envelope = """
            <ENVELOPE><BILLFIXED><BILLDATE>1-Dec-26</BILLDATE><BILLREF>SF-1</BILLREF><BILLPARTY>Buyer</BILLPARTY></BILLFIXED>
            <BILLCL>-12.50</BILLCL><BILLDUE>5-Dec-26</BILLDUE><BILLOVERDUE>7</BILLOVERDUE></ENVELOPE>
            """;
        var day = new DateOnly(2026, 12, 12);
        var observed = Assert.Single(XmlTallyDataSource.ReadBulkOutstandingBills(XDocument.Parse(envelope), day, true));
        Assert.Equal("Buyer", observed.Party);
        Assert.Equal(-12.5m, observed.Row.Pending);
        Assert.Equal(new DateOnly(2026, 12, 5), observed.Row.DueDate);
        Assert.Null(observed.Row.IsAdvance);
        Assert.Empty(XmlTallyDataSource.ReadBulkOutstandingBills(XDocument.Parse("<ENVELOPE/>"), day, true));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadBulkOutstandingBills(XDocument.Parse(envelope), day, false));
        Assert.Throws<InvalidDataException>(() =>
            XmlTallyDataSource.ReadBulkOutstandingBills(XDocument.Parse(envelope), day.AddDays(1), true));
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadBulkOutstandingBills(
            XDocument.Parse(envelope.Replace("<BILLPARTY>Buyer</BILLPARTY>", "")), day, true));
    }

    [Fact]
    public void NativeBillsKeepsOnlyVerifiedNamedRowsAndNeverInfersZero()
    {
        const string envelope = """
            <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>
            <BILL><NAME>SF-B1</NAME><PARENT>Buyer</PARENT><BILLID>32</BILLID><BILLDATE>20260823</BILLDATE>
            <BILLCREDITPERIOD JD="46256" P="" /><CLOSINGBALANCE>75.00</CLOSINGBALANCE>
            <BASECLOSING>75.00</BASECLOSING><ISADVANCE>Yes</ISADVANCE></BILL>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """;
        var day = new DateOnly(2026, 12, 12);
        var result = Assert.Single(XmlTallyDataSource.ReadNativeOutstandingBills(XDocument.Parse(envelope), "Buyer", day));
        Assert.Equal("32", result.NativeBillId);
        Assert.Equal(("SF-B1", 75m, new DateOnly(2026, 8, 23), true),
            (result.Reference, result.Pending, result.DueDate!.Value, result.IsAdvance!.Value));

        var mixed = XDocument.Parse(envelope.Replace("<ISADVANCE>Yes</ISADVANCE>", ""));
        var collection = mixed.Descendants("COLLECTION").Single();
        collection.Add(new XElement("BILL", new XElement("NAME", "Settled"), new XElement("PARENT", "Buyer"),
            new XElement("BILLID", 33), new XElement("BILLDATE", "20260823"),
            new XElement("CLOSINGBALANCE", "0.00"), new XElement("BASECLOSING", "0.00")));
        var pending = Assert.Single(XmlTallyDataSource.ReadNativeOutstandingBills(mixed, "Buyer", day));
        Assert.Equal(75m, pending.Pending);
        Assert.Null(pending.IsAdvance);
        collection.Elements().First().Remove();
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadNativeOutstandingBills(mixed, "Buyer", day));

        foreach (var value in new[]
        {
            "<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION/></DATA></BODY></ENVELOPE>",
            envelope.Replace("Buyer", "Another ledger"),
            envelope.Replace("<BASECLOSING>75.00", "<BASECLOSING>76.00"),
            envelope.Replace("SF-B1", "On Account"),
        })
            Assert.Throws<InvalidDataException>(() =>
                XmlTallyDataSource.ReadNativeOutstandingBills(XDocument.Parse(value), "Buyer", day));
    }

    [Fact]
    public void GroupedBillsKeepEachExactLedgerAndLeaveAnOmittedPartyUnverified()
    {
        var report = XDocument.Parse("""
            <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>
            <BILL><NAME>Ref</NAME><PARENT>Buyer</PARENT><BILLID>32</BILLID><BILLDATE>20261212</BILLDATE>
            <CLOSINGBALANCE>-75.00</CLOSINGBALANCE><BASECLOSING>-75.00</BASECLOSING></BILL>
            <BILL><NAME>Ref</NAME><PARENT>Supplier</PARENT><BILLID>32</BILLID><BILLDATE>20261212</BILLDATE>
            <CLOSINGBALANCE>50.00</CLOSINGBALANCE><BASECLOSING>50.00</BASECLOSING></BILL>
            </COLLECTION></DATA></BODY></ENVELOPE>
            """);
        var day = new DateOnly(2026, 12, 12);
        var ledgers = new Dictionary<string, string> { ["Buyer"] = "a", ["Supplier"] = "b", ["Unreturned"] = "c" };
        var reports = XmlTallyDataSource.ReadNativeOutstandingBatch(report, ledgers, day);
        Assert.Equal(2, reports.Count);
        Assert.All(reports.Values, row => Assert.True(row.NamedBillsOnly));
        Assert.Equal(-75m, Assert.Single(reports["a"].Rows).Pending);
        Assert.Equal(50m, Assert.Single(reports["b"].Rows).Pending);
        Assert.Equal(reports["a"].ReportSha256, reports["b"].ReportSha256);
        Assert.False(reports.ContainsKey("c"));
        report.Descendants("BASECLOSING").Last().Value = "?";
        Assert.Equal("a", Assert.Single(XmlTallyDataSource.ReadNativeOutstandingBatch(report, ledgers, day)).Key);
        report.Descendants("PARENT").Last().Value = "Unassigned";
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadNativeOutstandingBatch(report, ledgers, day));
    }

    [Fact]
    public void NativeBillIdentityEnrichesAnAgreeingScopedReportWithOnAccount()
    {
        var date = new DateOnly(2026, 12, 13);
        var named = new OutstandingReportRow("Invoice", date.AddDays(-1), 90, -75, date, 0);
        var onAccount = new OutstandingReportRow("On Account", null, null, 25, null, null);
        var direct = new LedgerOutstandingReport("party", date, [named, onAccount], new string('a', 64));
        var native = new LedgerOutstandingReport("party", date,
            [named with { NativeBillId = "32", IsAdvance = false }],
            new string('b', 64), NamedBillsOnly: true);

        var combined = XmlTallyDataSource.WithNativeBillEvidence(direct, native);
        Assert.False(combined.NamedBillsOnly);
        Assert.NotEqual(direct.ReportSha256, combined.ReportSha256);
        Assert.Equal("32", combined.Rows[0].NativeBillId);
        Assert.Equal(onAccount, combined.Rows[1]);
        Assert.Same(direct, XmlTallyDataSource.WithNativeBillEvidence(direct,
            native with { Rows = [native.Rows[0] with { Pending = -70 }] }));
    }

    [Fact]
    public void PostedObservationKeepsAllocationReferencesWithoutInventingBillIdentityOrDate()
    {
        var day = new DateTime(2026, 12, 11);
        var header = new VoucherCensusRow(new(20, "native-id"), 19, day, false, false, "Receipt");
        var voucher = new Voucher
        {
            Date = day, ExternalId = "native-id", AlterId = 20, PartyLedgerName = "Buyer",
            VoucherType = "Receipt", VoucherNumber = "1", IsOptional = false,
            LedgerEntries = [
                new() { LedgerName = "Bank", Amount = -50 },
                new() {
                    LedgerName = "Buyer", Amount = 50,
                    BillAllocations = [
                        new() { BillName = "SF-001", BillType = "Agst Ref", Amount = 40 },
                        new() { BillType = "On Account", Amount = 10 },
                        new() { Amount = 1 }
                    ]
                }
            ]
        };
        var row = LiveFinancialVerification.Normalize(voucher, header, name => name);
        RoutineFinancialSync.VerifyVoucher(row, voucher, name => name);
        var allocations = row.GetProperty("postings")[1].GetProperty("allocations");
        Assert.Equal(2, allocations.GetArrayLength());
        Assert.Equal("SF-001", allocations[0].GetProperty("bill_reference").GetString());
        Assert.Equal("40", allocations[0].GetProperty("amount").GetString());
        Assert.Equal("", allocations[0].GetProperty("bill_id").GetString());
        Assert.Equal(JsonValueKind.Null, allocations[0].GetProperty("bill_date").ValueKind);
        Assert.Equal(JsonValueKind.Null, allocations[0].GetProperty("currency").ValueKind);
        Assert.Equal("On Account", allocations[1].GetProperty("bill_type").GetString());
        var named = voucher.LedgerEntries[1].BillAllocations[0];
        named.BillId = "2537";
        named.BillDate = new DateOnly(2026, 12, 1);
        named.DueDate = new DateOnly(2026, 12, 31);
        var enriched = LiveFinancialVerification.Normalize(voucher, header, name => name);
        Assert.True(enriched.GetProperty("allocation_details_observed").GetBoolean());
        var verified = enriched.GetProperty("postings")[1].GetProperty("allocations")[0];
        Assert.Equal("2537", verified.GetProperty("bill_id").GetString());
        Assert.Equal("2026-12-01", verified.GetProperty("bill_date").GetString());
        Assert.Equal("2026-12-31", verified.GetProperty("due_date").GetString());
    }

    [Fact]
    public void OnlyAnUnchangedPostingVectorCanReuseTheExistingLedgerReconciliation()
    {
        JsonElement Voucher(string day, string debit, string? currency = null) => JsonSerializer.SerializeToElement(new
        {
            voucher_date = day, accounting_effect = "POSTED",
            postings = new[] { new { ledger_guid = "Buyer", amount = debit, currency } }
        });
        var prior = Voucher("2026-12-12", "-100.00");
        Assert.True(LiveFinancialVerification.SameMovements(prior, Voucher("2026-12-12", "-100", "INR"), "INR"));
        Assert.False(LiveFinancialVerification.SameMovements(prior, Voucher("2026-12-12", "-99"), "INR"));
        Assert.False(LiveFinancialVerification.SameMovements(prior, Voucher("2026-12-11", "-100"), "INR"));
    }

    [Theory]
    [InlineData("Sales")]
    [InlineData("Purchase")]
    [InlineData("Receipt")]
    [InlineData("Payment")]
    [InlineData("Credit Note")]
    [InlineData("Debit Note")]
    [InlineData("Journal")]
    public void VoucherCaptureKeepsOriginalParticularsWithoutInventingItems(string type)
    {
        var day = new DateTime(2026, 12, 12);
        var header = new VoucherCensusRow(new(20, "native-id"), 19, day, false, false, type);
        var voucher = new Voucher
        {
            Date = day, ExternalId = "native-id", AlterId = 20, PartyLedgerName = "Buyer",
            VoucherType = type, VoucherNumber = "1", IsOptional = false,
            LedgerEntries = [new() { LedgerName = "Buyer", Amount = -100 }, new() { LedgerName = "Sales", Amount = 100 }],
            RawXml = """
                <VOUCHER><PERSISTEDVIEW>Accounting Voucher View</PERSISTEDVIEW><NARRATION>Original note</NARRATION>
                  <ALLLEDGERENTRIES.LIST><LEDGERNAME>Buyer</LEDGERNAME><AMOUNT>-100</AMOUNT><ISPARTYLEDGER>Yes</ISPARTYLEDGER></ALLLEDGERENTRIES.LIST>
                  <ALLLEDGERENTRIES.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>100</AMOUNT></ALLLEDGERENTRIES.LIST>
                </VOUCHER>
                """
        };
        var row = LiveFinancialVerification.Normalize(voucher, header, name => name);
        var invoice = row.GetProperty("invoice");
        Assert.True(invoice.GetProperty("source_observed").GetBoolean());
        Assert.Equal("Accounting Voucher View", invoice.GetProperty("entry_mode").GetString());
        Assert.Equal("Original note", invoice.GetProperty("narration").GetString());
        Assert.Equal(0, invoice.GetProperty("item_lines").GetArrayLength());
        Assert.Equal("Sales", invoice.GetProperty("ledger_lines")[1].GetProperty("ledger").GetString());
        Assert.Equal("100", invoice.GetProperty("ledger_lines")[1].GetProperty("amount").GetString());
    }

    [Fact]
    public void ItemAllocationsIdentifyTheSameLedgerWithoutDiscardingTaxOrRounding()
    {
        var node = XElement.Parse("""
            <VOUCHER><VCHENTRYMODE>Item Invoice</VCHENTRYMODE>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><AMOUNT>25</AMOUNT>
                <ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>25</AMOUNT></ACCOUNTINGALLOCATIONS.LIST>
              </ALLINVENTORYENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><AMOUNT>50</AMOUNT>
                <ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>50</AMOUNT></ACCOUNTINGALLOCATIONS.LIST>
              </ALLINVENTORYENTRIES.LIST>
              <ALLLEDGERENTRIES.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>75</AMOUNT></ALLLEDGERENTRIES.LIST>
              <ALLLEDGERENTRIES.LIST><LEDGERNAME>IGST</LEDGERNAME><AMOUNT>3.75</AMOUNT></ALLLEDGERENTRIES.LIST>
              <ALLLEDGERENTRIES.LIST><LEDGERNAME>Rounding</LEDGERNAME><AMOUNT>0.25</AMOUNT></ALLLEDGERENTRIES.LIST>
            </VOUCHER>
            """);
        var document = JsonSerializer.SerializeToElement(LedgerVoucherSync.ReadInvoice(node));
        Assert.Equal(new[] { "25", "50" }, document.GetProperty("item_lines").EnumerateArray()
            .Select(item => item.GetProperty("source_amount").GetString()));
        Assert.Equal(new[] { true, false, false }, document.GetProperty("ledger_lines").EnumerateArray()
            .Select(row => row.GetProperty("represented_by_items").GetBoolean()));
        Assert.True(LedgerVoucherSync.HasOriginalDetails(node));
        node.Elements("ALLINVENTORYENTRIES.LIST").Remove();
        Assert.False(LedgerVoucherSync.HasOriginalDetails(node));
    }

    [Fact]
    public void DeliveryTypeClassificationFollowsTheNativeParent()
    {
        var nonPosting = LiveFinancialVerification.NonPostingDeliveryTypes([
            new() { Name = "Delivery Challan", NativeParent = "Delivery Challan" },
            new() { Name = "Local Delivery", NativeParent = "Delivery Challan" },
            new() { Name = "Sales", NativeParent = "Sales" },
            new() { Name = "Delivery Invoice", NativeParent = "Sales" },
            new() { Name = "Unknown Delivery", NativeParent = "Missing type" },
        ]);
        Assert.Equal(new[] { "Delivery Challan", "Local Delivery" }, nonPosting.Order());
    }

    [Fact]
    public void SameRevisionDetailCanEnrichAnAlreadyVerifiedNonPostingVoucher()
    {
        var day = new DateTime(2026, 12, 12);
        var header = new VoucherCensusRow(new(3, "native-id"), 12, day, false, false, "Delivery Note");
        var voucher = new Voucher
        {
            ExternalId = "native-id", Date = day, AlterId = 3, VoucherType = "Delivery Note", IsOptional = false,
            RawXml = "<VOUCHER><INVENTORYENTRIESOUT.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME></INVENTORYENTRIESOUT.LIST></VOUCHER>"
        };
        Assert.Throws<InvalidDataException>(() => LiveFinancialVerification.Normalize(voucher, header, name => name));
        var restored = LiveFinancialVerification.Normalize(voucher, header, name => name, retainNonPosting: true);
        RoutineFinancialSync.VerifyVoucher(restored, voucher, name => name, retainNonPosting: true);
        Assert.Equal("NON_ACCOUNTING", restored.GetProperty("accounting_effect").GetString());
        Assert.Empty(restored.GetProperty("postings").EnumerateArray());
        Assert.Single(restored.GetProperty("invoice").GetProperty("item_lines").EnumerateArray());
    }

    [Theory]
    [InlineData(-100, false, true)]
    [InlineData(-99, false, false)]
    [InlineData(-100, true, false)]
    public void FreshReadMustMatchTheIndependentlyAttestedMovement(int debit, bool optional, bool matches)
    {
        var date = new DateTime(2026, 12, 11);
        var row = JsonSerializer.SerializeToElement(new
        {
            voucher_guid = "native-id", alter_id = 20, voucher_date = "2026-12-11",
            voucher_type = "Sales", voucher_number = "1", reference_number = "", party_ledger_guid = "Buyer",
            state = "REGULAR", accounting_effect = "POSTED",
            postings = new[] {
                new { ledger_guid = "Buyer", amount = "-100.00", is_deemed_positive = true },
                new { ledger_guid = "Sales", amount = "100.00", is_deemed_positive = false }
            }
        });
        var voucher = new Voucher
        {
            Date = date, ExternalId = "native-id", AlterId = 20, PartyLedgerName = "Buyer",
            VoucherType = "Sales", VoucherNumber = "1", IsOptional = optional,
            LedgerEntries = [
                new() { LedgerName = "Buyer", Amount = debit, IsDeemedPositive = true },
                new() { LedgerName = "Sales", Amount = -debit }
            ]
        };
        if (matches)
            RoutineFinancialSync.VerifyVoucher(row, voucher, ledger => ledger);
        else
            Assert.Throws<InvalidDataException>(() => RoutineFinancialSync.VerifyVoucher(row, voucher, ledger => ledger));
    }
}

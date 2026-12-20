using System.Globalization;
using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Xml.Linq;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Logging;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;
using Xunit.Abstractions;

namespace StockFlowTallyAgent.Tests;

public sealed class OptionalInvoiceRecoveryTests(ITestOutputHelper output)
{
    [Fact]
    public async Task LiveSetupBuildsTheOptionalItemInvoiceWithoutLegacyStockDeductionConsent()
    {
        using var fixture = await Fixture.Create();
        var snapshot = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        snapshot["execution_setup_check"] = 45;
        snapshot["operation_profile"] = 45;
        snapshot["expected_stock_effect"] = "NONE";
        snapshot["stock_allocation"] = JsonNode.Parse("""{"godown":"Test Depot","batch":"Test Batch","tracking":"Not Applicable"}""");
        snapshot["installed_gst_item_invoice"] = JsonNode.Parse("""{"godown":"Test Depot","batch":"Test Batch","tracking":"Not Applicable","bill_wise":false,"recurring_opt_in":true}""");
        snapshot["approval_facts"]!["stock_effect_authorization"] = JsonNode.Parse("""{"id":45,"authority":"OPTIONAL_LIVE_SETUP"}""");
        var scope = fixture.Backend.Claim.Scope with { ProviderWindow = Guid.NewGuid().ToString() };
        var settings = new ConnectionSettings { CompanyName = "Example & Sons", TallyCompanyIdentifier = scope.CompanyGuid };
        OutboundInvoice Parse(OptionalInvoiceScope current) => TallyInvoiceSyncService.ApprovedRehearsalInvoice(
            JsonSerializer.SerializeToElement(snapshot), current, settings);
        var invoice = Parse(scope);
        Assert.False(invoice.TallyStockDeductionAllowed);
        Assert.True(invoice.TallyOptionalStockVerified);
        var builder = new TallySalesVoucherXmlBuilder();
        Assert.Contains("<ISOPTIONAL>Yes</ISOPTIONAL>", builder.BuildOptionalCreate(invoice, settings.CompanyName));
        Assert.Throws<InvalidOperationException>(() =>
            builder.BuildOptionalCreate(Parse(scope with { ProviderWindow = null }), settings.CompanyName));
        snapshot["operation_profile"] = 46;
        Assert.Throws<InvalidOperationException>(() => builder.BuildOptionalCreate(Parse(scope), settings.CompanyName));
    }

    [Fact]
    public async Task RoutineOptionalImpactRequiresExactStockAndLedgerBalanceObservations()
    {
        var company = Guid.NewGuid();
        var first = $"{company:D}-00000049";
        var second = $"{company:D}-00000050";
        var item = $"{company:D}-00000051";
        var approved = JsonSerializer.SerializeToElement(new
        {
            operation_profile = 1,
            grouped_lines = new[] { new { verified_tally_stock_identity = item, tally_stock_item_name = "Item" } },
            approval_facts = new { ledgers = new[] { new { guid = first, name = "Party" }, new { guid = second, name = "Sales" } } }
        });
        var party = new XElement("LEDGER", new XAttribute("NAME", "Party"), new XElement("GUID", first),
            new XElement("OPENINGBALANCE", "-10"), new XElement("CLOSINGBALANCE"));
        var sales = new XElement("LEDGER", new XAttribute("NAME", "Sales"), new XElement("GUID", second),
            new XElement("OPENINGBALANCE", "0"), new XElement("CLOSINGBALANCE", "5"));
        var stock = new XElement("STOCKITEM", new XAttribute("NAME", "Item"), new XElement("GUID", item),
            new XElement("CLOSINGBALANCE", "42 Nos"));
        Task<string> Read() => XmlTallyDataSource.ReadOptionalImpactAsync(new OutboundInvoice { TallyCompanyName = "Fixture" },
            approved, company, (request, _) =>
            {
                var isStock = request.Contains("StockFlowInvoiceClosing", StringComparison.Ordinal);
                Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", request);
                Assert.Contains($"$GUID = &quot;{(isStock ? item : first)}&quot;", request);
                return Task.FromResult(new XDocument(new XElement("RESPONSE", new XElement("COLLECTION",
                    isStock ? new[] { stock } : new[] { sales, party }))));
            }, default);

        var before = await Read();
        Assert.Equal(before, await Read());
        sales.SetElementValue("CLOSINGBALANCE", "6");
        Assert.NotEqual(before, await Read());
        party.Element("CLOSINGBALANCE")!.Remove();
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
    }

    [Fact]
    public async Task InstalledOptionalPreflightChecksTheFrozenLocationBeforeAnyCreate()
    {
        var company = Guid.NewGuid();
        var identity = $"{company:D}-00000049";
        var invoice = new OutboundInvoice { TallyCompanyName = "Fixture", InvoiceRepresentation = "INVENTORY",
            Godown = "Test Depot", BatchName = "Test Batch", TrackingNumber = "Not Applicable" };
        var allocation = JsonSerializer.SerializeToElement(new { godown = invoice.Godown, batch = invoice.BatchName,
            tracking = invoice.TrackingNumber, godown_identity = identity });
        var location = new XElement("GODOWN", new XAttribute("NAME", invoice.Godown), new XElement("GUID", identity));
        var reads = 0;
        Task Check() => XmlTallyDataSource.VerifyOptionalStockLocationAsync(invoice, allocation, company, (request, _) =>
        {
            reads++;
            Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", request);
            Assert.Contains($"$GUID = &quot;{identity}&quot;", request);
            return Task.FromResult(new XDocument(new XElement("RESPONSE", new XElement("COLLECTION", location))));
        }, default);
        await Check();
        location.SetElementValue("GUID", $"{company:D}-00000050");
        await Assert.ThrowsAsync<InvalidOperationException>(Check);
        invoice.TrackingNumber = "Unapproved tracking";
        await Assert.ThrowsAsync<InvalidOperationException>(Check);
        Assert.Equal(2, reads);
    }

    [Fact]
    public async Task StockAllocationMatchesTheFrozenWireFields()
    {
        using var fixture = await Fixture.Create();
        var snapshot = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        snapshot["stock_allocation"] = JsonNode.Parse("""{"godown":"Test Depot","batch":"Test Batch","tracking":"Not Applicable"}""");
        OutboundInvoice Parse() => TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = snapshot, sync_intent = "OPTIONAL" }))!;
        var invoice = Parse();
        Assert.Equal(("Test Depot", "Test Batch", "Not Applicable"), (invoice.Godown, invoice.BatchName, invoice.TrackingNumber));
        snapshot["installed_gst_item_invoice"] = JsonNode.Parse("""{"godown":"Different Depot","batch":"Test Batch","tracking":"Not Applicable","bill_wise":true}""");
        Assert.Throws<InvalidOperationException>(() => Parse());
    }

    [Fact]
    public void InstalledItemLedgerProjectionRequiresTheExactAggregateWithoutCountingItTwice()
    {
        var expected = XElement.Parse("""
            <VOUCHER>
              <LEDGERENTRIES.LIST><LEDGERNAME>Party</LEDGERNAME><AMOUNT>-2100.00</AMOUNT><ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE><ISPARTYLEDGER>Yes</ISPARTYLEDGER></LEDGERENTRIES.LIST>
              <LEDGERENTRIES.LIST><LEDGERNAME>Tax</LEDGERNAME><AMOUNT>100.00</AMOUNT><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE></LEDGERENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>1100.00</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST>
              <ALLINVENTORYENTRIES.LIST><ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>900.00</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST>
            </VOUCHER>
            """);
        var actual = new XElement(expected);
        actual.Add(expected.Elements("LEDGERENTRIES.LIST")
            .Select(row => new XElement("ALLLEDGERENTRIES.LIST", row.Nodes())));
        var aggregate = new XElement("ALLLEDGERENTRIES.LIST", new XElement("LEDGERNAME", "Sales"),
            new XElement("ISDEEMEDPOSITIVE", "No"), new XElement("AMOUNT", "2000.00"));
        actual.Add(aggregate);
        XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected);
        aggregate.SetElementValue("AMOUNT", "1999.99");
        Assert.Throws<InvalidOperationException>(() => XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected));
        aggregate.SetElementValue("AMOUNT", "2000.00");
        actual.Add(new XElement(aggregate));
        Assert.Throws<InvalidOperationException>(() => XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected));
        actual.Elements("ALLLEDGERENTRIES.LIST").Last().Remove();

        var providerBill = XElement.Parse("""
            <BILLALLOCATIONS.LIST><NAME/><BILLCREDITPERIOD/><BILLTYPE>On Account</BILLTYPE>
              <TDSDEDUCTEEISSPECIALRATE>No</TDSDEDUCTEEISSPECIALRATE><TDSDEDUCTEESPECIALRATE>0</TDSDEDUCTEESPECIALRATE>
              <AMOUNT>-2100.00</AMOUNT>
            </BILLALLOCATIONS.LIST>
            """);
        var party = actual.Elements("LEDGERENTRIES.LIST").First();
        var mirror = actual.Elements("ALLLEDGERENTRIES.LIST").First();
        void SetBill()
        {
            actual.Descendants("BILLALLOCATIONS.LIST").Remove();
            party.Add(new XElement(providerBill));
            mirror.Add(new XElement(providerBill));
        }
        SetBill();
        Assert.Throws<InvalidOperationException>(() => XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected));
        Assert.Equal("-2100.00", XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowProviderOnAccount: true));
        mirror.Element("BILLALLOCATIONS.LIST")!.SetElementValue("BILLCREDITPERIOD", "30 Days");
        Assert.Throws<InvalidOperationException>(() =>
            XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowProviderOnAccount: true));
        providerBill.SetElementValue("AMOUNT", "-1000");
        SetBill();
        Assert.Throws<InvalidOperationException>(() =>
            XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowProviderOnAccount: true));
        providerBill.SetElementValue("AMOUNT", "-2100");
        providerBill.SetElementValue("NAME", "Accountant reference");
        providerBill.SetElementValue("BILLTYPE", "Agst Ref");
        SetBill();
        Assert.Throws<InvalidOperationException>(() =>
            XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowProviderOnAccount: true));
        Assert.Throws<InvalidOperationException>(() =>
            XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowAccountantNewRefs: true));
        providerBill.SetElementValue("BILLTYPE", "New Ref");
        providerBill.SetElementValue("BILLCREDITPERIOD", "30 Days");
        SetBill();
        Assert.Null(XmlTallyDataSource.VerifyInstalledItemLedgers(actual, expected, allowAccountantNewRefs: true));
    }

    [Theory]
    [InlineData("0.50", "No")]
    [InlineData("-0.35", "Yes")]
    public async Task OptionalReadbackRequiresTheExactRoundOffLedgerAmountAndSign(string amount, string deemedPositive)
    {
        using var fixture = await Fixture.Create();
        var company = Guid.Parse(fixture.Backend.Claim.Scope.CompanyGuid);
        var snapshot = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        var roundOff = decimal.Parse(amount, CultureInfo.InvariantCulture);
        var roundOffIdentity = $"{company:D}-00000064";
        const string roundOffLedger = "Net rounding & adjustment";
        snapshot["accounting_config"]!["voucher_class"] = "Configured class";
        snapshot["tax_allocations"]![0]!["amount"] = (425m - roundOff).ToString("0.00", CultureInfo.InvariantCulture);
        snapshot["tax"] = (850m - roundOff).ToString("0.00", CultureInfo.InvariantCulture);
        snapshot["round_off"] = new JsonObject { ["ledger"] = roundOffLedger, ["amount"] = amount };
        snapshot["bill_wise"] = true;
        snapshot["bill_allocation_policy"] = "TALLY";
        snapshot["bill_allocations"] = new JsonArray();
        snapshot["approval_facts"]!["ledgers"]!.AsArray().Add(new JsonObject { ["name"] = roundOffLedger, ["guid"] = roundOffIdentity });
        var approved = JsonSerializer.SerializeToElement(snapshot);
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = approved, sync_intent = "OPTIONAL" }))!;
        invoice.TallyStockDeductionAllowed = true;
        var xml = new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, invoice.TallyCompanyName);
        var voucher = XDocument.Parse(xml).Descendants("VOUCHER").Single();
        voucher.Remove();
        var adjustment = voucher.Elements("LEDGERENTRIES.LIST").Single(row => row.Element("LEDGERNAME")!.Value == roundOffLedger);
        Assert.Equal(amount, adjustment.Element("AMOUNT")!.Value);
        Assert.Equal(deemedPositive, adjustment.Element("ISDEEMEDPOSITIVE")!.Value);
        Assert.Null(adjustment.Element("ISPARTYLEDGER"));
        Assert.Empty(voucher.Descendants("VOUCHERNUMBER"));
        Assert.Empty(voucher.Descendants("BILLALLOCATIONS.LIST"));
        var net = voucher.Descendants("LEDGERENTRIES.LIST").Concat(voucher.Descendants("ACCOUNTINGALLOCATIONS.LIST"))
            .Sum(row => decimal.Parse(row.Element("AMOUNT")!.Value, CultureInfo.InvariantCulture));
        Assert.Equal(0m, net);

        adjustment.Add(new XElement("LEDGERGUID", roundOffIdentity));
        foreach (var (entry, line) in voucher.Elements("ALLINVENTORYENTRIES.LIST").Zip(approved.GetProperty("grouped_lines").EnumerateArray()))
            entry.Add(new XElement("STOCKITEMGUID", line.GetProperty("verified_tally_stock_identity").GetString()),
                new XElement("GSTRATE", line.GetProperty("gst_rate").GetString()));
        var party = approved.GetProperty("approval_facts").GetProperty("ledger_guid").GetString();
        voucher.Add(new XElement("MASTERID", 73), new XElement("GUID", $"{company:D}-00000049"), new XElement("VOUCHERNUMBER", "10"),
            new XElement("ISDELETED", "No"), new XElement("ISCANCELLED", "No"), new XElement("PARTYLEDGERGUID", party));
        var response = new XDocument(new XElement("ENVELOPE", new XElement("HEADER", new XElement("STATUS", 1)),
            new XElement("BODY", new XElement("DATA", new XElement("COLLECTION", voucher)))));
        Task<OptionalInvoiceReadback> Read() => XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice,
            approved, xml, company, 73, (_, _) => Task.FromResult(response), default, native: true);
        var readback = await Read();
        Assert.Equal("10", readback.VoucherNumber);
        Assert.True(readback.Optional);
        Assert.Equal(amount, readback.Accounting.GetProperty("round_off").GetProperty("amount").GetString());
        Assert.Equal(roundOffLedger, readback.Accounting.GetProperty("round_off").GetProperty("ledger").GetString());

        adjustment.SetElementValue("AMOUNT", "0.01");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        adjustment.SetElementValue("AMOUNT", amount);
        adjustment.SetElementValue("ISDEEMEDPOSITIVE", deemedPositive == "No" ? "Yes" : "No");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        adjustment.SetElementValue("ISDEEMEDPOSITIVE", deemedPositive);
        adjustment.SetElementValue("LEDGERGUID", $"{company:D}-00000065");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        adjustment.SetElementValue("LEDGERGUID", roundOffIdentity);
        var duplicate = new XElement(adjustment);
        voucher.Add(duplicate);
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        duplicate.Remove();
        adjustment.Remove();
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
    }

    [Fact]
    public async Task VerifiedAccountingUsesLedgerOnlyImpactAndRejectsStockInNativeReadback()
    {
        using var fixture = await Fixture.Create(accounting: true);
        var company = Guid.Parse(fixture.Backend.Claim.Scope.CompanyGuid);
        var snapshot = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        snapshot["operation_profile"] = 5;
        snapshot["installed_gst_accounting_invoice"] = new JsonObject { ["recurring_opt_in"] = true, ["bill_wise"] = true };
        snapshot["bill_wise"] = true;
        snapshot["bill_allocation_policy"] = "TALLY";
        snapshot["bill_allocations"] = new JsonArray();
        snapshot["stock_allocation"] = new JsonObject();
        var approved = JsonSerializer.SerializeToElement(snapshot);
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = approved, sync_intent = "OPTIONAL" }))!;
        XElement[] ledgers = approved.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray().Select(row =>
            new XElement("LEDGER", new XElement("NAME", row.GetProperty("name").GetString()),
                new XElement("GUID", row.GetProperty("guid").GetString()),
                new XElement("OPENINGBALANCE", "0.00"), new XElement("CLOSINGBALANCE", "0.00"))).ToArray();
        XDocument Capture(params object[] rows) => new(new XElement("ENVELOPE", new XElement("HEADER", new XElement("STATUS", 1)),
            new XElement("BODY", new XElement("DATA", new XElement("COLLECTION", rows)))));
        var partyLedger = ledgers.Single(row => row.Element("NAME")!.Value == invoice.LedgerName);
        partyLedger.Add(new XElement("COUNTRYNAME", "India"), new XElement("LEDGSTREGDETAILS.LIST",
            new XElement("APPLICABLEFROM", invoice.InvoiceDate.Replace("-", "")),
            new XElement("GSTREGISTRATIONTYPE", invoice.GstRegistrationType), new XElement("GSTIN", invoice.CustomerGstin),
            new XElement("STATE", invoice.PlaceOfSupply)));
        var salesLedger = ledgers.Single(row => row.Element("NAME")!.Value == invoice.SalesLedger);
        salesLedger.Add(new XElement("AFFECTSSTOCK", "No"));
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, (request, _) =>
        {
            Assert.DoesNotContain("STOCKITEM", request, StringComparison.OrdinalIgnoreCase);
            if (!request.Contains("StockFlowLedgers", StringComparison.Ordinal)) return Task.FromResult(Capture());
            Assert.Contains(MasterCaptureSync.RecordIdentity(salesLedger.Element("GUID")!.Value, company), request);
            return Task.FromResult(Capture(partyLedger, salesLedger));
        }, default, native: true, reuseSetup: true);

        var impact = await XmlTallyDataSource.ReadOptionalImpactAsync(invoice, approved, company, (request, _) =>
        {
            Assert.Contains("StockFlowOptionalLedgerBalances", request);
            Assert.DoesNotContain("STOCKITEM", request, StringComparison.OrdinalIgnoreCase);
            return Task.FromResult(Capture(ledgers));
        }, default);
        using var impactJson = JsonDocument.Parse(impact);
        Assert.Equal(JsonValueKind.Null, impactJson.RootElement.GetProperty("stock").ValueKind);
        Assert.Equal(ledgers.Length, impactJson.RootElement.GetProperty("balances").GetArrayLength());

        var xml = new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, invoice.TallyCompanyName);
        var voucher = XDocument.Parse(xml).Descendants("VOUCHER").Single();
        voucher.Remove();
        Assert.Empty(voucher.Descendants("BILLALLOCATIONS.LIST"));
        var party = voucher.Elements("LEDGERENTRIES.LIST").Single(row => row.Element("ISPARTYLEDGER")?.Value == "Yes");
        party.Add(new XElement("BILLALLOCATIONS.LIST", new XElement("NAME", ""), new XElement("BILLTYPE", "On Account"),
            new XElement("AMOUNT", party.Element("AMOUNT")!.Value)));
        var postings = voucher.Elements("LEDGERENTRIES.LIST").ToArray();
        voucher.Add(postings.Select(row => new XElement("ALLLEDGERENTRIES.LIST", row.Nodes())));
        voucher.Add(new XElement("MASTERID", 73), new XElement("GUID", $"{company:D}-00000049"), new XElement("VOUCHERNUMBER", "10"),
            new XElement("ISDELETED", "No"), new XElement("ISCANCELLED", "No"),
            new XElement("PARTYLEDGERGUID", approved.GetProperty("approval_facts").GetProperty("ledger_guid").GetString()));
        var response = Capture(voucher);
        Task<OptionalInvoiceReadback> Read() => XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice, approved, xml,
            company, 73, (_, _) => Task.FromResult(response), default, native: true);
        Assert.Equal("-17850.00", (await Read()).ProviderOnAccountAmount);
        voucher.Add(new XElement("ALLINVENTORYENTRIES.LIST", new XElement("STOCKITEMNAME", "Unapproved inventory")));
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
    }

    [Fact]
    public async Task NativeReceiptAndReadbackProveOneOptionalSalesVoucherAndExactAllocations()
    {
        using var fixture = await Fixture.Create(accounting: true);
        var company = Guid.Parse(fixture.Backend.Claim.Scope.CompanyGuid);
        var noTax = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        noTax["invoice_tax_mode"] = "NO_GST_TEST";
        noTax["tax_allocations"] = new JsonArray();
        noTax["tax"] = "0.00";
        noTax["total"] = fixture.Snapshot.GetProperty("subtotal").GetString();
        var snapshot = JsonSerializer.SerializeToElement(noTax);
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = snapshot, sync_intent = "OPTIONAL" }))!;
        var xml = new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, invoice.TallyCompanyName);
        var import = XDocument.Parse("<RESPONSE><CREATED>1</CREATED><ALTERED>0</ALTERED><DELETED>0</DELETED>"
            + "<LASTVCHID>73</LASTVCHID><LASTMID>0</LASTMID><COMBINED>0</COMBINED><IGNORED>0</IGNORED>"
            + "<ERRORS>0</ERRORS><CANCELLED>0</CANCELLED><EXCEPTIONS>0</EXCEPTIONS></RESPONSE>");
        var receipt = await XmlTallyDataSource.RehearseOptionalImportAsync(invoice, xml, company,
            (_, _) => Task.FromResult(import), default, native: true);
        Assert.Equal(73, receipt.MasterId);
        Assert.Equal(company.ToString("D"), receipt.CompanyGuid);
        import.Root!.SetElementValue("CANCELLED", "1");
        await Assert.ThrowsAsync<InvalidOperationException>(() => XmlTallyDataSource.RehearseOptionalImportAsync(invoice, xml, company,
            (_, _) => Task.FromResult(import), default, native: true));

        var voucher = XDocument.Parse(xml).Descendants("VOUCHER").Single();
        voucher.Remove();
        var identity = $"{company:D}-00000049";
        var party = fixture.Snapshot.GetProperty("approval_facts").GetProperty("ledger_guid").GetString();
        voucher.Add(new XElement("MASTERID", 73), new XElement("GUID", identity), new XElement("VOUCHERNUMBER", "10"),
            new XElement("ISDELETED", "No"), new XElement("ISCANCELLED", "No"), new XElement("PARTYLEDGERGUID", party));
        voucher.Element("VCHENTRYMODE")!.Remove();
        var response = new XDocument(new XElement("ENVELOPE", new XElement("HEADER", new XElement("STATUS", 1)),
            new XElement("BODY", new XElement("DATA", new XElement("COLLECTION", voucher)))));
        Task<OptionalInvoiceReadback> Read() => XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice,
            snapshot, xml, company, 73, (request, _) =>
            {
                Assert.Contains("$MasterID = 73", request);
                Assert.DoesNotContain("SVFROMDATE", request);
                Assert.DoesNotContain("SVTODATE", request);
                return Task.FromResult(response);
            }, default, native: true);
        Assert.Equal(identity, (await Read()).VoucherGuid);
        var date = voucher.Element("DATE")!.Value;
        voucher.SetElementValue("DATE", "20000101");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        voucher.SetElementValue("DATE", date);
        var bill = voucher.Descendants("BILLALLOCATIONS.LIST").Single();
        bill.SetElementValue("BILLTYPE", "Agst Ref");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        bill.SetElementValue("BILLTYPE", "New Ref");

        var entries = voucher.Elements("LEDGERENTRIES.LIST").ToArray();
        var mirror = entries.Select(row => new XElement("ALLLEDGERENTRIES.LIST", row.Attributes(), row.Nodes())).ToArray();
        voucher.Add(mirror);
        Assert.Equal(identity, (await Read()).VoucherGuid);
        mirror[0].SetElementValue("AMOUNT", "-0.01");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        mirror[0].SetElementValue("AMOUNT", entries[0].Element("AMOUNT")!.Value);
        var extraEntry = new XElement(entries[0]);
        var extraMirror = new XElement(mirror[0]);
        voucher.Add(extraEntry, extraMirror);
        await Assert.ThrowsAsync<InvalidOperationException>(Read);
        extraEntry.Remove();
        extraMirror.Remove();

        voucher.SetElementValue("GUID", $"{Guid.NewGuid():D}-00000049");
        await Assert.ThrowsAsync<InvalidOperationException>(Read);

        voucher.SetElementValue("GUID", identity);
        var ledgers = snapshot.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray()
            .Select(row => new XElement("LEDGER", new XElement("NAME", row.GetProperty("name").GetString()),
                new XElement("GUID", row.GetProperty("guid").GetString()))).ToArray();
        var ledgerGuids = ledgers.Select(row => row.Element("GUID")!.Value).ToArray();
        var reads = 0;
        Task<OptionalInvoiceReadback?> Observe() => XmlTallyDataSource.ObserveInstalledRegularizationAsync(invoice,
            snapshot, xml, company, 73, identity, (request, _) =>
            {
                reads++;
                Assert.Contains("<TALLYREQUEST>Export</TALLYREQUEST>", request);
                if (request.Contains("StockFlowRegularInvoiceLedgers"))
                {
                    Assert.All(ledgerGuids, guid => Assert.Contains($"$GUID = &quot;{guid}&quot;", request));
                    return Task.FromResult(new XDocument(new XElement("RESPONSE", new XElement("COLLECTION", ledgers))));
                }
                Assert.Contains("$MasterID = 73", request);
                return Task.FromResult(response);
            }, default);
        Assert.Null(await Observe());
        Assert.Equal(1, reads);
        voucher.SetElementValue("ISOPTIONAL", "No");
        voucher.SetElementValue("VOUCHERNUMBER", "REG-73");
        var regular = Assert.IsType<OptionalInvoiceReadback>(await Observe());
        Assert.False(regular.Optional);
        Assert.Equal("REG-73", regular.VoucherNumber);
        Assert.Equal(4, reads);
        ledgers[0].SetElementValue("GUID", Guid.NewGuid().ToString("D"));
        await Assert.ThrowsAsync<InvalidOperationException>(Observe);
    }

    [Fact]
    public async Task ActualBackendContractRoundTrip()
    {
        var input = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7B_CLAIM_PATH");
        var result = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7B_REPORT_PATH");
        var provider = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7C_PROVIDER_PATH");
        var claim = input is null ? null : JsonSerializer.Deserialize<OptionalInvoiceClaim>(
            await File.ReadAllTextAsync(input), TallyInvoiceSyncService.RehearsalJson);
        using var fixture = await Fixture.Create(claim);
        Assert.True(await fixture.Worker().ProcessNextAsync());
        var report = Assert.Single(fixture.Backend.Reports);
        Assert.Equal("OPTIONAL_PENDING", report.GetProperty("status").GetString());
        Assert.Equal(1, fixture.CreateRequests);
        Assert.Equal(fixture.MasterId, report.GetProperty("receipt").GetProperty("master_id").GetInt32());
        var accounting = report.GetProperty("readback").GetProperty("accounting");
        var lines = fixture.Snapshot.GetProperty("grouped_lines").EnumerateArray().ToArray();
        Assert.Equal(claim is null ? "17850.00" : fixture.Snapshot.GetProperty("total").GetString(),
            accounting.GetProperty("total").GetString());
        Assert.Equal(claim is null ? 50 : lines.Sum(line => line.GetProperty("quantity_pieces").GetInt32()),
            accounting.GetProperty("lines").EnumerateArray().Sum(line => line.GetProperty("quantity_pieces").GetInt32()));
        var xml = fixture.Request!;
        Assert.Equal("Create", xml.Attribute("ACTION")?.Value);
        Assert.Equal("Yes", xml.Element("ISOPTIONAL")?.Value);
        Assert.Equal(fixture.Snapshot.GetProperty("accounting_config").GetProperty("voucher_type").GetString(),
            xml.Attribute("VCHTYPE")?.Value);
        Assert.Null(xml.Element("VOUCHERNUMBER"));
        Assert.Equal(fixture.Snapshot.GetProperty("external_reference").GetString(), xml.Element("REFERENCE")?.Value);
        if (fixture.Snapshot.GetProperty("invoice_representation").GetString() == "INVENTORY")
        {
            Assert.Equal(lines.Select(line => $"{line.GetProperty("quantity_pieces").GetInt32()} pcs"), xml.Elements("ALLINVENTORYENTRIES.LIST")
                .Select(line => line.Element("BILLEDQTY")!.Value));
            Assert.Equal(lines.Select(line => $"{line.GetProperty("rate").GetString()}/pcs"), xml.Elements("ALLINVENTORYENTRIES.LIST")
                .Select(line => line.Element("RATE")!.Value));
        }
        else
            Assert.Empty(xml.Elements("ALLINVENTORYENTRIES.LIST"));
        Assert.Null(fixture.Open());
        if (result is not null) await File.WriteAllTextAsync(result, report.GetRawText());
        if (provider is not null) await File.WriteAllTextAsync(provider, xml.ToString());
    }

    [Fact]
    public async Task ActualBackendObservationRoundTrip()
    {
        var input = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7C_TICKET_PATH");
        var result = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7C_OBSERVATION_PATH");
        var provider = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE7C_PROVIDER_PATH");
        using var issued = input is null ? null : JsonDocument.Parse(await File.ReadAllTextAsync(input));
        var claim = issued?.RootElement.Deserialize<OptionalInvoiceClaim>(TallyInvoiceSyncService.RehearsalJson);
        using var fixture = await Fixture.Create(claim);
        if (provider is null) Assert.True(await fixture.Worker().ProcessNextAsync());
        else fixture.RestoreProvider(XElement.Parse(await File.ReadAllTextAsync(provider)));
        var packet = issued?.RootElement ?? fixture.ObservationTicket();
        var writesBefore = fixture.CreateRequests;
        var requestsBefore = fixture.ObservationRequests;
        var reports = new Dictionary<string, JsonElement>();
        foreach (var scenario in new[] { "optional", "regular", "wrong_amount", "missing", "duplicate" })
        {
            fixture.Observed = scenario;
            reports[scenario] = await fixture.Worker().ObserveOptionalInvoiceAsync(packet);
        }
        Assert.Equal(writesBefore, fixture.CreateRequests);
        Assert.Equal(5, fixture.ObservationRequests - requestsBefore);
        if (claim?.Scope.Operation == "RECOVER_OPTIONAL_SALES") Assert.Equal(5, fixture.ScopedObservationRequests);
        Assert.Empty(fixture.UnexpectedOperations);
        Assert.Null(fixture.Open());
        Assert.False(reports["regular"].GetProperty("capture").GetProperty("candidates")[0].GetProperty("optional").GetBoolean());
        if (result is not null) await File.WriteAllTextAsync(result, JsonSerializer.Serialize(new {
            reports, additional_create_requests = fixture.CreateRequests - writesBefore,
            alter_requests = fixture.UnexpectedOperations.Count(action => action.Equals("Alter", StringComparison.OrdinalIgnoreCase)),
            delete_requests = fixture.UnexpectedOperations.Count(action => action.Equals("Delete", StringComparison.OrdinalIgnoreCase)),
            export_requests = fixture.ObservationRequests - requestsBefore,
            scoped_recovery_exports = fixture.ScopedObservationRequests,
        }));
    }

    [Fact]
    public async Task ReplacementInstallationCanOnlyExportTheOriginalVoucher()
    {
        using var original = await Fixture.Create(accounting: true);
        Assert.True(await original.Worker().ProcessNextAsync());
        var claim = original.Backend.Claim;
        var current = claim with { Scope = claim.Scope with { InstallationId = Guid.NewGuid().ToString(), Operation = "RECOVER_OPTIONAL_SALES" } };
        using var replacement = await Fixture.Create(current);
        replacement.RestoreProvider(original.Request!);
        var ticket = replacement.ObservationTicket(recovery: true);
        await Assert.ThrowsAsync<InvalidOperationException>(() => original.Worker().ObserveOptionalInvoiceAsync(ticket));
        var capture = await replacement.Worker().ObserveOptionalInvoiceAsync(ticket);
        Assert.Equal("RECOVER_OPTIONAL_SALES", capture.GetProperty("scope").GetProperty("operation").GetString());
        Assert.Equal(1, replacement.ScopedObservationRequests);
        replacement.Observed = "duplicate_number";
        await Assert.ThrowsAsync<InvalidOperationException>(() => replacement.Worker().ObserveOptionalInvoiceAsync(ticket));
        Assert.Equal(0, replacement.CreateRequests);
        Assert.Empty(replacement.UnexpectedOperations);
        Assert.Null(replacement.Open());
    }

    [Theory]
    [InlineData("wrong_date", "invoice_date")]
    [InlineData("wrong_type", "voucher_type")]
    [InlineData("wrong_party", "ledger_guid")]
    [InlineData("wrong_classification", "party_classification")]
    [InlineData("wrong_group", "party_classification")]
    [InlineData("wrong_item", "lines")]
    [InlineData("wrong_quantity", "lines")]
    [InlineData("wrong_rate", "lines")]
    [InlineData("wrong_unit", "lines")]
    [InlineData("wrong_hsn", "lines")]
    [InlineData("wrong_gst", "lines")]
    [InlineData("wrong_sales", "sales_ledger")]
    [InlineData("wrong_tax", "tax_allocations")]
    [InlineData("wrong_tax_rate", "tax_allocations")]
    [InlineData("wrong_discount", "discount")]
    [InlineData("wrong_rounding", "rounding")]
    [InlineData("wrong_amount", "total")]
    [InlineData("wrong_mode", "representation")]
    [InlineData("missing_amount", "total")]
    public async Task ReadOnlyObservationRetainsMaterialChangedAccounting(string scenario, string field)
    {
        using var fixture = await Fixture.Create();
        Assert.True(await fixture.Worker().ProcessNextAsync());
        fixture.Observed = "regular";
        var ticket = fixture.ObservationTicket();
        var original = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture")
            .GetProperty("candidates")[0].GetProperty("accounting");
        fixture.Observed = scenario;
        var changed = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture")
            .GetProperty("candidates")[0];
        Assert.False(changed.GetProperty("optional").GetBoolean());
        Assert.NotEqual(original.GetProperty(field).GetRawText(), changed.GetProperty("accounting").GetProperty(field).GetRawText());
        Assert.Equal(1, fixture.CreateRequests);
        Assert.Empty(fixture.UnexpectedOperations);
    }

    [Fact]
    public async Task ReadOnlyObservationPreservesMissingPostingsAndSameReferenceCandidates()
    {
        using var fixture = await Fixture.Create();
        Assert.True(await fixture.Worker().ProcessNextAsync());
        var ticket = fixture.ObservationTicket();
        fixture.Observed = "missing_postings";
        var missing = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture")
            .GetProperty("candidates")[0].GetProperty("accounting");
        Assert.True(missing.GetProperty("posting_rows_unverified").GetBoolean());
        Assert.Empty(missing.GetProperty("tax_allocations").EnumerateArray());
        fixture.Observed = "duplicate_reference";
        var candidates = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture")
            .GetProperty("candidates").EnumerateArray().ToArray();
        Assert.Equal(2, candidates.Length);
        Assert.NotEqual(candidates[0].GetProperty("voucher_guid").GetString(), candidates[1].GetProperty("voucher_guid").GetString());
        Assert.Equal(JsonValueKind.Null, candidates[1].GetProperty("accounting").ValueKind);
        Assert.Equal(1, fixture.CreateRequests);
        Assert.Empty(fixture.UnexpectedOperations);
    }

    [Theory]
    [InlineData("normalized", "MOCK-REGULAR-89")]
    [InlineData("same_number", "MOCK-52")]
    [InlineData("missing_number", "")]
    [InlineData("duplicate_number", "MOCK-REGULAR-89")]
    public async Task VoucherNumberAndFormattingDoNotDefineIdentity(string scenario, string number)
    {
        using var fixture = await Fixture.Create();
        Assert.True(await fixture.Worker().ProcessNextAsync());
        var ticket = fixture.ObservationTicket();
        fixture.Observed = "regular";
        var original = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture").GetProperty("candidates")[0];
        fixture.Observed = scenario;
        var observed = (await fixture.Worker().ObserveOptionalInvoiceAsync(ticket)).GetProperty("capture").GetProperty("candidates");
        var row = Assert.Single(observed.EnumerateArray());
        Assert.Equal(Guid.Parse(original.GetProperty("voucher_guid").GetString()!), Guid.Parse(row.GetProperty("voucher_guid").GetString()!));
        Assert.Equal(number, row.GetProperty("voucher_number").GetString());
        Assert.Equal(original.GetProperty("accounting").GetRawText(), row.GetProperty("accounting").GetRawText());
        Assert.Equal(1, fixture.CreateRequests);
    }

    [Fact]
    public async Task AccountingRepresentationKeepsTheGroupsButReadbackHasNoInventoryAndOneSalesAllocation()
    {
        using var fixture = await Fixture.Create(accounting: true);
        Assert.True(await fixture.Worker().ProcessNextAsync());
        var report = Assert.Single(fixture.Backend.Reports);
        Assert.Equal("OPTIONAL_PENDING", report.GetProperty("status").GetString());
        Assert.Empty(fixture.Request!.Elements("ALLINVENTORYENTRIES.LIST"));
        Assert.Equal("Accounting Invoice", fixture.Request.Element("VCHENTRYMODE")?.Value);
        Assert.Equal("17000.00", fixture.Request.Elements("LEDGERENTRIES.LIST")
            .Single(row => row.Element("LEDGERNAME")?.Value == "Sales & Trade").Element("AMOUNT")?.Value);
        Assert.Equal(50, report.GetProperty("readback").GetProperty("accounting").GetProperty("lines")
            .EnumerateArray().Sum(line => line.GetProperty("quantity_pieces").GetInt32()));
    }

    [Fact]
    public async Task LedgerOnlyNoGstPreflightAcceptsMissingInventoryFlag()
    {
        using var fixture = await Fixture.Create(accounting: true);
        var company = Guid.Parse(fixture.Backend.Claim.Scope.CompanyGuid);
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = fixture.Snapshot, sync_intent = "OPTIONAL" }))!;
        invoice.InvoiceTaxMode = "NO_GST_TEST";
        async Task<XDocument> Exchange(string request, CancellationToken ct)
        {
            var result = await fixture.Exchange(request, ct);
            result.Descendants("ISINVENTORYVOUCHER").Remove();
            return result;
        }
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, fixture.Snapshot, company, Exchange, default);
        invoice.InvoiceTaxMode = "NORMAL_GST";
        await Assert.ThrowsAsync<InvalidOperationException>(() => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(
            invoice, fixture.Snapshot, company, Exchange, default));
    }

    [Fact]
    public async Task LedgerOnlyNoGstPreflightDoesNotReadUnmappedStock()
    {
        using var fixture = await Fixture.Create(accounting: true);
        var company = Guid.Parse(fixture.Backend.Claim.Scope.CompanyGuid);
        var approved = JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        foreach (var line in approved["grouped_lines"]!.AsArray())
            line!["verified_tally_stock_identity"] = "";
        var payload = JsonSerializer.SerializeToElement(approved);
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = payload, sync_intent = "OPTIONAL" }))!;
        invoice.InvoiceTaxMode = "NO_GST_TEST";
        async Task<XDocument> Exchange(string request, CancellationToken ct)
        {
            Assert.DoesNotContain("<TYPE>StockItem</TYPE>", request, StringComparison.OrdinalIgnoreCase);
            return await fixture.Exchange(request, ct);
        }
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, payload, company, Exchange, default);
    }

    [Theory]
    [InlineData("stockflow-invoice-903", true)]
    [InlineData("stockflow-invoice-1", false)]
    [InlineData("SFABCDEFGHIJKLMNOP", true)]
    [InlineData("SFABCDEFGHIJKLMNO1", false)]
    [InlineData("SFABCDEFGHIJKLMNO\"", false)]
    public void InvoiceReferenceAcceptsTheFrozenLegacyOrGeneratedFormat(string reference, bool valid)
    {
        Assert.Equal(valid, XmlTallyDataSource.IsApprovedInvoiceReference(reference, 903));
    }

    [Theory]
    [InlineData(false, false, false)]
    [InlineData(true, false, true)]
    [InlineData(false, true, false)]
    [InlineData(true, true, false)]
    public async Task FrozenInvoiceBillWiseChoiceControlsTheXml(bool billWise, bool tallyOwned, bool expectsBillReference)
    {
        using var fixture = await Fixture.Create();
        var snapshot = System.Text.Json.Nodes.JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        snapshot["bill_wise"] = billWise;
        snapshot.Remove("installed_gst_item_invoice");
        if (tallyOwned)
        {
            snapshot["bill_allocation_policy"] = "TALLY";
            snapshot["bill_allocations"] = new System.Text.Json.Nodes.JsonArray();
        }
        var invoice = TallyBackendClient.ParseOutboundInvoice(JsonSerializer.SerializeToElement(new
            { invoice_snapshot = snapshot, sync_intent = "OPTIONAL" }))!;
        invoice.TallyStockDeductionAllowed = true;
        var xml = new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, invoice.TallyCompanyName);
        var voucher = XDocument.Parse(xml).Descendants("VOUCHER").Single();
        Assert.Equal(expectsBillReference, voucher.Descendants("BILLALLOCATIONS.LIST").Any());
        Assert.Equal(invoice.ExternalReference, voucher.Element("REFERENCE")?.Value);
    }

    [Fact]
    public async Task ConflictingBillWiseEvidenceStopsBeforeXmlGeneration()
    {
        using var fixture = await Fixture.Create();
        var snapshot = System.Text.Json.Nodes.JsonNode.Parse(fixture.Snapshot.GetRawText())!.AsObject();
        snapshot["bill_wise"] = false;
        snapshot["installed_gst_item_invoice"] = System.Text.Json.Nodes.JsonNode.Parse("""{"bill_wise": true}""");
        Assert.Throws<InvalidOperationException>(() => TallyBackendClient.ParseOutboundInvoice(
            JsonSerializer.SerializeToElement(new { invoice_snapshot = snapshot, sync_intent = "OPTIONAL" })));
    }

    [Fact]
    public async Task InstalledPartyPreflightChecksGstAndOnlyRequiresCreditTermsForLegacyAllocations()
    {
        var company = Guid.NewGuid();
        var party = $"{company:D}-0000001a";
        const string gstin = "33ABCDE1234F1Z5";
        var invoice = new OutboundInvoice {
            LedgerName = "Test Customer", PartyBillWise = false, InvoiceDate = "2026-12-08",
            CustomerGstin = gstin, GstRegistrationType = "Regular", PlaceOfSupply = "Tamil Nadu",
            ExternalReference = "stockflow-invoice-903",
        };
        var profile = new { recurring_opt_in = true, source_epoch = "epoch-1" };
        var approved = JsonSerializer.SerializeToElement(new {
            invoice_id = 903,
            installed_gst_item_invoice = profile,
            approval_facts = new {
                installed_gst_item_invoice = profile, ledger_guid = party,
                ledgers = new[] { new { name = invoice.LedgerName, guid = party } },
            },
        });
        var response = XDocument.Parse($"""
            <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>
            <LEDGER NAME="Test Customer"><GUID>{party}</GUID><COUNTRYOFRESIDENCE>India</COUNTRYOFRESIDENCE><ISBILLWISEON>Yes</ISBILLWISEON>
            <LEDGSTREGDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM><GSTIN>{gstin}</GSTIN>
            <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE><PLACEOFSUPPLY>Tamil Nadu</PLACEOFSUPPLY>
            </LEDGSTREGDETAILS.LIST></LEDGER></COLLECTION></DATA></BODY></ENVELOPE>
            """);
        Task<XDocument> Exchange(string _, CancellationToken ct) => Task.FromResult(response);
        var review = await Assert.ThrowsAsync<OptionalBillReferenceRequiredException>(
            () => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, Exchange, default, native: true));
        Assert.Equal(party, review.Proof.PartyIdentity);
        Assert.True(review.Proof.BillWise);
        Assert.Equal("epoch-1", review.Proof.SourceEpoch);
        Assert.Matches("^[a-f0-9]{64}$", review.Proof.ProviderSha256);
        var terms = new XElement("BILLCREDITPERIOD", "30 Days");
        response.Descendants("LEDGER").Single().Add(terms);
        var credit = await Assert.ThrowsAsync<InvalidOperationException>(
            () => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, Exchange, default, native: true));
        Assert.Contains("verified due-date support", credit.Message);
        invoice.TallyManagesBillAllocations = true;
        Task<XDocument> ManagedExchange(string request, CancellationToken ct)
        {
            if (request.Contains("StockFlowLedgers", StringComparison.Ordinal))
            {
                Assert.DoesNotContain("BillCreditPeriod", request, StringComparison.Ordinal);
                Assert.DoesNotContain("IsBillWiseOn", request, StringComparison.Ordinal);
                return Task.FromResult(response);
            }
            Assert.Contains(invoice.ExternalReference, request, StringComparison.Ordinal);
            return Task.FromResult(XDocument.Parse("<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION/></DATA></BODY></ENVELOPE>"));
        }
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, ManagedExchange, default,
            native: true, reuseSetup: true);
        var conflictingState = new XElement("STATE", "Kerala");
        response.Descendants("LEDGSTREGDETAILS.LIST").Single().Add(conflictingState);
        var conflict = await Assert.ThrowsAsync<InvalidOperationException>(
            () => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, Exchange, default, native: true));
        Assert.Contains("GST registration differs", conflict.Message);
        invoice.PartyLocation = new("India", "Kerala");
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, ManagedExchange, default,
            native: true, reuseSetup: true);
        conflictingState.Remove();
        response.Descendants("LEDGER").Single().Add(new XElement("LEDSTATENAME", "Kerala"));
        await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, ManagedExchange, default,
            native: true, reuseSetup: true);
        response.Descendants("LEDSTATENAME").Single().Value = "Maharashtra";
        await Assert.ThrowsAsync<InvalidOperationException>(() => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(
            invoice, approved, company, ManagedExchange, default, native: true, reuseSetup: true));
        response.Descendants("LEDSTATENAME").Single().Value = "Kerala";
        response.Descendants("PLACEOFSUPPLY").Single().Value = "Kerala";
        await Assert.ThrowsAsync<InvalidOperationException>(
            () => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, Exchange, default, native: true));
    }

    [Fact]
    public async Task ReusedSetupReducesRequestsAcrossThreeOptionalInvoiceRoundTrips()
    {
        var company = Guid.NewGuid();
        var elapsed = new long[2, 3];
        var counts = new int[2, 3];
        foreach (var reuse in new[] { false, true })
        {
            var mode = reuse ? 1 : 0;
            for (var customer = 1; customer <= 3; customer++)
            {
                var phase = 0;
                var watch = Stopwatch.StartNew();
                var party = $"{company:D}-{customer:x8}";
                var sales = $"{company:D}-00001001";
                var type = $"{company:D}-00001002";
                var item = $"{company:D}-00001003";
                var depot = $"{company:D}-00001004";
                var invoice = new OutboundInvoice { TallyCompanyName = "Fixture", LedgerName = $"Customer {customer}",
                    VoucherType = "Sales", ExternalReference = $"stockflow-invoice-{customer}", InvoiceDate = "2026-12-12",
                    InvoiceRepresentation = "INVENTORY", CustomerGstin = "32ABCDE1234F1Z5", GstRegistrationType = "Regular",
                    PlaceOfSupply = "Kerala", Godown = "Main", BatchName = "Primary Batch", TrackingNumber = "Not Applicable",
                    PartyBillWise = false, VoucherMode = "INVENTORY", SyncIntent = "OPTIONAL", SalesLedger = "Sales",
                    TallyOptionalStockVerified = true, Total = 105, Lines = [new() { QuantityPieces = 1, Rate = 100,
                        Amount = 100, Unit = "Nos", Hsn = "62052000", StockItemName = "Shirt", SalesLedger = "Sales" }],
                    TaxAllocations = [new() { Ledger = "CGST", Rate = 2.5m, Amount = 2.5m }, new() { Ledger = "SGST", Rate = 2.5m, Amount = 2.5m }] };
                var allocation = new { godown = invoice.Godown, batch = invoice.BatchName, tracking = invoice.TrackingNumber,
                    godown_identity = depot, stock_identity = item, recurring_opt_in = true };
                var approved = JsonSerializer.SerializeToElement(new { invoice_id = customer, stock_allocation = allocation,
                    installed_gst_item_invoice = allocation, operation_profile = 1, subtotal = "100.00", tax = "5.00",
                    discount = "0.00", total = "105.00", tax_allocations = invoice.TaxAllocations.Select(tax => new
                        { ledger = tax.Ledger, amount = tax.Amount.ToString(CultureInfo.InvariantCulture), rate = "2.50" }),
                    approval_facts = new { ledger_guid = party,
                        ledgers = new[] { new { name = invoice.LedgerName, guid = party }, new { name = "Sales", guid = sales },
                            new { name = "CGST", guid = $"{company:D}-00001005" }, new { name = "SGST", guid = $"{company:D}-00001006" } },
                        voucher = new { guid = type, numbering_method = "Automatic", inventory = true } },
                    grouped_lines = new[] { new { tally_stock_item_name = "Shirt", verified_tally_stock_identity = item,
                        unit = "Nos", hsn = "62052000", cgst_rate = "2.5", sgst_rate = "2.5", igst_rate = "5",
                        cess_rate = "0", state_cess_rate = "0", quantity_pieces = 1, rate = "100.00", amount = "100.00",
                        gst_rate = "5.00", sales_ledger = "Sales" } } });
                XElement Master(string tag, string name, string id, params object[] fields) =>
                    new(tag, new XAttribute("NAME", name), new XElement("GUID", id), fields);
                var customerRow = Master("LEDGER", invoice.LedgerName, party, new XElement("ISBILLWISEON", "No"),
                    new XElement("COUNTRYNAME", "India"), new XElement("LEDGSTREGDETAILS.LIST",
                        new XElement("APPLICABLEFROM", "20260401"), new XElement("GSTREGISTRATIONTYPE", "Regular"),
                        new XElement("GSTIN", invoice.CustomerGstin), new XElement("PLACEOFSUPPLY", "Kerala")));
                var rates = new[] { ("CGST", "2.5"), ("SGST/UTGST", "2.5"), ("IGST", "5"), ("Cess", "0"), ("State Cess", "0") }
                    .Select(rate => new XElement("RATEDETAILS.LIST", new XElement("GSTRATEDUTYHEAD", rate.Item1),
                        new XElement("GSTRATE", rate.Item2), new XElement("GSTRATEPERUNIT", "0"),
                        new XElement("GSTRATEVALUATIONTYPE", rate.Item1 == "Cess" ? "Not Applicable" : "Based on Value")));
                XElement Hsn(string from, string code) => new("HSNDETAILS.LIST", new XElement("APPLICABLEFROM", from),
                    new XElement("SRCOFHSNDETAILS", "Specify Details Here"), new XElement("HSNCODE", code));
                var stock = Master("STOCKITEM", "Shirt", item, new XElement("BASEUNITS", "Nos"), new XElement("GSTHSNCODE", " Not Found"),
                    Hsn("20260401", "62052000"), Hsn("20261213", "62053000"),
                    new XElement("ISBATCHWISEON", "No"), new XElement("CLOSINGBALANCE", "100 Nos"),
                    new XElement("GSTDETAILS.LIST", new XElement("APPLICABLEFROM", "20260401"),
                        new XElement("SRCOFGSTDETAILS", "Specify Details Here"), new XElement("TAXABILITY", "Taxable"),
                        new XElement("STATEWISEDETAILS.LIST", new XElement("STATENAME", "Any"), rates)));
                var duplicate = false;
                var created = false;
                var ledgers = approved.GetProperty("approval_facts").GetProperty("ledgers").EnumerateArray()
                    .Select(row => row.GetProperty("guid").GetString() == party ? customerRow : Master("LEDGER", row.GetProperty("name").GetString()!,
                        row.GetProperty("guid").GetString()!)).ToArray();
                foreach (var ledger in ledgers) ledger.Add(new XElement("OPENINGBALANCE", "0"), new XElement("CLOSINGBALANCE", "0"));
                var xml = new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, invoice.TallyCompanyName);
                var readback = XDocument.Parse(xml).Descendants("VOUCHER").Single();
                readback.Add(new XElement("MASTERID", 73), new XElement("GUID", $"{company:D}-00000049"),
                    new XElement("VOUCHERNUMBER", "TEST-73"), new XElement("ISDELETED", "No"), new XElement("ISCANCELLED", "No"));
                readback.Element("ALLINVENTORYENTRIES.LIST")!.Add(rates);
                async Task CountRequests(int count, CancellationToken ct = default)
                {
                    for (var index = 0; index < count; index++) await Task.Delay(12, ct);
                    counts[mode, phase] += count;
                }
                async Task<XDocument> Exchange(string request, CancellationToken ct)
                {
                    var document = XDocument.Parse(request);
                    var requests = XmlTallyDataSource.RequiresInvoiceCompanyFence(document, reuse) ? 3 : 1;
                    await CountRequests(requests, ct);
                    if (request == xml)
                    {
                        Assert.False(created);
                        created = true;
                        return XDocument.Parse("<RESPONSE><CREATED>1</CREATED><ALTERED>0</ALTERED><DELETED>0</DELETED>"
                            + "<LASTVCHID>73</LASTVCHID><LASTMID>0</LASTMID><COMBINED>0</COMBINED><IGNORED>0</IGNORED>"
                            + "<ERRORS>0</ERRORS><CANCELLED>0</CANCELLED><EXCEPTIONS>0</EXCEPTIONS></RESPONSE>");
                    }
                    var name = document.Descendants("COLLECTION").Single().Attribute("NAME")!.Value;
                    if (name == "StockFlowInvoiceStock" || name == "StockFlowInvoiceClosing" && request.Contains("BASEUNITS", StringComparison.OrdinalIgnoreCase))
                        Assert.Contains("HSNDetails.LIST", request, StringComparison.OrdinalIgnoreCase);
                    XElement[] rows = name switch
                    {
                        "StockFlowInvoiceGodown" => [Master("GODOWN", "Main", depot)],
                        "StockFlowLedgers" => reuse ? [customerRow] : ledgers,
                        "StockFlowVoucherTypes" => [Master("VOUCHERTYPE", "Sales", type,
                            new XElement("NUMBERINGMETHOD", "Automatic"), new XElement("ISINVENTORYVOUCHER", "Yes"))],
                        "StockFlowInvoiceStock" or "StockFlowInvoiceClosing" or "StockFlowInvoiceStockIdentities" => [stock],
                        "StockFlowOptionalLedgerBalances" => ledgers,
                        "StockFlowVouchers" => duplicate ? [new XElement("VOUCHER")] : created ? [readback] : [],
                        _ => throw new InvalidOperationException(name),
                    };
                    return new XDocument(new XElement("RESPONSE", new XElement("COLLECTION", rows)));
                }
                Task Preflight() => XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company,
                    Exchange, default, native: true, reuseSetup: reuse);
                if (reuse) await CountRequests(1); // Initial sole-company check.
                await Preflight();
                var before = await XmlTallyDataSource.ReadOptionalImpactAsync(invoice, approved, company, Exchange, default,
                    checkItemSettings: reuse);
                elapsed[mode, phase++] += watch.ElapsedMilliseconds;
                watch.Restart();
                var receipt = await XmlTallyDataSource.RehearseOptionalImportAsync(invoice, xml, company, Exchange, default, native: true);
                elapsed[mode, phase++] += watch.ElapsedMilliseconds;
                watch.Restart();
                var confirmed = await XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice, approved, xml, company,
                    receipt.MasterId, Exchange, default, native: true, verifyIdentitiesWithImpact: reuse);
                Assert.Equal("TEST-73", confirmed.VoucherNumber);
                Assert.True(confirmed.Optional);
                Assert.Equal(before, await XmlTallyDataSource.ReadOptionalImpactAsync(invoice, approved, company, Exchange, default));
                if (reuse) await CountRequests(1); // Final exact-company check.
                elapsed[mode, phase] += watch.ElapsedMilliseconds;
                if (reuse && customer == 3)
                {
                    var measured = counts[mode, phase];
                    duplicate = true;
                    await Assert.ThrowsAsync<InvalidOperationException>(Preflight);
                    stock.Elements("HSNDETAILS.LIST").First().SetElementValue("HSNCODE", "62051000");
                    await Assert.ThrowsAsync<InvalidOperationException>(() => XmlTallyDataSource.ReadOptionalImpactAsync(
                        invoice, approved, company, Exchange, default, checkItemSettings: true));
                    counts[mode, phase] = measured;
                }
            }
        }
        Assert.Equal(new[] { 63, 9, 45, 15, 9, 12 }, counts.Cast<int>());
        for (var phase = 0; phase < 3; phase++)
            output.WriteLine($"Three customers, simulated 12 ms per request, phase {phase}: " +
                $"{counts[0, phase]} → {counts[1, phase]} requests, {elapsed[0, phase]} → {elapsed[1, phase]} ms.");
        Assert.True(XmlTallyDataSource.RequiresInvoiceCompanyFence(
            XDocument.Parse("<ENVELOPE><HEADER><TALLYREQUEST>Import</TALLYREQUEST></HEADER></ENVELOPE>"), bracketedExport: true));
    }

    [Theory]
    [InlineData("wrong_company", 0)]
    [InlineData("zero_company", 0)]
    [InlineData("missing_company", 0)]
    [InlineData("multiple_company", 0)]
    [InlineData("wrong_voucher_type", 0)]
    [InlineData("wrong_stock_unit", 0)]
    [InlineData("duplicate", 0)]
    [InlineData("empty_candidates", 0)]
    [InlineData("timeout_before_send", 0)]
    [InlineData("wrong_wire_digest", 0)]
    [InlineData("authority_revoked", 0)]
    [InlineData("no_stock_authorization", 0)]
    [InlineData("incompatible_allocation", 0)]
    [InlineData("wrong_amount", 0)]
    [InlineData("fractional_piece", 0)]
    [InlineData("rate_precision", 0)]
    [InlineData("rejected", 1)]
    [InlineData("duplicate_receipt", 1)]
    [InlineData("contradictory", 1)]
    [InlineData("partial_receipt", 1)]
    [InlineData("native_receipt", 1)]
    [InlineData("empty_receipt", 1)]
    [InlineData("malformed_receipt", 1)]
    [InlineData("lost_response", 1)]
    [InlineData("timeout", 1)]
    [InlineData("missing_readback", 1)]
    [InlineData("changed_company", 1)]
    [InlineData("wrong_master", 1)]
    [InlineData("zero_voucher_guid", 1)]
    [InlineData("wrong_party_guid", 1)]
    [InlineData("regular_readback", 1)]
    [InlineData("wrong_quantity", 1)]
    [InlineData("wrong_hsn", 1)]
    [InlineData("wrong_gst", 1)]
    [InlineData("wrong_tax", 1)]
    [InlineData("unexpected_sales_allocation", 1)]
    public async Task DiscrepancyStopsAndDoesNotAuthorizeAnotherCreate(string scenario, int expectedRequests)
    {
        using var fixture = await Fixture.Create(mode: scenario);
        Assert.True(await fixture.Worker().ProcessNextAsync());
        Assert.Equal(expectedRequests, fixture.CreateRequests);
        Assert.Equal("NEEDS_REVIEW", Assert.Single(fixture.Backend.Reports).GetProperty("status").GetString());
        Assert.False(await fixture.Worker().ProcessNextAsync());
        Assert.Equal(expectedRequests, fixture.CreateRequests);
        if (expectedRequests > 0)
            Assert.Equal(LedgerStage.Review, fixture.Open()!.Stage);
    }

    [Theory]
    [InlineData("REGULAR", false)]
    [InlineData("PAYMENT", false)]
    [InlineData("OPTIONAL_SALES", true)]
    public async Task InvalidOperationOrDigestFailsBeforeTheMockTransport(string operation, bool tamper)
    {
        using var fixture = await Fixture.Create();
        fixture.Backend.Claim = fixture.Backend.Claim with {
            Scope = fixture.Backend.Claim.Scope with { Operation = operation },
            ApprovedPayload = fixture.Backend.Claim.ApprovedPayload + (tamper ? " " : ""),
        };
        await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Worker().ProcessNextAsync());
        Assert.Equal(0, fixture.CreateRequests);
        Assert.Equal(0, fixture.ExchangeRequests);
    }

    [Fact]
    public async Task RestartEvidenceAcrossPersistedStagesAndLostAcknowledgment()
    {
        var results = new List<object>();
        foreach (var crash in new[] { LedgerStage.Claimed, LedgerStage.Preflight, LedgerStage.PossibleSend,
                     LedgerStage.Receipt, LedgerStage.Verified, LedgerStage.ReportPending, LedgerStage.Acknowledged })
        {
            using var fixture = await Fixture.Create();
            await Assert.ThrowsAsync<IOException>(() => fixture.Worker(stage => {
                if (stage == crash) throw new IOException("Simulated process loss after persistence.");
            }).ProcessNextAsync());
            var open = fixture.Open();
            Assert.Equal(crash == LedgerStage.Acknowledged ? (LedgerStage?)null : crash, open?.Stage);
            var sends = fixture.CreateRequests;
            var reports = fixture.Backend.Reports.Count;
            Assert.Equal(crash != LedgerStage.Acknowledged, await fixture.Worker().ProcessNextAsync());
            Assert.Equal(sends, fixture.CreateRequests);
            var verified = crash is LedgerStage.Verified or LedgerStage.ReportPending or LedgerStage.Acknowledged;
            Assert.Equal(verified ? "OPTIONAL_PENDING" : "NEEDS_REVIEW", Assert.Single(fixture.Backend.Reports).GetProperty("status").GetString());
            Assert.Equal(verified ? 1 : 0, fixture.Backend.Verifications);
            results.Add(new { event_name = crash.ToString(), persisted_stage = open?.Stage.ToString() ?? "Acknowledged",
                possible_send = open?.MayHaveSent ?? true, previous_create_requests = sends,
                additional_create_requests = fixture.CreateRequests - sends,
                additional_reports = fixture.Backend.Reports.Count - reports,
                committed_verifications = fixture.Backend.Verifications });
        }

        foreach (var loss in new[] { "ack_lost", "ack_persistence_failed", "expired_report" })
        {
            using var fixture = await Fixture.Create();
            fixture.Backend.LoseAck = loss == "ack_lost";
            fixture.Backend.RejectReports = loss == "expired_report";
            if (loss == "ack_persistence_failed")
            {
                fixture.Sql("CREATE TRIGGER fail_invoice_ack BEFORE UPDATE ON ledger_execution WHEN NEW.stage = 6 BEGIN SELECT RAISE(ABORT, 'synthetic ack failure'); END");
                await Assert.ThrowsAsync<SqliteException>(() => fixture.Worker().ProcessNextAsync());
                fixture.Sql("DROP TRIGGER fail_invoice_ack");
            }
            else Assert.True(await fixture.Worker().ProcessNextAsync());
            var pending = fixture.Open()!;
            Assert.Equal(LedgerStage.ReportPending, pending.Stage);
            Assert.NotNull(pending.InvoiceReceiptJson);
            var settings = await fixture.Repository().GetAsync();
            settings.InvoiceClaimsPaused = true;
            await fixture.Repository().SaveAsync(settings);
            Assert.True(await fixture.Worker().ProcessNextAsync());
            Assert.Equal(1, fixture.CreateRequests);
            Assert.Equal(1, fixture.Backend.Claims);
            Assert.Equal(2, fixture.Backend.Reports.Count);
            Assert.Equal(fixture.Backend.Reports[0].GetRawText(), fixture.Backend.Reports[1].GetRawText());
            Assert.Equal(loss == "expired_report" ? 0 : 1, fixture.Backend.Verifications);
            Assert.Equal(loss == "expired_report", fixture.Open() is not null);
            results.Add(new { event_name = loss, persisted_stage = pending.Stage.ToString(),
                possible_send = pending.MayHaveSent, additional_create_requests = fixture.CreateRequests - 1,
                report_submissions = fixture.Backend.Reports.Count, committed_verifications = fixture.Backend.Verifications,
                evidence_retained = fixture.Open() is not null });
        }
        output.WriteLine("PHASE7B_RECOVERY " + JsonSerializer.Serialize(results));
    }

    [Fact]
    public async Task InvoiceStockBaselineSurvivesRestartAndCannotBeReplaced()
    {
        using var fixture = await Fixture.Create();
        var repository = fixture.Repository();
        var settings = await repository.GetAsync();
        var key = SqliteSettingsRepository.InvoiceScope(settings.WithCommercialWorkspace(fixture.Backend.Claim.Scope.Workspace));
        var claimed = repository.StartAccountingAttempt(new LedgerAttempt(key, Guid.Empty,
            fixture.Backend.Claim.Scope.Workspace, 1, 1, 1, 1, 1, "original-digest", InvoiceScopeJson: "{}"))!;
        var preflight = repository.MoveLedgerAttempt(claimed, claimed with {
            Stage = LedgerStage.Preflight, InvoiceStockBefore = "7052.00 Nos",
        });
        var reopened = fixture.Repository();
        Assert.Equal("7052.00 Nos", reopened.OpenLedgerAttempt(key)!.InvoiceStockBefore);
        Assert.Throws<IOException>(() => reopened.MoveLedgerAttempt(preflight, preflight with {
            Stage = LedgerStage.PossibleSend, MayHaveSent = true, InvoiceStockBefore = "7042.00 Nos",
        }));
        Assert.Equal(LedgerStage.Preflight, reopened.OpenLedgerAttempt(key)!.Stage);
    }

    [Fact]
    public async Task FailedPossibleSendCommitPreventsCreateAndRetainsTheClaimForReview()
    {
        using var fixture = await Fixture.Create();
        fixture.Sql("CREATE TRIGGER fail_invoice_send BEFORE UPDATE ON ledger_execution WHEN NEW.stage = 2 BEGIN SELECT RAISE(ABORT, 'synthetic checkpoint failure'); END");
        await Assert.ThrowsAsync<SqliteException>(() => fixture.Worker().ProcessNextAsync());
        var pending = fixture.Open()!;
        Assert.Equal(LedgerStage.Preflight, pending.Stage);
        Assert.False(pending.MayHaveSent);
        fixture.Sql("DROP TRIGGER fail_invoice_send");
        Assert.True(await fixture.Worker().ProcessNextAsync());
        Assert.Equal(0, fixture.CreateRequests);
        Assert.Equal("NEEDS_REVIEW", Assert.Single(fixture.Backend.Reports).GetProperty("status").GetString());
        output.WriteLine("PHASE7B_CHECKPOINT " + JsonSerializer.Serialize(new {
            persisted_stage = pending.Stage.ToString(), possible_send = pending.MayHaveSent,
            additional_create_requests = fixture.CreateRequests, committed_verifications = fixture.Backend.Verifications,
        }));
    }

    [Fact]
    public async Task ClaimAcknowledgmentLossBeforeTheLocalRecordDoesNotPermitCreate()
    {
        using var fixture = await Fixture.Create();
        fixture.Backend.LoseClaimResponse = true;
        await Assert.ThrowsAsync<IOException>(() => fixture.Worker().ProcessNextAsync());
        Assert.Null(fixture.Open());
        Assert.False(await fixture.Worker().ProcessNextAsync());
        Assert.Equal(0, fixture.CreateRequests);
        Assert.Empty(fixture.Backend.Reports);
        output.WriteLine("PHASE7B_LOST_CLAIM " + JsonSerializer.Serialize(new {
            persisted_stage = "None", possible_send = false, additional_create_requests = fixture.CreateRequests,
            report_submissions = fixture.Backend.Reports.Count, committed_verifications = fixture.Backend.Verifications,
        }));
    }

    [Fact]
    public async Task SameNumericLedgerJobAndInvoiceJobPreserveTheirSeparateEncryptedEvidenceAndInstallation()
    {
        using var fixture = await Fixture.Create();
        var repository = fixture.Repository();
        var settings = (await repository.GetAsync()).WithCommercialWorkspace(fixture.Backend.Claim.Scope.Workspace);
        var ledgerScope = SqliteSettingsRepository.LedgerScope(settings);
        var ledger = repository.StartLedgerAttempt(ledgerScope, settings.CommercialWorkspace!,
            new LedgerSyncJobResult { JobId = fixture.Backend.Claim.Scope.JobId, BrandId = 7, ConnectionId = 8,
                WorkspaceRevision = 4, ClaimAttempt = 1, SnapshotDigest = new('a', 64) });
        Assert.NotNull(ledger);
        fixture.Backend.RejectReports = true;
        Assert.True(await fixture.Worker().ProcessNextAsync());
        var invoice = fixture.Open();
        Assert.NotNull(invoice);
        Assert.Equal(ledger!.JobId, invoice!.JobId);
        Assert.Equal(ledger.InstallationId, invoice.InstallationId);
        Assert.Equal(ledger, fixture.Repository().OpenLedgerAttempt(ledgerScope));
        Assert.Equal(invoice, fixture.Repository().OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings)));
        Assert.Equal(0L, fixture.Sql("SELECT COUNT(*) FROM ledger_execution WHERE evidence LIKE '%OPTIONAL_SALES%' OR evidence LIKE '%MOCK-52%'"));
        using (var gate = repository.TryEnterLedgerWorker())
        {
            Assert.NotNull(gate);
            Assert.False(await fixture.Worker().ProcessNextAsync());
        }
        Assert.False(await fixture.Worker(workspace: "7:dataset:9@5").ProcessNextAsync());
        Assert.Equal(invoice, fixture.Open());
        output.WriteLine("PHASE7B_ISOLATION " + JsonSerializer.Serialize(new {
            same_numeric_job_id = ledger.JobId, installation_preserved = ledger.InstallationId == invoice.InstallationId,
            protected_evidence_read_after_reopen = true, original_ledger_retained = true,
            competing_worker_blocked = true, old_workspace_preserved = true,
        }));
    }

    private sealed class Backend(OptionalInvoiceClaim claim) : IOptionalInvoiceRehearsalBackend
    {
        public OptionalInvoiceClaim Claim { get; set; } = claim;
        public int Claims { get; private set; }
        public bool LoseAck { get; set; }
        public bool LoseClaimResponse { get; set; }
        public bool RejectReports { get; set; }
        public bool RecheckAllowed { get; set; } = true;
        public List<JsonElement> Reports { get; } = [];
        public int Verifications { get; private set; }
        private string? _committed;

        public Task<OptionalInvoiceClaim?> ClaimAsync(ConnectionSettings settings, Guid installationId, CancellationToken ct)
        {
            if (settings.CommercialWorkspace != Claim.Scope.Workspace || Claims++ != 0)
                return Task.FromResult<OptionalInvoiceClaim?>(null);
            Assert.Equal(Claim.Scope.InstallationId, installationId.ToString("D"));
            if (LoseClaimResponse) throw new IOException("Mocked claim acknowledgment lost before persistence.");
            return Task.FromResult<OptionalInvoiceClaim?>(Claim);
        }

        public Task<bool> RecheckAsync(ConnectionSettings settings, OptionalInvoiceScope scope, CancellationToken ct) =>
            Task.FromResult(RecheckAllowed && scope == Claim.Scope);

        public Task<bool> ReportAsync(ConnectionSettings settings, JsonElement report, CancellationToken ct)
        {
            Assert.Equal(Claim.Scope, report.GetProperty("scope").Deserialize<OptionalInvoiceScope>(TallyInvoiceSyncService.RehearsalJson));
            Assert.Equal(Claim.Scope.ClaimAttempt, settings.ClaimAttempt);
            Assert.Equal(Claim.Scope.Workspace, settings.CommercialWorkspace);
            Reports.Add(report.Clone());
            if (RejectReports) return Task.FromResult(false);
            if (_committed is null && report.GetProperty("status").GetString() == "OPTIONAL_PENDING") Verifications++;
            if (_committed is not null) Assert.Equal(_committed, report.GetRawText());
            _committed = report.GetRawText();
            return Task.FromResult(!LoseAck || Reports.Count > 1);
        }

        public Task<InvoiceSyncJobResult> ClaimInvoiceJobAsync(ConnectionSettings settings, CancellationToken ct = default) =>
            throw new InvalidOperationException("The fixture has no ordinary backend route.");

        public Task<bool> ReportInvoiceJobAsync(ConnectionSettings settings, long jobId, string status,
            string? error = null, string? voucherIdentifier = null, string? tallyVoucherNumber = null,
            string? tallyVoucherDate = null, object? reconciliationDetails = null, CancellationToken ct = default,
            bool? isOptional = null, string? voucherState = null) =>
            throw new InvalidOperationException("The fixture has no ordinary backend route.");
    }

    private sealed class Fixture : IDisposable
    {
        private static readonly string Root = Path.Combine(Path.GetTempPath(), "StockFlowTallyInvoiceTests");
        private readonly string _directory = Path.Combine(Root, Guid.NewGuid().ToString("N"));
        private readonly string _mode;
        private string Database => Path.Combine(_directory, "agent.db");
        private FileLogger Logger => new(Path.Combine(_directory, "logs", "fixture.log"));
        private string Company => Snapshot.GetProperty("tally_company_name").GetString()!;
        private string CompanyGuid => Backend.Claim.Scope.CompanyGuid;
        private Guid VoucherGuid => new(SHA256.HashData(Encoding.UTF8.GetBytes(Backend.Claim.ApprovedPayload)).AsSpan(0, 16));
        public int MasterId => checked(71 + (int)Backend.Claim.Scope.InvoiceId);
        public Backend Backend { get; }
        public JsonElement Snapshot { get; }
        public XElement? Request { get; private set; }
        public int CreateRequests { get; private set; }
        public int ExchangeRequests { get; private set; }
        public int ObservationRequests { get; private set; }
        public int ScopedObservationRequests { get; private set; }
        public List<string> UnexpectedOperations { get; } = [];
        public string Observed { get; set; } = "regular";

        private Fixture(OptionalInvoiceClaim claim, string mode)
        {
            Backend = new Backend(claim) { RecheckAllowed = mode != "authority_revoked" };
            _mode = mode;
            using var payload = JsonDocument.Parse(claim.ApprovedPayload);
            Snapshot = payload.RootElement.Clone();
        }

        internal static async Task<Fixture> Create(OptionalInvoiceClaim? claim = null, string mode = "", bool accounting = false)
        {
            var fixture = new Fixture(claim ?? BuildClaim(mode, accounting), mode);
            var repository = fixture.Repository();
            await repository.SaveAsync(new ConnectionSettings {
                BackendUrl = "https://fixture.invalid", CompanyName = fixture.Company,
                TallyCompanyIdentifier = fixture.CompanyGuid, AgentIdentifier = fixture.Backend.Claim.Scope.ConnectorId,
                AuthToken = "synthetic-credential",
            });
            fixture.Sql($"INSERT INTO settings (key, value) VALUES ('ledger_installation_id', '{Guid.Parse(fixture.Backend.Claim.Scope.InstallationId):D}')");
            return fixture;
        }

        public SqliteSettingsRepository Repository() => new(Database, Logger);
        public TallyInvoiceSyncService Worker(Action<LedgerStage>? checkpoint = null, string? workspace = null) =>
            new(Backend, Repository(), Logger, workspace ?? Backend.Claim.Scope.Workspace, Exchange, checkpoint);
        public void RestoreProvider(XElement voucher) => Request = voucher;
        public JsonElement ObservationTicket(bool recovery = false)
        {
            var approval = Backend.Claim;
            var scope = JsonSerializer.SerializeToElement(approval.Scope with { Operation = recovery ? "RECOVER_OPTIONAL_SALES" : "OBSERVE_OPTIONAL_SALES" },
                TallyInvoiceSyncService.RehearsalJson).EnumerateObject().ToDictionary(field => field.Name, field => (object)field.Value);
            scope["voucher_guid"] = VoucherGuid;
            scope["master_id"] = MasterId;
            scope["observation_id"] = Guid.NewGuid();
            scope["issued_at"] = DateTimeOffset.UtcNow.AddSeconds(-1);
            scope["expires_at"] = DateTimeOffset.UtcNow.AddMinutes(2);
            if (recovery) scope["recovery_id"] = Guid.NewGuid();
            return JsonSerializer.SerializeToElement(new { scope, approved_payload = approval.ApprovedPayload });
        }
        public LedgerAttempt? Open() => Repository().OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(
            new ConnectionSettings { BackendUrl = "https://fixture.invalid", TallyCompanyIdentifier = CompanyGuid,
                AgentIdentifier = Backend.Claim.Scope.ConnectorId }.WithCommercialWorkspace(Backend.Claim.Scope.Workspace)));

        public object? Sql(string sql)
        {
            using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = Database }.ToString());
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = sql;
            return command.ExecuteScalar();
        }

        public Task<XDocument> Exchange(string xml, CancellationToken ct)
        {
            ExchangeRequests++;
            if (_mode == "timeout_before_send") throw new OperationCanceledException("Mocked preflight timeout.");
            var request = XDocument.Parse(xml);
            Assert.Equal(Company, request.Descendants("SVCURRENTCOMPANY").Single().Value);
            XDocument Response(params object[] contents)
            {
                var guide = _mode == "zero_company" ? Guid.Empty.ToString() : _mode == "wrong_company"
                    || (_mode == "changed_company" && CreateRequests == 1 && request.Descendants("VOUCHER").Any() == false)
                    ? Guid.NewGuid().ToString() : CompanyGuid;
                var company = new XElement("COMPANY", new XElement("NAME", Company), new XElement("GUID", guide));
                var omitCompany = _mode == "missing_company" || (_mode == "native_receipt" && request.Descendants("VOUCHER").Any());
                return new XDocument(new XElement("RESPONSE", omitCompany ? null : company,
                    _mode == "multiple_company" ? new XElement(company) : null, contents));
            }
            XDocument Rows(IEnumerable<XElement> rows) => Response(new XElement("COLLECTION", rows));
            var facts = Snapshot.GetProperty("approval_facts");
            var lines = Snapshot.GetProperty("grouped_lines").EnumerateArray().ToArray();
            var voucher = request.Descendants("VOUCHER").SingleOrDefault();
            if (voucher is not null)
            {
                if (voucher.Attribute("ACTION")?.Value != "Create") UnexpectedOperations.Add(voucher.Attribute("ACTION")?.Value ?? "unknown");
                CreateRequests++;
                Request = new XElement(voucher);
                if (_mode == "lost_response") throw new HttpRequestException("Mocked lost response.");
                if (_mode == "timeout") throw new OperationCanceledException("Mocked timeout.");
                if (_mode == "malformed_receipt") return Task.FromResult(XDocument.Parse("<RESPONSE"));
                return Task.FromResult(_mode == "empty_receipt" ? new XDocument(new XElement("RESPONSE")) : Response(
                    new XElement("CREATED", _mode is "rejected" or "duplicate_receipt" ? 0 : 1),
                    new XElement("ALTERED", _mode == "contradictory" ? 1 : 0), new XElement("DELETED", 0),
                    new XElement("ERRORS", _mode is "rejected" or "duplicate_receipt" ? 1 : 0),
                    new XElement("EXCEPTIONS", 0), _mode == "partial_receipt" ? null! : new XElement("LASTVCHID", MasterId)));
            }
            XElement Master(string element, JsonElement row) => new(element,
                new XElement("NAME", row.GetProperty("name").GetString()),
                new XElement("GUID", row.GetProperty("guid").GetString()));
            if (xml.Contains("StockFlowLedgers", StringComparison.Ordinal))
                return Task.FromResult(Rows(facts.GetProperty("ledgers").EnumerateArray().Select(row => Master("LEDGER", row))));
            if (xml.Contains("StockFlowVoucherTypes", StringComparison.Ordinal))
            {
                var type = facts.GetProperty("voucher");
                var row = Master("VOUCHERTYPE", type);
                row.Add(new XElement("NUMBERINGMETHOD", _mode == "wrong_voucher_type" ? "Manual" : type.GetProperty("numbering_method").GetString()),
                    new XElement("ISINVENTORYVOUCHER", type.GetProperty("inventory").GetBoolean() ? "Yes" : "No"));
                return Task.FromResult(Rows([row]));
            }
            if (xml.Contains("StockFlowStockItems", StringComparison.Ordinal))
                return Task.FromResult(Rows(lines.DistinctBy(line => line.GetProperty("verified_tally_stock_identity").GetString())
                    .Select(line => new XElement("STOCKITEM",
                        new XElement("NAME", line.GetProperty("tally_stock_item_name").GetString()),
                        new XElement("GUID", line.GetProperty("verified_tally_stock_identity").GetString()),
                        new XElement("BASEUNITS", _mode == "wrong_stock_unit" ? "kg" : line.GetProperty("unit").GetString()),
                        new XElement("GSTHSNCODE", line.GetProperty("hsn").GetString())))));
            Assert.Contains("StockFlowVouchers", xml);
            if (xml.Contains("IsDeleted", StringComparison.Ordinal))
            {
                ObservationRequests++;
                Assert.Equal("Export", request.Descendants("TALLYREQUEST").Single().Value);
                if (request.Descendants("FILTER").Any())
                {
                    var formula = request.Descendants("SYSTEM").Single().Value;
                    Assert.Equal($"$MasterID = {MasterId} OR $GUID = \"{VoucherGuid:D}\" OR $Reference = \"{Snapshot.GetProperty("external_reference").GetString()}\"", formula);
                    ScopedObservationRequests++;
                }
                var data = Observed is "missing" or "partial" ? Array.Empty<XElement>() : ObservationRows(facts, lines);
                return Task.FromResult(Response(new XElement("CAPTURECOMPLETE", Observed == "partial" ? "No" : "Yes"),
                    new XElement("COLLECTION", data)));
            }
            if (CreateRequests == 0)
                return Task.FromResult(_mode == "empty_candidates" ? Response() : Rows(_mode == "duplicate"
                    ? [new XElement("VOUCHER", new XElement("REFERENCE", Snapshot.GetProperty("external_reference").GetString()))] : []));
            if (_mode == "missing_readback") return Task.FromResult(Rows([]));
            var posted = new XElement(Request!);
            posted.Add(new XElement("MASTERID", _mode == "wrong_master" ? MasterId + 1 : MasterId),
                new XElement("GUID", _mode == "zero_voucher_guid" ? Guid.Empty : VoucherGuid),
                new XElement("VOUCHERNUMBER", "MOCK-52"), new XElement("ISCANCELLED", "No"),
                new XElement("PARTYLEDGERGUID", _mode == "wrong_party_guid" ? Guid.NewGuid().ToString() :
                    facts.GetProperty("ledger_guid").GetString()));
            foreach (var pair in posted.Elements("ALLINVENTORYENTRIES.LIST").Zip(lines))
            {
                pair.First.Add(new XElement("STOCKITEMGUID", pair.Second.GetProperty("verified_tally_stock_identity").GetString()),
                    new XElement("GSTRATE", _mode == "wrong_gst" ? "18.00" : pair.Second.GetProperty("gst_rate").GetString()));
                if (_mode == "wrong_quantity") pair.First.SetElementValue("BILLEDQTY", "31 pcs");
                if (_mode == "wrong_hsn") pair.First.SetElementValue("GSTHSNNAME", "9999");
                if (_mode == "unexpected_sales_allocation")
                    pair.First.Element("ACCOUNTINGALLOCATIONS.LIST")!.SetElementValue("LEDGERNAME", "Wrong ledger");
            }
            if (_mode == "regular_readback") posted.SetElementValue("ISOPTIONAL", "No");
            if (_mode == "wrong_tax") posted.Elements("LEDGERENTRIES.LIST").Skip(1).First().SetElementValue("AMOUNT", "424.50");
            return Task.FromResult(Rows([posted]));
        }

        private XElement[] ObservationRows(JsonElement facts, JsonElement[] lines)
        {
            var posted = new XElement(Request!);
            posted.SetElementValue("ISOPTIONAL", Observed == "optional" ? "Yes" : "No");
            posted.Add(new XElement("MASTERID", MasterId), new XElement("ISCANCELLED", "No"), new XElement("ISDELETED", "No"),
                new XElement("GUID", VoucherGuid),
                new XElement("PARTYLEDGERGUID", facts.GetProperty("ledger_guid").GetString()),
                new XElement("VOUCHERTYPEGUID", facts.GetProperty("voucher").GetProperty("guid").GetString()),
                new XElement("ROUNDING", "0.00"));
            if (Observed != "missing_number") posted.Add(new XElement("VOUCHERNUMBER", Observed is "optional" or "same_number" ? "MOCK-52" : "MOCK-REGULAR-89"));
            foreach (var key in new[] { "subtotal", "tax", "total", "discount" })
                posted.Add(new XElement(key.ToUpperInvariant(), Snapshot.GetProperty(key).GetString()));
            foreach (var fact in facts.GetProperty("tax_and_party").EnumerateObject())
                posted.Add(new XElement(fact.Name.ToUpperInvariant(), fact.Value.ToString()));
            var party = facts.GetProperty("ledgers").EnumerateArray().Single(
                row => row.GetProperty("id").GetInt64() == facts.GetProperty("ledger_id").GetInt64());
            posted.Add(new XElement("PARTYGROUPGUID", party.GetProperty("group_guid").GetString()),
                new XElement("PARTYGROUPPATH", party.GetProperty("group_path").GetString()));
            foreach (var entry in posted.Descendants().Where(row => row.Name.LocalName is "LEDGERENTRIES.LIST" or "ACCOUNTINGALLOCATIONS.LIST"))
                entry.Add(new XElement("LEDGERGUID", facts.GetProperty("ledgers").EnumerateArray().Single(
                    row => row.GetProperty("name").GetString() == entry.Element("LEDGERNAME")!.Value).GetProperty("guid").GetString()));
            foreach (var tax in Snapshot.GetProperty("tax_allocations").EnumerateArray())
                posted.Elements("LEDGERENTRIES.LIST").Single(row => row.Element("LEDGERNAME")!.Value == tax.GetProperty("ledger").GetString())
                    .Add(new XElement("TAXRATE", tax.GetProperty("rate").GetString()));
            foreach (var pair in posted.Elements("ALLINVENTORYENTRIES.LIST").Zip(lines))
                pair.First.Add(new XElement("STOCKITEMGUID", pair.Second.GetProperty("verified_tally_stock_identity").GetString()),
                    new XElement("GSTRATE", pair.Second.GetProperty("gst_rate").GetString()));
            var stock = posted.Element("ALLINVENTORYENTRIES.LIST");
            switch (Observed)
            {
                case "normalized":
                    posted.SetElementValue("GUID", VoucherGuid.ToString("B").ToUpperInvariant());
                    stock!.SetElementValue("RATE", "330 / pcs");
                    stock.SetElementValue("ACTUALQTY", "30.000   pcs");
                    break;
                case "wrong_date": posted.SetElementValue("DATE", "20260701"); break;
                case "wrong_type": posted.SetElementValue("VOUCHERTYPENAME", "Different Sales"); break;
                case "wrong_party": posted.SetElementValue("PARTYLEDGERGUID", Guid.NewGuid()); break;
                case "wrong_classification": posted.SetElementValue("CUSTOMER_GST_REGISTRATION_TYPE", "COMPOSITION"); break;
                case "wrong_group": posted.SetElementValue("PARTYGROUPGUID", Guid.NewGuid()); break;
                case "wrong_item": stock!.SetElementValue("STOCKITEMGUID", Guid.NewGuid()); break;
                case "wrong_quantity": stock!.SetElementValue("BILLEDQTY", "31 pcs"); break;
                case "wrong_rate": stock!.SetElementValue("RATE", "331/pcs"); break;
                case "wrong_unit": stock!.SetElementValue("ACTUALQTY", "30 kg"); break;
                case "wrong_hsn": stock!.SetElementValue("GSTHSNNAME", "9999"); break;
                case "wrong_gst": stock!.SetElementValue("GSTRATE", "18"); break;
                case "wrong_sales": stock!.Element("ACCOUNTINGALLOCATIONS.LIST")!.SetElementValue("LEDGERNAME", "Wrong sales"); break;
                case "wrong_tax": posted.Elements("LEDGERENTRIES.LIST").Skip(1).First().SetElementValue("AMOUNT", "424.50"); break;
                case "wrong_tax_rate": posted.Descendants("TAXRATE").First().Value = "4"; break;
                case "wrong_discount": posted.SetElementValue("DISCOUNT", "1.00"); break;
                case "wrong_rounding": posted.SetElementValue("ROUNDING", "0.01"); break;
                case "wrong_amount": posted.SetElementValue("TOTAL", "17849.00"); break;
                case "wrong_mode": posted.SetElementValue("VCHENTRYMODE", "Accounting Invoice"); break;
                case "missing_amount": posted.Element("TOTAL")!.Remove(); break;
                case "missing_postings": posted.Elements("LEDGERENTRIES.LIST").Remove(); break;
                case "duplicate": return [posted, new XElement(posted)];
                case "duplicate_reference":
                    return [posted, new XElement("VOUCHER", new XElement("GUID", Guid.NewGuid()), new XElement("MASTERID", 90),
                        new XElement(posted.Element("REFERENCE")!), new XElement("VOUCHERNUMBER", "OTHER-90"))];
                case "duplicate_number":
                    return [posted, new XElement("VOUCHER", new XElement("GUID", Guid.NewGuid()), new XElement("MASTERID", 90),
                        new XElement("REFERENCE", "other-invoice"), new XElement("VOUCHERNUMBER", "MOCK-REGULAR-89"))];
            }
            return [posted];
        }

        private static OptionalInvoiceClaim BuildClaim(string mode, bool accounting)
        {
            const string company = "2a2664d0-e61a-466a-9404-bcb79fe8d5b1";
            const string stock = "a03d8707-344c-4e77-9dc4-4eb7bbf04919";
            const string party = "b2a7fc64-7dcd-4caf-a7f5-9d54d94993e3";
            var type = new { name = "Sales & configured", guid = Guid.NewGuid(), numbering_method = "Automatic", inventory = true };
            var amounts = new[] { (30, "330.00", "9900.00"), (15, "350.00", "5250.00"), (5, "370.00", "1850.00") };
            var entries = amounts.Select(item => new { tally_stock_item_name = "Shirts & Jerseys",
                verified_tally_stock_identity = stock, quantity_pieces = mode == "fractional_piece" ? item.Item1 + 0.5m : item.Item1,
                rate = mode == "rate_precision" ? "330.001" : item.Item2,
                amount = mode == "wrong_amount" ? "1.00" : item.Item3, hsn = "6105", unit = "pcs", gst_rate = "5.00",
                sales_ledger = mode == "incompatible_allocation" ? "Wrong allocation" : "" }).ToArray();
            var representation = accounting || mode == "incompatible_allocation" ? "ACCOUNTING" : "INVENTORY";
            var payload = JsonSerializer.Serialize(new {
                company_id = 7, dataset_id = 9, connection_id = 8, workspace_revision = 4, invoice_id = 2, dispatch_order_id = 3,
                operation = "OPTIONAL_SALES", sync_intent = "OPTIONAL", tally_company_name = "Example & Sons",
                tally_company_identifier = company, tally_company_guid = company, invoice_number = "INV-SYNTH",
                invoice_date = "2026-11-30", customer_name = "Buyer & Co", ledger_name = "Buyer & Co",
                external_reference = "stockflow-invoice-2", total = "17850.00", subtotal = "17000.00", tax = "850.00",
                discount = "0.00", invoice_representation = representation, grouped_lines = entries,
                accounting_config = new { voucher_type = type.name, sales_ledger = "Sales & Trade", accounting_voucher_verified = true },
                approval_facts = new { ledger_id = 1, ledger_guid = party, voucher = type,
                    tax_and_party = new { customer_gst_registration_type = "UNREGISTERED" },
                    stock_effect_authorization = mode == "no_stock_authorization" ? null : new { id = 12, risk_acknowledged = true },
                    ledgers = new[] { ("Buyer & Co", party), ("Sales & Trade", Guid.NewGuid().ToString()),
                        ("CGST", Guid.NewGuid().ToString()), ("SGST", Guid.NewGuid().ToString()) }
                        .Select((row, index) => new { id = index + 1, name = row.Item1, guid = row.Item2,
                            group_guid = Guid.NewGuid(), group_path = index == 0 ? "Sundry Debtors" : "Synthetic group" }) },
                tax_allocations = new[] { new { ledger = "CGST", rate = "2.50", amount = "425.00" },
                    new { ledger = "SGST", rate = "2.50", amount = "425.00" } },
            });
            if (mode == "wrong_wire_digest")
            {
                var parsed = JsonNode.Parse(payload)!.AsObject();
                parsed["wire_sha256"] = new string('0', 64);
                payload = parsed.ToJsonString();
            }
            var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(payload))).ToLowerInvariant();
            return new OptionalInvoiceClaim(new OptionalInvoiceScope(1, 2, 3, 7, 9, 8, 4, "7:dataset:9@4",
                Guid.NewGuid().ToString(), Guid.NewGuid().ToString(), company, digest, 1,
                DateTimeOffset.UtcNow.AddMinutes(15).ToString("O", CultureInfo.InvariantCulture), "OPTIONAL_SALES"), payload);
        }

        public void Dispose()
        {
            SqliteConnection.ClearAllPools();
            var verified = Path.GetFullPath(_directory);
            if (verified.StartsWith(Path.GetFullPath(Root) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)
                && Directory.Exists(verified))
                Directory.Delete(verified, recursive: true);
        }
    }
}

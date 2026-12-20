using System.Net;
using System.Text;
using System.Xml.Linq;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public class InvoiceSafetyTests
{
    [Fact]
    public void ExactVoucherExportReadsTheObjectAndIgnoresTallyStatistics()
    {
        var response = XDocument.Parse("""
            <ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY>
              <DESC><CMPINFO><VOUCHER>0</VOUCHER></CMPINFO></DESC>
              <DATA><TALLYMESSAGE><VOUCHER><MASTERID> 42</MASTERID><ISOPTIONAL>Yes</ISOPTIONAL></VOUCHER></TALLYMESSAGE></DATA>
            </BODY></ENVELOPE>
            """);

        var voucher = XmlTallyDataSource.ReadExactInvoiceObject(response, 42);

        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")?.Value);
        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadExactInvoiceObject(response, 43));
    }

    [Theory]
    [InlineData("0", "<DATA><TALLYMESSAGE><VOUCHER><MASTERID>42</MASTERID></VOUCHER></TALLYMESSAGE></DATA>")]
    [InlineData("1", "<DATA><COLLECTION><VOUCHER><MASTERID>42</MASTERID></VOUCHER></COLLECTION></DATA>")]
    [InlineData("1", "<DATA><TALLYMESSAGE><VOUCHER><MASTERID>42</MASTERID><MASTERID>42</MASTERID></VOUCHER></TALLYMESSAGE></DATA>")]
    [InlineData("1", "<DATA><TALLYMESSAGE><VOUCHER><MASTERID>42</MASTERID></VOUCHER><VOUCHER><MASTERID>43</MASTERID></VOUCHER></TALLYMESSAGE></DATA>")]
    [InlineData("1", "<DATA><TALLYMESSAGE><VOUCHER><MASTERID>42</MASTERID></VOUCHER></TALLYMESSAGE></DATA><VOUCHER><MASTERID>43</MASTERID></VOUCHER>")]
    public void ExactVoucherExportRejectsUnsuccessfulOrAmbiguousResponses(string status, string body)
    {
        var response = XDocument.Parse($"<ENVELOPE><HEADER><STATUS>{status}</STATUS></HEADER><BODY>{body}</BODY></ENVELOPE>");

        Assert.Throws<InvalidDataException>(() => XmlTallyDataSource.ReadExactInvoiceObject(response, 42));
    }

    [Theory]
    [InlineData("Ledger", "Stock Item", "0", true)]
    [InlineData("Stock Item", "Stock Item", "0", false)]
    [InlineData("Ledger", "Ledger", "0", false)]
    [InlineData("Ledger", "Stock Item", "2.5", false)]
    public void LedgerNilRatedReadbackRequiresEffectiveRateAndHsnSources(
        string gstSource, string hsnSource, string cgst, bool matches)
    {
        var line = System.Xml.Linq.XElement.Parse($"""
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Example shirt</STOCKITEMNAME><GSTOVRDNTAXABILITY>Nil Rated</GSTOVRDNTAXABILITY>
              <GSTOVRDNTYPEOFSUPPLY>Goods</GSTOVRDNTYPEOFSUPPLY><GSTSOURCETYPE>{gstSource}</GSTSOURCETYPE>
              <GSTLEDGERSOURCE>Example sales</GSTLEDGERSOURCE><HSNSOURCETYPE>{hsnSource}</HSNSOURCETYPE>
              <HSNITEMSOURCE>Example shirt</HSNITEMSOURCE><GSTHSNNAME>62052000</GSTHSNNAME>
              <GSTOVRDNSTOREDNATURE>System Inferred</GSTOVRDNSTOREDNATURE>
              <GSTRATEINFERAPPLICABILITY>As per Masters/Company</GSTRATEINFERAPPLICABILITY>
              <GSTHSNINFERAPPLICABILITY>As per Masters/Company</GSTHSNINFERAPPLICABILITY>
              <TEMPGSTCGSTRATE>{cgst}</TEMPGSTCGSTRATE><TEMPGSTSGSTRATE>0</TEMPGSTSGSTRATE><TEMPGSTIGSTRATE>0</TEMPGSTIGSTRATE>
              <TEMPGSTSTATECESSRATE>0</TEMPGSTSTATECESSRATE><TEMPGSTCESSRATE>0</TEMPGSTCESSRATE><TEMPGSTCESSQTYRATE>0</TEMPGSTCESSQTYRATE>
              <ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Example sales</LEDGERNAME></ACCOUNTINGALLOCATIONS.LIST>
            </ALLINVENTORYENTRIES.LIST>
            """);
        Assert.Equal(matches, XmlTallyDataSource.MatchesLedgerNilRate(line, "Example sales", "62052000"));
        Assert.False(XmlTallyDataSource.MatchesLedgerNilRate(line, "Wrong ledger", "62052000"));
        Assert.False(XmlTallyDataSource.MatchesLedgerNilRate(line, "Example sales", "62052001"));
    }

    public InvoiceSafetyTests() => XmlTallyDataSource.ResetTestEndpoints();
    private static OutboundInvoice Invoice(bool taxed = false)
    {
        var invoice = new OutboundInvoice { InvoiceNumber = "INV-1", InvoiceDate = "2026-11-03",
            ExternalReference = "stockflow-invoice-1", LedgerName = "Customer", CustomerGstin = "27AAPFU0939F1ZV",
            VoucherType = "Sales", SalesLedger = "Sales", VoucherMode = "INVENTORY",
            InvoiceRepresentation = "INVENTORY", Unit = "pcs",
            TallyCompanyGuid = "12345678-1234-1234-1234-123456789012" };
        var rates = taxed ? new[] { 330m, 340m, 350m, 360m, 380m } : new[] { 50m };
        var qty = taxed ? new[] { 9m, 80m, 53m, 9m, 9m } : new[] { 2m };
        for (var i = 0; i < rates.Length; i++) invoice.Lines.Add(new OutboundInvoiceLine {
            Rate = rates[i], QuantityPieces = qty[i], Amount = rates[i] * qty[i], StockItemName = "Shirt",
            Unit = "pcs", Hsn = "62052000", SalesLedger = "Sales" });
        invoice.Total = invoice.Lines.Sum(line => line.Amount);
        if (taxed) {
            invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output CGST", Rate = 2.5m, Amount = 1384.50m });
            invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output SGST", Rate = 2.5m, Amount = 1384.50m });
            invoice.Total += 2769m;
        }
        return invoice;
    }

    [Fact]
    public void ItemInvoiceRejectsPartialStockAllocation()
    {
        var invoice = Invoice();
        var builder = new TallySalesVoucherXmlBuilder();
        invoice.Godown = "Warehouse 2";
        Assert.Throws<InvalidOperationException>(() => builder.Build(invoice, "Tally-A"));
        invoice.BatchName = "Lot 11";
        invoice.TrackingNumber = "Shipment 31";
        var allocation = XDocument.Parse(builder.Build(invoice, "Tally-A")).Descendants("BATCHALLOCATIONS.LIST").Single();
        Assert.Equal(new[] { "Warehouse 2", "Lot 11", "Shipment 31" },
            new[] { "GODOWNNAME", "BATCHNAME", "TRACKINGNUMBER" }.Select(field => allocation.Element(field)!.Value));
    }

    [Fact]
    public void ItemInvoiceExplicitlyAllocatesInventoryAndFixtureTaxes()
    {
        var invoice = Invoice(true);
        var xml = XDocument.Parse(new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A"));
        Assert.Equal(58149m, invoice.Total);
        Assert.Equal(5, xml.Descendants("ALLINVENTORYENTRIES.LIST").Count());
        Assert.Equal(5, xml.Descendants("ACCOUNTINGALLOCATIONS.LIST").Count());
        Assert.All(xml.Descendants("GSTHSNNAME"), node => Assert.Equal("62052000", node.Value));
        var party = xml.Descendants("LEDGERENTRIES.LIST").Single(e => e.Element("LEDGERNAME")!.Value == "Customer");
        Assert.Equal("Yes", party.Element("ISDEEMEDPOSITIVE")!.Value);
        Assert.Equal("-58149.00", party.Element("AMOUNT")!.Value);
        Assert.Equal(2, xml.Descendants("LEDGERENTRIES.LIST").Count(e => e.Element("AMOUNT")!.Value == "1384.50"));
        Assert.Empty(xml.Descendants("LEDGERENTRIES.LIST").Where(e => e.Element("LEDGERNAME")!.Value == "Sales"));
        Assert.Empty(xml.Descendants("VOUCHERNUMBER"));
    }

    [Fact]
    public void GstVoucherClassUsesTheSampleFieldAndKeepsOptionalIntent()
    {
        var invoice = Invoice(taxed: true);
        invoice.VoucherType = "GST SALE";
        invoice.VoucherClass = "5%";
        invoice.SyncIntent = "OPTIONAL";
        invoice.TallyStockDeductionAllowed = true;
        var builder = new TallySalesVoucherXmlBuilder();
        var voucher = XDocument.Parse(builder.BuildOptionalCreate(invoice, "Tally-A")).Descendants("VOUCHER").Single();
        Assert.Equal("GST SALE", voucher.Element("VOUCHERTYPENAME")!.Value);
        Assert.Equal("5%", voucher.Element("CLASSNAME")!.Value);
        Assert.Equal("Item Invoice", voucher.Element("VCHENTRYMODE")!.Value);
        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")!.Value);
        Assert.Equal("Customer", voucher.Element("PARTYLEDGERNAME")!.Value);
        Assert.Equal(5, voucher.Elements("ALLINVENTORYENTRIES.LIST").Count());
        invoice.InvoiceTaxMode = "NO_GST_TEST";
        invoice.TaxAllocations.Clear();
        invoice.Total = invoice.Lines.Sum(line => line.Amount);
        Assert.Throws<InvalidOperationException>(() => builder.BuildOptionalCreate(invoice, "Tally-A"));
    }

    [Theory]
    [InlineData("INVENTORY", "TAXABLE", true)]
    [InlineData("ACCOUNTING", "TAXABLE", true)]
    [InlineData("INVENTORY", "NON_GST", false)]
    public void VoucherUsesVerifiedBuyerLocationSeparatelyFromPlaceOfSupply(string representation, string treatment,
        bool includeGst)
    {
        var invoice = Invoice(taxed: includeGst);
        invoice.SyncIntent = "OPTIONAL";
        invoice.InvoiceRepresentation = representation;
        invoice.AccountingVoucherVerified = true;
        invoice.TallyStockDeductionAllowed = true;
        invoice.GstTreatment = treatment;
        invoice.PlaceOfSupply = "Karnataka";
        invoice.PartyLocation = new("India", "Maharashtra");
        var builder = new TallySalesVoucherXmlBuilder();
        var voucher = XDocument.Parse(builder.BuildOptionalCreate(invoice, "Tally-A")).Descendants("VOUCHER").Single();
        Assert.Equal(includeGst ? "India" : null, voucher.Element("COUNTRYOFRESIDENCE")?.Value);
        Assert.Equal(includeGst ? "Maharashtra" : null, voucher.Element("STATENAME")?.Value);
        Assert.Equal(includeGst ? "Karnataka" : null, voucher.Element("PLACEOFSUPPLY")?.Value);
        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")?.Value);
    }

    [Theory]
    [InlineData(2.34, -0.34)]
    [InlineData(2.50, 0.50)]
    [InlineData(2.00, 0.00)]
    public void ClassCalculatedTaxAndRoundingRetainTheExactApprovedOptionalInvoice(double taxAmount, double difference)
    {
        var invoice = Invoice();
        invoice.SyncIntent = "OPTIONAL";
        invoice.VoucherClass = "Sales rule";
        invoice.TallyManagesBillAllocations = true;
        invoice.TallyStockDeductionAllowed = true;
        invoice.TaxAllocations.Add(new() { Ledger = "Output tax", Rate = 2.5m, Amount = (decimal)taxAmount });
        invoice.ClassCalculation = new(new Dictionary<string, bool> { ["Output tax"] = true }, new("Adjustment", 1m));
        if (difference != 0) invoice.RoundOff = new("Adjustment", (decimal)difference);
        invoice.Total += (decimal)(taxAmount + difference);
        var builder = new TallySalesVoucherXmlBuilder();
        var voucher = XDocument.Parse(builder.BuildOptionalCreate(invoice, "Tally-A")).Descendants("VOUCHER").Single();
        XElement? Ledger(string name) => voucher.Elements("LEDGERENTRIES.LIST")
            .SingleOrDefault(row => row.Element("LEDGERNAME")?.Value == name);
        var tax = Assert.IsType<XElement>(Ledger("Output tax"));
        Assert.Equal("GST", tax.Element("METHODTYPE")?.Value);
        Assert.Equal("Yes", tax.Element("REMOVEZEROENTRIES")?.Value);
        Assert.Equal("100.00000", Assert.Single(voucher.Descendants("CLASSRATE")).Value);
        Assert.Empty(voucher.Descendants("BILLALLOCATIONS.LIST"));
        Assert.Empty(voucher.Descendants("VOUCHERNUMBER"));
        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")?.Value);
        var round = Ledger("Adjustment");
        if (difference != 0)
        {
            Assert.Equal("As Total Amount Rounding", round?.Element("METHODTYPE")?.Value);
            Assert.Equal("Normal Rounding", round?.Element("ROUNDTYPE")?.Value);
            Assert.Equal("1", round?.Element("ROUNDLIMIT")?.Value);
            Assert.Equal("No", round?.Element("ISDEEMEDPOSITIVE")?.Value);
        }
        else Assert.Null(round);
        XmlTallyDataSource.VerifyInstalledItemLedgers(voucher, new XElement(voucher));
        var original = new XElement(voucher);
        tax.Element("METHODTYPE")!.Remove();
        Assert.Throws<InvalidOperationException>(() => XmlTallyDataSource.VerifyInstalledItemLedgers(voucher, original));
    }

    [Theory]
    [MemberData(nameof(ZeroTaxSupplies))]
    public void SelectedZeroTaxTreatmentIsIndependentOfTheCustomersGstin(string treatment, string representation, bool registered)
    {
        var invoice = Invoice();
        invoice.SyncIntent = "OPTIONAL";
        invoice.GstTreatment = treatment;
        invoice.GstRegistrationType = registered ? "Regular" : "Unregistered";
        if (!registered) invoice.CustomerGstin = "";
        invoice.TallyManagesBillAllocations = true;
        invoice.InvoiceRepresentation = representation;
        invoice.AccountingVoucherVerified = true;
        invoice.TallyOptionalStockVerified = true;
        invoice.VoucherClass = representation == "INVENTORY" ? "Configured zero rate" : "";
        var builder = new TallySalesVoucherXmlBuilder();
        var voucher = XDocument.Parse(builder.BuildOptionalCreate(invoice, "Tally-A")).Descendants("VOUCHER").Single();
        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")!.Value);
        Assert.Empty(voucher.Elements("VOUCHERNUMBER"));
        Assert.Empty(voucher.Descendants("BILLALLOCATIONS.LIST"));
        Assert.Equal(treatment == "NON_GST" || !registered ? null : invoice.CustomerGstin, voucher.Element("PARTYGSTIN")?.Value);
        Assert.Equal(representation == "INVENTORY" ? 1 : 0, voucher.Elements("ALLINVENTORYENTRIES.LIST").Count());
        invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output GST", Rate = 5m, Amount = 5m });
        invoice.Total += 5m;
        Assert.Throws<InvalidOperationException>(() => builder.BuildOptionalCreate(invoice, "Tally-A"));
    }

    public static TheoryData<string, string, bool> ZeroTaxSupplies()
    {
        var cases = new TheoryData<string, string, bool>();
        foreach (var treatment in new[] { "NON_GST", "NIL", "EXEMPT" })
            foreach (var representation in new[] { "ACCOUNTING", "INVENTORY" })
                foreach (var registered in new[] { true, false })
                    cases.Add(treatment, representation, registered);
        return cases;
    }

    [Fact]
    public void ConfiguredSalesLedgerIsUsedForEveryAccountingAllocation()
    {
        var invoice = Invoice(true);
        invoice.SalesLedger = "Local Sale";
        foreach (var line in invoice.Lines) line.SalesLedger = "Local Sale";
        var xml = XDocument.Parse(new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A"));
        var allocated = xml.Descendants("ACCOUNTINGALLOCATIONS.LIST")
            .Select(e => e.Element("LEDGERNAME")!.Value).Distinct().ToList();
        Assert.Equal(new[] { "Local Sale" }, allocated);
    }

    [Fact]
    public void BuildEmitsPlaceOfSupplyAndGstRegistrationType()
    {
        var invoice = Invoice(true);
        invoice.PlaceOfSupply = "Maharashtra";
        invoice.SupplyClassification = "DOMESTIC";
        invoice.GstRegistrationType = "Regular";
        invoice.IntraState = true;
        var xml = XDocument.Parse(new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A"));
        var voucher = xml.Descendants("VOUCHER").Single();
        Assert.Equal("Maharashtra", voucher.Element("PLACEOFSUPPLY")!.Value);
        Assert.Equal("Regular", voucher.Element("GSTREGISTRATIONTYPE")!.Value);
        var gstDetails = voucher.Element("GSTDETAILS.LIST");
        Assert.NotNull(gstDetails);
        Assert.Equal("27AAPFU0939F1ZV", gstDetails.Element("GSTIN")!.Value);
        Assert.Equal("Maharashtra", gstDetails.Element("PLACEOFSUPPLY")!.Value);
        Assert.Equal("Regular", gstDetails.Element("GSTREGISTRATIONTYPE")!.Value);
    }

    [Theory]
    [InlineData("Unregistered", true)]
    [InlineData("Unregistered", false)]
    [InlineData("Consumer", true)]
    [InlineData("Consumer", false)]
    public void OptionalTaxableInvoiceAllowsUnregisteredCustomerWithoutGstin(string registrationType, bool intraState)
    {
        var invoice = Invoice();
        invoice.CustomerGstin = string.Empty;
        invoice.GstRegistrationType = registrationType;
        invoice.InvoiceTaxMode = "NORMAL_GST";
        invoice.SupplyClassification = "DOMESTIC";
        invoice.IntraState = intraState;
        invoice.PlaceOfSupply = intraState ? "Kerala" : "Tamil Nadu";
        invoice.SyncIntent = "OPTIONAL";
        invoice.TallyStockDeductionAllowed = true;
        invoice.PartyBillWise = true;
        invoice.TallyManagesBillAllocations = true;
        var taxLedgers = intraState ? new[] { "Output CGST", "Output SGST" } : new[] { "Output IGST" };
        foreach (var ledger in taxLedgers)
            invoice.TaxAllocations.Add(new OutboundTaxAllocation {
                Ledger = ledger, Rate = intraState ? 2.5m : 5m, Amount = intraState ? 2.5m : 5m });
        invoice.Total = 105m;

        var xml = XDocument.Parse(new TallySalesVoucherXmlBuilder().BuildOptionalCreate(invoice, "Tally-A"));
        var voucher = xml.Descendants("VOUCHER").Single();
        Assert.Empty(xml.Descendants("PARTYGSTIN"));
        Assert.Empty(xml.Descendants("GSTIN"));
        Assert.Equal(registrationType, voucher.Element("GSTREGISTRATIONTYPE")!.Value);
        Assert.Equal(invoice.PlaceOfSupply, voucher.Element("PLACEOFSUPPLY")!.Value);
        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")!.Value);
        Assert.Equal("Item Invoice", voucher.Element("VCHENTRYMODE")!.Value);
        Assert.Empty(xml.Descendants("VOUCHERNUMBER"));
        Assert.Empty(xml.Descendants("BILLALLOCATIONS.LIST"));

        var inventory = Assert.Single(voucher.Elements("ALLINVENTORYENTRIES.LIST"));
        Assert.Equal("100.00", inventory.Element("AMOUNT")!.Value);
        Assert.Equal("62052000", inventory.Element("GSTHSNNAME")!.Value);
        var entries = voucher.Elements("LEDGERENTRIES.LIST").ToArray();
        var party = Assert.Single(entries.Where(row => row.Element("ISPARTYLEDGER")?.Value == "Yes"));
        Assert.Equal("Customer", party.Element("LEDGERNAME")!.Value);
        Assert.Equal("-105.00", party.Element("AMOUNT")!.Value);
        var taxes = entries.Where(row => row.Element("ISPARTYLEDGER")?.Value != "Yes").ToArray();
        Assert.Equal(taxLedgers, taxes.Select(row => row.Element("LEDGERNAME")!.Value).ToArray());
        Assert.All(taxes, row => Assert.Equal(intraState ? "2.50" : "5.00", row.Element("AMOUNT")!.Value));
        Assert.All(taxes, row => Assert.Equal("No", row.Element("ISDEEMEDPOSITIVE")!.Value));
    }

    [Fact]
    public void TaxCannotBeOmittedAndDifferentRatesRemainSeparate()
    {
        var invoice = Invoice(true);
        invoice.TaxAllocations.Clear();
        Assert.Throws<InvalidOperationException>(() => new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A"));
    }

    [Theory]
    [InlineData(false, false, false, false)]
    [InlineData(true, false, false, false)]
    [InlineData(false, true, false, false)]
    [InlineData(true, false, true, false)]
    [InlineData(false, false, false, true)]
    public async Task ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(
        bool exists, bool omitReadback, bool wrongTotal, bool lostResponse)
    {
        var existingEvidence = exists || lostResponse;
        var handler = new InvoiceHandler(existingEvidence, omitReadback, wrongTotal, lostResponse);
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = true, ReconciliationOnly = true, Invoice = Invoice() });
        var reports = new List<(string Status, string? Number, string? Date)>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>(
                (_, _, status, _, _, number, date, _, _, _, _) => reports.Add((status, number, date)))
            .ReturnsAsync(true);
        var tally = new XmlTallyDataSource(new HttpClient(handler));
        var service = new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: tally);
        await service.ProcessNextAsync();
        Assert.Equal(existingEvidence && !omitReadback && !wrongTotal ? "SYNCED" : "NEEDS_REVIEW", reports[0].Status);
        Assert.Equal(0, handler.Imports);
        if (existingEvidence && !omitReadback && !wrongTotal)
            Assert.Equal(("SYNCED", "1", "2026-11-03"), reports[0]);
    }

    [Fact]
    public async Task DisabledWritesValidateWithoutContactingTally()
    {
        var settings = new ConnectionSettings { TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = false, Invoice = Invoice() });
        var service = new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object);
        await service.ProcessNextAsync();
        client.Verify(c => c.ReportInvoiceJobAsync(settings, 1, "VALIDATION_ONLY", It.IsAny<string>(),
            null, null, null, null, It.IsAny<CancellationToken>(), null, null), Times.Once);
    }

    [Theory]
    [InlineData("garbage")]
    [InlineData("no-created")]
    [InlineData("http-503")]
    [InlineData("timeout")]
    public async Task MalformedOrTimedOutReadbackDoesNotImport(string mode)
    {
        var handler = new InvoiceHandler(false, false, false, false) { ImportMode = mode };
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = true, ReconciliationOnly = true, Invoice = Invoice() });
        var statuses = new List<string>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>((_, _, status, _, _, _, _, _, _, _, _) => statuses.Add(status))
            .ReturnsAsync(true);
        var service = new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: new XmlTallyDataSource(new HttpClient(handler)));
        await service.ProcessNextAsync();
        Assert.Equal("NEEDS_REVIEW", Assert.Single(statuses));
        Assert.Equal(0, handler.Imports);
    }

    [Fact]
    public async Task MissingTallyVoucherNumberReadBackRequiresReview()
    {
        var handler = new InvoiceHandler(true, false, false, false) { OmitNumber = true };
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = true, ReconciliationOnly = true, Invoice = Invoice() });
        var statuses = new List<string>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>((_, _, status, _, _, _, _, _, _, _, _) => statuses.Add(status))
            .ReturnsAsync(true);
        var service = new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: new XmlTallyDataSource(new HttpClient(handler)));
        await service.ProcessNextAsync();
        Assert.Equal("NEEDS_REVIEW", Assert.Single(statuses));
        Assert.Equal(0, handler.Imports);
    }

    [Fact]
    public void XmlCarriesStableReferenceWithoutForgedIdentityAndPreservesLineOrder()
    {
        var invoice = Invoice(true);
        invoice.Lines.Reverse();
        var text = new TallySalesVoucherXmlBuilder().Build(invoice, "Tally & Company");
        Assert.DoesNotContain("utf-16", text);
        var xml = XDocument.Parse(text);
        var voucher = xml.Descendants("VOUCHER").Single();
        Assert.Null(voucher.Attribute("REMOTEID"));
        Assert.Null(voucher.Element("GUID"));
        Assert.Equal(invoice.ExternalReference, voucher.Element("REFERENCE")!.Value);
        Assert.Equal("Invoice Voucher View", voucher.Attribute("OBJVIEW")!.Value);
        Assert.Equal("Item Invoice", voucher.Element("VCHENTRYMODE")!.Value);
        Assert.Equal("No", voucher.Element("ISOPTIONAL")!.Value);
        var bill = Assert.Single(xml.Descendants("BILLALLOCATIONS.LIST"));
        Assert.Equal(invoice.InvoiceNumber, bill.Element("NAME")!.Value);
        Assert.Equal("New Ref", bill.Element("BILLTYPE")!.Value);
        var party = Assert.IsType<XElement>(bill.Parent);
        Assert.Equal(invoice.LedgerName, party.Element("LEDGERNAME")!.Value);
        Assert.Equal(party.Element("AMOUNT")!.Value, bill.Element("AMOUNT")!.Value);
        Assert.Equal("380.00/pcs", xml.Descendants("RATE").First().Value);
    }

    [Theory]
    [InlineData("")]
    [InlineData("2026-02-30")]
    [InlineData("20261107")]
    [InlineData("2026-11-07T00:00:00")]
    public void InvalidApprovedInvoiceDateCannotBeImported(string date)
    {
        var invoice = Invoice();
        invoice.InvoiceDate = date;
        Assert.Throws<InvalidOperationException>(() => new TallySalesVoucherXmlBuilder().Build(invoice, "Stock_flow"));
    }

    [Fact]
    public void SyntheticEducationalCandidateSerializesWithoutForgingTallyNumber()
    {
        // TEST DATA: the candidate date is not proof that this company's licence permits an import.
        var invoice = Invoice();
        invoice.InvoiceNumber = "EDU-TEST-001";
        invoice.ExternalReference = "edu-test-001";
        invoice.InvoiceDate = "2026-11-02";
        invoice.LedgerName = "TEST CUSTOMER";
        invoice.VoucherType = "Gst Sale";
        invoice.SalesLedger = "Local Sale";
        invoice.Lines.Clear();
        invoice.Lines.Add(new OutboundInvoiceLine { StockItemName = "Juniour Shirt", Hsn = "62052000",
            Unit = "pcs", SalesLedger = "Local Sale", QuantityPieces = 2, Rate = 350, Amount = 700 });
        // Rates are taken from the existing approved 2.5% CGST/SGST configuration, for this offline fixture only.
        invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output CGST", Rate = 2.5m, Amount = 17.50m });
        invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output SGST", Rate = 2.5m, Amount = 17.50m });
        invoice.Total = 735m;

        var root = XDocument.Parse(new TallySalesVoucherXmlBuilder().Build(invoice, "Stock_flow"));
        var voucher = root.Descendants("VOUCHER").Single();
        Assert.Equal("Stock_flow", root.Descendants("SVCURRENTCOMPANY").Single().Value);
        Assert.Equal("20261102", voucher.Element("DATE")?.Value);
        Assert.Null(voucher.Element("EFFECTIVEDATE"));
        Assert.Equal("Gst Sale", voucher.Attribute("VCHTYPE")?.Value);
        Assert.Equal("Gst Sale", voucher.Element("VOUCHERTYPENAME")?.Value);
        Assert.Equal("Invoice Voucher View", voucher.Attribute("OBJVIEW")?.Value);
        Assert.Equal("Item Invoice", voucher.Element("VCHENTRYMODE")?.Value);
        Assert.Equal("TEST CUSTOMER", voucher.Element("PARTYLEDGERNAME")?.Value);
        Assert.Equal("edu-test-001", voucher.Element("REFERENCE")?.Value);
        Assert.Null(voucher.Element("VOUCHERNUMBER"));
        var stock = voucher.Element("ALLINVENTORYENTRIES.LIST")!;
        Assert.Equal("2 pcs", stock.Element("ACTUALQTY")?.Value);
        Assert.Equal("2 pcs", stock.Element("BILLEDQTY")?.Value);
        Assert.Equal("350.00/pcs", stock.Element("RATE")?.Value);
        Assert.Equal("700.00", stock.Element("AMOUNT")?.Value);
        Assert.Equal("Local Sale", stock.Element("ACCOUNTINGALLOCATIONS.LIST")?.Element("LEDGERNAME")?.Value);
        Assert.Equal("-735.00", voucher.Elements("LEDGERENTRIES.LIST").Single(e => e.Element("LEDGERNAME")?.Value == "TEST CUSTOMER").Element("AMOUNT")?.Value);
        Assert.Equal(new[] { "17.50", "17.50" }, voucher.Elements("LEDGERENTRIES.LIST")
            .Where(e => e.Element("LEDGERNAME")?.Value.StartsWith("Output ") == true)
            .Select(e => e.Element("AMOUNT")!.Value));
    }

    [Fact]
    public void SerializedNoGstTestSalesInvoicePreservesTwoLinesAndApprovedDate()
    {
        var invoice = Invoice();
        invoice.InvoiceDate = "2026-11-07";
        invoice.InvoiceTaxMode = "NO_GST_TEST";
        invoice.Lines.Clear();
        invoice.Lines.Add(new OutboundInvoiceLine { StockItemName = "Juniour Shirt", QuantityPieces = 55,
            Rate = 330, Amount = 18150, Unit = "pcs", Hsn = "62052000", SalesLedger = "Sales" });
        invoice.Lines.Add(new OutboundInvoiceLine { StockItemName = "Juniour Shirt", QuantityPieces = 20,
            Rate = 350, Amount = 7000, Unit = "pcs", Hsn = "62052000", SalesLedger = "Sales" });
        invoice.Total = 25150;

        var finalXml = new TallySalesVoucherXmlBuilder().Build(invoice, "Stock_flow");
        var root = XDocument.Parse(finalXml).Root!;
        var voucher = root.Element("BODY")!.Element("IMPORTDATA")!.Element("REQUESTDATA")!
            .Element("TALLYMESSAGE")!.Element("VOUCHER")!;
        Assert.Equal("2026-11-07", invoice.InvoiceDate);
        Assert.Equal("20261107", voucher.Element("DATE")?.Value);
        Assert.Null(voucher.Element("EFFECTIVEDATE")); // Tally's documented Sales import only requires DATE.
        Assert.Equal("Sales", voucher.Attribute("VCHTYPE")?.Value);
        Assert.Equal("Sales", voucher.Element("VOUCHERTYPENAME")?.Value);
        Assert.Equal("stockflow-invoice-1", voucher.Element("REFERENCE")?.Value);
        Assert.Equal("Customer", voucher.Element("PARTYLEDGERNAME")?.Value);
        Assert.Equal("Vouchers", root.Element("BODY")!.Element("IMPORTDATA")!.Element("REQUESTDESC")!.Element("REPORTNAME")?.Value);
        Assert.Equal(new[] { "330.00/pcs", "350.00/pcs" }, voucher.Elements("ALLINVENTORYENTRIES.LIST").Select(e => e.Element("RATE")?.Value));
        Assert.Equal(25150m, voucher.Elements("ALLINVENTORYENTRIES.LIST")
            .Sum(e => decimal.Parse(e.Element("AMOUNT")!.Value, System.Globalization.CultureInfo.InvariantCulture)));
        Assert.Empty(root.Descendants("GSTHSNNAME"));
        Assert.Empty(root.Descendants("GSTDETAILS.LIST"));
        Assert.Empty(root.Descendants("PARTYGSTIN"));
        Assert.Empty(root.Descendants("VOUCHERNUMBER"));
        Assert.Empty(root.Descendants("LEDGERENTRIES.LIST").Where(e => e.Element("LEDGERNAME")?.Value.StartsWith("Output ") == true));
    }

    [Fact]
    public void NoGstTestCannotCarryTaxLedgerAllocations()
    {
        var invoice = Invoice(true);
        invoice.InvoiceTaxMode = "NO_GST_TEST";
        Assert.Throws<InvalidOperationException>(() => new TallySalesVoucherXmlBuilder().Build(invoice, "Stock_flow"));
    }

    [Fact]
    public void TwoPricesForSameMappedItemRemainSeparateWithoutExportIdentities()
    {
        var reference = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "Fixtures", "muflih_gst_sale_excerpt.xml"));
        var voucher = reference.Root!;
        var invoice = Invoice();
        invoice.VoucherType = voucher.Element("VOUCHERTYPENAME")!.Value;
        invoice.SalesLedger = "Local Sale";
        invoice.PlaceOfSupply = voucher.Element("PLACEOFSUPPLY")!.Value;
        invoice.Lines.Clear();
        foreach (var entry in voucher.Elements("ALLINVENTORYENTRIES.LIST"))
        {
            var rate = entry.Element("RATE")!.Value.Split('/');
            invoice.Lines.Add(new OutboundInvoiceLine {
                StockItemName = entry.Element("STOCKITEMNAME")!.Value,
                Hsn = entry.Element("GSTHSNNAME")!.Value,
                Unit = rate[1], QuantityPieces = decimal.Parse(entry.Element("BILLEDQTY")!.Value.Split(' ')[0], System.Globalization.CultureInfo.InvariantCulture),
                Rate = decimal.Parse(rate[0], System.Globalization.CultureInfo.InvariantCulture),
                Amount = decimal.Parse(entry.Element("AMOUNT")!.Value, System.Globalization.CultureInfo.InvariantCulture),
            });
        }
        invoice.Total = invoice.Lines.Sum(line => line.Amount);

        var xml = XDocument.Parse(new TallySalesVoucherXmlBuilder().Build(invoice, "Stock_flow"));
        Assert.Equal("Stock_flow", xml.Descendants("SVCURRENTCOMPANY").Single().Value);
        Assert.Equal(2, xml.Descendants("ALLINVENTORYENTRIES.LIST").Count());
        foreach (var field in new[] { "STOCKITEMNAME", "GSTHSNNAME", "RATE", "ACTUALQTY", "BILLEDQTY", "AMOUNT" })
            Assert.Equal(voucher.Elements("ALLINVENTORYENTRIES.LIST").Select(line => line.Element(field)!.Value),
                xml.Descendants("ALLINVENTORYENTRIES.LIST").Select(line => line.Element(field)!.Value));
        Assert.Equal(voucher.Element("VCHENTRYMODE")!.Value, xml.Descendants("VCHENTRYMODE").Single().Value);
        Assert.Equal(voucher.Element("ISOPTIONAL")!.Value, xml.Descendants("ISOPTIONAL").Single().Value);
        Assert.Empty(xml.Descendants("VOUCHERNUMBER"));
        Assert.All(xml.Descendants("ACCOUNTINGALLOCATIONS.LIST"), allocation =>
            Assert.Equal("Local Sale", allocation.Element("LEDGERNAME")!.Value));
        Assert.Empty(xml.Descendants().Where(node => node.Name.LocalName is "MASTERID" or "ALTERID" or "VCHKEY"));
    }

    [Fact]
    public void OptionalIntentMarksTheGeneratedVoucherOptional()
    {
        var invoice = Invoice();
        invoice.SyncIntent = "OPTIONAL";

        var voucher = XDocument.Parse(
            new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A")
        ).Descendants("VOUCHER").Single();

        Assert.Equal("Yes", voucher.Element("ISOPTIONAL")?.Value);
    }

    [Fact]
    public void OptionalVoucherXmlFlipsOnlyTheIsOptionalFlag()
    {
        var regular = Invoice(true);
        var optional = Invoice(true);
        optional.SyncIntent = "OPTIONAL";
        var builder = new TallySalesVoucherXmlBuilder();
        var regularXml = XDocument.Parse(builder.Build(regular, "Tally-A"));
        var optionalXml = XDocument.Parse(builder.Build(optional, "Tally-A"));

        Assert.Equal("No", regularXml.Descendants("ISOPTIONAL").Single().Value);
        Assert.Equal("Yes", optionalXml.Descendants("ISOPTIONAL").Single().Value);
        static string WithoutOptional(XDocument doc)
        {
            var clone = new XDocument(doc);
            clone.Descendants("ISOPTIONAL").Remove();
            return clone.ToString(SaveOptions.DisableFormatting);
        }
        Assert.Equal(WithoutOptional(regularXml), WithoutOptional(optionalXml));
    }

    [Fact]
    public async Task OptionalIntentSuccessfulReadBackReportsOptionalPending()
    {
        var handler = new InvoiceHandler(true, false, false, false) { OptionalFlag = "Yes" };
        var report = Assert.Single(await RunOptionalJob(handler, reconciliationOnly: true, voucherState: "OPTIONAL_PENDING", tallyIdentifier: "123"));
        Assert.Equal("OPTIONAL_PENDING", report.Status);
        Assert.True(report.IsOptional);
        Assert.Equal("OPTIONAL_PENDING", report.VoucherState);
        Assert.Equal("1", report.Number);
        Assert.Equal(0, handler.Imports);
    }

    [Fact]
    public async Task OptionalIntentReadBackAsRegularRequiresReview()
    {
        var handler = new InvoiceHandler(true, false, false, false) { OptionalFlag = "No" };
        var report = Assert.Single(await RunOptionalJob(handler, reconciliationOnly: true));
        Assert.Equal("NEEDS_REVIEW", report.Status);
        Assert.Equal(0, handler.Imports);
    }

    [Fact]
    public async Task OptionalReadBackMissingFlagRequiresReview()
    {
        var handler = new InvoiceHandler(true, false, false, false) { OmitOptional = true };
        var report = Assert.Single(await RunOptionalJob(handler, reconciliationOnly: true));
        Assert.Equal("NEEDS_REVIEW", report.Status);
        Assert.Equal("UNKNOWN", report.VoucherState);
        Assert.Equal(0, handler.Imports);
    }

    [Theory]
    [InlineData("123", "No", "SYNCED", "REGULAR_VERIFIED")]
    [InlineData("voucher-guid", "No", "NEEDS_REVIEW", "UNKNOWN")]
    [InlineData("123", "Yes", "OPTIONAL_PENDING", "OPTIONAL_PENDING")]
    public async Task OptionalReconciliationOnlyRequiresStableMatchingIdentity(
        string tallyIdentifier, string flag, string expected, string expectedState)
    {
        var handler = new InvoiceHandler(true, false, false, false) { OptionalFlag = flag };
        var report = Assert.Single(await RunOptionalJob(handler, reconciliationOnly: true,
            voucherState: "OPTIONAL_PENDING", tallyIdentifier: tallyIdentifier));
        Assert.Equal(expected, report.Status);
        Assert.Equal(expectedState, report.VoucherState);
        Assert.Equal(0, handler.Imports);
    }

    private static async Task<List<(string Status, bool? IsOptional, string? VoucherState, string? Number)>> RunOptionalJob(
        InvoiceHandler handler, bool reconciliationOnly = false, string voucherState = "UNKNOWN",
        string tallyIdentifier = "")
    {
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var invoice = Invoice();
        invoice.SyncIntent = "OPTIONAL";
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult {
                Found = true, JobId = 1, WritesEnabled = true, JobType = "TEST_IMPORT",
                TestImportEnabled = true, TestCompanyVerified = true, OptionalVoucherEnabled = true,
                SyncIntent = "OPTIONAL", ReconciliationOnly = reconciliationOnly,
                VoucherState = voucherState, TallyVoucherIdentifier = tallyIdentifier, Invoice = invoice });
        var reports = new List<(string Status, bool? IsOptional, string? VoucherState, string? Number)>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(),
                It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>(
                (_, _, status, _, _, number, _, _, _, isOptional, state) =>
                    reports.Add((status, isOptional, state, number)))
            .ReturnsAsync(true);
        await new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: new XmlTallyDataSource(new HttpClient(handler))).ProcessNextAsync();
        return reports;
    }

    [Theory]
    [InlineData(false, "NEEDS_REVIEW")]
    [InlineData(true, "SYNCED")]
    public async Task ReconciliationOnlyNeverImports(bool exists, string expected)
    {
        var handler = new InvoiceHandler(exists, false, false, false);
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = true,
                ReconciliationOnly = true, Invoice = Invoice() });
        var reports = new List<string>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>(
                (_, _, status, _, _, _, _, _, _, _, _) => reports.Add(status)).ReturnsAsync(true);
        await new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: new XmlTallyDataSource(new HttpClient(handler))).ProcessNextAsync();
        Assert.Equal(expected, Assert.Single(reports));
        Assert.Equal(0, handler.Imports);
    }

    [Theory]
    [InlineData("duplicate", "NEEDS_REVIEW")]
    [InlineData("bad-collection", "NEEDS_REVIEW")]
    public async Task AmbiguousOrUnavailableReconciliationDataRequiresReview(string mode, string expected)
    {
        var handler = new InvoiceHandler(exists: true, omit: false, wrong: false, lost: false);
        if (mode == "duplicate") handler.Duplicate = true;
        else handler.ImportMode = mode;
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult { Found = true, JobId = 1, WritesEnabled = true,
                ReconciliationOnly = true, Invoice = Invoice() });
        var reports = new List<string>();
        client.Setup(c => c.ReportInvoiceJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .Callback<ConnectionSettings, long, string, string?, string?, string?, string?, object?, CancellationToken, bool?, string?>(
                (_, _, status, _, _, _, _, _, _, _, _) => reports.Add(status)).ReturnsAsync(true);
        await new TallyInvoiceSyncService(client.Object, repo.Object, new Mock<IFileLogger>().Object,
            tally: new XmlTallyDataSource(new HttpClient(handler))).ProcessNextAsync();
        Assert.Equal(expected, Assert.Single(reports));
        Assert.Equal(0, handler.Imports);
    }

    [Fact]
    public async Task BackendPayloadPreservesGstCompanyAndStockItemName()
    {
        var payload = """
            {"job":{"id":1,"outbound_writes_enabled":true,"reconciliation_only":true,
            "sync_intent":"OPTIONAL","voucher_state":"OPTIONAL_PENDING",
            "tally_voucher_identifier":"voucher-guid","optional_voucher_enabled":true,
            "invoice_snapshot":{"invoice_number":"INV-1","invoice_date":"2026-11-07",
            "customer_name":"Buyer","ledger_name":"Buyer","external_reference":"stockflow-invoice-1",
            "customer_gstin":"27AAPFU0939F1ZV","customer_gst_registration_type":"REGULAR",
            "place_of_supply":"Maharashtra","supply_classification":"DOMESTIC",
            "tally_company_name":"Example","tally_company_identifier":"company-key",
            "tally_company_guid":"12345678-1234-1234-1234-123456789012","total":"105.00","invoice_tax_mode":"NORMAL_GST",
            "accounting_config":{"voucher_type":"Sales","sales_ledger":"Sales","voucher_mode":"INVENTORY","unit":"pcs"},
            "grouped_lines":[{"rate":"50","quantity_pieces":2,"amount":"100","unit":"pcs","hsn":"6205",
            "verified_tally_stock_identity":"stock-guid","tally_stock_item_name":"Finished Shirts"}],
            "tax_allocations":[{"ledger":"Output GST","rate":"5","amount":"5"}]}}}
            """;
        var client = new TallyBackendClient(new HttpClient(new JsonHandler(payload)),
            Microsoft.Extensions.Logging.Abstractions.NullLogger<TallyBackendClient>.Instance);
        var result = await client.ClaimInvoiceJobAsync(new ConnectionSettings {
            BackendUrl = "https://backend.invalid", TallyCompanyIdentifier = "company-guid" });
        Assert.True(result.ReconciliationOnly);
        Assert.Equal("OPTIONAL", result.SyncIntent);
        Assert.Equal("OPTIONAL_PENDING", result.VoucherState);
        Assert.Equal("voucher-guid", result.TallyVoucherIdentifier);
        Assert.True(result.OptionalVoucherEnabled);
        Assert.Equal("Regular", result.Invoice!.GstRegistrationType);
        Assert.Equal("DOMESTIC", result.Invoice.SupplyClassification);
        Assert.Equal("company-key", result.Invoice.TallyCompanyIdentifier);
        Assert.Equal("12345678-1234-1234-1234-123456789012", result.Invoice.TallyCompanyGuid);
        Assert.Equal("Finished Shirts", Assert.Single(result.Invoice.Lines).StockItemName);
        Assert.Equal(105m, result.Invoice.Total);
        Assert.Equal("NORMAL_GST", result.Invoice.InvoiceTaxMode);
        var noGstClient = new TallyBackendClient(new HttpClient(new JsonHandler(payload.Replace(
            "\"invoice_tax_mode\":\"NORMAL_GST\"", "\"invoice_tax_mode\":\"NO_GST_TEST\""))),
            Microsoft.Extensions.Logging.Abstractions.NullLogger<TallyBackendClient>.Instance);
        Assert.Equal("NO_GST_TEST", (await noGstClient.ClaimInvoiceJobAsync(new ConnectionSettings {
            BackendUrl = "https://backend.invalid", TallyCompanyIdentifier = "company-guid" })).Invoice!.InvoiceTaxMode);
    }

    private sealed class JsonHandler(string payload) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Contains("supports_invoice_reconciliation=true", request.RequestUri!.Query);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) {
                Content = new StringContent(payload, Encoding.UTF8, "application/json") });
        }
    }

    private sealed class InvoiceHandler : HttpMessageHandler
    {
        private bool _exists;
        private readonly bool _omit;
        private readonly bool _wrong;
        public bool LostResponse;
        public bool OmitNumber;
        public bool OmitOptional;
        public bool Duplicate;
        public string OptionalFlag = "No";
        public string? ImportMode;
        public int Imports;
        public InvoiceHandler(bool exists, bool omit, bool wrong, bool lost) { _exists = exists; _omit = omit; _wrong = wrong; LostResponse = lost; }
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var body = await request.Content!.ReadAsStringAsync(ct);
            string response;
            if (body.Contains("<TYPE>Company</TYPE>")) response = "<RESPONSE><COMPANY><NAME>Tally-A</NAME><GUID>12345678-1234-1234-1234-123456789012</GUID></COMPANY></RESPONSE>";
            else if (body.Contains("<TALLYREQUEST>Import")) {
                Imports++;
                var malformed = ImportMode is not null;
                if (!malformed) _exists = true;
                if (LostResponse) throw new HttpRequestException("Import response lost");
                response = ImportMode switch {
                    "garbage" => "<html><body>Bad Gateway</body></html>",
                    "no-created" => "<RESPONSE><LASTVCHID>123</LASTVCHID></RESPONSE>",
                    "timeout" => throw new TaskCanceledException("Tally request timed out"),
                    _ => "<RESPONSE><CREATED>1</CREATED><LASTVCHID>123</LASTVCHID></RESPONSE>",
                };
                if (ImportMode == "http-503")
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable) { Content = new StringContent("<html>down</html>") };
            } else if (ImportMode == "http-503") {
                return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
            } else if (ImportMode == "timeout") {
                throw new TaskCanceledException("Synthetic readback timeout");
            } else if (ImportMode is "bad-collection" or "garbage" or "no-created") {
                return new HttpResponseMessage(HttpStatusCode.OK) {
                    Content = new StringContent("<html><body>unavailable</body></html>", Encoding.UTF8, "text/html") };
            } else if (!_exists || _omit) {
                response = "<RESPONSE/>";
            } else {
                var number = "<DATE>20261103</DATE>" + (OmitNumber ? "" : "<VOUCHERNUMBER>1</VOUCHERNUMBER>");
                var optional = OmitOptional ? "" : "<ISOPTIONAL>" + OptionalFlag + "</ISOPTIONAL>";
                var voucher = "<VOUCHER><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME><MASTERID>123</MASTERID>" + number + optional + "<REFERENCE>stockflow-invoice-1</REFERENCE><PARTYLEDGERNAME>Customer</PARTYLEDGERNAME><LEDGERENTRIES.LIST><LEDGERNAME>Customer</LEDGERNAME><AMOUNT>" + (_wrong ? "-99" : "-100") + "</AMOUNT></LEDGERENTRIES.LIST><ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><BILLEDQTY>2 pcs</BILLEDQTY><ACTUALQTY>2 pcs</ACTUALQTY><RATE>50.00/pcs</RATE><AMOUNT>100</AMOUNT><ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>100</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST></VOUCHER>";
                response = "<RESPONSE>" + voucher + (Duplicate ? voucher : "") + "</RESPONSE>";
            }
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(response, Encoding.UTF8, "text/xml") };
        }
    }
}

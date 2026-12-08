using System;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

var invoice = new OutboundInvoice {
    InvoiceNumber = "INV-1",
    InvoiceDate = "2026-11-03",
    ExternalReference = "stockflow-invoice-1",
    LedgerName = "Customer",
    CustomerGstin = "27AAPFU0939F1ZV",
    VoucherType = "Sales",
    SalesLedger = "Sales",
    VoucherMode = "INVENTORY",
    Unit = "pcs",
    PlaceOfSupply = "Maharashtra",
    SupplyClassification = "DOMESTIC",
    GstRegistrationType = "Regular",
    IntraState = true
};
var rates = new[] { 330m, 340m, 350m, 360m, 380m };
var qty = new[] { 9m, 80m, 53m, 9m, 9m };
for (var i = 0; i < rates.Length; i++) invoice.Lines.Add(new OutboundInvoiceLine {
    Rate = rates[i], QuantityPieces = qty[i], Amount = rates[i] * qty[i], StockItemName = "Shirt",
    Unit = "pcs", Hsn = "62052000", SalesLedger = "Sales" });
invoice.Total = invoice.Lines.Sum(line => line.Amount);
invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output CGST", Rate = 2.5m, Amount = 1384.50m });
invoice.TaxAllocations.Add(new OutboundTaxAllocation { Ledger = "Output SGST", Rate = 2.5m, Amount = 1384.50m });
invoice.Total += 2769m;

var xml = new TallySalesVoucherXmlBuilder().Build(invoice, "Tally-A");
var doc = XDocument.Parse(xml);

// Sanitize: remove GUIDs, voucher keys, references that contain unique IDs
foreach (var e in doc.Descendants().Where(x => x.Name.LocalName.Contains("GUID") || x.Name.LocalName.Contains("KEY") || x.Name.LocalName.Contains("ID"))) {
    if (!e.Name.LocalName.Equals("VOUCHERNUMBER", StringComparison.OrdinalIgnoreCase)) e.Value = "[REDACTED]";
}

Console.WriteLine(doc.ToString());
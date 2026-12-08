using System;
using System.Globalization;
using System.Xml;
using System.IO;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

class Program
{
    static void Main()
    {
        // Build the test invoice per R1.2N specification
        var invoice = new OutboundInvoice
        {
            // Identity
            ExternalReference = "SF-INV-20261111-001",
            InvoiceNumber = "SF-INV-20261111-001",
            InvoiceDate = "2026-11-11",
            VoucherType = "Sales",
            VoucherMode = "INVENTORY",
            InvoiceRepresentation = "INVENTORY",
            SyncIntent = "REGULAR",
            
            // Company
            TallyCompanyName = "Stock_flow",
            TallyCompanyGuid = "0d8bda67-9326-4c3a-8ce4-8c60862bbd4a",
            
            // Customer (Sundry Debtor)
            LedgerName = "Shalu",
            CustomerGstin = "",
            PlaceOfSupply = "Kerala",
            GstRegistrationType = "Regular",
            SupplyClassification = "Intra-State",
            
            // Sales Ledger
            SalesLedger = "Local Sale",
            
            // Unit
            Unit = "pcs",
            
            // Lines: Junior Shirt × 55 @ ₹330 + Junior Shirt × 20 @ ₹350
            Lines = new System.Collections.Generic.List<OutboundInvoiceLine>
            {
                new OutboundInvoiceLine
                {
                    StockItemName = "Juniour Shirt",
                    QuantityPieces = 55,
                    Rate = 330m,
                    Amount = 18150m,
                    Hsn = "6109", // Example HSN for T-shirts
                    Unit = "pcs",
                    SalesLedger = "Local Sale"
                },
                new OutboundInvoiceLine
                {
                    StockItemName = "Juniour Shirt",
                    QuantityPieces = 20,
                    Rate = 350m,
                    Amount = 7000m,
                    Hsn = "6109",
                    Unit = "pcs",
                    SalesLedger = "Local Sale"
                }
            },
            
            // Tax Allocations (Kerala intra-state: CGST 9% + SGST 9% = 18% on 25150 = 4527)
            TaxAllocations = new System.Collections.Generic.List<OutboundTaxAllocation>
            {
                new OutboundTaxAllocation
                {
                    Ledger = "Output CGST",
                    Amount = 2263.5m,
                    Rate = 9m
                },
                new OutboundTaxAllocation
                {
                    Ledger = "Output SGST",
                    Amount = 2263.5m,
                    Rate = 9m
                }
            }
        };

        // Verify totals
        var lineTotal = invoice.Lines.Sum(l => l.Amount);
        var taxTotal = invoice.TaxAllocations.Sum(t => t.Amount);
        var invoiceTotal = lineTotal + taxTotal;
        invoice.Total = invoiceTotal;

        Console.WriteLine("=== TEST INVOICE SUMMARY ===");
        Console.WriteLine($"External Reference: {invoice.ExternalReference}");
        Console.WriteLine($"Invoice Date: {invoice.InvoiceDate}");
        Console.WriteLine($"Voucher Type: {invoice.VoucherType}");
        Console.WriteLine($"Party Ledger: {invoice.LedgerName}");
        Console.WriteLine($"Sales Ledger: {invoice.SalesLedger}");
        Console.WriteLine($"Unit: {invoice.Unit}");
        Console.WriteLine($"Lines: {invoice.Lines.Count}");
        foreach (var line in invoice.Lines)
        {
            Console.WriteLine($"  {line.StockItemName} × {line.QuantityPieces} @ {line.Rate:0.00} = {line.Amount:0.00} (HSN: {line.Hsn}, Unit: {line.Unit})");
        }
        Console.WriteLine($"Line Total: {lineTotal:0.00}");
        Console.WriteLine($"Tax Total: {taxTotal:0.00} (CGST: 2263.50 + SGST: 2263.50)");
        Console.WriteLine($"Invoice Total: {invoiceTotal:0.00}");
        Console.WriteLine();

        // Generate XML
        var builder = new TallySalesVoucherXmlBuilder();
        string xml;
        try
        {
            xml = builder.Build(invoice, invoice.TallyCompanyName);
            Console.WriteLine("=== GENERATED XML (Preview) ===");
            Console.WriteLine(xml);
            
            // Save to file
            var outputDir = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "..", "..", "..", "docs", "tally", "test-runs");
            Directory.CreateDirectory(outputDir);
            var outputFile = Path.Combine(outputDir, "R1_2N_INVOICE_PREVIEW.xml");
            File.WriteAllText(outputFile, xml);
            Console.WriteLine($"Saved to: {outputFile}");
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ERROR building XML: {ex.Message}");
            Console.WriteLine(ex.StackTrace);
        }
    }
}
using System.Globalization;
using System.Xml;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed class TallySalesVoucherXmlBuilder
{
    internal string BuildOptionalCreate(OutboundInvoice invoice, string companyName)
    {
        if (invoice.SyncIntent != "OPTIONAL" ||
            (invoice.InvoiceRepresentation == "INVENTORY" && !invoice.TallyStockDeductionAllowed && !invoice.TallyOptionalStockVerified) ||
            invoice.Lines.Count == 0 || invoice.Lines.Any(line => line.QuantityPieces <= 0 || line.Rate <= 0 ||
                decimal.Truncate(line.QuantityPieces) != line.QuantityPieces || decimal.Round(line.Rate, 2) != line.Rate ||
                decimal.Round(line.QuantityPieces * line.Rate, 2, MidpointRounding.AwayFromZero) != line.Amount) ||
            (invoice.InvoiceRepresentation == "ACCOUNTING" && (!invoice.AccountingVoucherVerified ||
                invoice.Lines.Any(line => !string.IsNullOrEmpty(line.SalesLedger) && line.SalesLedger != invoice.SalesLedger))))
            throw new InvalidOperationException("The approved Optional Sales representation or stock-effect authority is invalid.");
        return Build(invoice, companyName);
    }

    public string Build(OutboundInvoice invoice, string companyName)
    {
        if (string.IsNullOrWhiteSpace(companyName))
            throw new InvalidOperationException("Tally company is required.");
        if (string.IsNullOrWhiteSpace(invoice.VoucherType))
            throw new InvalidOperationException("Sales voucher type is not configured.");
        var representation = string.Equals(invoice.InvoiceRepresentation, "ACCOUNTING", StringComparison.OrdinalIgnoreCase);
        if (!representation && !string.Equals(invoice.InvoiceRepresentation, "INVENTORY", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Only the inventory invoice representation is currently implemented and must be verified in TallyPrime.");
        if (string.IsNullOrWhiteSpace(invoice.LedgerName))
            throw new InvalidOperationException("Customer ledger is not mapped.");
        if (string.IsNullOrWhiteSpace(invoice.SalesLedger))
            throw new InvalidOperationException("Sales ledger is not configured.");
        if (!representation && !string.Equals(invoice.VoucherMode, "INVENTORY", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Inventory voucher mode is required for rate-wise quantity import.");
        if (!representation && invoice.Lines.Count == 0)
            throw new InvalidOperationException("The invoice has no rate-wise lines.");
        var stockAllocation = new[] { invoice.Godown, invoice.BatchName, invoice.TrackingNumber };
        var hasStockAllocation = stockAllocation.Any(value => value.Length > 0);
        if (hasStockAllocation && (representation || stockAllocation.Any(string.IsNullOrWhiteSpace)))
            throw new InvalidOperationException("The invoice requires a complete item allocation with location, batch and tracking.");

        var lineTotal = invoice.Lines.Sum(line => line.Amount);
        var roundOff = invoice.RoundOff;
        if (roundOff is not null && (invoice.SyncIntent != "OPTIONAL" || !invoice.TallyManagesBillAllocations
                || string.IsNullOrWhiteSpace(invoice.VoucherClass) || string.IsNullOrWhiteSpace(roundOff.Ledger)
                || roundOff.Ledger != roundOff.Ledger.Trim() || roundOff.Amount == 0m
                || decimal.Round(roundOff.Amount, 2) != roundOff.Amount || invoice.Total <= 0m
                || new[] { invoice.LedgerName, invoice.SalesLedger }
                    .Concat(invoice.TaxAllocations.Select(tax => tax.Ledger))
                    .Concat(invoice.Lines.Select(line => line.SalesLedger))
                    .Contains(roundOff.Ledger, StringComparer.OrdinalIgnoreCase)))
            throw new InvalidOperationException("The invoice requires one distinct verified voucher class round-off ledger.");
        if (invoice.TaxAllocations.Any(tax => string.IsNullOrWhiteSpace(tax.Ledger) || tax.Amount < 0 || tax.Rate < 0))
            throw new InvalidOperationException("Explicit tax ledger allocations are invalid.");
        if (lineTotal + invoice.TaxAllocations.Sum(tax => tax.Amount) + (roundOff?.Amount ?? 0m) != invoice.Total)
            throw new InvalidOperationException("Invoice lines, taxes and round-off do not reconcile to the approved total.");
        var noGstTest = string.Equals(invoice.InvoiceTaxMode, "NO_GST_TEST", StringComparison.OrdinalIgnoreCase);
        var includeGstDetails = !noGstTest && invoice.GstTreatment != "NON_GST";
        var zeroTax = invoice.GstTreatment is "NON_GST" or "NIL" or "EXEMPT";
        if (!representation)
        {
            foreach (var line in invoice.Lines)
                if (line.QuantityPieces <= 0 || line.Rate <= 0
                    || decimal.Round(line.QuantityPieces * line.Rate, 2, MidpointRounding.AwayFromZero) != line.Amount
                    || invoice.GstTreatment != "NON_GST" && string.IsNullOrWhiteSpace(line.Hsn) || string.IsNullOrWhiteSpace(line.Unit))
                    throw new InvalidOperationException("Verified HSN/unit and positive, reconciled quantity/rate are required.");
        }

        if (string.IsNullOrWhiteSpace(invoice.ExternalReference))
            throw new InvalidOperationException("A stable external invoice reference is required.");
        if (!DateTime.TryParseExact(invoice.InvoiceDate, "yyyy-MM-dd", CultureInfo.InvariantCulture,
                DateTimeStyles.None, out var invoiceDate) ||
            invoiceDate.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) != invoice.InvoiceDate)
            throw new InvalidOperationException("The approved invoice date must be a valid yyyy-MM-dd date.");
        if ((noGstTest || zeroTax) && invoice.TaxAllocations.Count != 0)
            throw new InvalidOperationException("The selected invoice treatment cannot contain tax ledger allocations.");
        if (!string.IsNullOrEmpty(invoice.VoucherClass) &&
            (representation || noGstTest || invoice.VoucherClass.Trim() != invoice.VoucherClass ||
             invoice.VoucherClass.Length > 100 || !zeroTax && invoice.TaxAllocations.Count == 0))
            throw new InvalidOperationException("The voucher class requires a matching Item Invoice and Sales Rule tax treatment.");
        var calculation = invoice.ClassCalculation;
        if (calculation is not null)
            ValidateNativeClass(invoice, calculation, lineTotal, representation);
        var settings = new XmlWriterSettings { OmitXmlDeclaration = true, Indent = true };
        using var output = new StringWriter(CultureInfo.InvariantCulture);
        using (var writer = XmlWriter.Create(output, settings))
        {
            writer.WriteStartDocument();
            writer.WriteStartElement("ENVELOPE");
            writer.WriteStartElement("HEADER");
            writer.WriteElementString("TALLYREQUEST", "Import Data");
            writer.WriteEndElement();
            writer.WriteStartElement("BODY");
            writer.WriteStartElement("IMPORTDATA");
            writer.WriteStartElement("REQUESTDESC");
            writer.WriteElementString("REPORTNAME", "Vouchers");
            writer.WriteStartElement("STATICVARIABLES");
            writer.WriteElementString("SVCURRENTCOMPANY", companyName);
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteStartElement("REQUESTDATA");
            writer.WriteStartElement("TALLYMESSAGE");
            writer.WriteStartElement("VOUCHER");
            writer.WriteAttributeString("VCHTYPE", invoice.VoucherType);
            writer.WriteAttributeString("ACTION", "Create");
            writer.WriteAttributeString("OBJVIEW", "Invoice Voucher View");
            writer.WriteElementString("DATE", invoiceDate.ToString("yyyyMMdd", CultureInfo.InvariantCulture));
            writer.WriteElementString("VOUCHERTYPENAME", invoice.VoucherType);
            if (!string.IsNullOrEmpty(invoice.VoucherClass))
                writer.WriteElementString("CLASSNAME", invoice.VoucherClass);
            writer.WriteElementString("REFERENCE", invoice.ExternalReference);
            writer.WriteElementString("PARTYLEDGERNAME", invoice.LedgerName);
            writer.WriteElementString("PERSISTEDVIEW", "Invoice Voucher View");
            writer.WriteElementString("VCHENTRYMODE", representation ? "Accounting Invoice" : "Item Invoice");
            writer.WriteElementString("ISINVOICE", "Yes");
            writer.WriteElementString("ISOPTIONAL",
                string.Equals(invoice.SyncIntent, "OPTIONAL", StringComparison.OrdinalIgnoreCase) ? "Yes" : "No");
            if (includeGstDetails && !string.IsNullOrWhiteSpace(invoice.CustomerGstin)) writer.WriteElementString("PARTYGSTIN", invoice.CustomerGstin);
            if (includeGstDetails && !string.IsNullOrWhiteSpace(invoice.PlaceOfSupply)) writer.WriteElementString("PLACEOFSUPPLY", invoice.PlaceOfSupply);
            if (includeGstDetails && !string.IsNullOrWhiteSpace(invoice.GstRegistrationType)) writer.WriteElementString("GSTREGISTRATIONTYPE", invoice.GstRegistrationType);
            if (includeGstDetails && invoice.PartyLocation is { } location)
            {
                writer.WriteElementString("COUNTRYOFRESIDENCE", location.Country);
                writer.WriteElementString("STATENAME", location.State);
            }
            if (includeGstDetails && !string.IsNullOrWhiteSpace(invoice.SupplyClassification) && !string.IsNullOrWhiteSpace(invoice.CustomerGstin))
            {
                writer.WriteStartElement("GSTDETAILS.LIST");
                writer.WriteElementString("GSTIN", invoice.CustomerGstin);
                writer.WriteElementString("PLACEOFSUPPLY", invoice.PlaceOfSupply);
                writer.WriteElementString("GSTREGISTRATIONTYPE", invoice.GstRegistrationType);
                writer.WriteEndElement();
            }

            WriteLedgerEntry(writer, invoice.LedgerName, -invoice.Total, true,
                invoice.PartyBillWise && !invoice.TallyManagesBillAllocations ? invoice.InvoiceNumber : null);
            foreach (var tax in invoice.TaxAllocations)
                WriteLedgerEntry(writer, tax.Ledger, tax.Amount, false,
                    method: calculation is null ? null : "GST",
                    removeZero: calculation?.GstLedgers[tax.Ledger] ?? false);
            if (roundOff is not null)
                WriteLedgerEntry(writer, roundOff.Ledger, roundOff.Amount, false,
                    method: calculation is null ? null : "As Total Amount Rounding",
                    removeZero: calculation is not null, roundLimit: calculation?.Rounding?.Increment);
            if (representation)
            {
                // Accounting-only: one consolidated sales-credit entry, no stock item lines.
                writer.WriteStartElement("LEDGERENTRIES.LIST");
                writer.WriteElementString("LEDGERNAME", invoice.SalesLedger);
                writer.WriteElementString("ISDEEMEDPOSITIVE", "No");
                writer.WriteElementString("AMOUNT", lineTotal.ToString("0.00", CultureInfo.InvariantCulture));
                writer.WriteEndElement();
            }
            else
            {
                foreach (var line in invoice.Lines)
                {
                    if (string.IsNullOrWhiteSpace(line.StockItemName))
                        throw new InvalidOperationException($"No stock item is mapped for rate {line.Rate:0.00}.");
                    writer.WriteStartElement("ALLINVENTORYENTRIES.LIST");
                    writer.WriteElementString("STOCKITEMNAME", line.StockItemName);
                    writer.WriteElementString("ISDEEMEDPOSITIVE", "No");
                    var unit = string.IsNullOrWhiteSpace(line.Unit) ? invoice.Unit : line.Unit;
                    var quantity = $"{line.QuantityPieces.ToString("0.###", CultureInfo.InvariantCulture)} {unit}";
                    writer.WriteElementString("ACTUALQTY", quantity);
                    writer.WriteElementString("BILLEDQTY", quantity);
                    writer.WriteElementString("RATE", line.Rate.ToString("0.00", CultureInfo.InvariantCulture) + "/" + unit);
                    if (!string.IsNullOrWhiteSpace(line.Hsn) && includeGstDetails)
                        writer.WriteElementString("GSTHSNNAME", line.Hsn);
                    writer.WriteElementString("AMOUNT", line.Amount.ToString("0.00", CultureInfo.InvariantCulture));
                    if (hasStockAllocation)
                    {
                        writer.WriteStartElement("BATCHALLOCATIONS.LIST");
                        writer.WriteElementString("GODOWNNAME", invoice.Godown);
                        writer.WriteElementString("BATCHNAME", invoice.BatchName);
                        writer.WriteElementString("TRACKINGNUMBER", invoice.TrackingNumber);
                        writer.WriteElementString("AMOUNT", line.Amount.ToString("0.00", CultureInfo.InvariantCulture));
                        writer.WriteElementString("ACTUALQTY", quantity);
                        writer.WriteElementString("BILLEDQTY", quantity);
                        writer.WriteEndElement();
                    }
                    writer.WriteStartElement("ACCOUNTINGALLOCATIONS.LIST");
                    writer.WriteElementString("LEDGERNAME", string.IsNullOrWhiteSpace(line.SalesLedger) ? invoice.SalesLedger : line.SalesLedger);
                    writer.WriteElementString("ISDEEMEDPOSITIVE", "No");
                    if (calculation is not null) writer.WriteElementString("CLASSRATE", "100.00000");
                    writer.WriteElementString("AMOUNT", line.Amount.ToString("0.00", CultureInfo.InvariantCulture));
                    writer.WriteEndElement();
                    writer.WriteEndElement();
                }
            }

            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteEndDocument();
        }
        return output.ToString();
    }

    private static void ValidateNativeClass(OutboundInvoice invoice, OutboundClassCalculation calculation, decimal subtotal,
        bool accounting)
    {
        if (accounting || invoice.SyncIntent != "OPTIONAL" || string.IsNullOrWhiteSpace(invoice.VoucherClass)
            || invoice.Lines.Any(line => !string.IsNullOrEmpty(line.SalesLedger) && line.SalesLedger != invoice.SalesLedger)
            || !calculation.GstLedgers.Keys.ToHashSet(StringComparer.Ordinal)
                .SetEquals(invoice.TaxAllocations.Select(tax => tax.Ledger)))
            throw new InvalidOperationException("The verified voucher class differs from the approved Sales or GST allocations.");
        if (calculation.Rounding is not { } rounding)
        {
            if (invoice.RoundOff is not null)
                throw new InvalidOperationException("The voucher class does not define the approved Round Off allocation.");
            return;
        }
        if (string.IsNullOrWhiteSpace(rounding.Ledger) || rounding.Increment <= 0
            || decimal.Round(rounding.Increment, 2) != rounding.Increment
            || (invoice.RoundOff is { } adjustment && adjustment.Ledger != rounding.Ledger))
            throw new InvalidOperationException("The approved class rounding is invalid.");
        var unrounded = subtotal + invoice.TaxAllocations.Sum(tax => tax.Amount);
        var rounded = decimal.Round(unrounded / rounding.Increment, 0, MidpointRounding.AwayFromZero) * rounding.Increment;
        if (rounded != invoice.Total)
            throw new InvalidOperationException("The native Round Off calculation does not match the approved invoice total.");
    }

    private static void WriteLedgerEntry(XmlWriter writer, string ledger, decimal amount, bool isParty,
        string? billReference = null, string? method = null, bool removeZero = false, decimal? roundLimit = null)
    {
        writer.WriteStartElement("LEDGERENTRIES.LIST");
        writer.WriteElementString("LEDGERNAME", ledger);
        writer.WriteElementString("ISDEEMEDPOSITIVE", isParty || (method is null && amount < 0) ? "Yes" : "No");
        if (isParty) writer.WriteElementString("ISPARTYLEDGER", "Yes");
        if (method is not null)
        {
            writer.WriteElementString("METHODTYPE", method);
            writer.WriteElementString("LEDGERFROMITEM", "No");
            writer.WriteElementString("REMOVEZEROENTRIES", removeZero ? "Yes" : "No");
            if (roundLimit is decimal limit)
            {
                writer.WriteElementString("ROUNDTYPE", "Normal Rounding");
                writer.WriteElementString("ROUNDLIMIT", limit.ToString("0.##", CultureInfo.InvariantCulture));
            }
        }
        writer.WriteElementString("AMOUNT", amount.ToString("0.00", CultureInfo.InvariantCulture));
        if (isParty && !string.IsNullOrWhiteSpace(billReference))
        {
            writer.WriteStartElement("BILLALLOCATIONS.LIST");
            writer.WriteElementString("NAME", billReference);
            writer.WriteElementString("BILLTYPE", "New Ref");
            writer.WriteElementString("AMOUNT", amount.ToString("0.00", CultureInfo.InvariantCulture));
            writer.WriteEndElement();
        }
        writer.WriteEndElement();
    }
}

using System.Globalization;
using System.Xml;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Sync;

/// <summary>
/// shortcut: master-import tags follow the TallyPrime XML documentation; verify
/// ADDRESS/GST tags once against the controlled test company before enabling writes.
/// </summary>
public sealed class TallyLedgerXmlBuilder
{
    public string Build(OutboundLedger ledger, string companyName)
    {
        if (string.IsNullOrWhiteSpace(companyName))
            throw new InvalidOperationException("Tally company is required.");
        if (string.IsNullOrWhiteSpace(ledger.Name))
            throw new InvalidOperationException("Customer ledger name is required.");
        if (string.IsNullOrWhiteSpace(ledger.Group))
            throw new InvalidOperationException("Customer ledger group is not configured.");
        if (ledger.Overwrite || !string.IsNullOrWhiteSpace(ledger.ExistingIdentifier))
            throw new InvalidOperationException("Only new ledger creation is supported.");
        if ((!string.IsNullOrWhiteSpace(ledger.Gstin) || !string.IsNullOrWhiteSpace(ledger.GstRegistrationType))
            && ledger.GstRegistrationType is not ("Regular" or "Compositionable" or "Unregistered" or "Consumer" or "Others"))
            throw new InvalidOperationException("A supported GST registration type is required.");

        var settings = new XmlWriterSettings { OmitXmlDeclaration = false, Indent = true };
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
            writer.WriteElementString("REPORTNAME", "All Masters");
            writer.WriteStartElement("STATICVARIABLES");
            writer.WriteElementString("SVCURRENTCOMPANY", companyName);
            writer.WriteEndElement();
            writer.WriteEndElement();
            writer.WriteStartElement("REQUESTDATA");
            writer.WriteStartElement("TALLYMESSAGE");
            writer.WriteStartElement("LEDGER");
            writer.WriteAttributeString("NAME", ledger.Name);
            writer.WriteAttributeString("ACTION", "Create");
            writer.WriteElementString("NAME", ledger.Name);
            writer.WriteElementString("PARENT", ledger.Group);
            if (!string.IsNullOrWhiteSpace(ledger.Address))
            {
                writer.WriteStartElement("ADDRESS.LIST");
                writer.WriteAttributeString("TYPE", "Other");
                writer.WriteElementString("ADDRESS", ledger.Address);
                writer.WriteEndElement();
            }
            if (!string.IsNullOrWhiteSpace(ledger.State))
                writer.WriteElementString("STATE", ledger.State);
            if (!string.IsNullOrWhiteSpace(ledger.Country))
                writer.WriteElementString("COUNTRYOFRESIDENCE", ledger.Country);
            if (!string.IsNullOrWhiteSpace(ledger.Pincode))
                writer.WriteElementString("PINCODE", ledger.Pincode);
            if (!string.IsNullOrWhiteSpace(ledger.Pan))
                writer.WriteElementString("PAN", ledger.Pan);
            if (!string.IsNullOrWhiteSpace(ledger.GstRegistrationType))
            {
                writer.WriteStartElement("GSTDETAILS.LIST");
                if (!string.IsNullOrWhiteSpace(ledger.Gstin))
                    writer.WriteElementString("GSTIN", ledger.Gstin);
                writer.WriteElementString("GSTREGISTRATIONTYPE", ledger.GstRegistrationType);
                writer.WriteEndElement();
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
}

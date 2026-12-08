using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record SyntheticFinancialCapture(Guid Company, DateTimeOffset AsOf, string Type, string Completeness,
    string EnvelopeSha256, IReadOnlyList<Dictionary<string, string>> Rows, SyntheticVoucherHistory? History = null)
{
    // The fixture envelope describes synthetic evidence only. No installed Tally response is assumed to have this shape.
    internal static SyntheticFinancialCapture Parse(string xml, Guid expectedCompany, bool incremental = false)
    {
        var root = XDocument.Parse(xml).Root;
        if (root?.Name != "STOCKFLOW_FINANCIAL_FIXTURE"
            || !Guid.TryParse((string?)root.Attribute("company_guid"), out var company)
            || company == Guid.Empty || company != expectedCompany)
            throw new InvalidDataException("The financial response lacks the expected operation-bound company GUID.");
        var type = (string?)root.Attribute("type");
        var completeness = (string?)root.Attribute("completeness");
        if (type is not ("OUTSTANDING" or "LEDGER_BALANCE" or "VOUCHER_HISTORY")
            || completeness is not ("COMPLETE" or "INCOMPLETE" or "AMBIGUOUS" or "FAILED")
            || !DateTimeOffset.TryParseExact((string?)root.Attribute("as_of"), "O", CultureInfo.InvariantCulture,
                DateTimeStyles.None, out var asOf))
            throw new InvalidDataException("The synthetic financial response is outside the supported contract.");
        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(xml))).ToLowerInvariant();
        if (type == "VOUCHER_HISTORY")
            return new(company, asOf, type, completeness, hash, [], SyntheticVoucherHistory.Parse(root, company, completeness, incremental));
        if (root.Elements().Any(node => node.Name != "ROW"))
            throw new InvalidDataException("The financial balance capture can only contain balance rows.");
        var rows = new List<Dictionary<string, string>>();
        foreach (var node in root.Elements("ROW"))
        {
            if (completeness != "COMPLETE" || !Guid.TryParse((string?)node.Attribute("ledger_guid"), out var ledger)
                || ledger == Guid.Empty || !Guid.TryParse((string?)node.Attribute("company_guid"), out var rowCompany)
                || rowCompany != company)
                throw new InvalidDataException("The financial row lacks the exact capture company and ledger identity.");
            var row = new Dictionary<string, string>
            {
                ["ledger_guid"] = ledger.ToString(), ["currency"] = (string?)node.Attribute("currency") ?? "",
                ["balance_type"] = (string?)node.Attribute("balance_type") ?? "",
            };
            foreach (var key in new[] { "amount", "opening_balance", "base_amount" })
            {
                var field = node.Attribute(key);
                if (field is null && key != "amount") continue;
                var amount = FinancialAmount.Parse((string?)field);
                row[key] = FinancialAmount.ToWire(amount.Value)
                    ?? throw new InvalidDataException($"Financial field {key} is {amount.Status}.");
            }
            if (node.Attribute("base_currency") is { } baseCurrency)
                row["base_currency"] = baseCurrency.Value;
            rows.Add(row);
        }
        return new(company, asOf, type, completeness, hash, rows);
    }
}

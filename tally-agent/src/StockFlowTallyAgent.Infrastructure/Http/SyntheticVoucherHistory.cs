using System.Globalization;
using System.Text.Json;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record SyntheticVoucherHistory(string PeriodStart, string PeriodEnd, string AccountingDate,
    string[] Categories, object[] Vouchers, object[] Bills)
{
    internal static SyntheticVoucherHistory Parse(XElement root, Guid company, string completeness, bool incremental = false)
    {
        var groups = Children(root, "VOUCHERS", "BILLS");
        if (groups.Length != 2 || groups.Select(node => node.Name).Distinct().Count() != 2)
            throw new InvalidDataException("Voucher and bill sections must both be explicitly present.");
        var vouchers = Children(groups.Single(node => node.Name == "VOUCHERS"), "VOUCHER");
        var bills = Children(groups.Single(node => node.Name == "BILLS"), "BILL");
        if (completeness != "COMPLETE" && (vouchers.Length != 0 || bills.Length != 0))
            throw new InvalidDataException("Ambiguous, partial or failed evidence cannot supply verified voucher history.");
        return new(DateValue(root, "period_start"), DateValue(root, "period_end"), DateValue(root, "accounting_date"),
            Required(root, "voucher_categories").Split(','), vouchers.Select(node => incremental
                ? IncrementalVoucher(node, company) : Voucher(node, company)).ToArray(),
            bills.Select(node => Bill(node, company)).ToArray());
    }

    private static object IncrementalVoucher(XElement node, Guid company)
    {
        if (!long.TryParse(Required(node, "change_marker"), NumberStyles.None, CultureInfo.InvariantCulture, out var marker)
            || marker < 0 || marker > 9_007_199_254_740_991L)
            throw new InvalidDataException("Invalid synthetic voucher change position.");
        var fields = JsonSerializer.SerializeToElement(Voucher(node, company)).EnumerateObject()
            .ToDictionary(field => field.Name, field => (object)field.Value);
        fields["change_marker"] = marker;
        fields["voucher_type_guid"] = Identity(node, "voucher_type_guid");
        return fields;
    }

    private static object Voucher(XElement node, Guid company)
    {
        RequireCompany(node, company);
        var postings = Children(node, "POSTING");
        if (postings.Length == 0) throw new InvalidDataException("The voucher lacks posting evidence.");
        return new
        {
            company_guid = company, voucher_guid = Identity(node, "voucher_guid"),
            master_id = PositiveNumber(node, "master_id"), alter_id = PositiveNumber(node, "alter_id"),
            category = Required(node, "category"), voucher_type = Required(node, "voucher_type"),
            voucher_date = DateValue(node, "voucher_date"), voucher_number = Required(node, "voucher_number"),
            reference_number = Required(node, "reference_number"), party_ledger_guid = Identity(node, "party_ledger_guid"),
            currency = Required(node, "currency"), amount = Amount(node, "amount"), state = Required(node, "state"),
            postings = postings.Select(Posting).ToArray(),
        };
    }

    private static object Posting(XElement node)
    {
        var children = Children(node, "ALLOCATIONS");
        if (children.Length != 1) throw new InvalidDataException("The posting lacks explicit allocation coverage.");
        var result = Money(node);
        result["posting_guid"] = Identity(node, "posting_guid");
        result["allocation_coverage"] = Required(node, "allocation_coverage");
        result["allocations"] = Children(children[0], "ALLOCATION").Select(Allocation).ToArray();
        return result;
    }

    private static object Allocation(XElement node)
    {
        Children(node);
        var row = new Dictionary<string, object?>
        {
            ["source_id"] = Identity(node, "source_id"), ["classification"] = Required(node, "classification"),
            ["amount"] = Amount(node, "amount"),
        };
        foreach (var key in new[] { "bill_guid", "reverses_voucher_guid", "reverses_allocation_guid" })
            if (node.Attribute(key) is not null) row[key] = Identity(node, key);
        return row;
    }

    private static object Bill(XElement node, Guid company)
    {
        RequireCompany(node, company);
        Children(node);
        var row = Money(node);
        row["company_guid"] = company;
        row["bill_guid"] = Identity(node, "bill_guid");
        row["bill_reference"] = Required(node, "bill_reference");
        row["bill_date"] = node.Attribute("bill_date") is null ? null : DateValue(node, "bill_date");
        row["due_date"] = node.Attribute("due_date") is null ? null : DateValue(node, "due_date");
        row["due_date_status"] = Required(node, "due_date_status");
        if (node.Attribute("credit_period") is { } period) row["credit_period"] = period.Value;
        return row;
    }

    private static Dictionary<string, object?> Money(XElement node)
    {
        var row = new Dictionary<string, object?>
        {
            ["ledger_guid"] = Identity(node, "ledger_guid"), ["amount"] = Amount(node, "amount"),
            ["balance_type"] = Required(node, "balance_type"), ["currency"] = Required(node, "currency"),
        };
        if (node.Attribute("base_amount") is not null || node.Attribute("base_currency") is not null)
        {
            row["base_amount"] = Amount(node, "base_amount");
            row["base_currency"] = Required(node, "base_currency");
        }
        return row;
    }

    private static XElement[] Children(XElement node, params string[] names)
    {
        var elements = node.Elements().ToArray();
        if (elements.Any(element => !names.Contains(element.Name.ToString())))
            throw new InvalidDataException("Unexpected element in the synthetic voucher capture.");
        return elements;
    }

    private static void RequireCompany(XElement node, Guid company)
    {
        if (Identity(node, "company_guid") != company)
            throw new InvalidDataException("The accounting row belongs to another company.");
    }

    private static string Required(XElement node, string key) =>
        (string?)node.Attribute(key) ?? throw new InvalidDataException($"Missing financial field {key}.");
    private static Guid Identity(XElement node, string key) =>
        Guid.TryParse(Required(node, key), out var value) && value != Guid.Empty
            ? value : throw new InvalidDataException($"Unverified financial identity {key}.");
    private static long PositiveNumber(XElement node, string key) =>
        long.TryParse(Required(node, key), NumberStyles.None, CultureInfo.InvariantCulture, out var value) && value > 0
            ? value : throw new InvalidDataException($"Unverified financial number {key}.");
    private static string DateValue(XElement node, string key) =>
        DateOnly.TryParseExact(Required(node, key), "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var value)
            ? value.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) : throw new InvalidDataException($"Invalid financial date {key}.");
    private static string Amount(XElement node, string key) =>
        FinancialAmount.ToWire(FinancialAmount.Parse((string?)node.Attribute(key)).Value)
            ?? throw new InvalidDataException($"Unavailable financial amount {key}.");
}

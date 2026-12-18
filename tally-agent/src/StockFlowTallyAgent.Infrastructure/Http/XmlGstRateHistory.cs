using System.Globalization;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

public partial class XmlTallyDataSource
{
    private static readonly string[] GstHistoryFlags =
    [
        "GSTCALCSLABONMRP", "INCLUDEEXPFORSLABCALC", "ISREVERSECHARGEAPPLICABLE", "ISTAXONMRP",
        "ISNONGSTGOODS",
    ];

    private static readonly string[] GstHistoryFields =
    [
        "APPLICABLEFROM", "CALCULATIONTYPE", "TAXABILITY", "SRCOFGSTDETAILS", "STATEWISEDETAILS.LIST",
        "GSTINELIGIBLEITC", "REVERSECHARGERATE", ..GstHistoryFlags,
    ];

    // A directly specified, unconditioned history is a sequence of dated
    // revisions of one rule. Flattened rows alone cannot establish that scope.
    private static string NormalizeGstHistory(XElement stock, IReadOnlyList<GstRateInfo> rates)
    {
        if (rates.Count == 0 || stock.Elements("GUID").Count() != 1 || DirectValue(stock, "GUID").Length == 0)
            return string.Empty;
        var source = stock.Elements("GSTDETAILS.LIST").Where(row => row.HasElements).ToArray();
        if (source.Length < 2)
            return string.Empty;

        var revisions = new SortedDictionary<DateOnly, Dictionary<string, decimal>>();
        var itc = DirectValue(source[0], "GSTINELIGIBLEITC");
        foreach (var row in source)
        {
            if (!HasOnlyHistoryFields(row, GstHistoryFields)
                || DirectValue(row, "SRCOFGSTDETAILS") != "Specify Details Here"
                || DirectValue(row, "TAXABILITY") != "Taxable"
                || DirectValue(row, "CALCULATIONTYPE") is not ("" or "On Value")
                || DirectValue(row, "GSTINELIGIBLEITC") != itc
                || GstHistoryFlags.Any(field => DirectValue(row, field) is not ("" or "No"))
                || DirectValue(row, "REVERSECHARGERATE") is not ("" or "0" or "0.00")
                || !DateOnly.TryParseExact(DirectValue(row, "APPLICABLEFROM"), "yyyyMMdd",
                    CultureInfo.InvariantCulture, DateTimeStyles.None, out var from)
                || !TryReadUnconditionalGstSplit(row, out var split)
                || !revisions.TryAdd(from, split))
                return string.Empty;
        }

        // Every projected rate must reconcile with the same source history.
        // Unknown conditions or an explicit end date use the existing resolver.
        var projected = rates.GroupBy(rate => rate.EffectiveFrom ?? "").ToDictionary(group => group.Key);
        if (projected.Count != revisions.Count)
            return string.Empty;
        foreach (var (date, split) in revisions)
        {
            if (!projected.TryGetValue(date.ToString("yyyyMMdd", CultureInfo.InvariantCulture), out var rows)
                || rows.Count() != split.Count
                || rows.Any(rate => rate.Source != "STOCK_ITEM" || rate.SourcePriority != 10
                    || !string.IsNullOrWhiteSpace(rate.EffectiveTo) || rate.SupplyClassification.Length != 0
                    || rate.PlaceOfSupplyCode.Length != 0
                    || !split.TryGetValue(rate.Component, out var expected) || expected != rate.Rate))
                return string.Empty;
        }

        var evidence = new XElement("STOCKITEM", new XElement(stock.Element("GUID")!),
            stock.Elements("HSNDETAILS.LIST").Where(row => row.HasElements).Select(row => new XElement(row)),
            source.Select(row => new XElement(row))).ToString(SaveOptions.DisableFormatting);
        if (evidence.Length > 32768)
            return string.Empty;
        var dates = revisions.Keys.ToArray();
        for (var index = 0; index < dates.Length - 1; index++)
        {
            var day = dates[index].ToString("yyyyMMdd", CultureInfo.InvariantCulture);
            var through = dates[index + 1].AddDays(-1).ToString("yyyyMMdd", CultureInfo.InvariantCulture);
            foreach (var rate in projected[day])
                rate.EffectiveTo = through;
        }
        return evidence;
    }

    private static bool TryReadUnconditionalGstSplit(XElement row, out Dictionary<string, decimal> split)
    {
        split = new();
        var states = row.Elements("STATEWISEDETAILS.LIST").Where(state => state.HasElements).ToArray();
        if (states.Length != 1 || DirectValue(states[0], "STATENAME") != "Any"
            || !HasOnlyHistoryFields(states[0], ["STATENAME", "RATEDETAILS.LIST"]))
            return false;

        var dutyHeads = new HashSet<string>();
        foreach (var rate in states[0].Elements("RATEDETAILS.LIST").Where(rate => rate.HasElements))
        {
            var duty = DirectValue(rate, "GSTRATEDUTYHEAD");
            var valuation = rate.Element("GSTRATEVALUATIONTYPE")?.Value.Trim().TrimStart('\u0004').Trim();
            var value = DirectValue(rate, "GSTRATE");
            if (!dutyHeads.Add(duty) || !HasOnlyHistoryFields(rate,
                    ["GSTRATEDUTYHEAD", "GSTRATEVALUATIONTYPE", "GSTRATE", "GSTRATEPERUNIT"])
                || DirectValue(rate, "GSTRATEPERUNIT") is not ("" or "0" or "0.00"))
                return false;
            if (duty is "Cess" or "State Cess")
            {
                if (value.Length == 0 && valuation == (duty == "Cess" ? "Not Applicable" : "Based on Value"))
                    continue;
                if (value is not ("0" or "0.00") || valuation != (duty == "Cess" ? "Not Applicable" : "Based on Value"))
                    return false;
                split.TryAdd("CESS", 0m);
                continue;
            }
            if (duty is not ("CGST" or "SGST/UTGST" or "IGST") || valuation != "Based on Value"
                || !decimal.TryParse(value, NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var amount)
                || amount is < 0m or > 100m || !split.TryAdd(GstComponentForDutyHead(duty), amount))
                return false;
        }
        return split.TryGetValue("CGST", out var cgst) && split.TryGetValue("SGST", out var sgst)
            && split.TryGetValue("IGST", out var igst) && cgst + sgst == igst;
    }

    private static bool HasOnlyHistoryFields(XElement element, string[] fields) =>
        element.Elements().Where(child => child.HasElements || !string.IsNullOrWhiteSpace(child.Value))
            .All(child => fields.Contains(child.Name.LocalName))
        && element.Elements().Where(child => !child.Name.LocalName.EndsWith(".LIST", StringComparison.Ordinal))
            .GroupBy(child => child.Name.LocalName).All(group => group.Count() == 1 && !group.First().HasElements);
}

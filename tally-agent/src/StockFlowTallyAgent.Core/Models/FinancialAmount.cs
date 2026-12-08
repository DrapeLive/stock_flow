using System.Globalization;
using System.Text.RegularExpressions;

namespace StockFlowTallyAgent.Core.Models;

public readonly record struct FinancialAmount(decimal? Value, string Status)
{
    public static FinancialAmount Parse(string? raw)
    {
        if (raw is null) return new(null, "MISSING");
        var value = raw.Trim();
        if (value.Length == 0) return new(null, "EMPTY");
        if (Regex.IsMatch(value, @"^[+-]?[0-9.]+\s*[A-Za-z]{2,3}$"))
            return new(null, "UNSUPPORTED");
        var match = Regex.Match(value, @"\A[+-]?([0-9]+)(?:\.([0-9]+))?\z");
        if (!match.Success) return new(null, "MALFORMED");
        if (match.Groups[1].Value.TrimStart('0').Length > 16 || match.Groups[2].Length > 2
            || !decimal.TryParse(value, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint,
                CultureInfo.InvariantCulture, out var amount))
            return new(null, "OUT_OF_RANGE");
        return new(amount, "VALID");
    }

    public static string? ToWire(decimal? amount) => amount?.ToString(CultureInfo.InvariantCulture);
}

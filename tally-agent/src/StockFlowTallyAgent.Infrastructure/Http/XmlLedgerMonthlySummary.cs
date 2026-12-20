using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record LedgerMonthlyMovement(DateOnly Date, decimal SignedAmount);
internal sealed record ReviewedLedgerMonth(string debit, string credit, string closing);
internal sealed record ReportedLedgerOpening(DateOnly period_start, string amount, string evidence_sha256);
internal sealed record ReportedLedgerPeriod(string opening, string closing, string evidence_sha256);
internal sealed record ReviewedLedgerBalance(string ledger_guid, string opening, IReadOnlyList<ReviewedLedgerMonth> months,
    string report_sha256, [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    IReadOnlyList<ReportedLedgerOpening>? reported_openings = null,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    ReportedLedgerPeriod? whole_period_balance = null);

public partial class XmlTallyDataSource
{
    private static int FinancialMonthCount(DateOnly from, DateOnly to) =>
        (to.Year - from.Year) * 12 + to.Month - from.Month + 1;

    internal async Task<IReadOnlyDictionary<string, XElement>> ReadLedgerTrialOpeningsAsync(string endpoint, string company,
        DateOnly from, DateOnly to, IReadOnlyList<string> identities, CancellationToken ct, bool stored = false,
        Action<int>? observeBytes = null, bool openingBills = false, bool includeOpeningBillRows = false,
        bool includePeriodClosing = false)
    {
        if (identities.Count < 1 || identities.Count > (stored ? 128 : 16))
            throw new ArgumentOutOfRangeException(nameof(identities));
        var expected = identities.ToDictionary(key => key, key =>
            uint.Parse(key.AsSpan(key.LastIndexOf('-') + 1), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture),
            StringComparer.OrdinalIgnoreCase);
        var date = from.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var end = to.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var request = BuildCollectionRequest(stored ? "StockFlowLedgerBooks" : "StockFlowLedgerTrials", "Ledger", company,
            stored ? [] : [("SVFROMDATE", date), ("SVTODATE", end), ("SVCURRENTDATE", end)],
            "Name", "GUID", "MasterID", stored ? "OpeningBalance" : "TBalOpening");
        var filter = string.Join(" OR ", expected.Values.Select(id => FormattableString.Invariant($"$MasterID = {id}")));
        var xml = XDocument.Parse(WithVoucherFilter(request, filter));
        var definition = xml.Descendants("COLLECTION").Single();
        definition.Add(new XElement("MAX", identities.Count + 1));
        if (includePeriodClosing)
        {
            var variables = xml.Descendants("STATICVARIABLES").Single();
            foreach (var field in new[] { "SVFROMDATE", "SVTODATE", "SVCURRENTDATE" })
                variables.Element(field)!.SetAttributeValue("TYPE", "Date");
            definition.Add(new XElement("NATIVEMETHOD", "TBalClosing"));
        }
        if (stored && openingBills)
        {
            definition.Add(new XElement("NATIVEMETHOD", "IsBillWiseOn"), new XElement("NATIVEMETHOD", "AlterID"),
                new XElement("COMPUTE", "StockFlowOpeningBillCount : $$NumItems:BillAllocations"));
            if (includeOpeningBillRows)
                definition.Add(new XElement("FETCH", "BillAllocations.*"));
        }
        var result = new Dictionary<string, XElement>(StringComparer.OrdinalIgnoreCase);
        XDocument reply;
        try
        {
            reply = await PostXmlAsync(endpoint, xml.ToString(SaveOptions.DisableFormatting), ct,
                observeBytes: observeBytes, outstandingReport: openingBills,
                diagnosticOperation: openingBills ? "ledger-opening-bill-count" : stored ? "ledger-books-opening" : "ledger-trial-opening");
        }
        catch (InvalidOperationException error) when (stored && !IsProviderHeld(endpoint)
            && error.Message is ("Tally returned an error envelope." or "Tally returned an error in its response envelope."))
        {
            return result;
        }
        var collection = reply.Root?.Element("BODY")?.Element("DATA")?.Element("COLLECTION");
        if (reply.Root?.Element("HEADER")?.Element("STATUS")?.Value != "1" || collection is null)
            return result;
        foreach (var row in collection.Elements("LEDGER"))
        {
            var identity = row.Element("GUID")?.Value.Trim();
            if (identity is null || !expected.TryGetValue(identity, out var id)
                || !uint.TryParse(row.Element("MASTERID")?.Value.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var observed)
                || observed != id || !result.TryAdd(identity, row))
                throw new InvalidDataException("The ledger opening batch returned an unexpected or duplicate identity.");
        }
        return result;
    }

    internal sealed record OpeningBill(string Reference, DateOnly Date, decimal Amount);

    internal static LedgerRevision? InactiveBillOpening(XElement row, string name, string identity, bool billWise = true,
        IReadOnlyCollection<OpeningBill>? settledBills = null, decimal? settledBalance = null)
    {
        if (!TryLedgerOpening(row, "OPENINGBALANCE", name, identity, out var opening)
            || row.Elements("ISBILLWISEON").Take(2).ToArray() is not [var tracked]
            || tracked.Value.Trim() != (billWise ? "Yes" : "No")
            || row.Elements("STOCKFLOWOPENINGBILLCOUNT").Take(2).ToArray() is not [var count])
            return null;
        if (settledBills is null)
            return (settledBalance is null || !billWise) && opening == (settledBalance ?? 0) && count.Value.Trim() == "0"
                ? ReadLedgerRevision(row) : null;
        if (!billWise || settledBills.Count is 0 or > 1000 ||
            !int.TryParse(count.Value.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var billCount)
            || billCount != settledBills.Count || opening != settledBills.Sum(bill => bill.Amount))
            return null;

        var expected = new HashSet<OpeningBill>(settledBills);
        if (expected.Count != billCount)
            return null;
        foreach (var bill in row.Elements("BILLALLOCATIONS.LIST"))
        {
            if (bill.Elements("NAME").Take(2).ToArray() is not [var reference]
                || bill.Elements("BILLDATE").Take(2).ToArray() is not [var date]
                || bill.Elements("OPENINGBALANCE").Take(2).ToArray() is not [var amount]
                || reference.HasElements || date.HasElements || amount.HasElements
                || !DateOnly.TryParseExact(date.Value.Trim(), "yyyyMMdd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var day)
                || FinancialAmount.Parse(amount.Value).Value is not { } value || value == 0
                || !expected.Remove(new(reference.Value.Trim(), day, value)))
                return null;
        }
        return expected.Count == 0 ? ReadLedgerRevision(row) : null;
    }

    internal static ReviewedLedgerBalance? ReconcileInactiveLedger(XElement? row, string name, string identity,
        DateOnly booksFrom, DateOnly through, IReadOnlyList<LedgerMonthlyMovement> posted)
    {
        if (posted.Count != 0 || !TryLedgerOpening(row, "OPENINGBALANCE", name, identity, out var opening) || opening != 0)
            return null;
        var months = ExpectedLedgerMonths(booksFrom, through, opening, posted);
        var witness = FormattableString.Invariant($"Books opening\n{identity}\n{booksFrom:yyyy-MM-dd}\n{through:yyyy-MM-dd}\n")
            + row!.ToString(SaveOptions.DisableFormatting);
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(witness))).ToLowerInvariant();
        return new(identity, LedgerAmount(opening), months.Select(WireMonth).ToArray(), digest);
    }

    internal async Task<ReviewedLedgerBalance> ReadVerifiedLedgerMonthlySummaryAsync(string endpoint, string company,
        string ledger, string ledgerGuid, DateOnly from, DateOnly to, IReadOnlyList<LedgerMonthlyMovement> posted,
        CancellationToken ct, ReviewedLedgerBalance? checkpoint = null, XElement? candidate = null)
    {
        if (to < from || posted.Any(row => row.Date < from || row.Date > to))
            throw new InvalidDataException("Ledger Monthly Summary requires movements inside the exact reporting period.");
        decimal opening = 0;
        var openingWitness = "";
        var needsFallback = false;
        if (checkpoint is not null && checkpoint.reported_openings is null)
            (opening, openingWitness, needsFallback) = await ReadOpeningAsync();

        if (checkpoint is { reported_openings: null } && checkpoint.ledger_guid == ledgerGuid
            && decimal.TryParse(checkpoint.opening, CultureInfo.InvariantCulture, out var previousOpening) && previousOpening == opening)
        {
            var expected = ExpectedLedgerMonths(from, to, opening, posted);
            if (expected.All(HasExactWireAmounts) && checkpoint.months.SequenceEqual(expected.Select(WireMonth)))
            {
                var replayWitness = openingWitness + "\n" + checkpoint.report_sha256;
                return checkpoint with { report_sha256 = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(replayWitness))).ToLowerInvariant() };
            }
        }
        var periodEnd = EndOfReport(from);
        var report = await ReadReportAsync(from, periodEnd);
        var firstMovements = periodEnd == to ? posted : posted.Where(row => row.Date <= periodEnd).ToArray();
        if (checkpoint is null || checkpoint.reported_openings is not null)
        {
            if (ObservedOpening(report, from, periodEnd, firstMovements) is decimal reconciledOpening)
                opening = reconciledOpening;
            else
                (opening, openingWitness, needsFallback) = await ReadOpeningAsync();
        }
        var months = new List<ReviewedLedgerMonth>();
        decimal closing;
        try { closing = VerifyLedgerMonthlySummary(report, from, periodEnd, opening, firstMovements, months); }
        catch (InvalidDataException) when (needsFallback)
        {
            // The trial opening is only a candidate. Reconcile an independently observed named opening if it disagrees.
            (opening, openingWitness) = await ReadNamedOpeningAsync();
            months.Clear();
            closing = VerifyLedgerMonthlySummary(report, from, periodEnd, opening, firstMovements, months);
        }
        var witnessed = new StringBuilder(openingWitness).Append('\n').Append(report.ToString(SaveOptions.DisableFormatting));
        var reportedOpenings = new List<ReportedLedgerOpening>();
        while (periodEnd < to)
        {
            var nextStart = periodEnd.AddDays(1);
            periodEnd = EndOfReport(nextStart);
            report = await ReadReportAsync(nextStart, periodEnd);
            var movements = posted.Where(row => row.Date >= nextStart && row.Date <= periodEnd).ToArray();
            if (ObservedOpening(report, nextStart, periodEnd, movements) is decimal reportedOpening
                && reportedOpening != closing)
            {
                var (trialOpening, trialClosing, witness) = await ReadTrialPeriodAsync(nextStart, periodEnd);
                if (trialOpening != reportedOpening)
                    throw new InvalidDataException("The reported ledger opening differs from the Trial Balance.");
                closing = VerifyLedgerMonthlySummary(report, nextStart, periodEnd, trialOpening, movements, months);
                if (closing != trialClosing)
                    throw new InvalidDataException("The reported ledger closing differs from the Trial Balance.");
                reportedOpenings.Add(new(nextStart, LedgerAmount(trialOpening), witness));
                witnessed.Append('\n').Append(witness);
            }
            else
                closing = VerifyLedgerMonthlySummary(report, nextStart, periodEnd, closing, movements, months);
            witnessed.Append(FormattableString.Invariant($"\n{nextStart:yyyy-MM-dd}/{periodEnd:yyyy-MM-dd}\n"))
                .Append(report.ToString(SaveOptions.DisableFormatting));
        }
        ReportedLedgerPeriod? wholePeriod = null;
        if (reportedOpenings.Count != 0)
        {
            // A period report may start the ledger afresh. Independently reconcile the entire voucher history as well.
            var (wholeOpening, wholeClosing, witness) = await ReadTrialPeriodAsync(from, to);
            if (wholeOpening != opening || wholeClosing != opening + posted.Sum(row => row.SignedAmount))
                throw new InvalidDataException("The full Trial Balance disagrees with the verified ledger history.");
            wholePeriod = new(LedgerAmount(wholeOpening), LedgerAmount(wholeClosing), witness);
            witnessed.Append('\n').Append(witness);
        }
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(witnessed.ToString()))).ToLowerInvariant();
        return new(ledgerGuid, LedgerAmount(opening), months, digest,
            reportedOpenings.Count == 0 ? null : reportedOpenings, wholePeriod);

        async Task<(decimal Opening, decimal Closing, string Witness)> ReadTrialPeriodAsync(DateOnly start, DateOnly end)
        {
            var trial = await ReadLedgerTrialOpeningsAsync(endpoint, company, start, end,
                [ledgerGuid], ct, includePeriodClosing: true);
            if (!trial.TryGetValue(ledgerGuid, out var row)
                || !TryLedgerOpening(row, "TBALOPENING", ledger, ledgerGuid, out var trialOpening)
                || !TryLedgerOpening(row, "TBALCLOSING", ledger, ledgerGuid, out var trialClosing))
                throw new InvalidDataException("The exact ledger lacks explicit opening and closing Trial Balance evidence.");
            var proof = FormattableString.Invariant($"{ledgerGuid}\n{start:yyyy-MM-dd}/{end:yyyy-MM-dd}\n")
                + row.ToString(SaveOptions.DisableFormatting);
            return (trialOpening, trialClosing, Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(proof))).ToLowerInvariant());
        }

        DateOnly EndOfReport(DateOnly start) =>
            FinancialMonthCount(start, to) <= 12 ? to : new DateOnly(start.Year, start.Month, 1).AddMonths(12).AddDays(-1);

        Task<XDocument> ReadReportAsync(DateOnly start, DateOnly end)
        {
            var request = new XElement("ENVELOPE",
                new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                    new XElement("TYPE", "Data"), new XElement("ID", "Ledger Monthly Summary")),
                new XElement("BODY", new XElement("DESC", new XElement("STATICVARIABLES",
                    new XElement("SVCURRENTCOMPANY", company), new XElement("LEDGERNAME", ledger), new XElement("SVLEDGERNAME", ledger),
                    new XElement("SVFROMDATE", start.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                    new XElement("SVTODATE", end.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                    new XElement("SVEXPORTFORMAT", "$$SysName:XML")))));
            return PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
                diagnosticOperation: "ledger-monthly-summary");
        }

        async Task<(decimal Opening, string Witness, bool FromTrial)> ReadOpeningAsync()
        {
            if (TryLedgerOpening(candidate, "TBALOPENING", ledger, ledgerGuid, out var amount))
                return (amount, candidate!.ToString(SaveOptions.DisableFormatting), true);
            var (named, witness) = await ReadNamedOpeningAsync();
            return (named, witness, false);
        }

        async Task<(decimal Opening, string Witness)> ReadNamedOpeningAsync()
        {
            var request = new XElement("ENVELOPE",
                new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                    new XElement("TYPE", "Object"), new XElement("SUBTYPE", "Ledger"),
                    new XElement("ID", new XAttribute("TYPE", "Name"), ledger)),
                new XElement("BODY", new XElement("DESC", new XElement("STATICVARIABLES",
                    new XElement("SVCURRENTCOMPANY", company), new XElement("SVEXPORTFORMAT", "$$SysName:XML")),
                    new XElement("FETCHLIST", new XElement("FETCH", "Name"), new XElement("FETCH", "GUID"),
                        new XElement("FETCH", "OpeningBalance")))));
            var reply = await PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
                diagnosticOperation: "ledger-opening-object");
            if (reply.Descendants("LEDGER").Where(row => row.Element("GUID") is not null).ToArray() is not [var identity]
                || !TryLedgerOpening(identity, "OPENINGBALANCE", ledger, ledgerGuid, out var value))
                throw new InvalidDataException("The named ledger did not return its exact identity and explicit books opening.");
            return (value, reply.ToString(SaveOptions.DisableFormatting));
        }
    }

    private static string LedgerAmount(decimal amount) => amount.ToString("F2", CultureInfo.InvariantCulture);

    private static bool TryLedgerOpening(XElement? row, string fieldName, string ledger, string ledgerGuid, out decimal value)
    {
        value = 0;
        return row is not null && string.Equals(row.Element("GUID")?.Value.Trim(), ledgerGuid, StringComparison.OrdinalIgnoreCase)
            && string.Equals(row.Element("NAME")?.Value.Trim() ?? row.Attribute("NAME")?.Value.Trim(), ledger, StringComparison.Ordinal)
            && row.Elements(fieldName).ToArray() is [var field] && !field.HasElements && TrySignedAmount(field.Value.Trim(), out value);
    }

    internal async Task<IReadOnlyDictionary<string, XElement>> ReadLedgerGroupBalanceReportAsync(string endpoint,
        string company, string? group, DateOnly from, DateOnly to, CancellationToken ct)
    {
        var variables = new XElement("STATICVARIABLES", new XElement("SVCURRENTCOMPANY", company),
            new XElement("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
            new XElement("SVTODATE", to.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
            new XElement("DSPSHOWOPENING", "Yes"), new XElement("DSPSHOWTRANS", "Yes"),
            new XElement("SVEXPORTFORMAT", "$$SysName:XML"));
        var description = new XElement("REQUESTDESC", new XElement("REPORTNAME", group is null ? "Trial Balance" : "Group Summary"), variables);
        if (group is null)
        {
            variables.Add(new XElement("SVCURRENTDATE", to.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                new XElement("ISLEDGERWISE", "Yes"));
            description.Add(new XElement("TDL", new XElement("TDLMESSAGE", new XElement("REPORT",
                new XAttribute("NAME", "Trial Balance"), new XAttribute("ISMODIFY", "Yes"), new XElement("SET", "IsLedgerWise : Yes")))));
        }
        else
            variables.Add(new XElement("GROUPNAME", group), new XElement("SVGROUPNAME", group),
                new XElement("EXPLODEALLLEVELS", "Yes"), new XElement("EXPLODEFLAG", "Yes"));
        var request = new XElement("ENVELOPE", new XElement("HEADER", new XElement("TALLYREQUEST", "Export Data")),
            new XElement("BODY", new XElement("EXPORTDATA", description)));
        try
        {
            var reply = await PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
                diagnosticOperation: group is null ? "ledger-wise-trial" : "ledger-group-summary", allowEmptyReport: true);
            return GroupBalanceRows(reply);
        }
        catch (InvalidOperationException error) when ((error.Message is "Tally returned an error envelope."
                or "Tally returned an error in its response envelope.") && !IsProviderHeld(endpoint))
        {
            return new Dictionary<string, XElement>();
        }
    }

    private static IReadOnlyDictionary<string, XElement> GroupBalanceRows(XDocument reply)
    {
        var entries = new List<(string Name, XElement Amounts)>();
        var rows = reply.Root?.Name == "ENVELOPE" ? reply.Root.Elements().ToArray() : [];
        for (var index = 0; index + 1 < rows.Length; index++)
            if (rows[index].Name == "DSPACCNAME" && rows[index + 1].Name == "DSPACCINFO"
                && rows[index].Elements("DSPDISPNAME").Take(2).ToArray() is [var name] && !string.IsNullOrWhiteSpace(name.Value))
                entries.Add((name.Value.Trim(), rows[index + 1]));
        return entries.GroupBy(row => row.Name, StringComparer.OrdinalIgnoreCase)
            .Where(group => group.Count() == 1)
            .ToDictionary(group => group.Key, group => group.Single().Amounts, StringComparer.Ordinal);
    }

    internal static ReviewedLedgerBalance? ReconcileLedgerGroupBalance(XElement report, string? group, string identity,
        DateOnly from, DateOnly to, IReadOnlyList<LedgerMonthlyMovement> posted, string? ledger = null, XElement? trial = null)
    {
        try
        {
            var reportOpening = DisplayAmount(report, "DSPOPAMT");
            var reportClosing = DisplayAmount(report, "DSPCLAMT");
            var openingFromTrial = reportOpening.Length == 0;
            decimal opening;
            if (group is null)
            {
                // Recover a formatted zero only from the opposite explicit balance and the complete postings.
                if (!TrySignedAmount(reportOpening, out opening))
                {
                    if (reportOpening.Length != 0 || !TrySignedAmount(reportClosing, out var closing)) return null;
                    opening = closing - posted.Sum(row => row.SignedAmount);
                    VerifyAmount(report, "DSPOPAMT", opening);
                }
            }
            else if (!(openingFromTrial && ledger is not null
                    ? TryLedgerOpening(trial, "TBALOPENING", ledger, identity, out opening)
                    : TrySignedAmount(reportOpening, out opening)) || !TrySignedAmount(reportClosing, out _))
                return null;
            var months = ExpectedLedgerMonths(from, to, opening, posted);
            VerifyAmount(report, "DSPDRAMT", months.Sum(month => month.Debit));
            VerifyAmount(report, "DSPCRAMT", months.Sum(month => month.Credit));
            VerifyAmount(report, "DSPCLAMT", months[^1].Closing);
            if (!months.All(HasExactWireAmounts))
                return null;
            var witness = FormattableString.Invariant($"{group}\n{identity}\n{from:yyyy-MM-dd}\n{to:yyyy-MM-dd}\n")
                + report.ToString(SaveOptions.DisableFormatting);
            if (group is not null && openingFromTrial)
                witness += "\n" + trial!.ToString(SaveOptions.DisableFormatting);
            var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(witness))).ToLowerInvariant();
            return new(identity, LedgerAmount(opening), months.Select(WireMonth).ToArray(), digest);
        }
        catch (InvalidDataException)
        {
            return null;
        }
    }

    internal static decimal? ObservedOpening(XDocument report, DateOnly from, DateOnly to,
        IReadOnlyList<LedgerMonthlyMovement> posted)
    {
        var rows = MonthlyRows(report);
        var periods = ExpectedLedgerMonths(from, to, 0, posted);
        if (rows.Length != 2 * periods.Count)
            throw new InvalidDataException("Ledger Monthly Summary has incomplete monthly coverage.");
        for (var index = 0; index < periods.Count; index++)
        {
            var amounts = MonthAmounts(rows, index, from);
            var closing = DisplayAmount(amounts, "DSPCLAMT");
            // A numeric closing anchors the opening. A blank never provides the anchor.
            if (closing.Length != 0)
            {
                if (!TrySignedAmount(closing, out var value))
                    throw new InvalidDataException("Ledger Monthly Summary returned an invalid closing amount.");
                return value - periods[index].Closing;
            }
        }
        return null;
    }

    // Only supply base-currency movements from the complete, independently verified voucher history.
    internal static decimal VerifyLedgerMonthlySummary(XDocument report, DateOnly from, DateOnly to,
        decimal booksOpening, IReadOnlyList<LedgerMonthlyMovement> posted, ICollection<ReviewedLedgerMonth>? evidence = null)
    {
        var rows = MonthlyRows(report);
        var expected = ExpectedLedgerMonths(from, to, booksOpening, posted);
        if (rows.Length != 2 * expected.Count)
            throw new InvalidDataException("Ledger Monthly Summary has incomplete monthly coverage.");
        for (var index = 0; index < expected.Count; index++)
        {
            var amounts = MonthAmounts(rows, index, from);
            var totals = expected[index];
            VerifyAmount(amounts, "DSPDRAMT", totals.Debit);
            VerifyAmount(amounts, "DSPCRAMT", totals.Credit);
            VerifyAmount(amounts, "DSPCLAMT", totals.Closing);
            evidence?.Add(WireMonth(totals));
        }
        return expected[^1].Closing;
    }

    private static XElement[] MonthlyRows(XDocument report) => report.Root?.Name == "ENVELOPE"
        ? report.Root.Elements().ToArray() : throw new InvalidDataException("Tally did not return a Ledger Monthly Summary.");

    private static XElement MonthAmounts(XElement[] rows, int index, DateOnly from)
    {
        var period = rows[2 * index];
        var amounts = rows[2 * index + 1];
        if (period.Name != "DSPPERIOD" || period.Value.Trim() != from.AddMonths(index).ToString("MMMM", CultureInfo.InvariantCulture)
            || amounts.Name != "DSPACCINFO")
            throw new InvalidDataException("Ledger Monthly Summary returned a different period.");
        return amounts;
    }

    private static ReviewedLedgerMonth WireMonth((decimal Debit, decimal Credit, decimal Closing) value) =>
        new(LedgerAmount(value.Debit), LedgerAmount(value.Credit), LedgerAmount(value.Closing));

    private static bool HasExactWireAmounts((decimal Debit, decimal Credit, decimal Closing) value) =>
        decimal.Round(value.Debit, 2) == value.Debit && decimal.Round(value.Credit, 2) == value.Credit
        && decimal.Round(value.Closing, 2) == value.Closing;

    private static List<(decimal Debit, decimal Credit, decimal Closing)> ExpectedLedgerMonths(
        DateOnly from, DateOnly to, decimal booksOpening, IReadOnlyList<LedgerMonthlyMovement> posted)
    {
        if (to < from
            || posted.Any(row => row.Date < from || row.Date > to))
            throw new InvalidDataException("Ledger Monthly Summary requires movements inside the exact reporting period.");
        var movements = posted.ToLookup(row => (row.Date.Year, row.Date.Month));
        var closing = booksOpening;
        var monthCount = FinancialMonthCount(from, to);
        var months = new List<(decimal Debit, decimal Credit, decimal Closing)>(monthCount);
        for (var index = 0; index < monthCount; index++)
        {
            var month = from.AddMonths(index);
            var monthly = movements[(month.Year, month.Month)];
            var debit = monthly.Where(row => row.SignedAmount < 0).Sum(row => row.SignedAmount);
            var credit = monthly.Where(row => row.SignedAmount > 0).Sum(row => row.SignedAmount);
            closing += debit + credit;
            months.Add((debit, credit, closing));
        }
        return months;
    }

    private static void VerifyAmount(XElement amounts, string name, decimal expected)
    {
        var text = DisplayAmount(amounts, name);
        if (text.Length == 0 && expected == 0) return;
        if (!TrySignedAmount(text, out var observed) || observed != expected)
            throw new InvalidDataException("Ledger Monthly Summary differs from independently verified ledger movements.");
    }

    private static string DisplayAmount(XElement amounts, string name)
    {
        if (amounts.Elements(name).ToArray() is not [var group]
            || group.Elements(name + "A").ToArray() is not [var amount] || amount.HasElements)
            throw new InvalidDataException("Ledger Monthly Summary omitted a required amount field.");
        return amount.Value.Trim();
    }

    private static bool TrySignedAmount(string text, out decimal value) =>
        decimal.TryParse(text, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out value);
}

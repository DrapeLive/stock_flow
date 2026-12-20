using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal sealed record OutstandingReportRow(string Reference, DateOnly? ReportedBillDate,
    decimal? ReportedOpening, decimal Pending, DateOnly? DueDate, int? OverdueDays, bool? IsAdvance = null,
    string? NativeBillId = null);

internal sealed record LedgerOutstandingReport(string LedgerGuid, DateOnly AsOf,
    IReadOnlyList<OutstandingReportRow> Rows, string ReportSha256, bool NamedBillsOnly = false);

internal sealed class UnsupportedLedgerOutstandingReportException(InvalidDataException cause, bool unsupportedFormat = false)
    : IOException(cause.Message, cause)
{
    internal bool UnsupportedFormat { get; } = unsupportedFormat;
}

public partial class XmlTallyDataSource
{
    internal async Task<Dictionary<string, bool>> ReadOutstandingBillTrackingAsync(string endpoint, string companyName,
        Guid company, IReadOnlyDictionary<string, string> ledgers, CancellationToken ct)
    {
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        var request = BuildCollectionRequest("StockFlowBillTrackingLedgerCensus", "Ledger", companyName, [],
            "GUID", "Name", "IsBillWiseOn");
        var reply = await PostXmlAsync(endpoint, request, ct, outstandingReport: true, diagnosticOperation: "outstanding-ledger");
        var result = new Dictionary<string, bool>(StringComparer.Ordinal);
        foreach (var ledger in MasterObjects(reply, "LEDGER"))
        {
            var key = MasterCaptureSync.NormalizeRecordIdentity(DirectValue(ledger, "GUID"), company);
            if (key is null || !ledgers.TryGetValue(key, out var name))
                continue;
            var flag = DirectValue(ledger, "ISBILLWISEON");
            if ((ledger.Attribute("NAME")?.Value ?? DirectValue(ledger, "NAME")) != name ||
                flag is not ("Yes" or "No") || !result.TryAdd(key, flag == "Yes"))
                throw new UnsupportedLedgerOutstandingReportException(new InvalidDataException(
                    "Bill tracking metadata returned an ambiguous ledger or flag."));
        }
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        return result;
    }

    internal async Task<LedgerOutstandingReport[]> ReadBulkOutstandingBillsAsync(string endpoint, string companyName,
        Guid company, IReadOnlyDictionary<string, string> ledgers, DateOnly from, DateOnly asOf, CancellationToken ct)
    {
        if (from > asOf)
            throw new InvalidDataException("Outstanding bills require an exact accounting period.");
        var date = asOf.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var rows = new Dictionary<string, List<OutstandingReportRow>>(StringComparer.Ordinal);
        var digests = new List<string>();
        foreach (var report in new[] { "Bills Receivable", "Bills Payable" })
        {
            await RequireExactCompanyAsync(endpoint, companyName, company, ct);
            var request = new XElement("ENVELOPE",
                new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                    new XElement("TYPE", "Data"), new XElement("ID", report)),
                new XElement("BODY", new XElement("DESC", new XElement("STATICVARIABLES",
                    new XElement("SVCURRENTCOMPANY", companyName), new XElement("SVEXPORTFORMAT", "$$SysName:XML"),
                    new XElement("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                    new XElement("SVTODATE", date), new XElement("SVCURRENTDATE", date)))));
            var reply = await PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
                outstandingReport: true, diagnosticOperation: "bulk-bills");
            try
            {
                foreach (var (party, row) in ReadBulkOutstandingBills(reply, asOf, report == "Bills Receivable"))
                {
                    if (!ledgers.TryGetValue(party, out var ledger))
                        continue;
                    if (!rows.TryGetValue(ledger, out var bills))
                        rows[ledger] = bills = [];
                    bills.Add(row);
                }
            }
            catch (InvalidDataException ex) { throw new UnsupportedLedgerOutstandingReportException(ex); }
            digests.Add(ReportDigest(reply));
        }
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(string.Concat(digests)))).ToLowerInvariant();
        return rows.OrderBy(pair => pair.Key, StringComparer.Ordinal)
            .Select(pair => new LedgerOutstandingReport(pair.Key, asOf, pair.Value, digest, true)).ToArray();
    }

    internal static IReadOnlyList<(string Party, OutstandingReportRow Row)> ReadBulkOutstandingBills(
        XDocument report, DateOnly asOf, bool receivable)
    {
        var fields = report.Root?.Name == "ENVELOPE" ? report.Root.Elements().ToArray() : [];
        var sequence = new XName[] { "BILLFIXED", "BILLCL", "BILLDUE", "BILLOVERDUE" };
        // A genuinely empty export is not a per-ledger zero observation.
        if (report.Root?.Name != "ENVELOPE" || fields.Length % sequence.Length != 0 || fields.Length > 120000)
            throw new InvalidDataException("The bulk Bills report has unsupported coverage.");
        var result = new List<(string Party, OutstandingReportRow Row)>();
        var identities = new HashSet<(string Party, string Reference, DateOnly Date)>();
        foreach (var block in fields.Chunk(sequence.Length))
        {
            var fixedFields = block[0].Elements().ToArray();
            if (!block.Select(field => field.Name).SequenceEqual(sequence) || block.Skip(1).Any(field => field.HasElements)
                || !fixedFields.Select(field => field.Name).SequenceEqual(new XName[] { "BILLDATE", "BILLREF", "BILLPARTY" })
                || fixedFields.Any(field => field.HasElements || string.IsNullOrWhiteSpace(field.Value)))
                throw new InvalidDataException("The bulk Bills report returned an unsupported bill row.");
            var bill = OutstandingDate(fixedFields[0].Value);
            var reference = fixedFields[1].Value.Trim();
            var party = fixedFields[2].Value;
            var due = OutstandingDate(block[2].Value);
            var pending = FinancialAmount.Parse(block[1].Value).Value;
            if (bill is null || bill > asOf || due < bill || reference.Length > 255 ||
                string.Equals(reference, "On Account", StringComparison.OrdinalIgnoreCase) ||
                pending is null or 0 || (pending < 0) != receivable ||
                !identities.Add((party, reference, bill.Value)))
                throw new InvalidDataException("The bulk Bills report contains inconsistent identity or amount evidence.");
            var overdue = block[3].Value.Trim();
            int? days = overdue.Length == 0 ? null :
                int.TryParse(overdue, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var age)
                    ? age : throw new InvalidDataException("The bulk Bills report returned an invalid age.");
            if (days is not null && (due is null || (days != asOf.DayNumber - due.Value.DayNumber &&
                days != Math.Max(0, asOf.DayNumber - due.Value.DayNumber))))
                throw new InvalidDataException("The bulk Bills report did not agree with the requested accounting date.");
            result.Add((party, new(reference, bill, null, pending.Value, due, days)));
        }
        return result;
    }

    private static string ReportDigest(XDocument report) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(report.ToString(SaveOptions.DisableFormatting)))).ToLowerInvariant();

    internal const int NativeOutstandingLedgerBatchSize = 6;
    internal const int MaxNativeOutstandingLedgerBatchSize = 50;

    internal async Task<Dictionary<string, LedgerOutstandingReport>> ReadNativeOutstandingBatchAsync(
        string endpoint, string companyName, Guid company, IReadOnlyDictionary<string, string> ledgers,
        DateOnly from, DateOnly asOf, CancellationToken ct,
        Action<IReadOnlyDictionary<string, LedgerRevision>>? observeRevisions = null,
        IReadOnlyDictionary<string, string[]>? clearedBillIds = null)
    {
        if (ledgers.Count is 0 or > MaxNativeOutstandingLedgerBatchSize || from > asOf ||
            ledgers.Keys.Any(key => MasterCaptureSync.NormalizeRecordIdentity(key, company) != key) ||
            ledgers.Values.Distinct(StringComparer.Ordinal).Count() != ledgers.Count ||
            ledgers.Values.Any(name => name.Length == 0 || name.Any(c => char.IsControl(c) || c is '"' or '\\')))
            throw new UnsupportedLedgerOutstandingReportException(new InvalidDataException("Native Bills requires a bounded set of exact ledgers."));
        var date = asOf.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var variables = new (string, string)[] { ("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
            ("SVTODATE", date), ("SVCURRENTDATE", date) };
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        var before = await ReadOutstandingLedgerRevisionsAsync(endpoint, companyName, company, ledgers, ct);
        var names = ledgers.ToDictionary(pair => pair.Value, pair => pair.Key, StringComparer.Ordinal);
        const string collection = "StockFlowCombinedBills";
        var request = XDocument.Parse(BuildCollectionRequest(collection, "Bills", companyName, variables));
        var union = request.Descendants("COLLECTION").Single();
        union.RemoveNodes();
        var parts = ledgers.Values.Select((name, index) => new XElement("COLLECTION",
            new XAttribute("NAME", $"StockFlowBillPart{index}"), new XAttribute("ISMODIFY", "No"),
            new XElement("TYPE", "Bills"), new XElement("CHILDOF", $"\"{name}\""), NativeOutstandingMethods())).ToArray();
        if (clearedBillIds is not null)
            foreach (var part in parts)
                part.Add(new XElement("CLEARED", "Yes"));
        union.Add(new XElement("COLLECTION", string.Join(",", parts.Select(part => part.Attribute("NAME")!.Value))));
        union.AddAfterSelf(parts);
        var reply = await PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
            outstandingReport: true, diagnosticOperation: "native-bills", allowEmptyReport: true);
        var after = await ReadOutstandingLedgerRevisionsAsync(endpoint, companyName, company, ledgers, ct);
        if (before.Any(pair => !after.TryGetValue(pair.Key, out var current) || current != pair.Value))
            throw new InvalidDataException("A ledger changed while the native Bills batch was being read.");
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        try
        {
            var reports = clearedBillIds is null ? ReadNativeOutstandingBatch(reply, names, asOf)
                : ReadClearedBillEvidence(reply, names, clearedBillIds, asOf);
            observeRevisions?.Invoke(after);
            return reports;
        }
        catch (InvalidDataException error) { throw new UnsupportedLedgerOutstandingReportException(error); }

    }

    private async Task<Dictionary<string, LedgerRevision>> ReadOutstandingLedgerRevisionsAsync(
        string endpoint, string companyName, Guid company, IReadOnlyDictionary<string, string> ledgers, CancellationToken ct)
    {
        if (ledgers.Keys.Any(key => MasterCaptureSync.NormalizeRecordIdentity(key, company) != key))
            throw new InvalidDataException("Ledger Outstandings requires exact ledger identities.");
        var request = WithVoucherFilter(BuildCollectionRequest("StockFlowOutstandingLedgerKeys", "Ledger",
            companyName, "GUID", "Name", "MasterID", "AlterID"),
            string.Join(" OR ", ledgers.Keys.Select(key => $"$GUID = \"{key}\"")));
        var xml = await PostXmlAsync(endpoint, request, ct, outstandingReport: true, diagnosticOperation: "outstanding-ledger");
        var result = new Dictionary<string, LedgerRevision>(StringComparer.Ordinal);
        foreach (var row in MasterObjects(xml, "LEDGER"))
        {
            var key = MasterCaptureSync.NormalizeRecordIdentity(DirectValue(row, "GUID"), company);
            if (key is null || !ledgers.TryGetValue(key, out var name) ||
                (row.Attribute("NAME")?.Value ?? DirectValue(row, "NAME")) != name ||
                ReadLedgerRevision(row) is not { } revision ||
                (key.Length == 45 && !key.EndsWith($"-{revision.MasterId:x8}", StringComparison.Ordinal)) ||
                !result.TryAdd(key, revision))
                throw new UnsupportedLedgerOutstandingReportException(
                    new InvalidDataException("The outstanding read did not return exact ledger identities."));
        }
        if (result.Count != ledgers.Count)
            throw new UnsupportedLedgerOutstandingReportException(
                new InvalidDataException("The outstanding read returned an incomplete ledger identity set."));
        return result;
    }

    internal static Dictionary<string, LedgerOutstandingReport> ReadNativeOutstandingBatch(
        XDocument report, IReadOnlyDictionary<string, string> ledgersByName, DateOnly asOf)
    {
        var rows = NativeOutstandingRows(report, ledgersByName.Count * 1000);
        if (rows.Any(row => row.Name != "BILL" || !ledgersByName.ContainsKey(DirectValue(row, "PARENT"))))
            throw new InvalidDataException("Native Bills returned a row outside the assigned ledgers.");
        var digest = ReportDigest(report);
        var result = new Dictionary<string, LedgerOutstandingReport>(StringComparer.Ordinal);
        foreach (var group in rows.GroupBy(row => DirectValue(row, "PARENT"), StringComparer.Ordinal))
        {
            IReadOnlyList<OutstandingReportRow> bills;
            try { bills = ReadNativeOutstandingRows(group.Take(1001).ToArray(), group.Key, asOf); }
            catch (InvalidDataException) { continue; }
            var key = ledgersByName[group.Key];
            if (bills.Count != 0)
                result.Add(key, new(key, asOf, bills, digest, NamedBillsOnly: true));
        }
        return result;
    }

    internal static Dictionary<string, LedgerOutstandingReport> ReadClearedBillEvidence(XDocument report,
        IReadOnlyDictionary<string, string> ledgersByName, IReadOnlyDictionary<string, string[]> expectedIds, DateOnly asOf)
    {
        var rows = NativeOutstandingRows(report, ledgersByName.Count * 1000);
        if (rows.Any(row => row.Name != "BILL" || !ledgersByName.ContainsKey(DirectValue(row, "PARENT"))))
            throw new InvalidDataException("Cleared Bills returned a row outside the assigned ledgers.");

        var proven = new Dictionary<string, LedgerOutstandingReport>(StringComparer.Ordinal);
        var digest = ReportDigest(report);
        foreach (var group in rows.GroupBy(row => DirectValue(row, "PARENT"), StringComparer.Ordinal))
        {
            var ledger = ledgersByName[group.Key];
            if (!expectedIds.TryGetValue(ledger, out var expected) || expected.Length is 0 or > 1000)
                continue;
            var pending = expected.ToHashSet(StringComparer.Ordinal);
            if (pending.Count != expected.Length || group.Any(row =>
                !pending.Remove(NativeBillId(row)) || FinancialAmount.Parse(DirectValue(row, "BASECLOSING")).Value != 0
                || FinancialAmount.Parse(DirectValue(row, "CLOSINGBALANCE")).Value != 0
                || !DateOnly.TryParseExact(DirectValue(row, "BILLDATE"), "yyyyMMdd", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var date) || date > asOf) || pending.Count != 0)
                continue;
            proven.Add(ledger, new(ledger, asOf, [], digest, NamedBillsOnly: true));
        }
        return proven;
    }

    internal static LedgerOutstandingReport WithNativeBillEvidence(
        LedgerOutstandingReport direct, LedgerOutstandingReport? native)
    {
        if (native is null || direct.NamedBillsOnly || !native.NamedBillsOnly ||
            (native.LedgerGuid, native.AsOf) != (direct.LedgerGuid, direct.AsOf))
            return direct;
        static bool OnAccount(OutstandingReportRow row) => row.DueDate is null &&
            row.Reference.Equals("On Account", StringComparison.OrdinalIgnoreCase);
        static (string, DateOnly?, DateOnly?, decimal) Key(OutstandingReportRow row) =>
            (row.Reference, row.ReportedBillDate, row.DueDate, row.Pending);
        var named = direct.Rows.Where(row => !OnAccount(row)).ToArray();
        var byKey = native.Rows.ToLookup(Key);
        if (named.Length != native.Rows.Count || named.Select(Key).Distinct().Count() != named.Length ||
            named.Any(row => byKey[Key(row)].ToArray() is not [var bill] ||
                (row.IsAdvance is bool advance && bill.IsAdvance is bool observed && advance != observed)))
            return direct;
        var rows = direct.Rows.Select(row => OnAccount(row) ? row : row with
        {
            NativeBillId = byKey[Key(row)].Single().NativeBillId,
            IsAdvance = row.IsAdvance ?? byKey[Key(row)].Single().IsAdvance
        }).ToArray();
        var sha256 = SHA256.HashData(Encoding.ASCII.GetBytes(direct.ReportSha256 + native.ReportSha256));
        return direct with { Rows = rows, ReportSha256 = Convert.ToHexString(sha256).ToLowerInvariant() };
    }

    private static IEnumerable<XElement> NativeOutstandingMethods() =>
        new[] { "Name", "BillDate", "BillCreditPeriod", "ClosingBalance", "OpeningBalance", "Parent" }
            .Select(method => new XElement("NATIVEMETHOD", method));

    internal async Task<LedgerOutstandingReport> ReadLedgerOutstandingsAsync(string endpoint, string companyName,
        Guid company, string ledgerName, string ledgerGuid, DateOnly from, DateOnly asOf, CancellationToken ct,
        bool nativeBillFallback = false, LedgerRevision? observedRevision = null, long? expectedRevision = null)
    {
        if (from > asOf || !ledgerGuid.StartsWith($"{company:D}-", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Ledger Outstandings requires an exact ledger and accounting period.");

        var assigned = new Dictionary<string, string> { [ledgerGuid] = ledgerName };
        var date = asOf.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var reportRequest = new XElement("ENVELOPE",
            new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                new XElement("TYPE", "Data"), new XElement("ID", "Ledger Outstandings")),
            new XElement("BODY", new XElement("DESC", new XElement("STATICVARIABLES",
                new XElement("SVCURRENTCOMPANY", companyName), new XElement("LEDGERNAME", ledgerName),
                new XElement("SVCURRENTDATE", date), new XElement("SVTODATE", date),
                new XElement("SVFROMDATE", from.ToString("yyyyMMdd", CultureInfo.InvariantCulture)),
                new XElement("SVEXPORTFORMAT", "$$SysName:XML")))));

        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        // The grouped read already proved this exact ledger. Its revision still has to match after the report.
        var before = observedRevision ?? await LedgerRevisionAsync();
        if (expectedRevision is not null && before.AlterId != expectedRevision)
            throw new InvalidDataException("The ledger revision changed after the outstanding plan was verified.");
        XDocument report;
        IReadOnlyList<OutstandingReportRow> rows;
        var namedBillsOnly = false;
        try
        {
            report = await PostXmlAsync(endpoint, reportRequest.ToString(SaveOptions.DisableFormatting), ct,
                outstandingReport: true, diagnosticOperation: "ledger-outstanding", allowEmptyReport: true);
            try { rows = ReadOutstandingReport(report, asOf, out namedBillsOnly); }
            catch (InvalidDataException ex) { throw new UnsupportedLedgerOutstandingReportException(ex); }
        }
        catch (UnsupportedLedgerOutstandingReportException ex) when (nativeBillFallback &&
            ledgerName.Length != 0 && !ledgerName.Any(c => char.IsControl(c) || c is '"' or '\\'))
        {
            QualificationLog?.Info($"Outstanding report: {ex.Message}");
            const string collection = "StockFlowSingleLedgerBills";
            var variables = reportRequest.Descendants("STATICVARIABLES").Single();
            variables.Element("LEDGERNAME")!.Remove();
            var nativeRequest = new XElement("ENVELOPE",
                new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                    new XElement("TYPE", "Collection"), new XElement("ID", collection)),
                new XElement("BODY", new XElement("DESC", variables, new XElement("TDL", new XElement("TDLMESSAGE",
                    new XElement("COLLECTION", new XAttribute("NAME", collection), new XAttribute("ISMODIFY", "No"),
                        new XElement("TYPE", "Bills"), new XElement("CHILDOF", $"\"{ledgerName}\""),
                        NativeOutstandingMethods()))))));
            report = await PostXmlAsync(endpoint, nativeRequest.ToString(SaveOptions.DisableFormatting), ct,
                outstandingReport: true, diagnosticOperation: "native-bills", allowEmptyReport: true);
            try { rows = ReadNativeOutstandingBills(report, ledgerName, asOf); }
            catch (InvalidDataException native) { throw new UnsupportedLedgerOutstandingReportException(native); }
            namedBillsOnly = true;
        }
        if (before != await LedgerRevisionAsync())
            throw new InvalidDataException("The ledger changed while Ledger Outstandings was being read.");
        await RequireExactCompanyAsync(endpoint, companyName, company, ct);
        return new(ledgerGuid, asOf, rows, ReportDigest(report), namedBillsOnly);

        async Task<LedgerRevision> LedgerRevisionAsync()
            => (await ReadOutstandingLedgerRevisionsAsync(endpoint, companyName, company, assigned, ct))[ledgerGuid];
    }

    internal static IReadOnlyList<OutstandingReportRow> ReadNativeOutstandingBills(XDocument report, string ledgerName, DateOnly asOf)
    {
        var rows = ReadNativeOutstandingRows(NativeOutstandingRows(report, 1000), ledgerName, asOf);
        return rows.Count != 0 ? rows : throw new InvalidDataException("Native Bills returned no pending rows with verified amounts.");
    }

    private static XElement[] NativeOutstandingRows(XDocument report, int limit)
    {
        var root = report.Root;
        var collection = root?.Element("BODY")?.Element("DATA")?.Element("COLLECTION");
        if (root?.Name != "ENVELOPE" || root.Element("HEADER")?.Element("STATUS")?.Value != "1" || collection is null)
            throw new InvalidDataException("Native Bills returned an unsupported collection envelope.");
        var rows = collection.Elements().Take(limit + 1).ToArray();
        if (rows.Length > limit)
            throw new InvalidDataException("Native Bills exceeded the bounded row limit.");
        return rows;
    }

    private static IReadOnlyList<OutstandingReportRow> ReadNativeOutstandingRows(
        XElement[] bills, string ledgerName, DateOnly asOf)
    {
        if (bills.Length > 1000)
            throw new InvalidDataException("Native Bills exceeded the bounded ledger row limit.");
        var rows = new List<OutstandingReportRow>();
        var identities = new HashSet<string>(StringComparer.Ordinal);
        foreach (var bill in bills)
        {
            var reference = DirectValue(bill, "NAME").Trim();
            var amount = FinancialAmount.Parse(DirectValue(bill, "BASECLOSING")).Value;
            var closing = FinancialAmount.Parse(DirectValue(bill, "CLOSINGBALANCE")).Value;
            var advance = DirectValue(bill, "ISADVANCE");
            var id = NativeBillId(bill);
            if (bill.Name != "BILL" || DirectValue(bill, "PARENT") != ledgerName || reference.Length is 0 or > 255
                || string.Equals(reference, "On Account", StringComparison.OrdinalIgnoreCase)
                || id.Length == 0 || !identities.Add(id)
                || !DateOnly.TryParseExact(DirectValue(bill, "BILLDATE"), "yyyyMMdd", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out var date) || date > asOf)
                throw new InvalidDataException("Native Bills returned unsupported ledger, bill identity or date evidence.");
            if (amount is null || closing != amount)
                throw new InvalidDataException("Native Bills returned unsupported base currency amounts.");
            if (advance.Length != 0 && advance is not ("Yes" or "No"))
                throw new InvalidDataException("Native Bills returned an unsupported advance flag.");
            if (amount == 0)
                continue;
            var due = NativeBillDueDate(bill);
            var serial = bill.Element("BILLCREDITPERIOD")?.Attribute("JD")?.Value;
            if (due < date || !string.IsNullOrEmpty(serial) && serial != "0" && due is null)
                throw new InvalidDataException("The native Bills export returned an unsupported due date.");
            rows.Add(new(reference, date, null, amount.Value, due, null,
                advance.Length == 0 ? null : advance == "Yes", id));
        }
        return rows;
    }

    private static string NativeBillId(XElement bill) =>
        long.TryParse(ObservationField(bill, "BILLID"), NumberStyles.None, CultureInfo.InvariantCulture, out var id) && id > 0
            ? id.ToString(CultureInfo.InvariantCulture) : "";

    private static DateOnly? NativeBillDueDate(XElement bill)
    {
        if (bill.Elements("BILLCREDITPERIOD").Take(2).ToArray() is not [var period])
            return null;
        var origin = new DateOnly(1899, 12, 31); // Matched native JD against the installed Ledger Outstandings dates.
        return int.TryParse(period.Attribute("JD")?.Value, NumberStyles.None, CultureInfo.InvariantCulture, out var days)
            && days > 0 && days <= DateOnly.MaxValue.DayNumber - origin.DayNumber ? origin.AddDays(days) : null;
    }

    internal static IReadOnlyList<OutstandingReportRow> ReadOutstandingReport(XDocument report, DateOnly asOf)
    {
        var rows = ReadOutstandingReport(report, asOf, out var namedOnly);
        if (namedOnly) throw new InvalidDataException("The on-account amount is unavailable.");
        return rows;
    }

    internal static IReadOnlyList<OutstandingReportRow> ReadOutstandingReport(XDocument report, DateOnly asOf, out bool namedOnly)
    {
        namedOnly = false;
        // This export supplies report rows, not native bill identities or an all-ledger zero census.
        var fields = report.Root?.Name == "ENVELOPE" ? report.Root.Elements().ToArray() : [];
        if (report.Root?.Name == "ENVELOPE" && fields.Length == 0)
            throw new InvalidDataException("Ledger Outstandings returned an empty report.");
        if (fields.Length % 5 != 0 || fields.Length > 5000 || report.Root?.Name != "ENVELOPE")
            throw new InvalidDataException("Ledger Outstandings did not return a supported set of report rows.");
        var rows = new List<OutstandingReportRow>();
        var sequence = new XName[] { "BILLFIXED", "BILLOP", "BILLCL", "BILLDUE", "BILLOVERDUE" };
        foreach (var block in fields.Chunk(sequence.Length))
        {
            var identity = block[0];
            if (!block.Select(field => field.Name).SequenceEqual(sequence) || block.Skip(1).Any(field => field.HasElements)
                || identity.Elements("BILLREF").ToArray() is not [var reference] || reference.HasElements
                || identity.Elements("BILLDATE").ToArray() is not [var bill] || bill.HasElements
                || string.IsNullOrWhiteSpace(reference.Value))
                throw new InvalidDataException("Ledger Outstandings returned an incomplete bill row.");
            var billDate = OutstandingDate(bill.Value);
            var dueDate = OutstandingDate(block[3].Value);
            var overdue = block[4].Value.Trim();
            int? days = overdue.Length == 0 ? null
                : int.TryParse(overdue, NumberStyles.None, CultureInfo.InvariantCulture, out var parsed)
                    ? parsed : throw new InvalidDataException("Ledger Outstandings returned invalid overdue days.");
            if (billDate > asOf || dueDate < billDate || (days is not null &&
                (dueDate is null || days != Math.Max(0, asOf.DayNumber - dueDate.Value.DayNumber))))
                throw new InvalidDataException("Ledger Outstandings dates disagree with the requested accounting date.");
            var pending = FinancialAmount.Parse(block[2].Value).Value;
            var opening = FinancialAmount.Parse(block[1].Value).Value;
            if (reference.Value.Trim().Equals("On Account", StringComparison.OrdinalIgnoreCase)
                && dueDate is null && days is null && string.IsNullOrWhiteSpace(block[1].Value)
                && string.IsNullOrWhiteSpace(block[2].Value))
            {
                namedOnly = true;
                continue;
            }
            if (pending is null || decimal.Round(pending.Value, 2) != pending.Value
                || (opening is null && !string.IsNullOrWhiteSpace(block[1].Value)))
                throw new InvalidDataException("Ledger Outstandings returned unsupported monetary evidence.");
            rows.Add(new(reference.Value.Trim(), billDate, opening, pending.Value, dueDate, days));
        }
        if (!namedOnly) return rows;
        var named = rows.Where(row => !row.Reference.Equals("On Account", StringComparison.OrdinalIgnoreCase)).ToArray();
        if (named.Length == 0) throw new InvalidDataException("The report supplied no verified named amounts.");
        return named;
    }

    private static DateOnly? OutstandingDate(string value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        if (DateOnly.TryParseExact(value.Trim(), ["d-MMM-yy", "d-MMM-yyyy"], CultureInfo.InvariantCulture,
            DateTimeStyles.None, out var date))
            return date;
        throw new InvalidDataException("Outstanding report returned an unsupported date.");
    }
}

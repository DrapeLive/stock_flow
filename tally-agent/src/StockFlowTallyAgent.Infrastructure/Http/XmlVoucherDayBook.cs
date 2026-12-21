using System.Globalization;
using System.Diagnostics;
using System.Text.Json;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Http;

public partial class XmlTallyDataSource
{
    internal async Task<Dictionary<long, Voucher>> ReadDayBookVoucherBatchesAsync(string endpoint, string company,
        IReadOnlyList<VoucherCensusRow> rows, IReadOnlyDictionary<long, XElement> book,
        ISet<string> unsupportedTypes, Dictionary<string, int> batchSizes, CancellationToken ct)
    {
        var found = new Dictionary<long, Voucher>();
        var unavailable = 0;
        var disagree = 0;
        var invalid = 0;
        foreach (var group in rows.Where(row => book.ContainsKey(row.MasterId) && row.VoucherType is not null)
                     .GroupBy(row => row.VoucherType!))
        {
            if (unsupportedTypes.Contains(group.Key)) continue;
            var remaining = group.ToArray();
            var batchSize = batchSizes.GetValueOrDefault(group.Key, 4);
            for (var offset = 0; offset < remaining.Length;)
            {
                var batch = remaining.Skip(offset).Take(batchSize).ToArray();
                offset += batch.Length;

                var request = BuildDayBookVoucherBatch(company, group.Key, batch);
                var start = Stopwatch.GetTimestamp();
                var bytes = 0;
                XDocument xml;
                try
                {
                    xml = await PostXmlAsync(endpoint, request, ct, observeBytes: size => bytes = size,
                        diagnosticOperation: "voucher-detail-batch");
                }
                catch (InvalidOperationException error) when (
                    (error.Message is "Tally returned an error envelope." or "Tally returned an error in its response envelope.")
                    && !IsProviderHeld(endpoint))
                {
                    unsupportedTypes.Add(group.Key);
                    break;
                }
                var collection = xml.Root?.Element("BODY")?.Element("DATA")?.Element("COLLECTION");
                if (xml.Root?.Element("HEADER")?.Element("STATUS")?.Value.Trim() != "1" || collection is null)
                {
                    unsupportedTypes.Add(group.Key);
                    break;
                }
                var details = collection.Elements("VOUCHER").Where(row => row.HasElements).ToLookup(
                    row => long.TryParse(row.Element("MASTERID")?.Value, out var id) ? id : 0);
                if (details.Count > batch.Length || details.Any(row => !batch.Any(expected => expected.MasterId == row.Key)))
                    throw new InvalidDataException("The exact voucher batch returned an identity outside the requested scope.");

                var next = NextVoucherBatchSize(batchSize, Stopwatch.GetElapsedTime(start), bytes);
                if (next <= batchSize || (batch.Length == batchSize && details.Count == batch.Length
                        && details.All(group => group.Count() == 1)))
                    batchSize = next;
                batchSizes[group.Key] = batchSize;
                foreach (var row in batch)
                {
                    if (details[row.MasterId].ToArray() is not [var item])
                    {
                        unavailable++;
                        continue;
                    }
                    try
                    {
                        if (VerifiedBulkVoucher(book[row.MasterId], item) is { } verified)
                            found.Add(row.MasterId, ParseDayBookVoucher(verified));
                        else
                            disagree++;
                    }
                    catch (InvalidDataException)
                    {
                        // A complete reply with missing financial fields still needs the named object.
                        invalid++;
                    }
                }
            }
        }
        if (unavailable + disagree + invalid != 0)
            QualificationLog?.Info($"Compact voucher fallback: {unavailable} missing or ambiguous details, {disagree} Day Book differences, {invalid} invalid detail shapes.");
        return found;
    }

    private XElement? VerifiedBulkVoucher(XElement book, XElement item)
    {
        var candidate = item;
        if (!book.Elements("ALLLEDGERENTRIES.LIST").Any(line => line.Element("LEDGERNAME") is not null)
            && item.Elements("ALLLEDGERENTRIES.LIST").Any(line => line.Element("LEDGERNAME") is not null))
        {
            // Item invoices can expose both expanded ledger entries and the item-accounting view.
            // Compare the view exported by Day Book only if the other view agrees on signed amounts.
            candidate = new XElement(item);
            candidate.Elements("ALLLEDGERENTRIES.LIST").Remove();
            if (!EquivalentPostingViews(ParseDayBookVoucher(item), ParseDayBookVoucher(candidate)))
                return null;
        }
        var reference = WithoutZeroDiscounts(book);
        var comparison = WithoutZeroDiscounts(candidate);
        // Day Book can leave a rate blank where the detailed ledger line explicitly exports zero.
        // Normalize only the comparison. Keep the detailed rate in the stored voucher.
        static IEnumerable<XElement> LedgerLines(XElement voucher) => voucher.Elements()
            .Where(row => row.Name.LocalName is "ALLLEDGERENTRIES.LIST" or "LEDGERENTRIES.LIST");
        if (ReferenceEquals(comparison, candidate) && LedgerLines(reference).Zip(LedgerLines(comparison))
                .Any(pair => RedundantZeroRate(pair.First, pair.Second) is not null))
            comparison = new XElement(candidate);
        if (!ReferenceEquals(comparison, candidate))
            foreach (var (reported, detailed) in LedgerLines(reference).Zip(LedgerLines(comparison)))
                RedundantZeroRate(reported, detailed)?.Remove();
        if (!XNode.DeepEquals(VoucherFields(reference, includeAllocations: true), VoucherFields(comparison, includeAllocations: true)))
            return null;
        // The retained invoice projection also covers display fields outside the posting comparison.
        return JsonSerializer.Serialize(LedgerVoucherSync.ReadInvoice(reference))
            == JsonSerializer.Serialize(LedgerVoucherSync.ReadInvoice(comparison)) ? candidate : null;

        static XElement WithoutZeroDiscounts(XElement voucher)
        {
            static bool IsZeroDiscount(XElement field) => decimal.TryParse(field.Value.Trim().TrimEnd('%'),
                NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var value) && value == 0;

            if (!voucher.Descendants("DISCOUNT").Any(IsZeroDiscount)) return voucher;
            var comparison = new XElement(voucher);
            comparison.Descendants("DISCOUNT").Where(IsZeroDiscount).Remove();
            return comparison;
        }

        static XElement? RedundantZeroRate(XElement reported, XElement detailed) =>
            reported.Name == detailed.Name && reported.Element("LEDGERNAME")?.Value == detailed.Element("LEDGERNAME")?.Value
                && string.IsNullOrWhiteSpace(reported.Element("GSTTAXRATE")?.Value)
                && detailed.Elements("GSTTAXRATE").ToArray() is [var rate]
                && decimal.TryParse(rate.Value.Trim(), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var amount)
                && amount == 0 ? rate : null;

        static bool EquivalentPostingViews(Voucher left, Voucher right)
        {
            return Movements(left).SequenceEqual(Movements(right)) && Bills(left).SequenceEqual(Bills(right));

            static IEnumerable<(string Ledger, bool Debit, decimal Amount)> Movements(Voucher voucher) =>
                voucher.LedgerEntries.Where(row => row.Amount is not null and not 0)
                    .GroupBy(row => (row.LedgerName, row.Amount < 0))
                    .Select(group => (group.Key.LedgerName, group.Key.Item2, group.Sum(row => row.Amount!.Value))).Order();

            static IEnumerable<(string Ledger, string Type, string Reference, bool Debit, decimal Amount)> Bills(Voucher voucher) =>
                voucher.LedgerEntries.SelectMany(line => line.BillAllocations.Where(row => row.Amount is not null and not 0)
                        .Select(row => (line.LedgerName, row.BillType, row.BillName, Amount: row.Amount!.Value)))
                    .GroupBy(row => (row.LedgerName, row.BillType, row.BillName, row.Amount < 0))
                    .Select(group => (group.Key.LedgerName, group.Key.BillType, group.Key.BillName,
                        group.Key.Item4, group.Sum(row => row.Amount))).Order();
        }
    }

    internal static string BuildDayBookVoucherBatch(string company, string type, IReadOnlyList<VoucherCensusRow> rows)
    {
        if (rows.Count is < 1 or > 12 || string.IsNullOrWhiteSpace(type) || type.Any(c => char.IsControl(c) || c == '"')
            || rows.Any(row => row.MasterId <= 0 || row.VoucherType != type))
            throw new ArgumentException("A voucher batch requires one to twelve IDs of the same exact voucher type.");
        var request = BuildVoucherCollectionRequest(rows.Min(row => row.Date), rows.Max(row => row.Date), company,
            observation: true);
        var ids = string.Join(" OR ", rows.Select(row => FormattableString.Invariant($"$MasterID = {row.MasterId}")));
        var xml = XDocument.Parse(WithVoucherFilter(request, ids));
        SpecifyVoucherCollectionDates(xml);
        var collection = xml.Descendants("COLLECTION").Single();
        collection.Element("TYPE")!.Value = "Vouchers : VoucherType";
        collection.Elements("NATIVEMETHOD").Where(method => method.Value is "AllLedgerEntries" or "LedgerEntries"
            or "AllInventoryEntries" or "InventoryEntries" or "InventoryEntriesIn" or "InventoryEntriesOut"
            or "Address" or "BasicBuyerAddress").Remove();
        collection.Add(new XElement("CHILDOF", $"\"{type}\""), new XElement("MAX", rows.Count + 1),
            new XElement("NATIVEMETHOD", "VoucherClassName"));
        AddMethods("Address", ["Address"]);
        AddMethods("BasicBuyerAddress", ["BasicBuyerAddress"]);
        string[] ledgerFields = ["LedgerName", "Amount", "CurrencyName", "IsDeemedPositive", "IsPartyLedger", "GstTaxRate"];
        string[] billFields = ["Name", "BillType", "Amount", "BillID", "BillDate", "BillCreditPeriod"];
        string[] itemFields = ["StockItemName", "ActualQty", "BilledQty", "Rate", "Discount", "Amount", "GstHsnName", "HsnCode"];
        string[] batchFields = ["BatchName", "GodownName", "ActualQty", "BilledQty", "Amount"];
        foreach (var ledger in new[] { "AllLedgerEntries", "LedgerEntries" })
        {
            AddMethods(ledger, ledgerFields);
            AddMethods($"{ledger}.BillAllocations", billFields);
        }
        foreach (var inventory in new[] { "AllInventoryEntries", "InventoryEntries", "InventoryEntriesIn", "InventoryEntriesOut" })
        {
            AddMethods(inventory, itemFields);
            AddMethods($"{inventory}.BatchAllocations", batchFields);
            AddMethods($"{inventory}.AccountingAllocations", ledgerFields);
            AddMethods($"{inventory}.AccountingAllocations.BillAllocations", billFields);
        }
        return xml.ToString(SaveOptions.DisableFormatting);

        void AddMethods(string list, string[] fields) =>
            collection.Add(fields.Select(field => new XElement("NATIVEMETHOD", $"{list}.{field}")));
    }

    internal async Task<Dictionary<long, XElement>> ReadDayBookAsync(string endpoint, string company,
        DateTime day, IReadOnlyList<VoucherCensusRow> expected, CancellationToken ct)
        => VerifyDayBookCoverage(await RequestDayBookAsync(endpoint, company, day, ct), company, day, expected);

    internal async Task<Dictionary<long, XElement>> ReadDayBookForFinanceAsync(string endpoint, string company,
        DateTime day, IReadOnlyList<VoucherCensusRow> expected, CancellationToken ct)
        => VerifyDayBookCoverage(await RequestDayBookAsync(endpoint, company, day, ct), company, day, expected,
            allowMissingOptional: true);

    internal async Task<Dictionary<long, XElement>?> TryReadDayBookForBrowsingAsync(string endpoint, string company,
        DateTime day, IReadOnlyList<VoucherCensusRow> expected, CancellationToken ct)
    {
        var reply = await RequestDayBookAsync(endpoint, company, day, ct);
        try
        {
            return VerifyDayBookCoverage(reply, company, day, expected);
        }
        catch (InvalidDataException)
        {
            // A valid transport with different report coverage can still use named objects.
            // Transport failures propagate and retain the provider recovery hold.
            return null;
        }
    }

    internal StockFlowTallyAgent.Core.Models.Voucher ParseDayBookVoucher(XElement voucher) =>
        ParseVouchers(new XDocument(new XElement("DATA", voucher)), strictWhole: true).Single();

    private async Task<XDocument> RequestDayBookAsync(string endpoint, string company, DateTime day, CancellationToken ct)
    {
        var date = day.ToString("yyyyMMdd", CultureInfo.InvariantCulture);
        var request = new XElement("ENVELOPE",
            new XElement("HEADER", new XElement("VERSION", 1), new XElement("TALLYREQUEST", "Export"),
                new XElement("TYPE", "Data"), new XElement("ID", "Day Book")),
            new XElement("BODY", new XElement("DESC", new XElement("STATICVARIABLES",
                new XElement("SVCURRENTCOMPANY", company), new XElement("SVCURRENTDATE", date),
                new XElement("SVFROMDATE", date),
                new XElement("SVTODATE", date), new XElement("SVEXPORTFORMAT", "$$SysName:XML")))));
        return await PostXmlAsync(endpoint, request.ToString(SaveOptions.DisableFormatting), ct,
            diagnosticOperation: "day-book");
    }

    internal static Dictionary<long, XElement> VerifyDayBookCoverage(XDocument reply, string company,
        DateTime day, IReadOnlyList<VoucherCensusRow> expected, bool allowMissingOptional = false)
    {
        var rows = DayBookRows(reply, company);
        var scope = expected.ToDictionary(row => row.MasterId);
        if (rows.Keys.Any(id => !scope.ContainsKey(id)) || expected.Any(row => !rows.TryGetValue(row.MasterId, out var voucher)
            ? !allowMissingOptional || !row.Optional || row.Cancelled
            : !string.Equals(voucher.Element("GUID")?.Value.Trim(), row.Key.Identity, StringComparison.OrdinalIgnoreCase)
            || (long?)voucher.Element("ALTERID") != row.Key.Marker || row.Date != day
            || ParseTallyDate(voucher.Element("DATE")?.Value) != row.Date
            || voucher.Element("VOUCHERTYPENAME")?.Value != row.VoucherType
            || ReadFlag(voucher, "ISCANCELLED") != row.Cancelled || ReadFlag(voucher, "ISOPTIONAL") != row.Optional))
            throw new InvalidDataException("The native Day Book differs from the complete voucher census for this day.");
        return rows;
    }

    internal async Task<(Dictionary<long, VoucherCensusRow> Rows, Dictionary<long, XElement> TerminalBook, bool Grouped)>
        ReadRoutineVoucherCensusAsync(string endpoint, string company, Guid companyGuid, DateTime from, DateTime to,
            IReadOnlyList<string> types, IReadOnlyList<VoucherCensusRow> retained, bool useGrouped, CancellationToken ct)
    {
        if (useGrouped && retained.Count != 0 && types.Count <= 64)
        {
            try
            {
                var grouped = await ReadAsync(grouped: true);
                if (retained.Any(row => !grouped.Rows.TryGetValue(row.MasterId, out var observed)
                    || observed.Key.Identity != row.Key.Identity || observed.Key.Marker < row.Key.Marker))
                    throw new InvalidDataException("Grouped voucher coverage requires typed verification.");
                return grouped;
            }
            catch (InvalidDataException) when (!ct.IsCancellationRequested && !IsProviderHeld(endpoint))
            {
                QualificationLog?.Info("Grouped voucher coverage could not be verified. Continuing with typed reads.");
            }
        }
        return await ReadAsync(grouped: false);

        async Task<(Dictionary<long, VoucherCensusRow> Rows, Dictionary<long, XElement> TerminalBook, bool Grouped)>
            ReadAsync(bool grouped)
        {
            var rows = await ReadTypedVoucherCensusAsync(endpoint, company, companyGuid, from, to, types,
                ct, retained, anchorPageSize: grouped ? 224 : 80, qualifyGroupedUnion: grouped);
            // The type collection can omit an altered voucher on the closing date even when Day Book contains it.
            var book = await CompleteTerminalVoucherCensusAsync(endpoint, company, companyGuid, to, types, rows, ct);
            return (rows, book, grouped);
        }
    }

    internal async Task<Dictionary<long, XElement>> CompleteTerminalVoucherCensusAsync(string endpoint, string company, Guid companyGuid,
        DateTime day, IReadOnlyList<string> types, Dictionary<long, VoucherCensusRow> census, CancellationToken ct)
    {
        var report = DayBookRows(await RequestDayBookAsync(endpoint, company, day, ct), company);
        foreach (var (id, row) in report)
        {
            var identity = row.Element("GUID")?.Value.Trim();
            var marker = (long?)row.Element("ALTERID") ?? 0;
            var type = row.Element("VOUCHERTYPENAME")?.Value;
            if (id is <= 0 or > uint.MaxValue || identity != $"{companyGuid:D}-{id:x8}" || marker is <= 0 or > int.MaxValue
                || ParseTallyDate(row.Element("DATE")?.Value) != day || type is null || !types.Contains(type, StringComparer.Ordinal))
                throw new InvalidDataException("The terminal Day Book returned a voucher outside the verified company, date or type.");
            var observed = new VoucherCensusRow(new(marker, identity), id, day,
                ReadFlag(row, "ISCANCELLED"), ReadFlag(row, "ISOPTIONAL"), type);
            if (!census.TryAdd(id, observed) && census[id] != observed)
                throw new InvalidDataException("The terminal Day Book and voucher census disagree on a voucher revision.");
        }
        // A Day Book can omit Optional records. It must still account for the known posted rows.
        if (census.Values.Any(row => row.Date == day && (!row.Optional || row.Cancelled) && !report.ContainsKey(row.MasterId)))
            throw new InvalidDataException("The terminal Day Book omits a known regular or cancelled voucher.");
        return report;
    }

    private static Dictionary<long, XElement> DayBookRows(XDocument reply, string company)
    {
        var body = reply.Root?.Element("BODY");
        var data = body?.Element("DATA");
        if (reply.Root?.Element("HEADER")?.Element("STATUS")?.Value != "1" || data is null
            || body?.Element("DESC")?.Element("STATICVARIABLES")?.Element("SVCURRENTCOMPANY")?.Value != company)
            throw new InvalidDataException("The native Day Book did not acknowledge the selected company.");
        var rows = new Dictionary<long, XElement>();
        foreach (var voucher in data.Descendants("VOUCHER"))
            if (!long.TryParse(voucher.Element("MASTERID")?.Value, out var id) || !rows.TryAdd(id, voucher))
                throw new InvalidDataException("The native Day Book has an invalid or duplicated voucher identity.");
        return rows;
    }

    // Compare the movement and display fields and their parent lists. The native report adds
    // presentation metadata and empty list placeholders that the object export can omit.
    internal static void VerifyDayBookVoucher(XElement reference, XElement detail)
    {
        if (!XNode.DeepEquals(PostingAndInventoryFields(reference), PostingAndInventoryFields(detail)))
            throw new InvalidDataException("The voucher object and independent Day Book disagree on invoice or posting details.");
    }

    private static XElement PostingAndInventoryFields(XElement voucher)
    {
        var result = VoucherFields(voucher, includeAllocations: true);
        var combined = result.Elements("ALLINVENTORYENTRIES.LIST").ToArray();
        var directional = result.Elements().Where(row =>
            row.Name.LocalName is "INVENTORYENTRIESIN.LIST" or "INVENTORYENTRIESOUT.LIST").ToArray();
        if (combined.Length != 0 && combined.Length == directional.Length &&
            !result.Descendants().Any(row => row.Name.LocalName is
                "ALLLEDGERENTRIES.LIST" or "LEDGERENTRIES.LIST" or "ACCOUNTINGALLOCATIONS.LIST")
            && combined.Select(InventoryContent).Order(StringComparer.Ordinal)
                .SequenceEqual(directional.Select(InventoryContent).Order(StringComparer.Ordinal), StringComparer.Ordinal))
        {
            // Some native stock vouchers export the same lines twice in the object view.
            // The directional lines and their contents still have to match the Day Book.
            combined.Remove();
        }
        return result;

        static string InventoryContent(XElement row) =>
            new XElement("INVENTORY", row.Elements()).ToString(SaveOptions.DisableFormatting);
    }

    private static XElement BrowseVoucherXml(XElement node) => VoucherFields(node, includeAllocations: false);

    private static XElement VoucherFields(XElement node, bool includeAllocations)
    {
        string[] fields = node.Name.LocalName switch
            {
                "VOUCHER" => ["GUID", "MASTERID", "ALTERID", "DATE", "VOUCHERTYPENAME", "VOUCHERNUMBER", "REFERENCE",
                    "PARTYLEDGERNAME", "NARRATION", "ISOPTIONAL", "ISCANCELLED", "VCHENTRYMODE", "PERSISTEDVIEW"],
                // Day Book omits BILLDATE on observed New Ref rows. This contract verifies
                // allocation identity and amount; it supplies no due date or aging authority.
                "BILLALLOCATIONS.LIST" => ["NAME", "BILLTYPE", "AMOUNT"],
                "BATCHALLOCATIONS.LIST" => ["BATCHNAME", "GODOWNNAME", "ACTUALQTY", "BILLEDQTY", "AMOUNT"],
                "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST" or "INVENTORYENTRIESIN.LIST"
                    or "INVENTORYENTRIESOUT.LIST" => ["STOCKITEMNAME", "ACTUALQTY", "BILLEDQTY", "RATE", "DISCOUNT", "GSTHSNNAME", "AMOUNT"],
                _ => ["LEDGERNAME", "ISDEEMEDPOSITIVE", "AMOUNT", "CURRENCYNAME"]
            };
        if (!includeAllocations)
            fields = node.Name.LocalName switch
            {
                "VOUCHER" => [..fields, "CLASSNAME", "VOUCHERCLASSNAME", "PARTYMAILINGNAME", "PARTYGSTIN", "ISINVOICE",
                    "IRN", "IRNACKNO", "IRNACKDATE"],
                "BASICBUYERADDRESS.LIST" => ["BASICBUYERADDRESS"],
                "ADDRESS.LIST" => ["ADDRESS"],
                "ALLLEDGERENTRIES.LIST" or "LEDGERENTRIES.LIST" => [..fields, "GSTTAXRATE", "ISPARTYLEDGER"],
                _ => [..fields, "HSNCODE"]
            };
        return new XElement(node.Name, fields.SelectMany(field => node.Elements(field))
                .Where(field => !includeAllocations || !string.IsNullOrWhiteSpace(field.Value))
                .Select(field => new XElement(field.Name, includeAllocations ? field.Value.Trim() : field.Value)),
            node.Elements().Where(child => child.HasElements && (child.Name.LocalName is
                "ALLLEDGERENTRIES.LIST" or "LEDGERENTRIES.LIST" or "ACCOUNTINGALLOCATIONS.LIST" or
                "ALLINVENTORYENTRIES.LIST" or "INVENTORYENTRIES.LIST" or "INVENTORYENTRIESIN.LIST" or
                "INVENTORYENTRIESOUT.LIST" || includeAllocations && child.Name.LocalName is
                ("BILLALLOCATIONS.LIST" or "BATCHALLOCATIONS.LIST") || !includeAllocations && child.Name.LocalName is
                ("BASICBUYERADDRESS.LIST" or "ADDRESS.LIST"))).Select(child => VoucherFields(child, includeAllocations)));
    }
}

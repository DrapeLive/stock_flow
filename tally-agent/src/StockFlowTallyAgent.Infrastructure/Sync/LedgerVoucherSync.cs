using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

internal static class LedgerVoucherSync
{
    internal static async Task<(int Count, int Uploaded)> PublishAsync(TallyBackendClient backend, ConnectionSettings settings,
        MasterSourceWindow master, IReadOnlyList<Voucher> vouchers, CancellationToken ct, IProgress<SyncProgress>? progress)
    {
        var ledgers = master.Components["ledgers"].SourcePages.SelectMany(page => page.Records)
            .ToLookup(row => row.GetProperty("data").GetProperty("name").GetString()!.Trim(), StringComparer.OrdinalIgnoreCase);
        string ResolveLedger(string name)
        {
            var matches = ledgers[name.Trim()].Take(2).ToArray();
            if (matches.Length != 1)
                throw new InvalidDataException("A voucher ledger is absent from the verified master sync or has an ambiguous name.");
            return matches[0].GetProperty("identity").GetString()!;
        }

        var rows = vouchers.Select(voucher =>
        {
            var xml = XElement.Parse(voucher.RawXml);
            var masterId = (long?)xml.Element("MASTERID") ?? 0;
            var cancellation = xml.Element("ISCANCELLED")?.Value.Trim().ToUpperInvariant();
            if (masterId <= 0 || voucher.IsOptional is null || cancellation is not ("YES" or "NO" or "1" or "0"))
                throw new InvalidDataException("Tally did not return the exact voucher identity or status.");
            var cancelled = cancellation is "YES" or "1";
            var state = cancelled ? "CANCELLED" : voucher.IsOptional == true ? "OPTIONAL" : "REGULAR";
            var postings = (cancelled ? Enumerable.Empty<VoucherLedgerEntry>() : voucher.LedgerEntries)
                .Select(entry => new { ledger_guid = ResolveLedger(entry.LedgerName), amount = FinancialAmount.ToWire(entry.Amount),
                    is_deemed_positive = entry.IsDeemedPositive, currency = (string?)null, allocations = Array.Empty<object>() }).ToArray();
            var effect = state != "REGULAR" || postings.Length == 0 ? "NON_ACCOUNTING" :
                postings.All(entry => entry.amount is not null) && voucher.LedgerEntries.Sum(entry => entry.Amount) == 0
                    ? "POSTED" : "UNKNOWN";
            return new
            {
                voucher_guid = MasterCaptureSync.RecordIdentity(voucher.ExternalId, master.Company),
                master_id = masterId, alter_id = voucher.AlterId,
                voucher_date = FormattableString.Invariant($"{voucher.Date:yyyy-MM-dd}"),
                voucher_type = voucher.VoucherType, voucher_number = voucher.VoucherNumber,
                reference_number = voucher.ReferenceNumber,
                party_ledger_guid = string.IsNullOrWhiteSpace(voucher.PartyLedgerName) ? null : ResolveLedger(voucher.PartyLedgerName),
                invoice = ReadInvoice(xml),
                state, accounting_effect = effect, postings
            };
        }).OrderBy(row => row.voucher_guid, StringComparer.Ordinal).ToArray();
        var census = string.Concat(rows.Select(row => FormattableString.Invariant(
            $"{row.voucher_guid}/{row.master_id}/{row.alter_id}/{row.voucher_date}\n")));
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(census))).ToLowerInvariant();
        var pages = new List<List<JsonElement>>();
        var bytes = 0;
        foreach (var row in rows)
        {
            var body = JsonSerializer.SerializeToElement(row);
            var size = Encoding.UTF8.GetByteCount(body.GetRawText()) + 1;
            if (size > 512 * 1024)
                throw new InvalidDataException("One voucher exceeds the upload size limit.");
            if (pages.Count == 0 || pages[^1].Count == 100 || bytes + size > 512 * 1024)
            {
                pages.Add([]);
                bytes = 0;
            }
            pages[^1].Add(body);
            bytes += size;
        }
        var booksOpening = master.BooksOpening;
        var started = await backend.FleetAsync(settings, new
        {
            action = "ledger_vouchers_start", count = rows.Length, batches = pages.Count, digest, item_details = true,
            fingerprint_upload = true,
            books_opening = booksOpening is null ? null : new { as_of = booksOpening.AsOf, amounts = booksOpening.Amounts }
        }, ct);
        var run = started.GetProperty("run").GetInt64();
        var compare = started.TryGetProperty("fingerprint_upload", out var negotiated) && negotiated.ValueKind == JsonValueKind.True
            && started.TryGetProperty("has_baseline", out var baseline) && baseline.ValueKind == JsonValueKind.True;
        var uploaded = 0;
        var compared = 0;
        var prior = default(JsonElement);
        const int pagesPerLookup = 5;
        foreach (var (page, index) in pages.Select((page, index) => (page, index)))
        {
            if (compare && index % pagesPerLookup == 0)
            {
                var matching = await backend.FleetAsync(settings, new { action = "ledger_vouchers_match", run,
                    identities = pages.Skip(index).Take(pagesPerLookup).SelectMany(batch => batch)
                        .Select(row => row.GetProperty("voucher_guid").GetString()).ToArray() }, ct);
                prior = matching.GetProperty("fingerprints");
            }
            var (vouchersToSend, fullCount) = UploadRows(page, prior);
            await backend.FleetAsync(settings, new { action = "ledger_vouchers_page", run, page = new {
                batch_index = index, company_guid = master.Company, envelope_sha256 = digest, vouchers = vouchersToSend } }, ct);
            uploaded += fullCount;
            compared += page.Count;
            progress?.Report(new($"Syncing Tally vouchers · {uploaded:N0} details uploaded", compared, rows.Length));
        }
        var result = await backend.FleetAsync(settings, new { action = "ledger_vouchers_finish", run }, ct);
        if (result.GetProperty("status").GetString() != "COMPLETED" || result.GetProperty("vouchers").GetInt32() != rows.Length)
            throw new InvalidDataException("The server did not confirm voucher publication.");
        progress?.Report(new("Ledger and voucher sync complete", rows.Length, rows.Length, Published: true));
        return (rows.Length, uploaded);
    }

    internal static (IReadOnlyList<object> Rows, int FullCount) UploadRows(IReadOnlyList<JsonElement> rows, JsonElement prior)
    {
        var payload = new List<object>(rows.Count);
        var fullCount = 0;
        foreach (var row in rows)
        {
            var identity = row.GetProperty("voucher_guid").GetString()!;
            if (prior.ValueKind == JsonValueKind.Object && prior.TryGetProperty(identity, out var previous))
            {
                var digest = MasterCaptureSync.Hash(row);
                if (previous.GetString() == digest)
                {
                    payload.Add(new { voucher_guid = identity, wire_sha256 = digest });
                    continue;
                }
            }
            payload.Add(row);
            fullCount++;
        }
        return (payload, fullCount);
    }

    private static XElement[] InventoryRows(XElement voucher)
    {
        var rows = voucher.Elements("ALLINVENTORYENTRIES.LIST").Where(HasItemEvidence).ToArray();
        if (rows.Length == 0)
            rows = voucher.Elements("INVENTORYENTRIES.LIST").Where(HasItemEvidence).ToArray();
        if (rows.Length == 0)
            rows = voucher.Elements().Where(row => (row.Name.LocalName is "INVENTORYENTRIESIN.LIST"
                or "INVENTORYENTRIESOUT.LIST") && HasItemEvidence(row)).ToArray();
        return rows;
    }

    internal static ItemLine[] ReadItemLines(XElement voucher) => InventoryRows(voucher)
        .Select(row => new ItemLine(SourceField(row, "STOCKITEMNAME"), SourceField(row, "BILLEDQTY"),
            SourceField(row, "ACTUALQTY"), SourceField(row, "RATE"), SourceField(row, "AMOUNT"),
            SourceField(row, "DISCOUNT"), SourceField(row, "GSTHSNNAME", "HSNCODE"), row.Name.LocalName switch
            {
                "INVENTORYENTRIESIN.LIST" => "IN",
                "INVENTORYENTRIESOUT.LIST" => "OUT",
                _ => ""
            })).ToArray();

    internal static bool HasOriginalDetails(XElement voucher) => InventoryRows(voucher).Length != 0
        || (LedgerRows(voucher).Length != 0 && !SourceField(voucher, "VCHENTRYMODE", "PERSISTEDVIEW")
            .Contains("Item Invoice", StringComparison.OrdinalIgnoreCase));

    private static XElement[] LedgerRows(XElement voucher)
    {
        var rows = voucher.Elements("ALLLEDGERENTRIES.LIST").Where(row => SourceField(row, "LEDGERNAME").Length > 0).ToArray();
        return rows.Length != 0 ? rows : voucher.Elements("LEDGERENTRIES.LIST")
            .Where(row => SourceField(row, "LEDGERNAME").Length > 0).ToArray();
    }

    internal static object ReadInvoice(XElement voucher)
    {
        var items = ReadItemLines(voucher);
        var mode = SourceField(voucher, "VCHENTRYMODE");
        var view = SourceField(voucher, "PERSISTEDVIEW");

        var ledgers = LedgerRows(voucher);
        var itemAccounts = InventoryRows(voucher).SelectMany(row => row.Elements("ACCOUNTINGALLOCATIONS.LIST"))
            .ToLookup(row => SourceField(row, "LEDGERNAME"), StringComparer.Ordinal);
        var ledgerCounts = ledgers.ToLookup(row => SourceField(row, "LEDGERNAME"), StringComparer.Ordinal);
        bool AlreadyInItems(XElement ledger)
        {
            var name = SourceField(ledger, "LEDGERNAME");
            var amounts = itemAccounts[name].Select(row => FinancialAmount.Parse(SourceField(row, "AMOUNT")).Value).ToArray();
            return amounts.Length != 0 && amounts.All(amount => amount is not null) && ledgerCounts[name].Count() == 1
                && amounts.Sum() == FinancialAmount.Parse(SourceField(ledger, "AMOUNT")).Value;
        }
        var address = voucher.Elements("BASICBUYERADDRESS.LIST").Elements("BASICBUYERADDRESS")
            .Select(row => row.Value.Trim()).Where(row => row.Length != 0).ToArray();
        if (address.Length == 0)
            address = voucher.Elements("ADDRESS.LIST").Elements("ADDRESS").Select(row => row.Value.Trim()).Where(row => row.Length != 0).ToArray();
        var document = new Dictionary<string, object>
        {
            ["source_observed"] = true,
            ["item_lines"] = items, ["entry_mode"] = mode.Length > 0 ? mode : view,
            ["voucher_class"] = SourceField(voucher, "CLASSNAME", "VOUCHERCLASSNAME"),
            ["narration"] = SourceField(voucher, "NARRATION"),
            ["party_name"] = SourceField(voucher, "PARTYMAILINGNAME", "PARTYLEDGERNAME"),
            ["party_address"] = string.Join("\n", address),
            ["party_gstin"] = SourceField(voucher, "PARTYGSTIN"),
            ["ledger_lines"] = ledgers.Select(row => new
            {
                ledger = SourceField(row, "LEDGERNAME"), amount = SourceField(row, "AMOUNT"),
                tax_rate = SourceField(row, "GSTTAXRATE"),
                is_party = string.Equals(SourceField(row, "ISPARTYLEDGER"), "Yes", StringComparison.OrdinalIgnoreCase),
                represented_by_items = AlreadyInItems(row),
            }).ToArray(),
        };
        var irn = SourceField(voucher, "IRN");
        // Exported native fields only. Missing/unrecognised fields are not evidence of cancellation.
        if (irn.Length == 64 && irn.All(Uri.IsHexDigit))
            document["e_invoice"] = new
            {
                irn,
                acknowledgement_number = SourceField(voucher, "IRNACKNO"),
                acknowledgement_date = SourceField(voucher, "IRNACKDATE"),
            };
        return document;
    }

    private static bool HasItemEvidence(XElement row) => new[] { "STOCKITEMNAME", "BILLEDQTY", "ACTUALQTY", "AMOUNT" }
        .Any(field => SourceField(row, field).Length != 0);

    private static string SourceField(XElement row, string field, string? fallback = null)
    {
        var value = row.Element(field)?.Value.Trim();
        return string.IsNullOrEmpty(value) && fallback is not null ? row.Element(fallback)?.Value.Trim() ?? "" : value ?? "";
    }

    internal sealed record ItemLine(string tally_stock_item_name, string billed_quantity, string actual_quantity,
        string source_rate, string source_amount, string discount, string hsn, string direction);
}

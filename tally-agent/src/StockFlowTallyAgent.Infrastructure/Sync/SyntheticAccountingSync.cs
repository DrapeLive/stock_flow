using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

// This profile is deliberately absent from the installed XML and ODBC adapters.
internal interface ISyntheticAccountingSource : ITallyDataSource
{
    Task<SyntheticAccountingWindow> ExtractAccountingWindowAsync(ConnectionSettings settings, JsonElement checkpoint,
        CancellationToken ct);
}

internal sealed record SyntheticAccountingPage(int Number, bool Terminal, string Xml);
internal sealed record SyntheticAccountingWindow(Guid Company, Guid Epoch, Guid Window, string Strategy, long Lower,
    long Upper, int CoverageCount, int DetailCount, string DetailDigest, IReadOnlyList<SyntheticAccountingPage> Pages,
    HybridVoucherCapture? Hybrid = null);

internal static class SyntheticAccountingSync
{
    private const int MaxPageBytes = 8 * 1024 * 1024;
    private const string Profile = "SYNTHETIC_VOUCHER_V1";
    private static readonly string[] Categories = ["CREDIT_NOTE", "DEBIT_NOTE", "PAYMENT", "RECEIPT", "SALES"];

    internal static async Task<string> PublishAsync(ISyntheticAccountingSource source, TallyBackendClient backend,
        ConnectionSettings settings, CancellationToken ct)
    {
        if (!settings.ManagedFleet || settings.SyncRequestId is null || string.IsNullOrEmpty(settings.ProviderWindow)
            || !Guid.TryParse(settings.TallyCompanyIdentifier, out var company) || company == Guid.Empty)
            throw new InvalidOperationException("Verified accounting extraction requires its admitted provider window.");
        Task<JsonElement> ReadCheckpoint(string? publication = null, string? after = null) =>
            backend.SendCaptureAsync(settings, "/api/tally/sync/financial-checkpoint/",
                new { sync_request_id = settings.SyncRequestId, publication, after }, ct);
        var checkpoint = (await ReadCheckpoint()).GetProperty("checkpoint");
        var sourceWindow = await source.ExtractAccountingWindowAsync(settings, checkpoint, ct);
        ValidateScope(sourceWindow, company);
        var hasCheckpoint = checkpoint.ValueKind == JsonValueKind.Object;
        var previous = hasCheckpoint ? checkpoint.GetProperty("publication").GetString() : null;
        if (sourceWindow.Strategy != "FULL" && (!hasCheckpoint
            || sourceWindow.Lower != checkpoint.GetProperty("cursor").GetInt64()
            || checkpoint.GetProperty("source").GetProperty("epoch").GetGuid() != sourceWindow.Epoch
            || checkpoint.GetProperty("source").GetProperty("profile").GetString() != Profile
            || checkpoint.GetProperty("source").GetProperty("normalization").GetInt32() != 1))
            throw new InvalidDataException("The accounting checkpoint or source generation changed. Request a reviewed full baseline.");
        var prior = new Dictionary<string, JsonElement>();
        if (sourceWindow.Strategy == "FINGERPRINT")
        {
            string? next = null;
            do
            {
                var page = await ReadCheckpoint(previous, next);
                foreach (var hash in page.GetProperty("fingerprints").EnumerateObject())
                    prior.Add(hash.Name, hash.Value);
                var following = page.GetProperty("next").GetString();
                if (following is not null && next is not null && string.CompareOrdinal(following, next) <= 0)
                    throw new InvalidDataException("The fingerprint checkpoint did not advance.");
                next = following;
            }
            while (next is not null);
            if (prior.Count != checkpoint.GetProperty("record_count").GetInt32())
                throw new InvalidDataException("The fingerprint checkpoint download is incomplete.");
        }
        var (capture, packets, count, pageDigest, coverageDigest) = Prepare(sourceWindow, prior);
        var run = Guid.NewGuid();
        var history = capture.History!;
        var response = await backend.SendCaptureAsync(settings, "/api/tally/sync/start/", new
        {
            sync_id = run, tally_company_identifier = company, sync_request_id = settings.SyncRequestId,
            source_snapshot_at = capture.AsOf, expected_batches = 0, total_ledger_count = 0,
            expected_voucher_batches = packets.Count, total_voucher_count = count,
            financial_capture = new
            {
                protocol = "SYNTHETIC_FINANCE_V1", company_guid = company, capture_type = "VOUCHER_HISTORY",
                transport = "XML", completeness = "COMPLETE", period_start = history.PeriodStart,
                period_end = history.PeriodEnd, accounting_date = history.AccountingDate, voucher_categories = Categories,
                bill_count = packets.Sum(page => page.GetProperty("bills").GetArrayLength()), envelope_sha256 = sourceWindow.DetailDigest,
                incremental = new
                {
                    profile = Profile, scope = "COMPANY_ALL_DATES", epoch = sourceWindow.Epoch, window = sourceWindow.Window,
                    strategy = sourceWindow.Strategy, previous, lower = sourceWindow.Lower, upper = sourceWindow.Upper,
                    page_digest = pageDigest, coverage_count = sourceWindow.CoverageCount, coverage_digest = coverageDigest,
                },
            },
        }, ct);
        if (response.GetProperty("sync_id").GetGuid() != run)
            throw new InvalidDataException("Backend returned another accounting run.");
        foreach (var packet in packets)
            await backend.SendCaptureAsync(settings, $"/api/tally/sync/{run}/vouchers/", packet, ct);
        var final = await backend.FinalizeSyntheticFinancialCaptureAsync(settings, run, ct);
        if (!final.Success || final.Status != "COMPLETED")
            throw new InvalidOperationException("Accounting publication is unconfirmed. Recover the original provider window.");
        return $"Verified accounting synchronization complete ({count} vouchers).";
    }

    private static void ValidateScope(SyntheticAccountingWindow window, Guid company)
    {
        if (window.Company != company || window.Epoch == Guid.Empty || window.Window == Guid.Empty
            || window.Strategy is not ("FULL" or "NATIVE" or "FINGERPRINT")
            || window.Lower < 0 || window.Upper < window.Lower || window.Pages.Count is 0 or > 1000)
            throw new InvalidDataException("Provider accounting window is outside its verified scope.");
        if (window.Hybrid is { } hybrid && (window.Strategy != "NATIVE" || hybrid.Opening.Company != company
            || hybrid.Opening.Epoch != window.Epoch || hybrid.Opening.Upper != window.Upper
            || hybrid.Opening.Rows.Count != window.CoverageCount || hybrid.Changes.Count != window.DetailCount
            || hybrid.RetirementCandidates.Count != 0))
            throw new InvalidDataException("Hybrid coverage or retirement evidence requires review before staging.");
    }

    internal static (SyntheticFinancialCapture Capture, List<JsonElement> Packets, int Count, string PageDigest, string CoverageDigest)
        Prepare(SyntheticAccountingWindow window, IReadOnlyDictionary<string, JsonElement> prior)
    {
        ValidateScope(window, window.Company);
        var vouchers = new List<JsonElement>();
        var bills = new List<JsonElement>();
        var uploads = new List<(List<JsonElement> Vouchers, JsonElement[] Bills)>();
        var passports = new Dictionary<string, object[]>();
        (long Marker, string Identity)? previous = null;
        SyntheticFinancialCapture? capture = null;
        var count = 0;
        for (var index = 0; index < window.Pages.Count; index++)
        {
            var page = window.Pages[index];
            if (page.Number != index || page.Terminal != (index == window.Pages.Count - 1)
                || Encoding.UTF8.GetByteCount(page.Xml) > MaxPageBytes)
                throw new InvalidDataException("Provider accounting pages are missing, unordered or oversized.");
            var read = SyntheticFinancialCapture.Parse(page.Xml, window.Company, incremental: true);
            var history = read.History;
            if (read.Completeness != "COMPLETE" || history is null || !history.Categories.Order(StringComparer.Ordinal).SequenceEqual(Categories)
                || history.Vouchers.Length > 500 || history.Bills.Length > 1000
                || (!page.Terminal && history.Vouchers.Length + history.Bills.Length == 0))
                throw new InvalidDataException("Provider accounting page lacks exact complete detail.");
            if (capture is not null && (read.AsOf != capture.AsOf || history.AccountingDate != capture.History!.AccountingDate
                || history.PeriodStart != capture.History.PeriodStart || history.PeriodEnd != capture.History.PeriodEnd))
                throw new InvalidDataException("Provider accounting detail changed across the frozen window.");
            capture ??= read;
            var uploadsOnPage = new List<JsonElement>();
            var observedBills = history.Bills.Select(bill => JsonSerializer.SerializeToElement(bill)).ToArray();
            bills.AddRange(observedBills);
            foreach (var voucher in history.Vouchers.Select(row => JsonSerializer.SerializeToElement(row)))
            {
                var identity = voucher.GetProperty("voucher_guid").GetGuid().ToString();
                var marker = voucher.GetProperty("change_marker").GetInt64();
                if ((window.Strategy == "NATIVE" ? marker <= window.Lower || marker > window.Upper : marker != 0)
                    || previous is { } priorPosition && (marker < priorPosition.Marker
                        || marker == priorPosition.Marker && string.CompareOrdinal(identity, priorPosition.Identity) <= 0)
                    || passports.ContainsKey(identity))
                    throw new InvalidDataException("A source voucher is duplicated, unordered or outside its marker bounds.");
                previous = (marker, identity);
                vouchers.Add(voucher);
                var fingerprint = Fingerprint(voucher);
                var version = voucher.GetProperty("alter_id").GetInt64();
                passports.Add(identity, [fingerprint, version]);
                if (window.Strategy == "FINGERPRINT" && prior.TryGetValue(identity, out var old))
                {
                    var committedVersion = old[1].GetInt64();
                    if (version < committedVersion)
                        throw new InvalidDataException("A committed voucher revision regressed. A verified source reset is required.");
                    if (version == committedVersion)
                    {
                        if (old[0].GetString() != fingerprint)
                            throw new InvalidDataException("A committed voucher changed without a newer source revision.");
                        continue;
                    }
                }
                uploadsOnPage.Add(voucher);
                count++;
            }
            if (uploadsOnPage.Count != 0 || observedBills.Length != 0)
                uploads.Add((uploadsOnPage, observedBills));
        }

        if (vouchers.Count != window.DetailCount
            || MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new { vouchers, bills })) != window.DetailDigest)
            throw new InvalidDataException("Provider accounting terminal count or digest differs from detail.");
        if (window.Hybrid is { } hybrid)
        {
            var observed = hybrid.Changes.ToDictionary(row => FixtureIdentity(row.ExternalId));
            var census = hybrid.Opening.Rows.ToDictionary(row => row.Key.Identity, StringComparer.Ordinal);
            foreach (var row in vouchers)
            {
                if (!observed.TryGetValue(row.GetProperty("voucher_guid").GetGuid(), out var voucher)
                    || !census.TryGetValue(voucher.ExternalId, out var observedRow)
                    || row.GetProperty("master_id").GetInt64() != observedRow.MasterId
                    || row.GetProperty("alter_id").GetInt64() != voucher.AlterId
                    || row.GetProperty("change_marker").GetInt64() != voucher.AlterId
                    || row.GetProperty("voucher_date").GetDateTime().Date != voucher.Date.Date
                    || voucher.IsCancelled != observedRow.Cancelled || voucher.IsOptional != observedRow.Optional
                    || row.GetProperty("state").GetString() != (observedRow.Cancelled ? "CANCELLED" : observedRow.Optional ? "OPTIONAL" : "REGULAR")
                    || !row.GetProperty("postings").EnumerateArray()
                        .Select(posting => (decimal?)decimal.Parse(posting.GetProperty("amount").GetString()!, CultureInfo.InvariantCulture)).Order()
                        .SequenceEqual(voucher.LedgerEntries.Select(entry => -entry.Amount).Order()))
                    throw new InvalidDataException("The synthetic upload differs from the verified voucher identity, revision or signed postings.");
            }
        }
        if (window.Strategy != "NATIVE" && passports.Count != window.CoverageCount)
            throw new InvalidDataException("The full accounting census does not match its declared count.");
        if (window.Strategy == "FINGERPRINT" && prior.Keys.Any(identity => !passports.ContainsKey(identity)))
            throw new InvalidDataException("The full accounting census omitted a committed voucher without explicit retirement evidence.");
        if (uploads.Count == 0) uploads.Add(([], []));
        var packets = uploads.Select((page, index) => JsonSerializer.SerializeToElement(new
        {
            batch_index = index, company_guid = window.Company, envelope_sha256 = window.DetailDigest, window = window.Window,
            lower = window.Lower, upper = window.Upper, terminal = index == uploads.Count - 1,
            vouchers = page.Vouchers, bills = page.Bills,
        })).ToList();
        if (packets.Any(page => Encoding.UTF8.GetByteCount(page.GetRawText()) > MaxPageBytes))
            throw new InvalidDataException("The accounting detail exceeds the 8 MiB upload bound.");
        var digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(packets.Select(MasterCaptureSync.Hash).ToArray()));
        return (capture!, packets, count, digest, MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(passports)));
    }

    // The disposable UUID-only API uses a stable mapping for the fixture's compound identities.
    internal static Guid FixtureIdentity(string nativeIdentity) => new(SHA256.HashData(Encoding.UTF8.GetBytes(nativeIdentity)).AsSpan(0, 16));

    internal static string Fingerprint(JsonElement row)
    {
        var fields = row.EnumerateObject().Where(item => item.Name is not ("alter_id" or "change_marker"))
            .ToDictionary(item => item.Name, item => (object)item.Value);
        fields["postings"] = row.GetProperty("postings").EnumerateArray()
            .OrderBy(item => item.GetProperty("posting_guid").GetString(), StringComparer.Ordinal)
            .Select(item =>
            {
                var posting = item.EnumerateObject().ToDictionary(field => field.Name, field => (object)field.Value);
                posting["allocations"] = item.GetProperty("allocations").EnumerateArray()
                    .OrderBy(allocation => allocation.GetProperty("source_id").GetString(), StringComparer.Ordinal).ToArray();
                return posting;
            }).ToArray();
        return MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(fields));
    }
}

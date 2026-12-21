using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

internal sealed record LiveFinancialBasis(Guid Company, Guid Epoch, Guid Publication, DateOnly From, DateOnly To,
    string Currency, IReadOnlyList<string> VoucherTypes, IReadOnlyDictionary<string, string> Ledgers,
    IReadOnlyList<JsonElement> Retained, IReadOnlyList<string>? InvoiceBackfill = null, bool Initial = false,
    bool InitialPaged = false, IReadOnlyList<string>? AllocationBackfill = null, int InitialPageRows = 100,
    bool GroupedCensus = false, bool DeltaPaged = false);

internal sealed record LiveFinancialEvidence(Guid Company, Guid Epoch, Guid Publication, DateTimeOffset ObservedAt,
    DateOnly From, DateOnly To, string Currency, string CensusSha256, int VoucherCount,
    IReadOnlyList<JsonElement> Vouchers, IReadOnlyList<ReviewedLedgerBalance> AffectedLedgers,
    string ReferenceSha256, IReadOnlyList<FutureFinancialVoucher> FutureVouchers,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    IReadOnlyDictionary<string, string>? ProviderCalculatedLedgers = null);

internal sealed record FutureFinancialVoucher(
    [property: JsonPropertyName("voucher_guid")] string VoucherGuid,
    [property: JsonPropertyName("master_id")] long MasterId,
    [property: JsonPropertyName("alter_id")] long AlterId,
    [property: JsonPropertyName("voucher_date")] DateOnly VoucherDate,
    [property: JsonPropertyName("voucher_type")] string VoucherType,
    [property: JsonPropertyName("state")] string State,
    [property: JsonPropertyName("detail_sha256")] string DetailSha256);

internal static class LiveFinancialVerification
{
    internal static async Task<LiveFinancialEvidence> CaptureAsync(XmlTallyDataSource source, string endpoint, string name,
        CustomerRefreshRuntime runtime, LiveFinancialBasis basis, CancellationToken ct, IProgress<SyncProgress>? progress = null,
        InitialFinancialPages? pages = null, MasterSourceWindow? masters = null)
    {
        if ((basis.InitialPaged || basis.DeltaPaged) != (pages is not null) || (basis.Initial && basis.DeltaPaged))
            throw new InvalidDataException("Paged financial evidence requires an admitted financial journal.");
        CompanyXmlObservation? firstCompany = null;
        if (basis.Initial)
        {
            if (basis.Publication != Guid.Empty || basis.Retained.Count != 0 || basis.Ledgers.Count == 0
                || (pages is null && basis.Ledgers.Count > 100))
                throw new InvalidDataException("The initial accounting window needs a fresh, bounded ledger scope.");
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            firstCompany = await source.ObserveInitialFinancialBooksAsync(endpoint, name, basis.Company, ct);
            basis = basis with { From = firstCompany.BooksFrom!.Value, Currency = firstCompany.CurrencyCode! };
        }
        if (basis.Company == Guid.Empty || basis.Epoch == Guid.Empty || (!basis.Initial && basis.Publication == Guid.Empty)
            || basis.To < basis.From
            || basis.Currency.Length != 3 || basis.Retained.Count > 100_000)
            throw new InvalidDataException("Live financial verification requires an exact bounded financial baseline.");

        var from = basis.From.ToDateTime(TimeOnly.MinValue);
        var to = basis.To.ToDateTime(TimeOnly.MinValue);
        var names = basis.Ledgers.ToLookup(row => row.Value.Trim(), row => row.Key, StringComparer.OrdinalIgnoreCase);
        string ResolveLedger(string ledgerName) => names[ledgerName.Trim()].Take(2).ToArray() is [var key]
            ? key : throw new InvalidDataException("A financial ledger is absent or ambiguous in the committed master census.");

        var companyBefore = firstCompany ?? await CheckCompanyAsync();
        var (typesBefore, nonPostingTypes) = await CheckVoucherTypesAsync();
        progress?.Report(new("Reading voucher identity census"));
        var censusTiming = Stopwatch.StartNew();
        var retained = basis.Retained.ToDictionary(row => row.GetProperty("voucher_guid").GetString()!, StringComparer.Ordinal);
        var groupedCensus = basis.GroupedCensus && !basis.Initial && retained.Count != 0 && basis.VoucherTypes.Count <= 64;
        var (opening, openingTerminalBook, future) = await ReadCensusAsync(basis.Retained.Select(Anchor));
        var census = RoutineFinancialSync.CensusDigest(opening.Values);
        source.QualificationLog?.Info($"Voucher census verified: elapsedMs={censusTiming.ElapsedMilliseconds} rows={opening.Count} "
            + $"strategy={(groupedCensus ? "grouped" : "typed")}");
        pages?.Bind(basis, census, companyBefore.PayloadSha256, typesBefore);
        var initialMovements = new Dictionary<string, Dictionary<(DateOnly Month, bool Debit), decimal>>(StringComparer.Ordinal);
        var voucherCount = 0;
        var byIdentity = opening.Values.ToDictionary(row => row.Key.Identity, StringComparer.Ordinal);
        foreach (var (key, prior) in retained)
        {
            if (!byIdentity.TryGetValue(key, out var current))
                throw new InvalidDataException("An existing voucher is missing from the source. Retirement needs independent evidence.");
            if (current.MasterId != prior.GetProperty("master_id").GetInt64()
                || current.Key.Marker < prior.GetProperty("alter_id").GetInt64())
                throw new InvalidDataException("A voucher revision or MasterID regressed. Verify the restored source generation.");
        }
        var changed = opening.Values.Where(row => !retained.TryGetValue(row.Key.Identity, out var old)
            || HeaderChanged(row, old)).ToArray();
        if (basis.DeltaPaged && changed.Length == 0)
            pages = null;
        const int deltaLimit = 1000;
        if (pages is null && changed.Length > deltaLimit)
            throw new InvalidDataException("The financial delta exceeds its verified publication limit.");
        var changes = new List<JsonElement>(pages is null ? changed.Length : 0);
        var evidence = new List<string>();
        var futureIds = future.Select(row => row.VoucherGuid).ToHashSet(StringComparer.Ordinal);
        var sourceDays = opening.Values.Where(row => !futureIds.Contains(row.Key.Identity)).ToLookup(row => row.Date);
        var changedIds = changed.Select(row => row.Key.Identity).ToHashSet(StringComparer.Ordinal);
        var backfillLimit = changed.Length == 0 ? 512 : basis.DeltaPaged ? 0 : Math.Max(0, Math.Min(1, deltaLimit - changed.Length));
        var allocationBackfill = (basis.AllocationBackfill ?? []).ToHashSet(StringComparer.Ordinal);
        var backfill = (basis.AllocationBackfill ?? []).Concat(basis.InvoiceBackfill ?? []).Distinct(StringComparer.Ordinal)
            .Where(key => byIdentity.ContainsKey(key) && !changedIds.Contains(key) && !futureIds.Contains(key)).Take(backfillLimit)
            .Select(key => byIdentity[key]);
        var reading = changed.Concat(backfill).ToArray();
        var backfillClock = Stopwatch.StartNew();
        const int backfillByteLimit = 1_500_000;
        var backfillBytes = 0;
        var unmatchedBackfills = 0;
        var unsupportedBulkTypes = new HashSet<string>(StringComparer.Ordinal);
        var bulkBatchSizes = new Dictionary<string, int>(StringComparer.Ordinal);
        var bulkVoucherCount = 0;
        var namedVoucherCount = 0;
        var voucherTiming = Stopwatch.StartNew();
        source.QualificationLog?.Info($"Voucher financial scan found {changed.Length} revised or new vouchers and selected {reading.Length - changed.Length} historical detail reads.");
        // Keep the native Day Book read day-scoped while sharing compact detail batches across days.
        foreach (var window in reading.GroupBy(row => row.Date).OrderBy(group => group.Key).Chunk(pages is null ? 1 : 4))
        {
            var reports = new List<(IGrouping<DateTime, VoucherCensusRow> Day, Dictionary<long, XElement>? Book,
                string? Digest, IReadOnlyList<JsonElement>? Saved, bool HasChanges)>();
            var batchHeaders = new List<VoucherCensusRow>();
            var batchBook = new Dictionary<long, XElement>();
            foreach (var day in window)
            {
                var daily = sourceDays[day.Key].ToArray();
                var hasChanges = day.Any(row => changedIds.Contains(row.Key.Identity));
                if (!hasChanges && HistoricalBudgetUsed()) continue;
                var book = day.Key == to ? openingTerminalBook
                    : hasChanges ? await source.ReadDayBookForFinanceAsync(endpoint, name, day.Key, daily, ct)
                    : daily.Length is >= 2 and <= 12 && day.Count() == daily.Length
                        ? await source.TryReadDayBookForBrowsingAsync(endpoint, name, day.Key, daily, ct) : null;
                var digest = book is not null ? MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(
                    book.OrderBy(row => row.Key).Select(row => row.Value.ToString(SaveOptions.DisableFormatting)))) : null;
                var saved = pages?.RestoreDay(day.Key, digest);
                reports.Add((day, book, digest, saved, hasChanges));
                if (hasChanges && saved is null && book is not null)
                {
                    batchHeaders.AddRange(day.Where(row => changedIds.Contains(row.Key.Identity)));
                    foreach (var entry in book)
                        batchBook.Add(entry.Key, entry.Value);
                }
            }
            var bulk = await source.ReadDayBookVoucherBatchesAsync(endpoint, name, batchHeaders, batchBook,
                unsupportedBulkTypes, bulkBatchSizes, ct);
            foreach (var (day, book, bookDigest, saved, hasChanges) in reports)
            {
                var daily = sourceDays[day.Key];
                if (bookDigest is not null)
                    evidence.Add(bookDigest);
                if (saved is not null)
                {
                    // Day Book can omit Optional vouchers. Recheck just those named objects before
                    // reusing the protected page tied to this report and the complete typed census.
                    foreach (var header in day.Where(row => !book!.ContainsKey(row.MasterId)))
                    {
                        var detail = await source.ReadVoucherObjectAsync(endpoint, header.MasterId, name,
                            basis.Company.ToString("D"), ct, strictWhole: true);
                        var row = Normalize(detail, header, ResolveLedger, retainNonPosting: true);
                        RoutineFinancialSync.VerifyVoucher(row, detail, ResolveLedger, retainNonPosting: true);
                        if (saved.Where(candidate => candidate.GetProperty("master_id").GetInt64() == header.MasterId).ToArray()
                                is not [var prior] || MasterCaptureSync.Hash(prior) != MasterCaptureSync.Hash(row))
                            throw new InvalidDataException("An Optional voucher differs from the saved detail for its current revision.");
                        evidence.Add(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(detail.RawXml)));
                    }
                    foreach (var row in saved)
                        AccumulatePaged(row);
                    progress?.Report(new("Reusing verified voucher pages", voucherCount, reading.Length));
                    continue;
                }
                var dayRows = new List<JsonElement>();
                foreach (var header in day)
                {
                    var backfilling = !changedIds.Contains(header.Key.Identity);
                    var allocationDetails = backfilling && allocationBackfill.Contains(header.Key.Identity);
                    if (backfilling && HistoricalBudgetUsed()) continue;
                    Voucher detail;
                    var usedDayBook = backfilling && !allocationDetails && book is not null && book.TryGetValue(header.MasterId, out var browseRow)
                        && LedgerVoucherSync.HasOriginalDetails(browseRow);
                    var usedBatch = false;
                    if (usedDayBook)
                        detail = source.ParseDayBookVoucher(book![header.MasterId]);
                    else if (bulk.TryGetValue(header.MasterId, out var verified))
                    {
                        detail = verified;
                        usedBatch = true;
                        bulkVoucherCount++;
                    }
                    else
                    {
                        namedVoucherCount++;
                        detail = await source.ReadVoucherObjectAsync(endpoint, header.MasterId, name, basis.Company.ToString("D"),
                            ct, strictWhole: true);
                        if (hasChanges && book!.TryGetValue(header.MasterId, out var reference))
                            XmlTallyDataSource.VerifyDayBookVoucher(reference, XElement.Parse(detail.RawXml));
                    }
                    var retainNonPosting = detail.LedgerEntries.Count == 0 || nonPostingTypes.Contains(header.VoucherType ?? "")
                        || (backfilling && retained[header.Key.Identity].GetProperty("accounting_effect").GetString() == "NON_ACCOUNTING");
                    var row = Normalize(detail, header, ResolveLedger, retainNonPosting,
                        allocationDetailsObserved: !usedDayBook && !usedBatch);
                    if (backfilling && !SameMovements(retained[header.Key.Identity], row, basis.Currency))
                    {
                        if (usedDayBook)
                        {
                            detail = await source.ReadVoucherObjectAsync(endpoint, header.MasterId, name, basis.Company.ToString("D"),
                                ct, strictWhole: true);
                            row = Normalize(detail, header, ResolveLedger, retainNonPosting, allocationDetailsObserved: true);
                        }
                        if (!SameMovements(retained[header.Key.Identity], row, basis.Currency))
                        {
                            unmatchedBackfills++;
                            continue;
                        }
                    }
                    if (allocationDetails && !SameAllocationFacts(retained[header.Key.Identity], row))
                    {
                        unmatchedBackfills++;
                        continue;
                    }
                    RoutineFinancialSync.VerifyVoucher(row, detail, ResolveLedger, retainNonPosting);
                    if (backfilling)
                    {
                        var bytes = Encoding.UTF8.GetByteCount(row.GetRawText());
                        if (bytes > backfillByteLimit - backfillBytes) continue;
                        backfillBytes += bytes;
                    }
                    if (pages is not null)
                    {
                        dayRows.Add(row);
                        AccumulatePaged(row);
                    }
                    else if (!retained.TryGetValue(header.Key.Identity, out var retainedRow) || HeaderChanged(header, retainedRow)
                        || row.TryGetProperty("invoice", out _))
                        changes.Add(row);
                    if (pages is null || book?.ContainsKey(header.MasterId) is not true)
                        evidence.Add(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(detail.RawXml)));
                    progress?.Report(new(backfilling ? "Restoring original voucher details" : "Reconciling vouchers against Day Book",
                        pages is null ? changes.Count : voucherCount, reading.Length));
                }
                if (pages is not null)
                    pages.SaveDay(day.Key, bookDigest!, dayRows);
            }
        }
        source.QualificationLog?.Info($"Verified voucher details: {bulkVoucherCount} from bounded collections, {namedVoucherCount} from named objects.");
        if (unmatchedBackfills != 0)
            source.QualificationLog?.Info($"Kept {unmatchedBackfills} historical vouchers pending because their posted detail no longer matches the retained revision.");

        var voucherMs = voucherTiming.ElapsedMilliseconds;
        var ledgerTiming = Stopwatch.StartNew();
        var affected = new HashSet<string>(StringComparer.Ordinal);
        if (basis.Initial)
            affected.UnionWith(basis.Ledgers.Keys);
        foreach (var row in pages is not null && !basis.Initial ? pages.Vouchers().SelectMany(page => page) : changes)
        {
            var key = row.GetProperty("voucher_guid").GetString()!;
            var existed = retained.TryGetValue(key, out var old);
            if (!existed || !SameMovements(old, row, basis.Currency))
            {
                if (existed)
                    affected.UnionWith(Posted(old).Select(post => post.GetProperty("ledger_guid").GetString()!));
                affected.UnionWith(Posted(row).Select(post => post.GetProperty("ledger_guid").GetString()!));
            }
            retained[key] = row;
        }
        if (pages is null && affected.Count > 100)
            throw new InvalidDataException("The delta exceeds its verified affected-ledger limit.");
        var movements = affected.ToDictionary(key => key, _ => new List<LedgerMonthlyMovement>(), StringComparer.Ordinal);
        if (movements.Count != 0)
        {
            foreach (var row in retained.Values)
            {
                var day = DateOnly.ParseExact(row.GetProperty("voucher_date").GetString()!, "yyyy-MM-dd", CultureInfo.InvariantCulture);
                foreach (var post in Posted(row))
                {
                    if (movements.TryGetValue(post.GetProperty("ledger_guid").GetString()!, out var ledger))
                    {
                        var currency = post.GetProperty("currency").GetString();
                        if (currency is not null && currency != basis.Currency)
                            throw new InvalidDataException("The affected ledger has an unsupported currency basis.");
                        var amount = FinancialAmount.Parse(post.GetProperty("amount").GetString()).Value
                            ?? throw new InvalidDataException("A retained financial amount is unavailable.");
                        ledger.Add(new(day, amount));
                    }
                }
            }
        }
        var balances = new List<ReviewedLedgerBalance>();
        var reconciled = 0;
        var groupedCount = 0;
        var inactiveCount = 0;
        var providerCalculated = new Dictionary<string, string>(StringComparer.Ordinal);
        try
        {
            var verifiedMasters = basis.Initial && pages is not null && masters is not null
                && masters.Company == basis.Company && masters.Epoch == basis.Epoch ? masters : null;
            var groupReports = verifiedMasters is not null ? await GroupBalanceReportsAsync(verifiedMasters) : [];
            var grouped = new Dictionary<string, ReviewedLedgerBalance>(StringComparer.Ordinal);
            foreach (var (key, report) in groupReports)
                if (XmlTallyDataSource.ReconcileLedgerGroupBalance(report.Row, report.Group, key,
                        basis.From, basis.To, InitialPosted(key)) is { } balance)
                    grouped.Add(key, balance);
            var verifiedLedgerRows = verifiedMasters?.Components.GetValueOrDefault("ledgers")?.SourcePages
                .SelectMany(page => page.Records).ToArray();
            var ordinaryLedgers = verifiedLedgerRows?
                .Where(row => row.GetProperty("data").GetProperty("group_external_id").GetString() is { Length: > 0 })
                .Select(row => row.GetProperty("identity").GetString()!).ToHashSet(StringComparer.Ordinal);
            var reservedLedgers = verifiedLedgerRows?
                .Where(row => row.GetProperty("data").GetProperty("group_external_id").GetString() == "")
                .ToDictionary(row => row.GetProperty("identity").GetString()!, StringComparer.Ordinal);
            if (ordinaryLedgers is not null)
            {
                // Only a verified books-period census can independently establish no posted movements.
                var inactive = ordinaryLedgers.Where(key => affected.Contains(key) && !groupReports.ContainsKey(key)
                    && !initialMovements.ContainsKey(key) && names[basis.Ledgers[key]].Count() == 1)
                    .Order(StringComparer.Ordinal).ToArray();
                var pageSize = 16;
                for (var offset = 0; offset < inactive.Length;)
                {
                    var keys = inactive.AsSpan(offset, Math.Min(pageSize, inactive.Length - offset)).ToArray();
                    var start = Stopwatch.GetTimestamp();
                    var bytes = 0;
                    var observed = await source.ReadLedgerTrialOpeningsAsync(endpoint, name, basis.From, basis.To,
                        keys, ct, stored: true, observeBytes: size => bytes = size);
                    if (observed.Count == 0) break;
                    foreach (var (key, row) in observed)
                        if (XmlTallyDataSource.ReconcileInactiveLedger(row, basis.Ledgers[key], key, basis.From, basis.To,
                                InitialPosted(key)) is { } inactiveBalance)
                        {
                            grouped.Add(key, inactiveBalance);
                            inactiveCount++;
                        }
                    offset += keys.Length;
                    var elapsed = Stopwatch.GetElapsedTime(start);
                    if (elapsed.TotalSeconds >= 2 || bytes >= 1024 * 1024)
                        pageSize = Math.Max(16, pageSize / 2);
                    else if (elapsed.TotalMilliseconds < 500 && bytes < 256 * 1024)
                        pageSize = Math.Min(128, pageSize * 2);
                }
            }
            foreach (var batch in affected.Order(StringComparer.Ordinal).Chunk(16))
            {
                var trialKeys = batch.Where(key => !grouped.ContainsKey(key) && ordinaryLedgers?.Contains(key) == true).ToArray();
                var trial = trialKeys.Length == 0 ? null
                    : await source.ReadLedgerTrialOpeningsAsync(endpoint, name, basis.From, basis.To, trialKeys, ct);
                foreach (var key in batch)
                {
                    if (!basis.Ledgers.TryGetValue(key, out var ledger))
                        throw new InvalidDataException("A previously posted ledger is absent from the committed master census.");
                    var posted = pages is not null && basis.Initial ? InitialPosted(key) : movements[key];
                    var previous = pages?.PreviousBalance(key);
                    var candidate = trial?.GetValueOrDefault(key);
                    var witness = grouped.GetValueOrDefault(key);
                    if (witness is null && candidate is not null && groupReports.TryGetValue(key, out var report) && report.Group is not null)
                        witness = XmlTallyDataSource.ReconcileLedgerGroupBalance(report.Row, report.Group, key,
                            basis.From, basis.To, posted, ledger, candidate);
                    if (witness is not null) groupedCount++;
                    ReviewedLedgerBalance balance;
                    try
                    {
                        balance = witness ?? await source.ReadVerifiedLedgerMonthlySummaryAsync(endpoint, name, ledger, key,
                            basis.From, basis.To, posted, ct, previous, candidate);
                    }
                    catch (InvalidDataException) when (posted.Count == 0 && reservedLedgers?.GetValueOrDefault(key) is { } reserved
                        && !XmlTallyDataSource.IsProviderHeld(endpoint))
                    {
                        // The verified master marks Tally's reserved primary ledger. Its calculated P&L
                        // report can contain period entries outside the complete posted voucher census.
                        var digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
                        {
                            basis.Company, basis.Epoch, basis.From, basis.To, census, reserved
                        }));
                        providerCalculated.Add(key, digest);
                        evidence.Add(digest);
                        continue;
                    }
                    if (pages is null) balances.Add(balance);
                    else pages.AddBalance(balance);
                    evidence.Add(balance.report_sha256);
                    reconciled++;
                    progress?.Report(new("Reconciling ledger balances", reconciled, affected.Count));
                }
            }
        }
        catch when (pages is not null)
        {
            try { pages.SavePendingBalances(); }
            catch (Exception journalError)
            {
                source.QualificationLog?.Info($"Could not retain the partial ledger page ({journalError.GetType().Name}).");
            }
            throw;
        }
        source.QualificationLog?.Info($"Ledger balances reconciled: {groupedCount - inactiveCount} from bulk reports, {inactiveCount} from explicit books openings and verified posting coverage, {reconciled - groupedCount} from exact ledger reads.");
        if (providerCalculated.Count != 0)
            source.QualificationLog?.Info($"Provider-calculated balance held for {providerCalculated.Count} unposted reserved ledger(s).");
        pages?.Finish(basis.Initial ? opening.Count : changed.Length, affected.Count - providerCalculated.Count);
        // Only a publication needs the second census to bracket its independent detail and balance reports.
        var ledgerMs = ledgerTiming.ElapsedMilliseconds;
        long? closingCensusMs = null;
        if (changes.Count != 0 || changed.Length != 0 || basis.Initial)
        {
            var closingTiming = Stopwatch.StartNew();
            var (closing, _, closingFuture) = await ReadCensusAsync(opening.Values);
            if (census != RoutineFinancialSync.CensusDigest(closing.Values) || !future.SequenceEqual(closingFuture))
                throw new InvalidDataException("Voucher coverage changed while the independent reports were being read.");
            closingCensusMs = closingTiming.ElapsedMilliseconds;
        }
        else
        {
            foreach (var pending in future)
            {
                var anchor = opening[pending.MasterId];
                if (pending != ReadFutureVoucher(anchor, await ReadMissingVoucherAsync(anchor), retained[pending.VoucherGuid], to))
                    throw new InvalidDataException("A future-dated voucher changed while the accounting window was being verified.");
            }
        }
        var companyAfter = await CheckCompanyAsync();
        if (companyBefore.PayloadSha256 != companyAfter.PayloadSha256 || typesBefore != (await CheckVoucherTypesAsync()).Digest)
            throw new InvalidDataException("The observed company or voucher type catalog changed during financial verification.");
        source.QualificationLog?.Info($"Financial verification stages: voucherMs={voucherMs} ledgerMs={ledgerMs} "
            + $"closingCensusMs={closingCensusMs?.ToString(CultureInfo.InvariantCulture) ?? "not-run"} "
            + $"changed={changed.Length} affectedLedgers={affected.Count}");
        evidence.AddRange([companyBefore.PayloadSha256, typesBefore, census]);
        if (future.Length != 0)
            evidence.Add(MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(future)));
        return new(basis.Company, basis.Epoch, basis.Publication, DateTimeOffset.UtcNow, basis.From, basis.To, basis.Currency,
            census, opening.Count, changes, balances, MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(evidence)), future,
            providerCalculated.Count == 0 ? null : providerCalculated);

        bool HistoricalBudgetUsed() => backfillClock.Elapsed >= TimeSpan.FromMinutes(4) || backfillBytes >= backfillByteLimit;

        List<LedgerMonthlyMovement> InitialPosted(string key) => initialMovements.TryGetValue(key, out var totals)
            ? totals.Select(entry => new LedgerMonthlyMovement(entry.Key.Month, entry.Value)).ToList() : [];

        async Task<Dictionary<string, (string? Group, XElement Row)>> GroupBalanceReportsAsync(MasterSourceWindow window)
        {
            var result = new Dictionary<string, (string? Group, XElement Row)>(StringComparer.Ordinal);
            if (!window.Components.TryGetValue("ledger_groups", out var groups)
                || !window.Components.TryGetValue("ledgers", out var ledgers)
                || groups.Strategy != "FULL" || ledgers.Strategy != "FULL")
                return result;

            var groupRows = groups.SourcePages.SelectMany(page => page.Records).ToArray();
            var parentGroups = groupRows.Select(row => row.GetProperty("data").GetProperty("parent_external_id").GetString())
                .ToHashSet(StringComparer.OrdinalIgnoreCase);
            var groupNames = groupRows.Select(row => row.GetProperty("data").GetProperty("name").GetString()!)
                .ToLookup(group => group, StringComparer.OrdinalIgnoreCase);
            // The native unpaged report was timed with 2,128 ledgers. Larger sources retain the bounded reads.
            if (basis.Ledgers.Count <= 2128 && affected.Count >= 32)
            {
                var report = await source.ReadLedgerGroupBalanceReportAsync(endpoint, name, null, basis.From, basis.To, ct);
                foreach (var row in ledgers.SourcePages.SelectMany(page => page.Records))
                {
                    var id = row.GetProperty("identity").GetString()!;
                    var data = row.GetProperty("data");
                    if (affected.Contains(id) && basis.Ledgers.TryGetValue(id, out var ledger)
                        && data.GetProperty("group_external_id").GetString() is { Length: > 0 }
                        && data.GetProperty("name").GetString() == ledger && names[ledger].Count() == 1
                        && !groupNames.Contains(ledger) && report.TryGetValue(ledger, out var amounts))
                        result.Add(id, (null, amounts));
                }
                if (result.Count > 0) return result;
            }
            var members = ledgers.SourcePages.SelectMany(page => page.Records).ToLookup(
                row => row.GetProperty("data").GetProperty("group_external_id").GetString(), StringComparer.OrdinalIgnoreCase);
            var eligible = groupRows.Where(row => !parentGroups.Contains(row.GetProperty("identity").GetString()))
                .Select(row => (Name: row.GetProperty("data").GetProperty("name").GetString()!,
                    Members: members[row.GetProperty("identity").GetString()].ToArray()))
                .Where(group => groupNames[group.Name].Count() == 1 && group.Members.Length is >= 5 and <= 128);
            foreach (var group in eligible.OrderByDescending(group => group.Members.Length).Take(32))
            {
                var observed = await source.ReadLedgerGroupBalanceReportAsync(endpoint, name, group.Name, basis.From, basis.To, ct);
                foreach (var row in group.Members)
                {
                    var identity = row.GetProperty("identity").GetString()!;
                    if (!basis.Ledgers.TryGetValue(identity, out var ledger)
                        || names[ledger].Count() != 1 || groupNames.Contains(ledger)
                        || row.GetProperty("data").GetProperty("name").GetString() != ledger
                        || !observed.TryGetValue(ledger, out var amounts))
                        continue;
                    result.Add(identity, (group.Name, amounts));
                }
            }
            return result;
        }

        void AccumulatePaged(JsonElement row)
        {
            voucherCount++;
            if (!basis.Initial)
                return;
            var date = DateOnly.ParseExact(row.GetProperty("voucher_date").GetString()!, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            var month = new DateOnly(date.Year, date.Month, 1);
            foreach (var post in Posted(row))
            {
                var key = post.GetProperty("ledger_guid").GetString()!;
                if (!initialMovements.TryGetValue(key, out var sums))
                    initialMovements[key] = sums = new();
                var amount = FinancialAmount.Parse(post.GetProperty("amount").GetString()).Value
                    ?? throw new InvalidDataException("A verified initial voucher has an unavailable amount.");
                var vector = (month, amount < 0);
                sums[vector] = sums.GetValueOrDefault(vector) + amount;
            }
        }

        async Task<(Dictionary<long, VoucherCensusRow> Rows, Dictionary<long, XElement> TerminalBook,
            FutureFinancialVoucher[] Future)> ReadCensusAsync(
            IEnumerable<VoucherCensusRow> anchors)
        {
            var known = anchors.ToArray();
            var (censusRows, terminalBook, grouped) = await source.ReadRoutineVoucherCensusAsync(endpoint, name,
                basis.Company, from, to, basis.VoucherTypes, known, groupedCensus, ct);
            groupedCensus = grouped;
            var missing = known.Where(row => !censusRows.ContainsKey(row.MasterId)).Take(13).ToArray();
            var deferred = new List<FutureFinancialVoucher>();
            if (missing.Length is > 0 and <= 12)
            {
                foreach (var anchor in missing)
                {
                    var detail = await ReadMissingVoucherAsync(anchor);
                    if (detail.ExternalId != anchor.Key.Identity || detail.AlterId < anchor.Key.Marker
                        || detail.AlterId > int.MaxValue || detail.Date < from
                        || detail.IsOptional is not bool optional || !basis.VoucherTypes.Contains(detail.VoucherType, StringComparer.Ordinal))
                        throw new InvalidDataException("A voucher missing from the typed census differs from its exact retained identity or scope.");
                    if (detail.Date > to)
                    {
                        if (!retained.TryGetValue(anchor.Key.Identity, out var prior))
                            throw new InvalidDataException("A newly observed voucher moved outside the accounting window during capture.");
                        // Keep the committed non-posting header for reconciliation and retry from its old AlterID.
                        deferred.Add(ReadFutureVoucher(anchor, detail, prior, to));
                        censusRows.Add(anchor.MasterId, anchor);
                        continue;
                    }
                    if (!anchor.Optional && !optional && !detail.IsCancelled)
                        throw new InvalidDataException("A voucher missing from the typed census has no supported Optional or cancellation evidence.");
                    censusRows.Add(anchor.MasterId, new VoucherCensusRow(new(detail.AlterId, detail.ExternalId),
                        anchor.MasterId, detail.Date, detail.IsCancelled, optional, detail.VoucherType));
                }
            }
            return (censusRows, terminalBook, deferred.OrderBy(row => row.MasterId).ToArray());
        }

        async Task<Voucher> ReadMissingVoucherAsync(VoucherCensusRow anchor)
        {
            // Only positive named evidence may recover a known identity. Omission never retires a voucher.
            try
            {
                return await source.ReadVoucherObjectAsync(endpoint, anchor.MasterId, name, basis.Company.ToString("D"),
                    ct, strictWhole: true);
            }
            catch (InvalidOperationException ex) when (!XmlTallyDataSource.IsProviderHeld(endpoint))
            {
                throw new InvalidDataException("A missing voucher could not be verified by its exact native identity.", ex);
            }
        }

        async Task<CompanyXmlObservation> CheckCompanyAsync()
        {
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            return basis.Initial ? await source.ObserveInitialFinancialBooksAsync(endpoint, name, basis.Company, ct)
                : await source.RequireFinancialBooksAsync(endpoint, name, basis.Company, basis.From, ct);
        }

        async Task<(string Digest, HashSet<string> NonPosting)> CheckVoucherTypesAsync()
        {
            // CaptureAsync already pins the company immediately before each voucher-type read.
            var observed = await source.ReadVoucherTypesForCompanyAsync(endpoint, name, ct);
            if (observed.Count != basis.VoucherTypes.Count
                || !observed.Select(type => type.Name).ToHashSet(StringComparer.Ordinal).SetEquals(basis.VoucherTypes))
                throw new InvalidDataException("The live voucher type catalog differs from the committed master catalog.");
            return (MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(
                observed.OrderBy(type => type.ExternalId, StringComparer.Ordinal)
                    .Select(type => new { type.ExternalId, type.Name, type.NativeParent }))),
                NonPostingDeliveryTypes(observed));
        }
    }

    internal static FutureFinancialVoucher ReadFutureVoucher(VoucherCensusRow anchor, Voucher detail, JsonElement retained, DateTime cutoff)
    {
        if (retained.GetProperty("accounting_effect").GetString() != "NON_ACCOUNTING"
            || retained.GetProperty("postings").GetArrayLength() != 0)
            throw new InvalidDataException("A previously posted or unverified voucher moved outside the accounting window and its balances require reconciliation.");
        if (detail.Date <= cutoff || detail.ExternalId != anchor.Key.Identity || detail.AlterId <= anchor.Key.Marker
            || detail.AlterId > int.MaxValue || detail.IsOptional is not bool optional || string.IsNullOrWhiteSpace(detail.RawXml))
            throw new InvalidDataException("The provider did not prove a newer revision beyond the accounting cutoff.");
        return new(detail.ExternalId, anchor.MasterId, detail.AlterId, DateOnly.FromDateTime(detail.Date), detail.VoucherType,
            detail.IsCancelled ? "CANCELLED" : optional ? "OPTIONAL" : "REGULAR",
            MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(detail.RawXml)));
    }

    internal static HashSet<string> NonPostingDeliveryTypes(IReadOnlyList<VoucherType> types)
    {
        // The installed Trial Balance reconciles these native inventory documents without their ledger lines.
        var nonPosting = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var nativeParents = types.ToDictionary(type => type.Name, type => type.NativeParent, StringComparer.OrdinalIgnoreCase);
        foreach (var type in types)
        {
            var root = type.Name;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { root };
            while (nativeParents.TryGetValue(root, out var parent))
            {
                if (root.Equals(parent, StringComparison.OrdinalIgnoreCase))
                {
                    if (root.Equals("Delivery Challan", StringComparison.OrdinalIgnoreCase) ||
                        root.Equals("Delivery Note", StringComparison.OrdinalIgnoreCase))
                        nonPosting.Add(type.Name);
                    break;
                }
                if (!seen.Add(parent))
                    break;
                root = parent;
            }
        }
        return nonPosting;
    }

    private static IEnumerable<JsonElement> Posted(JsonElement row) => row.GetProperty("accounting_effect").GetString() == "POSTED"
        ? row.GetProperty("postings").EnumerateArray() : Enumerable.Empty<JsonElement>();

    internal static bool SameMovements(JsonElement previous, JsonElement current, string currency)
    {
        static IEnumerable<(string?, decimal?, string)> Vector(JsonElement voucher, string basis) =>
            Posted(voucher).Select(post => (post.GetProperty("ledger_guid").GetString(),
                FinancialAmount.Parse(post.GetProperty("amount").GetString()).Value,
                post.GetProperty("currency").GetString() ?? basis)).Order();
        return previous.GetProperty("voucher_date").GetString() == current.GetProperty("voucher_date").GetString()
            && Vector(previous, currency).SequenceEqual(Vector(current, currency));
    }

    private static string State(VoucherCensusRow row) => row.Cancelled ? "CANCELLED" : row.Optional ? "OPTIONAL" : "REGULAR";
    private static string VoucherDate(DateTime date) => date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    private static VoucherCensusRow Anchor(JsonElement row) => new(
        new(row.GetProperty("alter_id").GetInt64(), row.GetProperty("voucher_guid").GetString()!),
        row.GetProperty("master_id").GetInt64(),
        DateTime.ParseExact(row.GetProperty("voucher_date").GetString()!, "yyyy-MM-dd", CultureInfo.InvariantCulture),
        row.GetProperty("state").GetString() == "CANCELLED", row.GetProperty("state").GetString() == "OPTIONAL",
        row.GetProperty("voucher_type").GetString());

    private static bool HeaderChanged(VoucherCensusRow row, JsonElement previous) =>
        row.Key.Marker != previous.GetProperty("alter_id").GetInt64() || State(row) != previous.GetProperty("state").GetString()
        || VoucherDate(row.Date) != previous.GetProperty("voucher_date").GetString()
        || row.VoucherType != previous.GetProperty("voucher_type").GetString();

    private static bool SameAllocationFacts(JsonElement prior, JsonElement current)
    {
        static IEnumerable<(string? Ledger, string? Type, string? Reference, decimal? Amount)> Facts(JsonElement voucher) =>
            voucher.GetProperty("postings").EnumerateArray().SelectMany(post => post.GetProperty("allocations").EnumerateArray()
                .Select(allocation => (post.GetProperty("ledger_guid").GetString(), allocation.GetProperty("bill_type").GetString(),
                    allocation.GetProperty("bill_reference").GetString(),
                    FinancialAmount.Parse(allocation.GetProperty("amount").GetString()).Value))).Order();
        return Facts(prior).SequenceEqual(Facts(current));
    }

    internal static JsonElement Normalize(Voucher voucher, VoucherCensusRow row, Func<string, string> resolveLedger,
        bool retainNonPosting = false, bool allocationDetailsObserved = false)
    {
        var state = State(row);
        var posted = state == "REGULAR" && !retainNonPosting;
        var lines = posted ? voucher.LedgerEntries : [];
        if (posted && (lines.Count == 0 || lines.Any(line => line.Amount is null)
            || lines.Sum(line => line.Amount) != 0))
            throw new InvalidDataException("A regular voucher does not have a complete balanced posting.");
        var normalized = JsonSerializer.SerializeToElement(new
        {
            voucher_guid = row.Key.Identity, master_id = row.MasterId, alter_id = row.Key.Marker,
            voucher_date = VoucherDate(row.Date), voucher_type = row.VoucherType, voucher_number = voucher.VoucherNumber,
            reference_number = voucher.ReferenceNumber,
            party_ledger_guid = string.IsNullOrWhiteSpace(voucher.PartyLedgerName) ? null : resolveLedger(voucher.PartyLedgerName),
            state, accounting_effect = posted ? "POSTED" : "NON_ACCOUNTING",
            postings = lines.Select(line => new
            {
                ledger_guid = resolveLedger(line.LedgerName), amount = FinancialAmount.ToWire(line.Amount),
                is_deemed_positive = line.IsDeemedPositive, currency = (string?)null,
                allocations = line.BillAllocations
                    .Where(allocation => allocation.Amount is not null
                        && allocation.BillType.Trim().Length is > 0 and <= 50
                        && allocation.BillName.Trim().Length <= 255)
                    .Select(AllocationEvidence)
            })
        });
        var named = lines.SelectMany(line => line.BillAllocations)
            .Where(allocation => allocation.BillType.Trim() is "New Ref" or "Agst Ref" or "Advance").ToArray();
        var detailsObserved = named.Length != 0 && (allocationDetailsObserved || named.All(bill => bill.BillId.Length != 0));
        if (string.IsNullOrWhiteSpace(voucher.RawXml) && !detailsObserved)
            return normalized;
        var fields = normalized.EnumerateObject().ToDictionary(row => row.Name, row => (object)row.Value, StringComparer.Ordinal);
        if (!string.IsNullOrWhiteSpace(voucher.RawXml))
            fields.Add("invoice", LedgerVoucherSync.ReadInvoice(XElement.Parse(voucher.RawXml)));
        if (detailsObserved)
            fields.Add("allocation_details_observed", true);
        return JsonSerializer.SerializeToElement(fields);

        static Dictionary<string, object?> AllocationEvidence(BillAllocation allocation)
        {
            var fields = new Dictionary<string, object?>
            {
                ["bill_id"] = allocation.BillId, ["bill_reference"] = allocation.BillName.Trim(),
                ["bill_type"] = allocation.BillType.Trim(), ["bill_date"] = allocation.BillDate,
                ["amount"] = FinancialAmount.ToWire(allocation.Amount), ["currency"] = null,
            };
            if (allocation.DueDate is {} due && (allocation.BillDate is null || due >= allocation.BillDate))
                fields.Add("due_date", due);
            return fields;
        }
    }
}

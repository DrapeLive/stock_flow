using System.Diagnostics;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

internal static class RoutineFinancialSync
{
    internal static async Task<bool> InvoiceHasPriorityAsync(TallyBackendClient backend, ConnectionSettings settings, CancellationToken ct)
    {
        if (!settings.InstalledOptionalSales || settings.InvoiceClaimsPaused) return false;
        try
        {
            var current = await backend.PinWorkspaceAsync(settings, ct, refresh: true);
            return current.FleetPause is not null || current.InvoiceSetupCheckWaiting || current.InstalledOptionalRequested;
        }
        catch (Exception error) when (!ct.IsCancellationRequested && error is HttpRequestException or TaskCanceledException or InvalidDataException)
        {
            return true;
        }
    }

    internal static async Task<string> PublishLedgerOutstandingsAsync(TallyBackendClient backend, ConnectionSettings settings,
        XmlTallyDataSource source, string endpoint, string name, Guid company, Guid epoch, CustomerRefreshRuntime runtime,
        CancellationToken ct, IProgress<SyncProgress>? progress, IReadOnlyDictionary<string, LedgerRevision>? revisions,
        Guid? afterPlan = null, Stopwatch? continuationTime = null, int remainingPages = 3)
    {
        continuationTime ??= Stopwatch.StartNew();
        const string deferred = " Remaining outstanding checks will continue after pending invoices.";
        var lastPriorityCheck = Stopwatch.StartNew();
        var timing = Stopwatch.StartNew();
        var ledgerRevisions = revisions is { Count: <= 20000 }
            ? revisions.ToDictionary(row => row.Key, row => row.Value.AlterId, StringComparer.Ordinal)
            : new Dictionary<string, long>();
        var plan = await backend.FleetAsync(settings, new
            { action = "ledger_outstandings_plan", supports_bulk = true, supports_bill_tracking = true, supports_inactive = true,
              supports_non_bill_openings = true, supports_settled_opening_bills = true, ledger_revisions = ledgerRevisions,
              supports_non_bill_settlements = true, supports_cleared_bills = true, change_driven = true, after_plan = afterPlan }, ct);
        if (plan.GetProperty("company_guid").GetGuid() != company || plan.GetProperty("epoch").GetGuid() != epoch)
            throw new InvalidDataException("The outstanding plan belongs to a different Tally company or source generation.");
        var ledgers = plan.GetProperty("ledgers").EnumerateObject().ToArray();
        var bulk = plan.TryGetProperty("bulk", out var assignment) ? assignment.EnumerateObject().ToArray() : [];
        var inactive = plan.TryGetProperty("inactive", out var inactiveScope) ? inactiveScope.EnumerateObject().ToArray() : [];
        source.QualificationLog?.Info($"Outstanding plan ms={timing.ElapsedMilliseconds} targeted={ledgers.Length} bulk={bulk.Length} inactive={inactive.Length}");
        if (ledgers.Length == 0 && bulk.Length == 0 && inactive.Length == 0)
            return "";
        var from = plan.GetProperty("from").Deserialize<DateOnly>();
        var asOf = plan.GetProperty("as_of").Deserialize<DateOnly>();
        var attempted = 0;
        var published = 0;
        var observed = 0;
        TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
        var bulkStatus = "";
        if (bulk.Length != 0)
        {
            timing.Restart();
            var byName = bulk.GroupBy(ledger => ledger.Value.GetString()!, StringComparer.Ordinal)
                .Where(group => group.Count() == 1)
                .ToDictionary(group => group.Key, group => group.Single().Name, StringComparer.Ordinal);
            object[] reports = [];
            var tracking = new Dictionary<string, bool>();
            try
            {
                progress?.Report(new("Reading Bills Receivable and Bills Payable", 0, 1));
                var captured = await source.ReadBulkOutstandingBillsAsync(endpoint, name, company, byName, from, asOf, ct);
                reports = captured.Where(report => report.Rows.Count <= 1000).Select(WireReport).ToArray();
            }
            catch (UnsupportedLedgerOutstandingReportException)
            {
                // The next targeted read can proceed after a fully received unsupported export.
            }
            if (plan.TryGetProperty("bill_tracking", out var trackingScope))
            {
                try
                {
                    tracking = await source.ReadOutstandingBillTrackingAsync(endpoint, name, company,
                        trackingScope.EnumerateObject().ToDictionary(ledger => ledger.Name,
                            ledger => ledger.Value.GetString()!, StringComparer.Ordinal), ct);
                }
                catch (UnsupportedLedgerOutstandingReportException)
                {
                    // Missing flag observations leave tracking mode unknown.
                }
            }
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            var extractMs = timing.ElapsedMilliseconds;
            timing.Restart();
            var result = await SubmitAsync("bulk", reports, tracking);
            source.QualificationLog?.Info($"Outstanding bulk: extractionMs={extractMs} publicationRoundTripMs={timing.ElapsedMilliseconds} reports={reports.Length}");
            bulkStatus = $" Bulk named bills published for {result.GetProperty("ledgers").GetInt32():N0} ledgers.";
        }
        var verifiedInactive = new HashSet<string>(StringComparer.Ordinal);
        if (inactive.Length != 0)
        {
            timing.Restart();
            var observations = new Dictionary<string, object>(StringComparer.Ordinal);
            var books = await source.ObserveInitialFinancialBooksAsync(endpoint, name, company, ct);
            var fresh = new List<JsonProperty>();
            if (books.BooksFrom == from && books.CurrencyCode == plan.GetProperty("currency").GetString())
            {
                foreach (var ledger in inactive)
                {
                    var prior = ledger.Value.GetProperty("prior");
                    if (prior.ValueKind == JsonValueKind.Object && revisions is not null
                        && revisions.TryGetValue(ledger.Name, out var revision)
                        && revision.AlterId == prior.GetProperty("revision").GetInt64()
                        && !ledger.Value.TryGetProperty("opening_balance", out _)
                        && !ledger.Value.TryGetProperty("cleared_bill_ids", out _)
                        && !prior.TryGetProperty("opening_balance", out _)
                        && !prior.TryGetProperty("cleared_bills_sha256", out _))
                        observations.Add(ledger.Name, prior);
                    else
                        fresh.Add(ledger);
                }
                var batches = fresh.GroupBy(ledger => (Opening: ledger.Value.TryGetProperty("opening_bills", out _),
                        Cleared: ledger.Value.TryGetProperty("cleared_bill_ids", out _)))
                    .SelectMany(group => group.Chunk(group.Key.Opening || group.Key.Cleared ? 16 : 96)
                        .Select(batch => (Ledgers: batch, IncludeBills: group.Key.Opening, CheckCleared: group.Key.Cleared)));
                foreach (var batch in batches)
                {
                    ct.ThrowIfCancellationRequested();
                    if (await ShouldYieldAsync()) return bulkStatus + deferred;
                    progress?.Report(new("Checking inactive ledger openings", observations.Count, inactive.Length));
                    try
                    {
                        IReadOnlyDictionary<string, LedgerRevision> clearanceRevisions = new Dictionary<string, LedgerRevision>();
                        var cleared = batch.CheckCleared ? await source.ReadNativeOutstandingBatchAsync(endpoint, name, company,
                            batch.Ledgers.ToDictionary(ledger => ledger.Name, ledger => ledger.Value.GetProperty("name").GetString()!,
                                StringComparer.Ordinal), from, asOf, ct, seen => clearanceRevisions = seen,
                            batch.Ledgers.ToDictionary(ledger => ledger.Name, ledger => ledger.Value.GetProperty("cleared_bill_ids")
                                .Deserialize<string[]>()!, StringComparer.Ordinal)) : null;
                        var openings = await source.ReadLedgerTrialOpeningsAsync(endpoint, name, from, asOf,
                            batch.Ledgers.Select(ledger => ledger.Name).ToArray(), ct, stored: true, openingBills: true,
                            includeOpeningBillRows: batch.IncludeBills);
                        foreach (var ledger in batch.Ledgers)
                        {
                            var billWise = !ledger.Value.TryGetProperty("bill_wise", out var trackingMode) ||
                                trackingMode.GetBoolean();
                            var openingBalance = ledger.Value.TryGetProperty("opening_balance", out var plannedBalance)
                                ? plannedBalance.GetString() : null;
                            var settledBalance = !batch.IncludeBills && openingBalance is not null
                                ? decimal.Parse(openingBalance, CultureInfo.InvariantCulture) : (decimal?)null;
                            var settledBills = batch.IncludeBills ? ledger.Value.GetProperty("opening_bills").EnumerateArray()
                                .Select(bill => new XmlTallyDataSource.OpeningBill(bill.GetProperty("reference").GetString()!,
                                    bill.GetProperty("date").Deserialize<DateOnly>(),
                                    decimal.Parse(bill.GetProperty("amount").GetString()!, CultureInfo.InvariantCulture)))
                                .ToArray() : null;
                            if (!openings.TryGetValue(ledger.Name, out var opening)
                                || XmlTallyDataSource.InactiveBillOpening(opening, ledger.Value.GetProperty("name").GetString()!,
                                    ledger.Name, billWise, settledBills, settledBalance)
                                    is not { } current
                                || revisions?.GetValueOrDefault(ledger.Name) is { } expected && current != expected)
                                continue;
                            var witness = opening.ToString(SaveOptions.DisableFormatting);
                            var sha256 = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(witness))).ToLowerInvariant();
                            if (batch.CheckCleared)
                            {
                                if (cleared!.TryGetValue(ledger.Name, out var proof) && clearanceRevisions[ledger.Name] == current)
                                    observations[ledger.Name] = new { revision = current.AlterId, sha256,
                                        cleared_bills_sha256 = proof.ReportSha256 };
                            }
                            else
                                observations[ledger.Name] = openingBalance is null ? new { revision = current.AlterId, sha256 }
                                    : new { revision = current.AlterId, sha256, opening_balance = openingBalance };
                        }
                    }
                    catch (UnsupportedLedgerOutstandingReportException)
                    {
                        // An unsupported response supplies no opening proof for this batch.
                    }
                }
                var closing = await source.ObserveInitialFinancialBooksAsync(endpoint, name, company, ct);
                if (closing.BooksFrom != books.BooksFrom || closing.CurrencyCode != books.CurrencyCode)
                    observations.Clear();
            }
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            var extractMs = timing.ElapsedMilliseconds;
            timing.Restart();
            var result = await backend.FleetAsync(settings, new
            {
                action = "ledger_outstandings_submit", sync_id = plan.GetProperty("sync_id").GetGuid(),
                ledger = "inactive", reports = observations
            }, ct);
            verifiedInactive.UnionWith(result.GetProperty("verified").EnumerateArray().Select(key => key.GetString()!));
            source.QualificationLog?.Info($"Outstanding inactive: extractionMs={extractMs} publicationRoundTripMs={timing.ElapsedMilliseconds} verified={verifiedInactive.Count}");
            bulkStatus += $" Verified zero outstanding for {verifiedInactive.Count:N0} ledgers.";
        }
        var grouped = plan.TryGetProperty("batch_size", out var size);
        var batchSize = grouped ? size.GetInt32() : XmlTallyDataSource.NativeOutstandingLedgerBatchSize;
        if (batchSize is < 1 or > XmlTallyDataSource.MaxNativeOutstandingLedgerBatchSize)
            throw new InvalidDataException("The outstanding batch is outside the verified provider limit.");
        foreach (var batch in ledgers.Where(ledger => !verifiedInactive.Contains(ledger.Name)).Chunk(batchSize))
        {
            ct.ThrowIfCancellationRequested();
            // Prior reports are already committed. The next plan selects the remaining ledgers.
            if (await ShouldYieldAsync()) return bulkStatus + deferred;
            timing.Restart();
            Dictionary<string, LedgerOutstandingReport>? native = null;
            var checkedRevisions = new Dictionary<string, LedgerRevision>(StringComparer.Ordinal);
            try
            {
                native = await source.ReadNativeOutstandingBatchAsync(endpoint, name, company,
                    batch.ToDictionary(ledger => ledger.Name, ledger => ledger.Value.GetProperty("name").GetString()!),
                    from, asOf, ct, RememberRevisions);
            }
            catch (UnsupportedLedgerOutstandingReportException ex)
            {
                source.QualificationLog?.Info($"Grouped native Bills unavailable: {ex.Message}");
                if (batch.Length > XmlTallyDataSource.NativeOutstandingLedgerBatchSize)
                {
                    native = new(StringComparer.Ordinal);
                    var finished = false;
                    foreach (var part in batch.Chunk(XmlTallyDataSource.NativeOutstandingLedgerBatchSize))
                    {
                        if (await ShouldYieldAsync()) return bulkStatus + deferred;
                        try
                        {
                            var captured = await source.ReadNativeOutstandingBatchAsync(endpoint, name, company,
                                part.ToDictionary(ledger => ledger.Name, ledger => ledger.Value.GetProperty("name").GetString()!),
                                from, asOf, ct, RememberRevisions);
                            foreach (var report in captured) native.Add(report.Key, report.Value);
                            finished = true;
                        }
                        catch (UnsupportedLedgerOutstandingReportException) { }
                    }
                    if (!finished) native = null;
                }
            }
            var nativeMs = timing.ElapsedMilliseconds;
            var outcomes = new Dictionary<string, string>(StringComparer.Ordinal);
            var groupReports = new List<object>();
            var directReads = 0;
            var directMs = 0L;
            var yielded = false;
            foreach (var ledger in batch)
            {
                ct.ThrowIfCancellationRequested();
                if (await ShouldYieldAsync())
                {
                    yielded = true;
                    break;
                }
                var report = native?.GetValueOrDefault(ledger.Name);
                var expectedRevision = ledger.Value.TryGetProperty("revision", out var revision)
                    && revision.ValueKind == JsonValueKind.Number && revision.TryGetInt64(out var mark)
                    ? (long?)mark : null;
                var observedRevision = checkedRevisions.GetValueOrDefault(ledger.Name);
                if (expectedRevision is not null && observedRevision is not null && observedRevision.AlterId != expectedRevision)
                    throw new InvalidDataException("The ledger revision changed after the outstanding plan was verified.");
                var preferDirect = ledger.Value.TryGetProperty("prefer_ledger_report", out var direct) && direct.GetBoolean();
                var probeMissing = !ledger.Value.TryGetProperty("probe_missing", out var unresolved) || unresolved.GetBoolean();
                var outcome = "SKIPPED";
                if (native is null || preferDirect || report is null && probeMissing)
                {
                    timing.Restart();
                    directReads++;
                    try
                    {
                        var scoped = await source.ReadLedgerOutstandingsAsync(endpoint, name, company,
                            ledger.Value.GetProperty("name").GetString()!, ledger.Name, from, asOf, ct,
                            nativeBillFallback: native is null, observedRevision: observedRevision, expectedRevision: expectedRevision);
                        if (scoped.NamedBillsOnly && ledger.Value.TryGetProperty("retain_scoped", out var retainGross)
                            && retainGross.GetBoolean())
                            report = null;
                        else
                            report = scoped.NamedBillsOnly ? report ?? scoped : XmlTallyDataSource.WithNativeBillEvidence(scoped, report);
                        outcome = scoped.NamedBillsOnly ? "UNAVAILABLE" : "OBSERVED";
                    }
                    catch (UnsupportedLedgerOutstandingReportException ex)
                    {
                        source.QualificationLog?.Info($"Scoped outstanding report unavailable: {ex.Message}");
                        outcome = ex.UnsupportedFormat ? "UNSUPPORTED_FORMAT" : "UNAVAILABLE";
                        if (ledger.Value.TryGetProperty("retain_scoped", out var retain) && retain.GetBoolean())
                            report = null;
                    }
                    catch (InvalidOperationException ex) when (ex.InnerException is System.Xml.XmlException)
                    {
                        if (!grouped) await SubmitAsync(ledger.Name, []);
                        throw;
                    }
                    directMs += timing.ElapsedMilliseconds;
                }
                if (grouped)
                {
                    outcomes.Add(ledger.Name, outcome);
                    if (report is not null) groupReports.Add(WireReport(report));
                }
                else
                {
                    TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
                    var result = await SubmitAsync(ledger.Name, report is null ? [] : [WireReport(report)]);
                    if (result.GetProperty("published").GetBoolean())
                    {
                        published++;
                        observed++;
                    }
                }
                progress?.Report(new("Reading ledger outstandings", ++attempted, ledgers.Length));
            }
            if (outcomes.Count != 0)
            {
                TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
                timing.Restart();
                var result = await backend.FleetAsync(settings, new
                {
                    action = "ledger_outstandings_submit", sync_id = plan.GetProperty("sync_id").GetGuid(), ledger = "group",
                    reports = groupReports, attempts = outcomes,
                }, ct);
                var count = result.GetProperty("ledgers").GetInt32();
                var committed = result.GetProperty("published").GetInt32();
                observed += count;
                published += committed;
                source.QualificationLog?.Info($"Outstanding group: nativeMs={nativeMs} directMs={directMs} directReads={directReads} " +
                    $"publicationRoundTripMs={timing.ElapsedMilliseconds} attempted={outcomes.Count} observations={count} " +
                    $"committed={committed}");
            }
            if (yielded) return bulkStatus + deferred;

            void RememberRevisions(IReadOnlyDictionary<string, LedgerRevision> observedRevisions)
            {
                foreach (var (identity, revision) in observedRevisions) checkedRevisions.Add(identity, revision);
            }
        }
        var summary = bulkStatus + (attempted == 0 ? "" :
            $" Outstanding observed for {observed:N0} of {attempted:N0} targeted ledgers. {published:N0} updated.");
        if (attempted > 0 && remainingPages > 1 && continuationTime.Elapsed < TimeSpan.FromSeconds(20)
            && plan.TryGetProperty("more_outstanding", out var more) && more.GetBoolean()
            && !await InvoiceHasPriorityAsync(backend, settings, ct))
        {
            TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
            return summary + await PublishLedgerOutstandingsAsync(backend, settings, source, endpoint, name, company,
                epoch, runtime, ct, progress, revisions, plan.GetProperty("sync_id").GetGuid(), continuationTime, remainingPages - 1);
        }
        return summary;

        async Task<bool> ShouldYieldAsync()
        {
            if (lastPriorityCheck.Elapsed < TimeSpan.FromSeconds(5)) return false;
            lastPriorityCheck.Restart();
            return await InvoiceHasPriorityAsync(backend, settings, ct);
        }

        static object WireReport(LedgerOutstandingReport report) => new
        {
            report.LedgerGuid, report.AsOf, report.ReportSha256, report.NamedBillsOnly,
            Rows = report.Rows.Select(row => new
            {
                row.Reference, row.ReportedBillDate, Pending = row.Pending.ToString("F2", CultureInfo.InvariantCulture),
                row.DueDate, row.IsAdvance, row.NativeBillId
            }).ToArray()
        };

        Task<JsonElement> SubmitAsync(string ledger, object[] reports, Dictionary<string, bool>? billTracking = null) => backend.FleetAsync(settings, new
        {
            action = "ledger_outstandings_submit", sync_id = plan.GetProperty("sync_id").GetGuid(), ledger, reports,
            bill_tracking = billTracking
        }, ct);
    }

    internal static async Task<(JsonElement Plan, InitialFinancialPages? Pages, int DeferredCount)> CaptureConnectedPlanAsync(
        TallyBackendClient backend, ConnectionSettings settings, SqliteSettingsRepository? journal,
        XmlTallyDataSource source, string endpoint, string name, Guid company, Guid epoch, CustomerRefreshRuntime runtime,
        CancellationToken ct, IProgress<SyncProgress>? progress, MasterSourceWindow masters)
    {
        var timing = Stopwatch.StartNew();
        var work = await backend.FleetAsync(settings, new
        {
            action = "routine_finance_prepare", supports_allocation_backfill = true, supports_paged_delta = journal is not null
        }, ct);
        source.QualificationLog?.Info($"Financial preparation: roundTripMs={timing.ElapsedMilliseconds}.");
        var basis = work.GetProperty("basis").Deserialize<LiveFinancialBasis>()
            ?? throw new InvalidDataException("The committed financial checkpoint is unavailable.");
        if (basis.Company != company || basis.Epoch != epoch || work.GetProperty("company").GetString() != name
            || work.GetProperty("endpoint").GetString()?.TrimEnd('/') != endpoint.TrimEnd('/')
            || work.GetProperty("runtime").GetProperty("data_directory").GetString() != runtime.DataDirectory
            || work.GetProperty("runtime").GetProperty("provider_version").GetString() != runtime.ProviderVersion)
            throw new InvalidDataException("The financial checkpoint belongs to a different Tally company or runtime.");
        var pages = basis.InitialPaged || basis.DeltaPaged ? new InitialFinancialPages(journal ??
            throw new InvalidDataException("This connector cannot resume the financial capture."), settings) : null;
        var evidence = await LiveFinancialVerification.CaptureAsync(source, endpoint, name, runtime, basis, ct, progress, pages, masters);
        if (basis.DeltaPaged && pages?.VoucherCount == 0)
            pages = null;
        var voucherDigests = pages?.Vouchers().Select(page => MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(page))).ToArray();
        var ledgerDigests = pages?.Ledgers().Select(page => MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(page))).ToArray();
        object observation = pages is null ? evidence : JsonSerializer.SerializeToElement(new
        {
            evidence.Company, evidence.Epoch, evidence.Publication, evidence.ObservedAt, evidence.From, evidence.To,
            evidence.Currency, evidence.CensusSha256, evidence.VoucherCount, evidence.ReferenceSha256,
            VoucherBatches = voucherDigests!.Length, LedgerCount = pages.LedgerCount, LedgerBatches = ledgerDigests!.Length,
            VoucherDigests = voucherDigests,
            LedgerDigests = ledgerDigests,
            ProviderCalculatedLedgers = evidence.ProviderCalculatedLedgers,
            ChangedVoucherCount = basis.DeltaPaged ? pages.VoucherCount : (int?)null,
            FutureVouchers = basis.DeltaPaged && evidence.FutureVouchers.Count > 0 ? evidence.FutureVouchers : null
        }, new JsonSerializerOptions { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull });
        var payload = new
        {
            authority = work.GetProperty("authority").GetInt64(),
            connection = work.GetProperty("connection").GetInt64(),
            request = work.GetProperty("intent").GetProperty("request").GetInt64(),
            nonce = work.GetProperty("intent").GetProperty("nonce").GetString(),
            observation,
            voucher_types = basis.VoucherTypes
        };
        timing.Restart();
        var submitted = await backend.FleetAsync(settings,
            new { action = "routine_finance_submit", envelope = payload, finish_no_change = true, return_plan = true }, ct);
        source.QualificationLog?.Info($"Financial evidence admission: roundTripMs={timing.ElapsedMilliseconds}.");
        if (submitted.TryGetProperty("no_change", out var verified) && verified.GetBoolean())
            return (default, null, evidence.FutureVouchers.Count);
        if (submitted.TryGetProperty("plan", out var admitted))
            return (admitted, pages, evidence.FutureVouchers.Count);
        var result = await backend.FleetAsync(settings, new { action = "routine_finance_ready" }, ct);
        if (result.TryGetProperty("plan", out var plan)) return (plan, pages, evidence.FutureVouchers.Count);
        if (result.TryGetProperty("no_change", out var unchanged) && unchanged.GetBoolean())
            return (default, null, evidence.FutureVouchers.Count);
        throw new InvalidDataException("StockFlow could not accept the completed financial observation.");
    }


    internal static async Task<int> PublishAsync(TallyBackendClient backend, ConnectionSettings settings,
        XmlTallyDataSource source, string endpoint, string name, Guid company, CustomerRefreshRuntime runtime,
        MasterSourceWindow masters, JsonElement plan, CancellationToken ct, IProgress<SyncProgress>? progress,
        bool freshlyVerified = false, InitialFinancialPages? pages = null)
    {
        var start = plan.GetProperty("start");
        var batches = plan.GetProperty("batches").EnumerateArray().ToArray();
        var total = start.GetProperty("total_voucher_count").GetInt32();
        TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);
        await source.RequireExactCompanyAsync(endpoint, name, company, ct);
        if (!freshlyVerified)
            await ConfirmSignedPlanAsync();
        TallyRuntimeDirectory.Verify(new Uri(endpoint), runtime.DataDirectory, runtime.ProviderVersion);

        var startBody = start.EnumerateObject().ToDictionary(property => property.Name, property => (object)property.Value);
        startBody.Add("routine_finance", true);
        var id = start.GetProperty("sync_id").GetGuid();
        var transportTiming = Stopwatch.StartNew();
        await backend.SendCaptureAsync(settings, "/api/tally/sync/start/", startBody, ct, honorThrottle: pages is not null);
        if (pages is null)
            foreach (var batch in batches)
                await backend.SendCaptureAsync(settings, $"/api/tally/sync/{id:D}/vouchers/", batch, ct);
        else
        {
            var company_guid = start.GetProperty("financial_capture").GetProperty("company_guid").GetString();
            var envelope_sha256 = start.GetProperty("financial_capture").GetProperty("envelope_sha256").GetString();
            var voucherBatches = start.GetProperty("expected_voucher_batches").GetInt32();
            var batch_index = 0;
            foreach (var vouchers in pages.Vouchers())
            {
                await backend.SendCaptureAsync(settings, $"/api/tally/sync/{id:D}/vouchers/",
                    new { batch_index, company_guid, envelope_sha256, vouchers }, ct, honorThrottle: true);
                batch_index++;
                progress?.Report(new("Staging verified voucher pages", batch_index, voucherBatches));
            }
            var ledgerBatches = start.GetProperty("expected_batches").GetInt32();
            batch_index = 0;
            foreach (var rows in pages.Ledgers())
            {
                await backend.SendCaptureAsync(settings, $"/api/tally/sync/{id:D}/ledgers/",
                    new { batch_index, company_guid, envelope_sha256, rows }, ct, honorThrottle: true);
                batch_index++;
                progress?.Report(new("Staging verified ledger balances", batch_index, ledgerBatches));
            }
        }
        var stagingMs = transportTiming.ElapsedMilliseconds;
        var finalized = await backend.SendCaptureAsync(settings, $"/api/tally/sync/{id:D}/finalize/", new { }, ct,
            honorThrottle: pages is not null);
        var finalizeMs = transportTiming.ElapsedMilliseconds - stagingMs;
        if (finalized.GetProperty("status").GetString() != "COMPLETED")
            throw new InvalidDataException("The server did not confirm the financial publication.");
        pages?.Complete();
        source.QualificationLog?.Info($"Financial publication: stagingMs={stagingMs} finalizeMs={finalizeMs} "
            + $"voucherPages={start.GetProperty("expected_voucher_batches").GetInt32()} ledgerPages={start.GetProperty("expected_batches").GetInt32()}");
        progress?.Report(new("Verified financial changes published", total, total, Published: true));
        return total;

        async Task ConfirmSignedPlanAsync()
        {
            var ledgerNames = masters.Components["ledgers"].SourcePages.SelectMany(page => page.Records)
                .ToLookup(row => row.GetProperty("data").GetProperty("name").GetString()!.Trim(), StringComparer.OrdinalIgnoreCase);
            string ResolveLedger(string name)
            {
                var rows = ledgerNames[name.Trim()].Take(2).ToArray();
                if (rows.Length != 1)
                    throw new InvalidDataException("A financial posting ledger is absent or ambiguous in the current master census.");
                return MasterCaptureSync.RecordIdentity(rows[0].GetProperty("identity").GetString()!, company);
            }

            var checkedCount = 0;
            foreach (var batch in batches)
            {
                foreach (var row in batch.GetProperty("vouchers").EnumerateArray())
                {
                    var voucher = await source.ReadVoucherObjectAsync(endpoint, row.GetProperty("master_id").GetInt64(),
                        name, company.ToString("D"), ct, strictWhole: true);
                    VerifyVoucher(row, voucher, ResolveLedger);
                    progress?.Report(new("Verifying financial changes in Tally", ++checkedCount, total));
                }
            }
            var capture = start.GetProperty("financial_capture");
            var from = DateTime.ParseExact(capture.GetProperty("period_start").GetString()!, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            var to = DateTime.ParseExact(capture.GetProperty("period_end").GetString()!, "yyyy-MM-dd", CultureInfo.InvariantCulture);
            var types = plan.GetProperty("voucher_types").EnumerateArray().Select(type => type.GetString()!).ToArray();
            var census = await source.ReadTypedVoucherCensusAsync(endpoint, name, company, from, to, types, ct);
            if (CensusDigest(census.Values) != capture.GetProperty("envelope_sha256").GetString())
                throw new InvalidDataException("The current voucher census differs from the independent financial evidence.");
            await source.RequireExactCompanyAsync(endpoint, name, company, ct);
            if (checkedCount != total)
                throw new InvalidDataException("The independent verifier did not cover the complete admitted delta.");
        }
    }

    internal static string CensusDigest(IEnumerable<VoucherCensusRow> rows)
    {
        var values = rows.OrderBy(row => row.Key.Identity, StringComparer.Ordinal).Select(row => new object?[]
        {
            row.Key.Identity, row.MasterId, row.Key.Marker, row.Date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture),
            row.VoucherType, row.Cancelled ? "CANCELLED" : row.Optional ? "OPTIONAL" : "REGULAR"
        });
        return MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(values));
    }

    internal static void VerifyVoucher(JsonElement row, Voucher voucher, Func<string, string> resolveLedger,
        bool retainNonPosting = false)
    {
        var state = voucher.IsCancelled ? "CANCELLED" : voucher.IsOptional == true ? "OPTIONAL" : "REGULAR";
        var posted = state == "REGULAR" && !retainNonPosting;
        var party = string.IsNullOrWhiteSpace(voucher.PartyLedgerName) ? null : resolveLedger(voucher.PartyLedgerName);
        if (!string.Equals(row.GetProperty("voucher_guid").GetString(), voucher.ExternalId, StringComparison.OrdinalIgnoreCase)
            || row.GetProperty("alter_id").GetInt64() != voucher.AlterId
            || row.GetProperty("voucher_date").GetString() != voucher.Date.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)
            || row.GetProperty("voucher_type").GetString() != voucher.VoucherType
            || row.GetProperty("voucher_number").GetString() != voucher.VoucherNumber
            || row.GetProperty("reference_number").GetString() != voucher.ReferenceNumber
            || row.GetProperty("party_ledger_guid").GetString() != party
            || voucher.IsOptional is null || row.GetProperty("state").GetString() != state
            || row.GetProperty("accounting_effect").GetString() != (posted ? "POSTED" : "NON_ACCOUNTING"))
            throw new InvalidDataException("A voucher changed since the independent financial verification.");

        var expected = row.GetProperty("postings").EnumerateArray().ToArray();
        if (!posted)
        {
            if (expected.Length != 0)
                throw new InvalidDataException("A non-posting voucher has published accounting legs.");
            return;
        }
        var actual = voucher.LedgerEntries.Select(entry => (Ledger: resolveLedger(entry.LedgerName),
            Amount: entry.Amount, Direction: (bool?)entry.IsDeemedPositive));
        var verified = expected.Select(post => (Ledger: post.GetProperty("ledger_guid").GetString()!,
            Amount: FinancialAmount.Parse(post.GetProperty("amount").GetString()).Value,
            Direction: post.GetProperty("is_deemed_positive").ValueKind == JsonValueKind.Null
                ? (bool?)null : post.GetProperty("is_deemed_positive").GetBoolean()));
        if (!actual.OrderBy(entry => entry).SequenceEqual(verified.OrderBy(entry => entry)))
            throw new InvalidDataException("Posted ledger entries changed since the independent financial verification.");
    }
}

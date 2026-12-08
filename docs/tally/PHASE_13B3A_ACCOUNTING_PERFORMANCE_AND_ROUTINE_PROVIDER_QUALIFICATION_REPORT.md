# Phase 13B.3A — Accounting performance and routine provider qualification

6 December 2026 · **Production NO-GO**

The optimization applies to the existing accounting publication and reporting paths. Actual-company customer, balance and posted-movement publications were outside this test. All publication and contention rehearsals used disposable PostgreSQL. One separately approved installed read-only comparison used the restored synthetic company. [Starting evidence](PHASE_13B2_CONTROLLED_NATIVE_INCREMENTAL_LIFECYCLE_REPORT.md#phase-13b2d-disposable-capacity)

## Publication profile and corrections

The Phase 13B.2D full refresh of 100,000 existing vouchers took 160.41 seconds, executed 100,275 SQL statements and took 160.11 seconds from the first finalizer lock acquisition to the response. An observed Django process peak reached at least 3.96 GB. Before editing the publisher, a 2,000-voucher repeat measured 2,079 finalization statements. Exactly 2,000 were individual `UPDATE` statements for current voucher projections. The publisher was saving each existing projection separately after validation. [Voucher publication](../../backend/apps/tally/voucher_history.py)

The incremental publisher now groups existing projections by the header fields that changed. Rows with unchanged headers only advance publication and observation metadata in bounded updates. Changed headers, new vouchers and retained-version links use bounded database operations. A shared observation timestamp preserves the projection's freshness metadata. Existing archive, source identity, same-revision conflict, held evidence, posting and allocation checks still run. Database constraints and triggers apply to every write. The checkpoint and every visible version change commit together in the existing finalizer transaction.

Full refresh now reads narrow fields for prior voucher identity and revision checks. The new full input supplies the effective allocation graph after prior coverage is verified. Staged vouchers and bills omit redundant related-object materialization. Bill identity comparison reads only the required ledger, customer and currency fields. Iterators and bounded `bulk_update` calls limit query-result caches and temporary Django update expressions. The first profiled attempt exposed one implicit read per bill through a deferred relation field. Adding the snapshot key to the streamed projection removed those reads. The changes use the existing schema and indexes. [Checkpoint and coverage](../../backend/apps/tally/accounting_incremental.py)

The matched 2,000-voucher refresh fell from 2,079 to 83 SQL statements and from 2,000 to four projection writes. Both runs issued two bill reads. Finalization took 1.98 seconds before and 1.49 seconds after. The initial all-column batch experiment was slower. The unchanged-header update and deferred-field correction produced the result above.

## Reporting profile and changes

The prior two large report comparisons took 36.76 and 28.34 seconds with 16 statements each. The report built current voucher observations before excluding out-of-period rows and unpacked older bill snapshots before discarding repeated bill identities. PostgreSQL now chooses the latest authorized bill row per customer and bill identity before materializing the evidence. It chooses the authorized voucher winner before the SQL period predicate. This preserves the rule that a newer voucher moved to another period suppresses its older version. A scope containing held versions retains cross-period suppression and the authoritative protection checks. Reports stream projected rows and keep the same independent balance amounts, provenance and authorization. [Financial reporting](../../backend/apps/tally/financial_reporting.py)

The 2,000-voucher PostgreSQL `EXPLAIN (ANALYZE, BUFFERS)` captured the winning-bill query returning 2,000 rows in 50.42 ms. The selected prior-period voucher query returned 286 rows in 73.15 ms after the winner and date filters. Report query count remained 16. Exact generated sales and independent receivables matched across both small runs. Small-case end-to-end report times varied from 0.37–0.42 seconds before to 0.42–0.50 seconds after. The test machine was serving other verification work during the latter run.

## Matched 100,000-voucher benchmark

All eight waves passed in disposable PostgreSQL with 100,000 vouchers, 350,000 postings and 150,000 allocations. The before and after runs used the same generator, input shapes, accounting assertions and prior and current date windows. The test compared the final identity, revision and fingerprint of every current voucher and verified the independent financial results. [Benchmark fixture](../../backend/apps/tally/test_accounting_incremental.py#L617) · [Phase 13B.2D baseline](PHASE_13B2_CONTROLLED_NATIVE_INCREMENTAL_LIFECYCLE_REPORT.md#phase-13b2d-disposable-capacity)

| Wave | Staging before | Staging after | Finalization before | Finalization after | Final lock-to-response before → after | After process peak so far |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Initial full | 199.12 s / 9,942 SQL | 251.97 s / 9,942 SQL | 72.49 s / 474 SQL | 64.15 s / 474 SQL | 72.09 → 63.59 s | 1.50 GB |
| No native changes | 0.92 s / 82 SQL | 1.26 s / 82 SQL | 0.51 s / 65 SQL | 0.50 s / 65 SQL | 0.10 → 0.10 s | 1.50 GB |
| Native 1% | 2.02 s / 138 SQL | 2.27 s / 138 SQL | 15.62 s / 1,077 SQL | 20.48 s / 79 SQL | 15.23 → 19.94 s | 1.82 GB |
| Native 5% | 9.39 s / 522 SQL | 12.86 s / 522 SQL | 21.89 s / 5,085 SQL | 24.86 s / 95 SQL | 21.49 → 24.37 s | 1.87 GB |
| Native 10% | 36.87 s / 1,002 SQL | 17.50 s / 1,002 SQL | 57.31 s / 10,095 SQL | 26.29 s / 115 SQL | 56.39 → 25.93 s | 1.93 GB |
| Fingerprint, no change | 0.91 s / 82 SQL | 0.80 s / 82 SQL | 9.39 s / 66 SQL | 7.53 s / 66 SQL | 9.00 → 7.19 s | 1.93 GB |
| Fingerprint, 1% | 1.40 s / 138 SQL | 1.81 s / 138 SQL | 12.86 s / 1,077 SQL | 14.97 s / 79 SQL | 12.59 → 14.65 s | 1.93 GB |
| Existing-identity full refresh | 144.72 s / 9,942 SQL | 151.30 s / 9,942 SQL | 160.41 s / 100,275 SQL | 50.41 s / 475 SQL | 160.11 → 50.13 s | 1.93 GB |

The refresh used 200 projection updates for 100,000 current vouchers. The measured Brand lock acquisition totals were 1.079 ms before and 0.712 ms after. The new lock-return-to-commit interval was 50.12 seconds for the main transaction. At measurement end the database occupied 947,197,631 bytes and retained 217,000 immutable voucher versions. The database size and version count matched the baseline. The prior observed Django working set reached at least 3.96 GB. The new Windows process peak through both financial comparisons was 1.93 GB, including the in-process test fixtures. The timed PostgreSQL regressions separately verified interruption, rollback, exact replay and unchanged committed evidence on rejection.

The benchmark submits generated payloads to Django in-process. Its staging times include those requests. Its no-change staging plus finalization was approximately 1.75 seconds. Both fingerprint passes traversed approximately 11.11 MB of retained fingerprints and still represented a complete source scan. Provider reads, standalone connector processing and memory, and network transfer require measurement in the installed capacity test. The replay used the same workload shapes on the same workstation and overlapped other disposable verification. Treat the elapsed times as observed samples. Some small-change and staging samples were slower despite the lower finalizer query counts.

| Accounting window | Report before → after | Currency | Verified sales | Independent receivables | Independent credit | Pending bills |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| 30 September 2025 | 36.76 → 26.02 s | INR | 1,190,500.00 | 8,333,200.00 | 0.00 | 8,333,200.00 |
| 30 September 2025 | Same report | USD | 238,100.00 | 1,666,800.00 | 0.00 | 1,666,800.00 |
| 1–31 October 2026 | 28.34 → 31.14 s | INR | 7,142,700.00 | 8,333,200.00 | 0.00 | 8,333,200.00 |
| 1–31 October 2026 | Same report | USD | 1,428,700.00 | 1,666,800.00 | 0.00 | 1,666,800.00 |

Both reports used 16 SQL statements and returned exactly the same currency results as the independent reference and the prior benchmark. The larger selected reporting window still took 31.14 seconds. Installed financial report latency and sustained progress at representative capacity remain open.

## Commercial and lifecycle evidence

The previous 397 ms dispatch lock observation used a benchmark helper that acquired an exclusive Brand lock before it ran publication. That observation measured the imposed lock. The replacement holds the real PostgreSQL transaction after native master finalization has staged all changes. A valid dispatch returned HTTP 200 and committed in a separate database session while the publication was idle in transaction. In the first corrected sample, dispatch took 446 ms and acquired its Brand locks in 5.5 ms. The related automatic accounting approval remained held while the company connection was locked. This preserves the existing `accounting_evidence_busy` policy and allows physical dispatch to commit. The compound regression separately checks approval once the evidence locks release. [Transaction barrier](../../backend/apps/tally/contention_rehearsal.py) · [Dispatch overlap fixture](../../backend/apps/tally/test_compound_lifecycle.py)

The earlier four-reader sample measured end-to-end requests of 1.89 and 2.74 seconds for administrator and agent order creation and 4.02 and 5.72 seconds for partial and final dispatch. Those aggregate request timings cannot identify which database lock or application step consumed the time. The held-transaction cases identify specific PostgreSQL dependencies. The sustained workload measures lock acquisition separately from total request time. [Earlier compound workload](PHASE_13B2_CONTROLLED_NATIVE_INCREMENTAL_LIFECYCLE_REPORT.md#phase-13b2d-disposable-capacity)

All 23 focused PostgreSQL regression tests passed. Separate sessions committed agent and administrator orders, stock reservations, order edits, inventory updates and valid dispatch while the unrelated holder remained idle in transaction. Packing committed in 164 ms during full master publication and 157 ms during a rolled-back native master publication. The tests rejected the expected last-stock, customer reassignment and stale-workspace conflicts. The native master barrier reproduced physical dispatch in 456 ms and automatic approval succeeded when retried after release. The suites also exercised separate-process authorization, rollback, retained history, exact replay, restore fencing and recovery of committed publication events. [Commercial and lifecycle fixtures](../../backend/apps/tally/test_compound_lifecycle.py) · [Financial report regressions](../../backend/apps/tally/test_financial_reporting.py)

The first steady run finished the workflow and drained with zero open transactions. It failed the scratch lock bound by 0.71 seconds. PostgreSQL identified the blocker as another successful same-Brand order creation. The holder owned the exclusive orders-lane advisory lock while another order waited. The run overlapped the large benchmark and loaded the batched publisher before the final unchanged-header optimization. [Orders-lane lock](../../backend/apps/business/datasets.py#L160) · [Steady-run acceptance checks](../../backend/apps/tally/contention_rehearsal.py#L199)

| Sustained measurement | First 20-reader steady | Final 20-reader steady | 20-reader burst |
| --- | ---: | ---: | ---: |
| Result and measured duration | Lock limit exceeded / 747.56 s | Pass / 649.48 s | Pass / 280.86 s |
| Successful commercial mutations | 14 | 14 | 14 |
| Commercial request median / p95 / max | 5.74 / 31.49 / 31.49 s | 6.15 / 35.83 / 35.83 s | 1.67 / 12.20 / 12.20 s |
| Commercial lock acquisition median / p95 / max | 0.18 / 2.25 / 25.71 s | 0.13 / 1.67 / 9.62 s | 0.04 / 0.90 / 4.66 s |
| Successful financial reads / p95 | 3,904 / 6.17 s | 4,316 / 4.40 s | 1,764 / 3.87 s |
| Successful publication finalizers / p95 | 9 / 7.97 s | 9 / 5.60 s | 9 / 4.49 s |
| Rejected requests by HTTP status | 400 × 3, 403 × 1, 409 × 4 | 400 × 3, 403 × 1, 409 × 4 | 400 × 3, 403 × 1, 409 × 4 |
| Open database transactions after drain | 0 | 0 | 0 |

The final steady run used the optimized code after the scale and burst rehearsals finished. The reader workers used independent PostgreSQL sessions in one Django test process. The burst retained four continuous readers and cycled the other 16. Both passing runs recovered exact INR 680.00 outstanding after the injected publication failure. The steady trace sampled up to 24 sessions and PostgreSQL recorded zero additional deadlocks. The longest dispatch still took 35.83 seconds, including 0.76 seconds of measured Brand and advisory lock acquisition. The separate-process authorization case covers an additional worker process. Representative installed topology and end-to-end commercial latency remain release gates.

The raw run logs and PostgreSQL traces are in the private local `StockFlow\phase13b2\synthetic` evidence directory. The final scale, steady and burst evidence use the `phase13b3a-release-capacity`, `phase13b3a-steady-verified` and `phase13b3a-burst` prefixes.

## Installed provider qualification

The operator approved one April–May 2026 report comparison on the verified `StockFlow Native Incremental 13B2` rewind copy. Windows file handles, provider identity, source evidence and health matched before sending report requests. The read-only connector used a single admitted window in the isolated synthetic fleet. It returned to `DRAINED` with no blockers. The disposable cursor 18 and sync run count remained unchanged. The Tally source still independently reported the restored voucher markers 10, 12, 15 and 17.

| Installed report | Wire bytes | Request time | Evidence |
| --- | ---: | ---: | --- |
| Statistics, April–May | 7,752 | 96 ms | Sales count 3, including one cancelled. Receipt count 1. Contra count 0. |
| Day Book, April control | 241,470 | 71 ms | Exact saved identities, revisions, dates, type and status. |
| Day Book, May control | 111,038 | 39 ms | Exact saved identity and revision for the May sale. |

Statistics supplies an independent count by voucher type and a separate cancellation annotation for this bounded test. The XML supplies no voucher GUIDs, MasterIDs or AlterIDs. It can detect some count mismatches. It cannot distinguish an omitted record from an unexpected replacement with the same count. The Day Books corroborate the exact tested dates. An automatic all-date identity census, stable independent upper anchor, same-directory restore generation signal and retirement feed remain unqualified. Tally documents separate Edit Log controls and restricts the export of transaction and master Edit Log evidence. Routine operation remains held for the affected profiles. A future supported independent report or extension needs positive all-date and concurrent-change controls before enablement. [Statistics report](https://help.tallysolutions.com/statistics-report-tally/) · [Day Book](https://help.tallysolutions.com/tally/day-book-tally/) · [Edit Log](https://help.tallysolutions.com/edit-log-in-tallyprime-faq/)

## Outstanding, stock and operator actions

Official gross receivables, credits, unallocated advances and on-account balances still require complete customer coverage and verified zero or omission semantics. The saved subgroup references omit customers and differ in gross amounts. Independent bill origination and settlement history are also required. The retained net ledger closing remains a separate observation. The 14 June 2023 stock State Cess amount and the Default Tax Unit role and actual-company revision evidence remain unqualified. The installed synthetic report comparison did not exercise those actual-company components. [Phase 13B.1 evidence](PHASE_13B1_ACTUAL_TALLY_READONLY_SYNCHRONIZATION_REPORT.md#official-customer-outstanding-qualification)

The local references still contain the previously checked subgroup Bill-wise XML. The separately named Ledger-wise XML remains absent. Tally documents Pending Bills Receivables and Payables summaries under **Pending Documents** and a Ledger Outstandings drill-down that includes on-account entries. The summaries expose party-level net amounts. Use them as candidate corroboration in a separately authorized bounded read, starting with the three known on-account credits and the two zero-net customers with pending bills. Complete gross qualification still needs both signed sides and coverage of omitted customers. [Tally Pending Bills summaries](https://help.tallysolutions.com/tally-prime/analysis-verification/outstandings-tally/) · [Tally receivables report](https://help.tallysolutions.com/tally-prime/accounting-financial-reports/manage-receivables-outstanding-tally/)

Tally documents that stock-item GST history follows effective dates and can depend on the configuration source. The recorded State Cess valuation type supplies a rate basis. Evidence for the effective numeric value and the default tax unit's classification must come from the exact company and installed report or collection. [Tally stock-item GST history](https://help.tallysolutions.com/set-up-stock-items-for-gst/) · [Tally GST classifications](https://help.tallysolutions.com/tally-prime/gst-master-setup/india-gst-create-use-and-update-gst-classifications-tally/)

No further action is needed for the completed synthetic report comparison. A future installed acceptance run needs an explicitly approved isolated company, exact runtime identity and an operator recording report-navigation latency at idle and during representative full and incremental extraction. Record the timing separately from the request times above. A planned restore requires a drained fleet and a separately approved exact rebaseline. A targeted actual-company outstanding or GST evidence run requires its own scope authorization. Routine synchronization should use machine-readable evidence under an approved provider contract.

## Release gates

- Qualify automated independent identity and terminal coverage, an upper anchor, safe handling of retirement and restore continuity on the supported installed profile. Keep native activation held until those dependencies pass. A complete-census fingerprint fallback needs its own qualified coverage.
- Measure installed provider responsiveness and end-to-end processing on the scale workload. Include standalone connector memory, transport, interruption recovery, fleet drain and commercial operations during installed full and incremental publication. Retain provider serialization, bounded pacing, the 30-second deadline and the 8 MiB ceiling.
- Qualify official outstanding, complete settlement history and the held stock tax evidence under their existing approval gates. Repeat the integration and lifecycle regression on the intended release topology before production acceptance.

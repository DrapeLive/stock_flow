# Phase 10C complete scheduler and performance verification

Verification date is 1 December 2026. All measurements use disposable synthetic data. Actual Tally operations, historical attribution or migration, production company switching and deployment remain **NO-GO**. The Phase 11 diagnostic gap analysis is planning material for separate authorization. [Machine-readable measurements](examples/PHASE_10C_SYNTHETIC_SCHEDULER_AND_PERFORMANCE.json) · [Phase 11 plan](PHASE_11_ADMIN_DIAGNOSTICS_AND_NOTIFICATION_GAP_ANALYSIS.md)

## Independent Phase 10A and 10B audit

| Requirement | Classification and observed evidence |
| --- | --- |
| Effective revision-scoped policy and independent invoice/ledger polling | **Verified.** Backend schedule state is connection and workspace-generation scoped. Work disabled by an interval or capability remains gated. Connector clock tests exercise independent due, offline wake-up backoff, recovery and interval changes. Later workspace changes invalidate held attempt authority. |
| Combined master cadence and manual/scheduled coordination | **Verified.** Simultaneous claimants share the request, and repeated Sync Now returns the same queued request. Current requesting administrator and workspace must still qualify. The Windows loop stays single-flight while the master callback blocks. Separate read-only capability gates remain in force. |
| Managed master leases and extraction checkpoint | **Verified.** Publication requires the original current lease and owner. Races reject foreign publication and report. A lost claim response is recoverable only when durable server evidence confirms extraction was unstarted. Once started, expiry and elapsed time cannot establish terminal completion. |
| Invitation, installation authority and census | **Verified.** Two independent sessions redeem the same invitation with one HTTP 201 and one 403. Duplicate local journal identity gives 409. A copied registration bearer without installation authority gets 403. An intentionally discarded enrollment response leaves the original census entry held. Empty census, outstanding invitation and legacy unknown claims block positive drain. Physical machine identity requires independent evidence. |
| Window ownership and local worker lock | **Verified.** Concurrent pause/admission has a single ordering, and peers cannot report or close the original window. Local SQLite companion-file locking excludes a second worker while the first owns the operation. The Windows/Django loopback fixture runs actual enrollment, open, close and pause acknowledgment, using a no-Tally provider callback and an actual protected Windows journal. |
| Server pause and positive acknowledgment | **Verified.** Pause blocks new invitations and eligible master, invoice, ledger, identity and financial admissions. It preserves already admitted work for allowed recovery. Unreachable members and stale/conflicting acknowledgments block progress. Acknowledging the exact pause requires the original authority and bounded journal evidence. Uncertain or unavailable completion remains held. |
| Lost publication acknowledgment | **Verified with optimization.** Only a positively published run bound to the original window can be recovered. A peer's acknowledgment leaves that window open. Fused recovery and acknowledgment roll back together on a failed audit write. Exact replay keeps the same evidence and one recovery audit. |
| Pending ledger or invoice reports and unknown possible sends | **Ledger scheduling defect corrected.** The managed active cycle tries original durable ledger report recovery before a fallible identity request or due-work polling. The isolated Optional invoice worker already recovers its protected report before new claims, as verified by the existing synthetic bridge. The desktop leaves that synthetic-only path gated. The fleet barrier permits original authorized reports during pause, blocks new attempts, and preserves uncertainty after credential change. |
| Credential replacement | **Verified.** Replacement requires the scoped pause and switching-specific evidence. A revoked credential loses authority, the fresh credential needs independent enrollment, and credential loss supplies no proof that provider activity ceased. Boolean protocol version input is rejected. |
| Retirement, cancel/resume and same-company restoration | **Verified.** A different pause or changed evidence invalidates the old retirement grant. Resume is scoped and rollback-safe. Restoration retains the commercial dataset and original evidence while creating a fresh technical connection. The generation fence applies to uploads, claims, reports and replays. |
| Real fleet adoption and incremental operation | **Requires installed-provider evidence.** Synthetic initialization is explicit and disposable-only. The legacy census is not inferred. Independently inventory installations, verify supported connector and provider releases, control credential distribution, isolate unmanaged access, settle outstanding original attempts, and establish provider-operation completion. DPAPI and software enrollment provide no physical-machine attestation against hostile clones. |

Audit anchors include runtime implementation and disposable assertions. [Scheduling](../../backend/apps/tally/scheduling.py) · [Fleet and scoped recovery](../../backend/apps/tally/fleet.py) · [Brand transaction](../../backend/apps/tally/operating_scope.py) · [Retirement](../../backend/apps/tally/company_lifecycle.py) · [Phase 10A regressions](../../backend/apps/tally/test_scheduling.py) · [Phase 10B regressions](../../backend/apps/tally/test_fleet.py) · [Independent boundary and HTTP tests](../../backend/apps/tally/test_scheduler_verification.py)

## Changes and reuse

1. **Combined master capture.** Reuse the positively verified stock-group response already consumed by the XML stock-item parser for HSN evidence. The combined master upload receives the same complete group component. The first group and independent master operations keep their company checks and existing parser, response limits, deadlines, completeness, fallback and circuit behavior.
2. **Paused fleet tick.** The Windows worker recovers its original reports and reads the protected journal once. One authorized acknowledgment can also recover the original published window under the existing Brand transaction. The standalone status and recovery actions remain available. The same current census, pause, credential, workspace, original window and publication evidence govern either path. There is no cached drain decision.
3. **Scheduler order.** The existing non-overlapping desktop timer delegates cycle order to its existing cadence class. The cycle first offers durable ledger report recovery, then attempts identity, checks each due accounting poll and handles eligible refresh work. The isolated invoice recovery path and its protected-report gates remain in use by the existing invoice rehearsal. An uncertain original attempt stays held.

These changes reuse the existing capture parser, upload size, timer, schedule policy, worker, lease, provider windows, audit, Brand lock and journal. The changes introduce no scheduler, database, aggregation cache, TDL fields or dependency. Production accounting flags and incremental capability are unchanged. [XML provider](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [Combined master worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs) · [Fleet worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/FleetWorker.cs) · [Desktop schedule](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/ConnectorPollSchedule.cs)

## Measurement method

The local Windows host has an Intel Core i5-1235U, 10 cores, 12 logical processors and 16,890,978,304 bytes of physical memory. PostgreSQL 18.6 ran on loopback with disposable database aliases. DRF requests exercise authentication, rendering, validation, database and transaction logic in-process. SQL executions are counted with a connection execution wrapper, excluding implicit transaction commands. The wrapper measures elapsed lock acquisition time and estimates the request phase from the first lock return through the response. The forced overlap records the holder through commit and timing of the contender's distinct transaction. Independent sessions start from event or barrier signals. The archived request is for 25 bills from a verified retired generation after synthetic retirement.

Windows uses the actual XML parser, a canned transport, serialized stock DTOs and a mock upload sink. No provider network time is inserted. Sampled working set is process memory at the sample point. Allocated bytes are the process-wide managed allocation delta and include framework and mock work. Report medians and observed maxima for three or seven samples. Use nearest-rank p95 for the one 20-reader wave as a descriptive local tail. PostgreSQL and Windows shared the host with other fixture work. Timings are indicative and the exact request/statement counts provide the most repeatable comparisons.

The cohort sizes are 100/300/750 customers and bills, 100/500/1,000 vouchers, 100/500/1,000 extracted ledgers and 500/2,500/5,000 stock masters. Fleet counts are 1/3/10. Financial reader counts are 1/5/20. The smaller financial and stock upper bounds keep repeat staging, publication, lock overlap and verification on a single local runner. Larger suggested cohorts and installed-provider timing remain pending.

## Combined extraction and upload

| Ledgers / stock | XML requests baseline → optimized | Median extract ms | Median local pipeline ms | XML response bytes | Serialized stock upload bytes | Median managed allocations MiB |
| --- | --- | --- | --- | --- | --- | --- |
| 100 / 500 | 17 → 15 | 27.91 → 17.50 | 34.22 → 21.64 | 60,677 → 60,527 | 254,461 | 12.87 → 12.74 |
| 500 / 2,500 | 17 → 15 | 90.07 → 59.14 | 115.19 → 79.92 | 303,679 → 303,529 | 1,281,970 | 58.75 → 58.62 |
| 1,000 / 5,000 | 17 → 15 | 123.89 → 103.02 | 168.39 → 142.02 | 608,679 → 608,529 | 2,569,475 | 115.99 → 115.61 |

Company identity requests fell from eight to seven and stock-group exports from two to one. Group, ledger, stock item, unit, voucher type, TaxUnit and voucher probes each remained one. Request XML fell from 16,247 to 14,368 bytes. The largest cohort used 10 stock uploads and median working set increased from 97.85 to 103.82 MiB. The workload showed a repeatable request reduction and lower median local processing time in this run. It supplies no basis for a peak memory or installed Tally latency guarantee.

| Ledger rows per batch, 500 total | Uploads | First request bytes | SQL executions across uploads | Staging rows/s | Finalize ms / SQL |
| --- | --- | --- | --- | --- | --- |
| 100 | 5 | 20,621 | 5,625 | 68.04 | 11,439.145 / 5,050 |
| 250 | 2 | 51,671 | 4,050 | 91.24 | 6,809.517 / 4,550 |
| 500 | 1 | 103,421 | 4,025 | 76.64 | 9,824.094 / 4,550 |

Staging timing includes HTTP processing, serializers and database work. Rows/s excludes finalization. Each size was a single real publication with 500 received ledgers. Exact batch replay returned 200 and conflicting replay returned 409. The existing tests cover digest and batch identity, missing batches, incomplete component rejection, atomic publication, stable voucher identity and previous verified source preservation. Retain 500 because the small comparison supplied no reproducible case for changing the limit. The provider work stays outside the backend transaction. [Benchmark source](../../backend/apps/tally/test_scheduler_performance.py) · [Staging and finalize service](../../backend/apps/tally/services.py)

## Fleet overhead and scheduler responsiveness

| Enrolled installations | Idle paused requests / SQL per tick | Median tick ms | Max tick ms | Fleet JSON bytes baseline → optimized | Management audit rows / bytes |
| --- | --- | --- | --- | --- | --- |
| 1 | 2 / 36 → 1 / 18 | 107.629 → 67.713 | 123.800 → 74.501 | 1,134 → 1,134 | 12 / 3,970 |
| 3 | 2 / 36 → 1 / 18 | 143.161 → 64.754 | 161.961 → 71.094 | 1,713 → 1,712 | 28 / 9,650 |
| 10 | 2 / 36 → 1 / 18 | 139.892 → 73.096 | 170.294 → 82.948 | 3,047 → 3,029 | 61 / 21,162 |

The tick samples use already acknowledged state. The first acknowledgment remains a persisted transition and used 20 SQL executions. Opens and closes used 14 each. Open responses were 49 bytes, and close responses grew from 312 to 1,266 bytes with the census. At 10 installations initial administrative pause returned 2,421 bytes in 17 SQL executions. A pause status/replay still builds blockers from current evidence. Window, journal and digest changes remain individually accountable. Digest validation and historical fleet access were tested as lifecycle gates. Audit byte sizes include enrollment and activity before the sampled ticks.

The controlled Windows cycle applied 30 seconds of synthetic master delay. The awaiting cycle remained occupied, and the desktop retains its single-flight guard. The first eligible cycle offered both due accounting polls in order. A recovered attempt returned before identity could be attempted, the injected identity failure left later work untouched, and connectivity recovery returned the cycle to eligible work. Manual deduplication, backoff/exhaustion, due and disabled operation cases and pause were exercised separately against backend policy and desktop clocks. The cycle fixture consumed 6.19 ms of local test wall time with mocked callbacks. That time measures coordination and wake-up mechanics, with no configured cadence interval or provider delay included. The two sequential accounting polls can both be delayed by an already admitted long master call.

## Financial reports, Brand lock and retained evidence

| Customers / bills / vouchers | Median read ms, 5 samples | Read SQL | Response bytes | Financial publication ms / SQL |
| --- | --- | --- | --- | --- |
| 100 / 100 / 100 | 321.121 | 16 | 4,028 | 1,213.504 / 740 |
| 300 / 300 / 500 | 861.051 | 16 | 4,028 | 4,756.056 / 3,242 |
| 750 / 750 / 1,000 | 1,150.105 | 16 | 4,031 | 9,927.835 / 7,042 |

At 1, 5 and 20 independent concurrent readers, request medians were 1,217.19 ms, 3,630.84 ms and 14,456.26 ms, with median Brand acquisition times of 0.65 ms, 2,396.86 ms and 11,284.77 ms. At 20 readers p95 was 39,620.451 ms and max was 42,792.770 ms. The forced report/draft-transaction pairing measured 1,187.366 ms from the report's lock acquisition through commit, 1,153.773 ms for the competing lock query and 1,227.729 ms for the whole draft transaction. Archive read returned 25/750 bills in 115.743 ms, 11 SQL executions and 10,651 bytes. The Phase 9D query count used a different measurement boundary.

At 1,600 retained voucher versions, `EXPLAIN ANALYZE BUFFERS` measured 148.917 ms planning and 924.083 ms execution for the published version selector with customer scoping. It used existing customer, connection, sync run and snapshot indexes alongside joins, a customer scan, sort and uniqueness. The selector plan and the 20-reader wait show separate local costs. Phase 10C retains the Brand transaction because current customer scope, membership revocation, workspace and publication consistency depend on it. It retains the schema because the sampled plan supplies no validated targeted index change and the concurrency regression exposes material lock wait.

Supplemental disposable cases held the same Brand transaction for a dashboard or archived read and timed a separate session. Each row represents one fixture pairing. The production readiness analysis uses its own repeatable-read, read-only transaction. Those two readiness samples completed while the Brand lock was held without a Brand row lock acquisition. Signed retirement still uses its locked validation.

| Contender | Report request ms | Holder through commit ms | Contender ms | Contender Brand acquisition ms / SQL |
| --- | --- | --- | --- | --- |
| Order creation | 425.247 | 496.102 | 596.370 | 439.680 / 21 |
| Packing | 333.311 | 402.452 | 501.145 | 349.692 / 21 |
| Dispatch | 364.264 | 432.920 | 919.794 | 381.074 / 106 |
| Master publication | 497.028 | 571.518 | 807.026 | 514.105 / 59 |
| Financial publication | 301.560 | 496.484 | 635.336 | 316.817 / 34 |
| Fleet status | 385.554 | 585.192 | 679.082 | 387.931 / 18 |
| Fleet acknowledgment | 375.738 | 466.589 | 545.405 | 390.342 / 20 |
| Agent reassignment | 419.181 | 465.981 | 493.793 | 433.907 / 4 |
| Membership revocation | 439.083 | 487.851 | 516.264 | 453.642 / 4 |
| Retirement readiness, current dashboard | 355.010 | 887.576 | 518.138 | 0 / 63 |
| Retirement readiness, archived source | 68.469 | 608.139 | 538.017 | 0 / 51 |

| Retained evidence sample | Rows or attempts | Measured bytes |
| --- | --- | --- |
| Financial snapshot reconciliation JSON | 7 rows | 4,697 |
| Retained voucher evidence JSON | 1,600 versions | 1,823,340 |
| Completed or superseded master run composite rows | 4 runs | 736 |
| Master batch receipt composite rows | 8 receipts | 1,021 |
| Managed request scheduling/lease JSON | 1 request | 410 |
| Reconciliation observation/decision action details | 13 actions | 20,622 |
| Reconciliation job columns sampled | 1 job | 1,771 |
| Protected SQLite ledger/invoice journal file | 1 / 20 / 100 attempts | 32,768 / 61,440 / 180,224 |

PostgreSQL values measure stored selected columns or row composites via `pg_column_size`. They exclude indexes, page overhead and transaction logs. SQLite values are actual file sizes for the protected journal with mixed ledger/invoice attempt history. Voucher versions and audit accumulate over captures. Accounting and approval evidence, original attempts and reports, unresolved work and fleet history all remain retained. Any future business-approved retention policy needs to distinguish adjustable operational telemetry from immutable accounting, authorization and execution evidence and provide audit access to the latter.

## PostgreSQL races and preservation

Independent sessions use real PostgreSQL fencing. Existing tests exercise simultaneous managed claims, pause/admission, publication/workspace change, live report/assignment or membership change, ordinary commercial writes, competing dispatch, updated fleet retirement evidence and unrelated tenants. The fused branch injects failure at acknowledgment audit insertion after tentative window recovery. The original window, completed publication and peer evidence survive. After authorized retry exactly one recovery audit is committed and the old pause stays rejected. The original Phase 10A and 10B regression scenarios also inject publication, recovery and pause failures. This proves participating application behavior within the tested transaction boundaries.

The fleet and financial lifecycle fixtures compare before and after permanent variant identity, stock, selling prices, customers, orders, dispatch evidence, original claim and receipt, invoice snapshot hashes, review decisions, financial captures, retained voucher versions and archive balances. Independent dispatch cases cover reservations and packed quantities. The synthetic preservation checks recorded zero extra accounting jobs and zero outbound accounting operations in the financial lifecycle. Archive reads returned 200 for the authorized Brand administrator and explicitly scoped platform administrator. Assigned and former or unassigned agents received 403, as did the revoked administrator. Foreign or wrong-dataset selections returned 404, and stale workspace returned 409. Restored data uses a new technical connection. The original current connector receives 404 for the old run. [Captured archive matrix](examples/PHASE_10C_SYNTHETIC_SCHEDULER_AND_PERFORMANCE.json) · [Fleet lifecycle](../../backend/apps/tally/test_fleet.py) · [Financial lifecycle](../../backend/apps/tally/test_financial_lifecycle.py) · [Dispatch and reconciliation](../../backend/apps/tally/test_dispatch_readiness.py)

## Incremental capability assessment

| Evidence | Current XML behavior | Current ODBC behavior | Installed-release proof still required |
| --- | --- | --- | --- |
| Company and entity identity | Positive company GUID checked at each independent verified export. Current paths consume ledger/voucher GUIDs and bounded observations. | Master fallback under current identity and capability gates. | Stable GUIDs across edits, restarts, company transitions and transport, with independent scope verification. |
| Change sequence, updates and removals | Current complete captures support scoped comparison and explicit evidence where the existing provider contract supplies it. | No verified financial change stream. | A stable ordered stream with changes and deletes, complete page boundaries, duplicate/equal markers, late edits and cancellations. GUID and AlterID alone are insufficient evidence. |
| Bounded financial periods and transactions | Read-only verified exports require completion, coverage, supported sign/currency and independent stream evidence. Confirmation of the actual installed provider remains pending. | Unsupported financial operations remain explicitly unsupported. | Full bounded-period completeness, evidence for empty results, ties, period migration and all source types considered for incremental use. |
| Checkpoint, retry, fallback | Existing staged batch replay, stable IDs, protected reports and full refresh fallback. | Existing master fallback only. | Restart between pages, lease interruption, atomic checkpoint advancement after verified publication and equivalence to a fresh full capture. |

No incremental operation is enabled. [Installed-provider rehearsal proposal](PHASE_10_CONNECTOR_SCHEDULING_AND_PERFORMANCE_GAP_ANALYSIS.md#proposed-installed-provider-capability-and-performance-verification) · [XML provider](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [ODBC provider](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Odbc/OdbcTallyDataSource.cs)

## Implementation files and migration state

- Backend product change in [fleet.py](../../backend/apps/tally/fleet.py). Measurement and safety coverage in [test_scheduler_performance.py](../../backend/apps/tally/test_scheduler_performance.py), [test_scheduler_verification.py](../../backend/apps/tally/test_scheduler_verification.py) and [test_dispatch_readiness.py](../../backend/apps/tally/test_dispatch_readiness.py).
- Windows product changes in [XmlTallyDataSource.cs](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs), [TallySyncService.cs](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs), [FleetWorker.cs](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/FleetWorker.cs), [ConnectorPollSchedule.cs](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/ConnectorPollSchedule.cs) and [MainWindow.xaml.cs](../../tally-agent/src/StockFlowTallyAgent.Desktop/MainWindow.xaml.cs). Windows tests in [UnitTest1.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/UnitTest1.cs), [FleetWorkerTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/FleetWorkerTests.cs) and [ConnectorPollScheduleTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/ConnectorPollScheduleTests.cs).
- Persistence reuses migrations 0046–0049. Migration consistency reported no changes. Graphify artifacts are refreshed after changes. No data migration or production schema work was performed.

## Regressions

| Independent suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 958 | 925 | 0 | 33 |
| Broad SQLite | 958 | 753 | 0 | 205 |
| Focused PostgreSQL | 474 | 467 | 0 | 7 |
| Scheduling, fleet, and new Windows loopback bridge | 13 | 13 | 0 | 0 |
| Financial lifecycle and migration | 21 | 21 | 0 | 0 |
| Targeted financial/invoice with four existing Windows bridges | 39 | 39 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Full Windows connector | 339 | 337 | 0 | 2 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Windows provider baseline | 1 | 1 | 0 | 0 |
| Windows optimized measurement and worker cases | 5 | 5 | 0 | 0 |
| Windows final cadence and failure-order checks | 3 | 3 | 0 | 0 |
| Windows protected journal size | 1 | 1 | 0 | 0 |
| PostgreSQL measured baseline | 3 | 3 | 0 | 0 |
| PostgreSQL fused fleet benchmark | 1 | 1 | 0 | 0 |
| PostgreSQL plan and retained-evidence inspection | 3 | 3 | 0 | 0 |
| PostgreSQL paired lock measurements | 3 | 3 | 0 | 0 |
| Selected Flutter | 67 | 67 | 0 | 0 |
| Browser Vitest, 14 files | 83 | 83 | 0 | 0 |

The Windows desktop build, TypeScript check, targeted ESLint, targeted Flutter analysis and Django migration consistency check succeeded. Tests overlap across rows. The 33 broad PostgreSQL skips include four Phase 10C opt-in cases, and SQLite also skips the two new PostgreSQL-only safety cases. The installed provider test, installed-release rehearsal, physical fleet adoption, production data, live accounting and full Flutter/device integration suites were outside these executions. Graphify completed its AST update with extractor warnings for generated files and files with no modeled symbols.

Discovery includes six added Python cases (two PostgreSQL safety, three opt-in benchmarks, one opt-in Windows bridge) and four added Windows cases (master measurement, scheduler delays, protected journal storage and the opt-in HTTP bridge). The ordinary Windows suite skips the bridge and the local live Tally test. The opt-in HTTP fixture uses loopback Django, a disposable database and Windows DPAPI SQLite. The first bridge run returned 403 because local WSGI did not consume an unbuffered .NET JSON request body. Supplying a content length in the test transport fixed the fixture. A second invocation met the earlier disposable alias during teardown and did not run tests. The completed rerun uses the same verified disposable configuration.

Initial XML measurement setup was corrected to use the declared collection type, mock the upload sink, and surface unintended ODBC fallback. An initial SQL capture hit Django's query log ring during larger fixture staging. The reported baseline uses the subsequent execution-wrapper run. The paired contention fixture also needed an active assigned order agent, a packable fixture size group and the refreshed technical connection for archive parameters. Its fresh runs reached all of the intended operations. Expected HTTP faults and test-injected rollback errors are covered by passing assertions and do not count as failures.

The commands below use the verified local fixture launcher from earlier phases. `$r` is its temporary root, `$r/db` the isolated PostgreSQL directory, and each `test.ps1` targets its own synthetic database alias. The wrappers run Django's test command with the local virtual environment and isolated settings, loopback database and temporary media, in-memory queues, and outbound flags held. Give each concurrent suite its own alias and wait for teardown before reusing an alias. The historical and initial cutover wrappers carry their earlier independent guards.

To reproduce the XML baseline, use an isolated pre-optimization checkout with the same benchmark test and mocks. The no-product-change fixture branch for the fleet baseline executes the original status and plain acknowledgment requests. Run the optimized fleet mode for the single fused request. Keep the local Tally opt-in disabled in every Windows command.

### Financial, invoice and four existing Windows bridges

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests='test_phase7b_exact_readback_replay_conflict_and_atomic_rollback test_phase7b_competing_claim_expiry_and_holds test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot test_phase7c_complete_windows_lifecycle test_phase7c_stock_missing_discrepancy_and_duplicates test_phase7c_scope_rollback_and_duplicate_report_race test_phase7c_identity_and_atomic_observation test_phase8a_capture_exact_quantity_and_review_preserves_stock test_phase8a_scopes_missing_policy_and_legacy_fences test_phase8a_decision_and_observation_rollback_and_review_races test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock test_phase8b_complete_correction_and_explicit_settlement test_phase8b_replacement_authority_and_unknown_outcomes test_phase8b_optional_settlement_and_atomic_races test_phase8b_credential_workspace_and_identity_races test_phase8b_windows_replacement_connector_exports_only_the_original_voucher test_phase8c_reconciliation_journal_and_new_cycle'.Split() | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/10c-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/10c-roundtrip/full.log"
exit $LASTEXITCODE
```

### Financial and migration acceptance

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/10c-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/10c-acceptance/full.log"
exit $LASTEXITCODE
```

### Initial cutover and historical acceptance

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/10c-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/10c-history.log"
$historyExit=$LASTEXITCODE
exit ([Math]::Max($cutoverExit,$historyExit))
```

### Browser Vitest, TypeScript and lint

From `frontend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/10c-browser.log"
$vitest=$LASTEXITCODE
npx tsc --noEmit *> "$r/10c-ts.log"
$ts=$LASTEXITCODE
npx eslint components/pages/agent/FinancialPanel.tsx tests/lib/financialPanel.test.tsx *> "$r/10c-lint.log"
exit ([Math]::Max($vitest,[Math]::Max($ts,$LASTEXITCODE)))
```

### Broad PostgreSQL

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/10c-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *> "$r/10c-regression/full.log"
exit $LASTEXITCODE
```

### Broad SQLite

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/10c-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/10c-sqlite/full.log"
exit $LASTEXITCODE
```

### Focused PostgreSQL

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/10c-focus/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_scheduler_performance apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/10c-focus/full.log"
exit $LASTEXITCODE
```

### Flutter selected regression

From `mobile/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter test --no-pub test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/10c-flutter.log"
exit $LASTEXITCODE
```

### Scheduling, fleet and Windows loopback

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
$env:PYTHONUNBUFFERED='1'
& "$r/10c-smoke/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/10c-smoke/verified.log"
exit $LASTEXITCODE
```

### Migration consistency

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/10c-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/10c-migrations.log"
exit $LASTEXITCODE
```

### Windows compile and discovery

From the repository root. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --list-tests *> "$r/10c-final-windows-discovery.log"
exit $LASTEXITCODE
```

### Windows test suite, protected recovery filters and desktop build

From the repository root. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/10c-final-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/10c-final-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/10c-final-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/10c-final-desktop.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~ConnectorPollScheduleTests' --logger 'console;verbosity=detailed' *> "$r/10c-scheduler-final.log"
exit $LASTEXITCODE
```

### Windows baseline master benchmark

From the repository root. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --filter 'FullyQualifiedName~MeasuresCombinedMasterExtractionWithMockedProvider' --logger 'console;verbosity=detailed' *> "$r/10c-master-baseline.log"
exit $LASTEXITCODE
```

### Windows optimized master and worker cases

From the repository root. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --filter 'FullyQualifiedName~MeasuresCombinedMasterExtractionWithMockedProvider|FullyQualifiedName~ConnectorPollScheduleTests|FullyQualifiedName~PausedInstallationReportsOnly' --logger 'console;verbosity=detailed' *> "$r/10c-windows-performance.log"
exit $LASTEXITCODE
```

### Protected journal sample

From the repository root. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --filter 'FullyQualifiedName~MeasuresProtectedJournalGrowthWithoutRemovingAttempts' --logger 'console;verbosity=detailed' *> "$r/10c-journal.log"
exit $LASTEXITCODE
```

### Flutter targeted analysis

From `mobile/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter analyze --no-pub lib/features/tally/tally_sync_control.dart test/tally_sync_control_test.dart *> "$r/10c-flutter-analysis.log"
exit $LASTEXITCODE
```

### PostgreSQL measured baseline

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK='baseline'
$env:PYTHONUNBUFFERED='1'
& "$r/10c-measured-baseline/test.ps1" -Postgres apps.tally.test_scheduler_performance --verbosity 2 *> "$r/10c-measured-baseline/full.log"
exit $LASTEXITCODE
```

### PostgreSQL optimized fleet

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK='optimized'
$env:PYTHONUNBUFFERED='1'
& "$r/10c-optimized/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_fleet_workloads --verbosity 2 *> "$r/10c-optimized/full.log"
exit $LASTEXITCODE
```

### PostgreSQL selector and retained evidence inspection

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK='inspect'
$env:PYTHONUNBUFFERED='1'
& "$r/10c-bench-final/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_financial_scale_and_contention apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_master_batch_sizes apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2 *> "$r/10c-bench-final/full.log"
exit $LASTEXITCODE
```

### PostgreSQL paired contention

From `backend/`. Run each block in a fresh PowerShell process.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK='cross'
$env:PYTHONUNBUFFERED='1'
& "$r/10c-bench-final/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_financial_scale_and_contention apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_fleet_workloads apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_concurrent_dispatch_creates_one_invoice_and_no_duplicate_history --verbosity 2 *> "$r/10c-bench-final/cross.log"
exit $LASTEXITCODE
```

### Repository checks

```powershell
graphify update .
git diff --check
```

## Phase 10 handoff

**Phase 10C and overall Phase 10 receive CONDITIONAL PASS for synthetic development.**

- [x] Effective scheduling, manual/scheduled coordination, independent due polls, leases and terminal attempt holds were verified.
- [x] Independent installation authority, local serialization, positive drain, lost publication recovery and same-company restoration were rehearsed.
- [x] Legacy, unreachable, revoked and uncertain attempts remained held. Recovery did not authorize another accounting operation.
- [x] Measured optimizations reduced provider and backend requests. Current scope, prior published evidence, protected history and physical inventory were preserved.
- [x] Financial reporting and historical authorization passed. The existing Brand lock was retained.
- [x] Regressions and migration checks passed on the selected disposable suites. Incremental synchronization and real accounting remain held.
- [x] Phase 11 diagnostic requirements and the future installed-provider rehearsal are documented.

Keep the existing hold on all real accounting. Production requires independent installation census and completion evidence, approved credentials and provider access, installed-release capability and performance measurements, and business decisions for retry/freshness policies, evidence retention, and any future diagnostic escalation. Phase 11 needs a separate synthetic authorization. Its plan preserves authoritative accounting resolution separately from notification acknowledgment. [Phase 11 gap analysis](PHASE_11_ADMIN_DIAGNOSTICS_AND_NOTIFICATION_GAP_ANALYSIS.md)

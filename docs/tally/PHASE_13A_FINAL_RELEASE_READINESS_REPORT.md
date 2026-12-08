# Phase 13A — Final release readiness and performance remediation

**CONDITIONAL PASS for synthetic development. Production NO-GO.** StockFlow's exercised accounting and commercial paths passed the focused regression and recovery rehearsals. Reporting work fell substantially on matched data. Sustained reader arrivals can still delay commercial writes, and the largest financial workload remains below the acceptance target. Installed Tally qualification, a restored production-backup rehearsal and controlled accounting and physical-device acceptance require separate authorization.

## Source audit and decisions

I used the installed Ponytail skill and Graphify to follow the existing report, capture, checkpoint, scheduling, fleet and client paths. The Phase 12A, 12C, 12D1, 12D2 and 12D3 evidence supplied the risk and performance baseline. The changes reuse existing scopes, scheduler admission, leases, durable runs, batch staging, transactional publication, notifications and connector recovery. The phase required no new dependency, table, financial cache, index, aggregation pipeline or retention setting. [Phase 12D3 report](PHASE_12D3_LARGE_SCALE_PERFORMANCE_AND_FINAL_INTEGRATION_REPORT.md)

| Area | Confirmed cause or constraint | Change or measured decision |
| --- | --- | --- |
| Financial reports | Per-row hydration repeatedly constructed snapshots, runs and other related ORM objects and decoded repeated JSON. Restored-ledger authorization was rebuilt across selectors. | Resolve active and restored ledger authority once inside the existing reader transaction. Pass the authorized ledger IDs and published snapshots into the current selectors. Hydrate scoped report fields and reuse loaded snapshot and run provenance. |
| Eligibility and dates | A newer held version can make the winning verified version unavailable. Moving date predicates ahead of eligibility can change the answer. | Keep latest verified and held evidence selection ahead of accounting-date filtering. Query held details only for snapshots with actual held versions. Independent balances retain their own publication rules. |
| Voucher publication | On a first capture, new unprotected voucher identities were inserted individually before staged versions could link to them. | Bulk insert verified new identities and attach staged versions in the existing transaction. Keep the existing protected and legacy identity paths, rollback, replay, and final authority checks. |
| Master publication | Remaining full-capture work includes dependence checks, per-customer creation/signals and linkage, and manifest materialization. Publication still holds the Brand write lock. | Use DRF's existing per-component serializer validation for staged rows. Keep required signals and locked authority/dependency checks. The measured full-import SQL count remains a release input. |
| Master checkpoints | The previous endpoint could return the whole census when requested. The existing native connector was already requesting metadata only. | Make metadata the normal response and require an explicit pinned component for fingerprint pages. Use existing committed evidence, project the requested 500-key page, and guard key order, pin, count and completion in the connector. Honor bounded `Retry-After` for idempotent master-checkpoint reads. |
| Notifications | The existing claim loop performs four SQL statements per claim, including authority carried into the independent pre-send decision. | Keep those checks and the transport boundary. Extend the repeatable workload across two workers, two broker-outage windows and concurrent commercial and financial requests. |

[Reporting](../../backend/apps/tally/financial_reporting.py) · [Financial capture](../../backend/apps/tally/financial_capture.py) · [Voucher history](../../backend/apps/tally/voucher_history.py) · [Master sync](../../backend/apps/tally/master_sync.py) · [Connector](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/SyntheticMasterSync.cs)

## Financial reporting

The matched report workload used 750 customers, 1,000 vouchers and 1,600 retained versions on disposable PostgreSQL 18.6. Each row combines three waves at the stated concurrency. The p95 uses the nearest rank, so at one reader it is the largest of three samples. Measurements are wall time in seconds.

| Concurrent readers | Baseline median / p95 | Optimized median / p95 |
| ---: | ---: | ---: |
| 1 | 1.373 / 1.484 | 0.768 / 0.861 |
| 5 | 4.754 / 5.416 | 1.869 / 2.136 |
| 20 | 19.081 / 21.593 | 6.374 / 7.055 |

Both initial profiled requests executed 17 SQL statements. Complete profiled wall time fell from 2.894 to 0.942 seconds. Model hydration fell from 10,969 to 2,919 objects and JSON decoding from 10,962 to 3,662 calls. Restored-ledger authority construction fell from five calls to one. The query plan for the standalone selector is included for comparison. End-to-end conclusions use the actual scoped report and response render.

The final same-fixture response was byte-identical to the legacy response (SHA-256 \`f387d89fb802a307fa3445e921354ddab1af46a221bdb12db63e67d78e686414\`).
The final request was profiled with a second cold, instrumented read. The stage times are inclusive, so nested stages overlap.

| Stage | Observed ms |
| --- | ---: |
| Workspace scope, DRF request setup and authorization before the report body | 27.95 outside the report body |
| Customer ledger authority / restored continuation | 122.45 / 21.20 |
| Current voucher selection, projected row retrieval and preparation | 233.01 |
| Held evidence, candidate scan and eligibility check | 21.21 |
| JSON decoding | 12.79 |
| Posting and allocation totals | 20.77 |
| Date selection and date predicate | 1.87 |
| Render | Below 0.5 ms per profiled call |
| Cold scratch database connection | 74.989 |
| Warm Brand acquisition / lock returned through commit | 0.33 / 842.40 |

The application test authenticates as a fixture user and profiles authorization and rendering through DRF. Credential verification, reverse-proxy latency and production connection-pool waits remain outside that measurement. The mixed run samples open PostgreSQL connections and records actual Brand waits.

The report preserves exact decimal and currency separation, independent outstanding and opening/closing balances, pending bills, receipts, payments, advance and on-account handling, reversals, aging and missing due dates, and the distinction between explicit zero and unavailable. Tests cover current and archived authority, continuity, late old-scope work, held evidence and the exact retained report after an injected failed publication. Phase 13A's write and lock fences make the response a single authorized view of published evidence. [Report tests and evidence](examples/PHASE_13A_SYNTHETIC_RELEASE_READINESS.json)

## Publication and commercial contention

At 1,000 vouchers, matched first-publication SQL fell from 1,080 to 74 with 137 staging statements in both runs. The 5,000-voucher test completed eight windows through full, native, fingerprint and refresh publication. The first publication took 11.49 seconds and the full refresh 30.41 seconds. The 5,000-voucher refresh used 10,081 SQL statements, including 5,003 version lookups and 5,000 projection updates. These calls run through the existing archive and update path, which can preserve the original legacy projection before an update. Safely reducing that existing-identity path requires comparable evidence for legacy and protected vouchers. The report compared two accounting periods and two currencies against a complete row reference and separate official outstanding.

The 2,500-ledger and 2,500-stock-master full run kept 2,691 publication statements. Its observed Brand lock interval went from 20.32 seconds in Phase 12D3 to 11.60 seconds here, while staging plus finalization went from 28.86 to 29.32 seconds. A loaded Phase 12D3 sample had held the lock for about 76 seconds. These observations leave full-publication lock capacity open. The 100-voucher native accounting rehearsal measured idle to overlapping order latency at 58 to 609 ms, packing at 92 to 698 ms and a financial reader at 379 to 843 ms.

The focused PostgreSQL contention rehearsals used real API requests. Full and native import samples used the same small lifecycle data and exercised independent database sessions.

| Request | Idle | Overlapping full | Overlapping native |
| --- | ---: | ---: | ---: |
| Order | 77 / 70 ms | 758 ms | 544 ms |
| Packing | 107 / 93 ms | 722 ms | 513 ms |
| Final dispatch | Separate workflow | 2037 ms | 1070 ms |

Final dispatch waited 802 ms for Brand locks during full publication and 287 ms during native publication. Full and partial dispatch both completed in the separate 20-reader mixed rehearsal.

The populated commercial and company lifecycle cases retained approved invoice, original execution receipt, customer linkage, archived provenance, reservations and physical stock evidence. The compound case covered native master updates before dispatch, native accounting corrections, retirement, restoration, stale credentials and independent balance publication. The held unknown-create case rejected replacement and retirement while its durable uncertainty remained unresolved.

## Master checkpoint transport and recovery

Master checkpoint pages pin tenant, company GUID, commercial dataset, connection, workspace revision, lease, fleet registration and component to the committed baseline, publication and digest. The server checks these on every page. The connector checks pinned echoes, strictly ordered cursor movement, count and terminal coverage before starting a run. Changed publication, stale or revoked credentials, wrong workspace, and missing or conflicting pages fail closed. An ordinary legacy refresh still invalidates the incremental checkpoint and late uploads remain fenced. On PostgreSQL, each page reconstructs the requested component's key and digest census inside the database. Per-page response size is bounded and the database work still scales with the component census.

The Windows master rehearsal ran actual connector processes against a Django loopback listener and disposable PostgreSQL with a mocked provider and temporary protected SQLite. At 502 ledgers the baseline checkpoint was 2 bytes. Native synchronization requested 4,883 bytes in one response. Fingerprint fallback requested the same metadata and two page responses totaling 53,792 bytes. Three finalization acknowledgments were dropped and the original run identifier was replayed. Both connector processes and the Django listener restarted. The two registrations provided positive fleet drain, and an attempted reopen was rejected. The run checked the original receipt, commercial identity and stock hashes throughout. A dedicated backend check exercises stale generation and credential revocation with the same pinned-page contract.

All 10 waves at 10,000 ledgers and 20,000 stock masters completed, with end-state GUID/name and GST counts checked. The initial full run took 136.968 seconds and held the lock for 79.508 seconds. One complete fingerprint traversal returned 3,199,664 bytes across 60 page requests, plus 4,883 bytes of metadata. Its measured time was 9.768 seconds. Phase 12D3's forced whole-census response was 3,185,638 bytes. The larger fallback still transfers the census across bounded pages. The actual Windows loopback used peak process working sets of FULL 92.4 MiB, NATIVE 82.4 MiB, FINGERPRINT 87.1 MiB. These are absolute working-set samples for the new transport. The Phase 12D3 mock-only master test used a different fixture, so a matched memory delta is unavailable.

The initial scale attempt received HTTP 429 at the existing 240-request-per-minute limit after repeated scans. The rerun observed the server's retry interval, and the connector retry test verifies an identical idempotent checkpoint request before staging proceeds.

## Notifications and synchronization status

The sustained test accepted 96 distinct mock deliveries across 12 windows of eight arrivals at 10-second intervals on the synthetic clock. Two initial broker-outage windows left 8 and 16 queued arrivals. Peak work pending before a sweep was 24, with a maximum observed age of 20 synthetic seconds. Two workers reduced backlog to five in the first recovery window and zero in the second. It stayed at zero through the remaining windows. The measured windows totaled 45.42 seconds of wall time. That is 2.11 mock acceptances per second across the sequence. The claim sample took 48 SQL statements and 671 ms for 12 claims. Retry, superseded and duplicate intent, endpoint rotation, recipient revision and independent pre-send authority remain exercised by the delivery regressions. The clocks and mock transport bound the capacity conclusion to this fixture.

The existing browser, Flutter and Windows status surfaces distinguish initial and recovery full baselines, synthetic native and fingerprint strategies, work in progress and a failed latest attempt. A valid last-success timestamp survives a failed attempt. Status exposes current versus invalid checkpoints, latest verified evidence, unverified installed-provider capability and incomplete independent balance coverage. Voucher publication never makes independently unverified outstanding or ledger balances fresh. Tests exercise the current workspace, stale scope and existing error and navigation paths. [Status API and shared status construction](../../backend/apps/tally/scheduling.py)

## Mixed workload and capacity

The same fixture ran 20 concurrent financial readers in repeated synchronized waves, a separate tenant, three agent order requests and an administrator order. It ran packing, partial and full dispatch, verified master and voucher publication, independent balance verification, incident work and mock notification claims. It added 120 distinct active customer ledgers and 120 receipts to the underlying commercial cohort. The fixture required distinct agent orders, a single dispatch for each shipment, no unauthorized amounts or partial publication, and the same independently captured INR 680 balance through an injected failed publication. The baseline restored the pre-phase report module only, so the comparison isolates reporting against otherwise current Phase 13A code.

| Metric | Legacy report module | Optimized report module |
| --- | ---: | ---: |
| Elapsed seconds | 564.69 | 204.62 |
| Python process CPU seconds | 502.94 | 175.22 |
| PostgreSQL sessions sampled | 22.00 | 22.00 |
| Financial responses per second | 1.06 | 2.64 |
| Financial request median / p95 seconds | 13.646 / 26.601 | 5.261 / 10.021 |
| Unrelated tenant median / p95 seconds | 1.878 / 5.613 | 0.553 / 3.906 |
| Agent order seconds | 0.421 | 0.390 |
| Administrator order seconds | 0.279 | 0.251 |
| Partial dispatch seconds | 0.662 | 0.724 |
| Final dispatch seconds | 10.257 | 5.799 |

The matched windows completed 600 and 540 financial requests and gave the unrelated tenant 168 and 90 successful requests. Each accepted one distinct mock delivery. The paired workload ran on a shared host. The workload timings and writer tail differences include concurrent test and operating-system load.
Over 79 host samples, the largest observed Python working set was 580 MiB. Minimum free RAM was 711,196 KiB and minimum free disk was 2,359,300,096 bytes. These are shared-host values across concurrent test jobs. Individual requests also record SQL counts, Brand lock entries and acquisition, and transaction intervals in phase-12 profiling mode.

Continuously arriving readers in a separate unpaced attempt left two scratch order writers waiting about 223 and 218 seconds. The blocked scratch transactions were cancelled and the attempt timed out at 330 seconds. The synchronized waves complete because they create admission gaps. This leaves an open capacity gate under sustained arrivals.

## Large-scale verification and larger-environment procedure

Phase 12D3 verified 10,000 ledgers, 20,000 stock masters and 50,000 vouchers with 112,500 postings and 62,500 allocations. Its 50,000-voucher fixture used about 2.04 GB peak test-process working set, 604 MB observed PostgreSQL WAL, and a 420 MB final scratch database. The recorded workload had as little as 1.80 million KiB free RAM and 1.99 GB free disk. Phase 13A reduces fixture copying and hashes canonical data in rows for larger payloads, preserving the original digests and full-reference checks.

The Phase 13A preflight had 2,250,604 KiB free physical memory and 2,885,251,072 bytes free disk. A fresh 50,000-voucher confirmation requires 3,100,000 KiB RAM and 2,800,000,000 bytes disk to accommodate the previously observed peak with system headroom. This workstation did not meet both margins. Phase 12D3's completed 50,000-voucher evidence and Phase 13A's executed 5,000-voucher workload are retained. The 100,000-voucher and 500,000-entry scenario remains unexecuted.

For the next isolated host, reserve at least 6 GiB free physical RAM and 8 GiB free scratch disk at start as planning headroom, based on the observed 50,000-voucher footprint, twice the voucher count and nearly three times the accounting records. These planning reservations require validation on the larger host. Use a throwaway matching PostgreSQL cluster and the mocked Phase 12D2 benchmark harness. Run 5,000 then 50,000 vouchers, capture peak process working set, system RAM, scratch DB, WAL and free disk, and check available headroom again. Set `STOCKFLOW_PHASE12D2_BENCHMARK=100000` for `apps.tally.test_accounting_incremental.IncrementalAccountingTests.test_matched_financial_workloads`. The large fixture generates 350,000 postings and 150,000 allocations. Run the existing eight windows, exact-current projection, independent official report and dates across currencies. Capture PostgreSQL sessions, Brand-lock acquisition and hold and runtime distribution while repeating actual commercial overlap. Stop a scratch run if its remaining resources cannot support its conservative extrapolated peak. Retain benchmark outputs and PostgreSQL resource samples.

## Verification and repeatability

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 997 | 954 | 0 | 43 |
| Broad temporary SQLite | 997 | 754 | 0 | 243 |
| Master and accounting incremental, ordinary opt-in defaults | 16 | 12 | 0 | 4 |
| Financial and protected accounting, four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduling, fleet and Windows fleet bridge | 13 | 13 | 0 | 0 |
| Historical ownership and protected roles | 44 | 44 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Lifecycle, readiness and notifications | 110 | 110 | 0 | 0 |
| Compatibility and authorization fences | 33 | 32 | 0 | 1 |
| Continuous commercial workflow | 1 | 1 | 0 | 0 |
| Compound lifecycle, including restored incremental checkpoints | 1 | 1 | 0 | 0 |
| Held unknown create | 1 | 1 | 0 | 0 |
| Current Windows accounting bridge | 1 | 1 | 0 | 0 |
| New Windows master bridge and bounded pages | 2 | 2 | 0 | 0 |
| New Windows master bridge after paced retries | 1 | 1 | 0 | 0 |
| Release status and checkpoint guards | 2 | 2 | 0 | 0 |
| Sustained notifications and claims | 2 | 2 | 0 | 0 |
| Matched mixed baseline | 1 | 1 | 0 | 0 |
| Matched mixed optimized | 1 | 1 | 0 | 0 |
| Financial profile and exact report equivalence | 1 | 1 | 0 | 0 |
| 30,000-master full, native, fingerprint and refresh | 1 | 1 | 0 | 0 |
| 5,000-voucher financial publication windows | 1 | 1 | 0 | 0 |
| .NET connector | 350 | 348 | 0 | 2 |
| Windows protected recovery | 117 | 117 | 0 | 0 |
| Flutter | 74 | 74 | 0 | 0 |
| Browser Vitest | 89 | 89 | 0 | 0 |

Windows skips the ordinary-run fleet bridge and live Tally export check. The fleet bridge ran explicitly against Django loopback. The live Tally export remained held. Six previously established Windows/Django bridges and the new master bridge completed in the focused runs. Test groups overlap.

Targeted ESLint reported one unused parameter in the existing browser test fixture and zero errors. TypeScript, Flutter analysis, desktop build, migration consistency and read-only migration SQL rendering completed. Graphify refreshed the code graph. Git's whitespace check reported the line-ending warning for the pre-existing service worker edit.

Use a verified disposable PostgreSQL cluster on loopback and database names reserved for a test runner, or use temporary SQLite. The isolated settings derive from `config.test_settings_sqlite`, use the disposable PostgreSQL port and dedicated runner only for PostgreSQL tests, run actual migrations, and send email and Celery to local memory. The test wrapper runs `manage.py test --settings=phase0_isolated_settings --noinput` with the listed labels. Provider access, writes and real notifications were disabled throughout. The Windows fixtures exercise connector journal restart and positive drain with mock provider traffic. Browser, TypeScript, desktop build, targeted Flutter analysis, migration consistency and graph/diff results accompany the backend counts. [Exact commands and measured evidence](examples/PHASE_13A_SYNTHETIC_RELEASE_READINESS.json)

## Release gates

- **Source and synthetic correctness.** Exercise the established commercially authorized and financial publication paths, continue to enforce Phase 0 holds, preserve immutable receipts and snapshots, and retain exact verification and recovery evidence.
- **Synthetic capacity.** Approve thresholds only after a representative reader and writer workload proves acceptable tail latency, bounded writer wait and recovery. Full master import, existing voucher refresh, fingerprint census reconstruction, notification saturation and the 100,000-voucher target remain open.
- **Installed provider.** The installed XML adapter still leaves `fromAlterId` unused. Stable ordering and ties, source bounds and concurrent change handling, pagination, terminal completeness, explicit deletion/cancellation, backdating, restore/reset behavior and whole-voucher detail need positive verification. ODBC verified scope and accounting capabilities remain disabled. Fingerprint fallback requires verified complete extraction. Keep the existing 30-second provider deadline, 8 MiB response ceiling and endpoint serialization. [Provider qualification matrix](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md#phase-13b--separately-authorized-installed-provider-qualification)
- **Migration and actual production readiness.** Separately authorize and test a verified restored backup, actual PostgreSQL/schema inventory, backup and forward recovery, privileged migration and ordinary application roles, signed historical attribution, connector enrollment and drain, existing Flutter/browser compatibility and physical devices. Phase 13B's read-only scope is prepared. Deliberate provider test changes need their own recorded authorization even in an isolated company. Production acceptance requires a final integration and lifecycle regression after qualification. [Migration and acceptance plan](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

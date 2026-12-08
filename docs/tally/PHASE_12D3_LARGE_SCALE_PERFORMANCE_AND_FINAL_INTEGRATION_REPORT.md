# Phase 12D3 — Large-scale performance and final integration

1 December 2026 · StockFlow–Tally · Disposable synthetic verification

Phase 12D3 and overall Phase 12 received **CONDITIONAL PASS for synthetic development**. Production and installed-provider incremental synchronization remain **NO-GO**. Phase 13 prerequisites are recorded separately. [Executed measurements](examples/PHASE_12D3_LARGE_SCALE_PERFORMANCE_AND_FINAL_INTEGRATION.json) · [Phase 12 gaps](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md) · [Phase 13 prerequisites](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

## Source audit and changes

- Master publication already stages exact pages under the admitted fleet window and holds the Brand transaction through projection, checkpoint, customer links and incident invalidation. The ledger path inserted a skeletal row, rewrote it, then often updated the reciprocal customer association. Stock masters loaded and wrote the projection individually and replaced GST rates one master at a time. Verified staging now scopes the existing-row lookup to touched GUIDs, inserts complete rows in bounded batches and updates only the material columns that changed. Model signals and database triggers were reviewed before batching. Customer saves still run their existing signals, customer group assignments are resolved once per parent and the reciprocal ledger update remains in the same transaction. [Publisher](../../backend/apps/tally/master_sync.py) · [Ledger and stock persistence](../../backend/apps/tally/services.py) · [Customer links](../../backend/apps/tally/customer_workflow.py) · [Sync signals](../../backend/apps/sync/signals.py)
- Legacy refresh mutates some records during upload. It invalidates current incremental checkpoints on admission even when the synthetic profile is disabled. A running legacy refresh blocks verified start. Terminal legacy runs cannot accept new stock or component uploads. A fresh verified full baseline restores authority. These checks reuse the existing run, fleet and transaction boundaries. [Admission](../../backend/apps/tally/services.py) · [Checkpoint fencing](../../backend/apps/tally/master_sync.py) · [Connector routes](../../backend/apps/tally/views.py)
- Financial staging and finalization each establish the exact reciprocal customer map inside their own Brand transaction. They check the current dataset, ledger group, verified direct CREATE or restored continuation proof. Finalization repeats authority checks, reuses resolved posting ledgers, preserves original receipts and writes only the staged voucher-version links and dispositions. An empty native window validates receipt hashes and committed count without hydrating retained vouchers. Fingerprint coverage still reconstructs the evidence census. [Financial ledger authority](../../backend/apps/tally/financial_capture.py) · [Voucher history and protected receipt matching](../../backend/apps/tally/voucher_history.py) · [Financial checkpoints](../../backend/apps/tally/accounting_incremental.py)
- PostgreSQL reporting selects the winning version after applying the existing workspace, ledger and newer-held-version restrictions. Accounting periods are applied after winner selection. The existing shared Brand reader boundary includes response materialization. Archived queries remain pinned to their authorized capture and generation. [Current financial reports](../../backend/apps/tally/financial_reporting.py) · [Financial archive](../../backend/apps/tally/financial_archive.py)
- Incident discovery and delivery use existing durable source work, endpoint claims and an independent pre-send authorization. The repeated-window benchmark exercises broker recovery and sweep progression without touching recipient policy or sending a real notification. [Incident work](../../backend/apps/tally/incidents.py) · [Delivery authorization](../../backend/apps/tally/incident_delivery.py) · [Notice policy](../../backend/apps/tally/incident_notices.py)

The changes reuse existing services and database protections. The phase adds no migration, dependency, aggregate table or connector profile. Protected snapshots, receipts and retained observations remain in their original tables. Migrations 0052 and 0053 retain their downgrade guards. [Master migration](../../backend/apps/tally/migrations/0052_master_checkpoints.py) · [Accounting migration](../../backend/apps/tally/migrations/0053_financial_checkpoint.py)

Verification changes are confined to the existing test harnesses for master synchronization, financial capture, reporting and contention, incidents, continuous commerce and company lifecycle. The Windows master fixture uses the existing connector transport interface. [Master tests](../../backend/apps/tally/test_master_sync.py) · [Accounting tests](../../backend/apps/tally/test_accounting_incremental.py) · [Reporting benchmark](../../backend/apps/tally/test_scheduler_performance.py) · [Incident tests](../../backend/apps/tally/test_incidents.py) · [Commercial fixture](../../backend/apps/tally/test_commercial_workflow.py) · [Compound fixture](../../backend/apps/tally/test_compound_lifecycle.py) · [Windows master fixture](../../tally-agent/tests/StockFlowTallyAgent.Tests/SyntheticMasterSyncTests.cs)

## Measurement conditions

The Windows workstation used an Intel Core i5-1235U with 10 cores and 12 logical processors, 16.9 GB RAM, and approximately 3.4 GB free disk at the start. Measurements used PostgreSQL 18.6 bound to loopback, Python 3.12.15 and .NET SDK 8.0.427. Matching master and accounting waves use the normal staged Django endpoints with disposable provider packets. The financial and notification baseline comparisons ran in sequence. The later scale and regression waves may share the workstation, so their elapsed times are capacity observations and their SQL, exact-result and fencing assertions are the reproducible comparisons. Report percentiles use the nearest observed rank. A single measured sample has no meaningful percentile estimate.

The JSON records measured SQL groups, upload bytes, transfer and lock intervals and the retained-version selector plans. Provider fixture JSON or XML bytes are transport input size. Django in-process HTTP fixture timings and actual Windows-to-Django loopback measurements are reported independently. CPU utilization, database pool utilization and total SQLite journal peak were outside the instrumentation of these runs.

## Matched publication

| Verified full workload | Before SQL | Remediated SQL | Baseline → remediated time | Brand lock hold |
| --- | ---: | ---: | ---: | ---: |
| 500 ledgers and 500 stock masters | 5,150 | 663 | 10.70 → 5.63 s end to end | 8.57 → 3.67 s |
| 2,500 ledgers and 2,500 stock masters | 25,157 | 2,691 | 45.86 → 28.86 s end to end | 38.25 → 20.32 s |
| 100 vouchers, staging / finalization | 289 / 669 | 90 / 171 | 1.03 → 0.53 s finalization | See wave evidence |
| 1,000 vouchers, staging / finalization | 2,135 / 6,069 | 137 / 1,080 | 6.24 → 1.76 s staging and 9.60 → 2.91 s finalization | 9.59 → 2.89 s finalization |

The matched baseline and remediation each ran one full, native and fingerprint wave at the listed sizes. Master reruns using the final changed-column updates reproduced the same full SQL counts during simultaneous regression jobs. Their wall times were 24.35 and 127.05 seconds and illustrate the effect of workstation load. These times are reported separately from the matched comparison. Master delta writes fell sharply, but elapsed time varied. For example, the 2,500-per-component 1% native wave executed 247 → 102 publication statements and took 1.20 → 1.56 seconds in the matched run. The 10% wave executed 1,822 → 329 statements and took 6.01 → 6.16 seconds. Larger-case clocks and exact replay still matter for fleet capacity.

The 1,000-voucher empty native publication now avoids the retained census. It executed 64 → 61 statements and took 266 → 147 ms. The full fingerprint fallback still read 111,094 bytes in checkpoint pages at that size. The checkpoint row measured 480 bytes. Existing immutable evidence, allocations and confirmed held observations remain part of storage growth.

## Progressive scale

| Completed cohort | Initial full upload and publication | Same-identity full refresh | Scope and exact-result check |
| --- | ---: | ---: | --- |
| 5,000 ledgers and 5,000 stock masters | 172.58 s | 158.23 s | Dependency census, native and fingerprint waves, exact projections |
| 10,000 ledgers and 20,000 stock masters | 127.99 s | 128.31 s | Nested groups, units, effective-dated GST rates, exact master identities and names after replay |
| 5,000 vouchers | 44.62 s | 70.81 s | 12 party ledgers, 11,250 postings, 6,250 allocations, two periods, INR and USD |
| 10,000 vouchers | 23.46 s | 40.95 s | 12 party ledgers, 22,500 postings, 12,500 allocations, two periods, INR and USD |
| 25,000 vouchers | 80.45 s | 139.33 s | 12 party ledgers, 56,250 postings, 31,250 allocations, exact complete reference and independent balances |
| 50,000 vouchers | 201.12 s | 242.20 s | 12 party ledgers, 112,500 postings, 62,500 allocations, exact complete reference and independent balances |

The 5,000-size cohorts ran alongside regressions. Their elapsed times are sensitive to that load. The larger master cohort completed a full baseline, a no-change native window, approximately 1%, 5% and 10% native and fingerprint changes, and a full refresh of the same identities. The checkpoint response was 3,185,638 bytes on a populated read. The final scratch database measured 106,365,455 bytes and the checkpoint indexes measured 81,920 bytes. The ledger and stock checkpoint evidence columns measured about 2.16 MB and 4.30 MB, respectively.

The 10,000-voucher fingerprint census transferred 1,111,266 bytes. The full refresh retained 21,700 voucher versions containing 30,278,880 bytes of evidence. In the independent reference comparison, exact voucher passports and both periods of sales agreed with the separately constructed source fixture. Official receivables came through the independent balance capture. The 10,000-voucher no-change native upload and publication took 138 ms using 61 publication statements. Its 10% native wave took 2.90 seconds. New, changed, retired, cancelled and deleted evidence, source reset, replay and faults were exercised by the independent focused fixtures.

At 25,000 vouchers, fingerprint coverage transferred 2,778,216 bytes. The same-identity refresh left 54,250 retained voucher versions and a 218,977,983-byte scratch database. That database includes indexes, stage evidence and prior variants. The 10% native wave took 8.68 seconds. Exact voucher passports, two reporting periods and independent receivables passed at this size.

The 50,000-voucher case passed all eight publication waves and both reporting periods. An empty native window took 0.32 seconds. The 1%, 5% and 10% native windows took 10.04, 19.73 and 31.88 seconds. Full fingerprint traversal transferred 5,556,466 bytes. The refresh retained 108,500 voucher versions and 151,586,680 bytes of voucher evidence in a 419,903,167-byte scratch database. The voucher-version indexes occupied 26,738,688 bytes. Independent report comparisons took 62.17 and 62.53 seconds. This confirms a reporting capacity blocker above the matched concurrent-reader cohort.

The scale ramp stopped after 50,000 vouchers and 175,000 combined postings and allocations. Across 49 workstation samples, the shared disposable Django test process reached 2,043,641,856 bytes of working set. Minimum sampled free RAM was 1,799,904 KiB and minimum free disk was 1,991,843,840 bytes. Scratch PostgreSQL WAL reached 603,979,776 bytes in these samples. The 100,000-voucher and 500,000-entry rehearsal would double the voucher population and nearly triple the accounting records of the largest verified cohort. It remains resource-limited and was unexecuted. These process and storage samples describe the local in-process harness.

## Matched reporting

The 750-customer, 1,000-voucher cohort retained 1,600 eligible versions. The PostgreSQL plan returned 1,000 selected rows and ran in 274.5 ms instead of 281.9 ms for the baseline selector. The matched request waves still show higher elapsed report latency. There were three waves for each reader count and the benchmark checked the exact response hash within each run.

| Concurrent readers | Requests per version | Median before → after | p95 before → after | Maximum request before → after |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 3 | 1.36 → 1.43 s | 1.41 → 1.63 s | 1.41 → 1.63 s |
| 5 | 15 | 5.06 → 5.41 s | 5.73 → 6.18 s | 5.73 → 6.18 s |
| 20 | 60 | 20.20 → 20.93 s | 22.18 → 23.42 s | 22.99 → 24.27 s |

At 20 readers, maximum measured Brand acquisition was 345.8 → 263.5 ms. Report computation, repeated authorization work and retained evidence remain capacity gates. Archive selection timings and authorization outcomes are in the evidence.

## Commercial contention and delivery

The 100-voucher matched publication contention sample recorded 1,115 → 1,129 ms for the optimized idle and overlapping financial read. Administrator order creation went from 51 to 404 ms and packing from 73 to 454 ms while publication held the Brand lock. These are one-run signals. They do not establish operating limits. The incremental master overlap, partial and final dispatch, and the repeated mixed workload are recorded separately.

At 12 incident candidates and eight recipients, discovery retained 96 distinct intents in 42 statements. Twelve endpoint claims still used 48 statements. Claim authorization and the independent pre-send check both remain required. In the sustained rehearsal, six windows brought eight arrivals each, with two windows of simulated broker outage. The worker recovered 48 distinct deliveries through the mocked transport, with stable sweep progress and zero real deliveries. Sustained mixed-load capacity and claim elapsed time remain open.

## Integrated commercial, lifecycle and recovery evidence

The extended continuous fixture began with a verified full master census and a company-wide financial baseline. Before dispatch it published a native ledger credit-period change and a stock closing-balance observation. The same customer, reservations, order and shipments then passed administrator and agent order creation, packing, partial and final dispatch, immutable invoice approval, synthetic Optional Sales execution and exact Regular readback. A further receipt and bill update were committed through the incremental path after an injected checkpoint failure and exact replay. The complete voucher reference matched, receipts totaled INR 514.50, pending bills were INR 600.00 and independently captured receivables remained INR 680.00.

A later conflicting voucher version stayed held. Read-only observation and independently authorized settlement recovered it, and a second finding proved recurrence. The rehearsals also covered durable administrator incidents and acknowledgment. The fixtures verify isolated standalone and unrelated-tenant access alongside the Tally workflow. The successful compound run preserved original receipt, approval, item and financial history hashes across positive fleet drain, company A retirement, same-name company B with a different GUID, authorized archive access, restoration of A, fresh master and financial evidence, and transition to standalone. Archived checkpoint authority was rejected. A separate unknown-CREATE test blocked retirement without changing the execution claim.

The protected artifacts include deterministic approval, original ledger receipt, invoice jobs, reconciliation, retained financial capture and voucher-version hashes. Physical stock changed only through the intended synthetic dispatches and stayed unchanged when restoring accounting history. These are checks on the disposable role and service boundaries. Production migration, deployment, live Tally operations and real notifications were outside the run.

## Windows and client evidence

The Windows accounting bridge exercised 250 baseline vouchers, a native receipt and bill update, and a fingerprint scan of all 251 retained vouchers. Three successful finalize responses were dropped after commit. A new Windows process using the original SQLite repository and a restarted Django listener recovered the committed checkpoint and did not duplicate voucher versions. Windows process peak working set was 109.5 MB on the full wave, 86.0 MB on the native wave and 99.4 MB on fingerprint fallback. Those waves supplied 347,790, 1,770 and 273,739 bytes of synthetic XML, respectively. The JSON records HTTP request and response sizes and process allocation bytes. The separate master connector fixture staged 1,250 ledgers and 2,500 stock masters through 13 packets with a mocked HTTP handler. A master connector process against an actual Django listener remains unverified.

The Windows suite passed the synthetic XML timeout and circuit checks, malformed and oversized response tests, exact metadata/detail matching, same-marker ordering, duplicate or reordered pages, terminal-count and digest validation, and interrupted admission. The 30-second default XML deadline and 8 MiB response ceiling apply to the provider adapter. Installed-protocol traversal and operation-specific oversized vouchers still need qualification under the Phase 13 provider matrix.

The final bounded Windows rerun also recorded a 32,768-byte SQLite repository at the end of each process. All three end-of-process sidecar samples were zero. Earlier journal growth within each process was outside the measurement. [XML size and identity tests](../../tally-agent/tests/StockFlowTallyAgent.Tests/XmlStabilityTests.cs) · [Windows accounting loopback fixture](../../tally-agent/tests/StockFlowTallyAgent.Tests/SyntheticAccountingSyncTests.cs)

The browser and Flutter suites cover the existing authorization, ordering, dispatch, financial, incident and workspace screens. The client status surfaces show last verified master evidence and failed attempts. The backend exposes synthetic checkpoint strategy, cursor and recovery state as diagnostics. The browser and Flutter screens still lack an end-to-end distinction for all incremental modes, unsupported provider capability and partial coverage. Physical-device verification remains a release condition.

## Regression results

These suites overlap. Each row reports its own scope. The PostgreSQL and SQLite runs use the existing isolated settings harness, local scratch data and disabled live connectors.

| Verification | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 993 | 952 | 0 | 41 |
| Broad SQLite | 993 | 754 | 0 | 239 |
| Focused incremental master and accounting | 15 | 12 | 0 | 3 |
| Finance, reconciliation and protected accounting, including four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduler and fleet, including the fifth Windows bridge | 13 | 13 | 0 | 0 |
| Incremental accounting bridge with three Windows process runs | 1 | 1 | 0 | 0 |
| Historical attribution and PostgreSQL role/relationship guards | 44 | 44 | 0 | 0 |
| Initial cutover and recovery | 15 | 15 | 0 | 0 |
| Lifecycle, readiness and notification suite | 110 | 110 | 0 | 0 |
| Backend compatibility and fences | 33 | 32 | 0 | 1 |
| Separate dispatch contention and duplicate-prevention rehearsal | 1 | 1 | 0 | 0 |
| Commercial, default lifecycle, restored-master, restored-accounting, unknown CREATE and combined Phase 12D3 | 1 each | 1 each | 0 | 0 |
| Windows connector, including declared and streamed response limits | 346 | 344 | 0 | 2 |
| Windows protected recovery | 117 | 117 | 0 | 0 |
| Flutter | 73 | 73 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |

Broad suites skip explicit opt-in rehearsals by design and SQLite additionally skips PostgreSQL-only cases. The historical and initial cutover runs used the enforced `test_stockflow_phase0` identity and enabled their fixture flags separately. The Windows ordinary suite skipped the opt-in fleet bridge and the live-source stock readback. The six synthetic Windows bridges were executed under their respective fixture flags. Desktop build, TypeScript, migration consistency and targeted Flutter analysis passed. Targeted ESLint returned one existing unused-variable warning. SQL for 0053 was reviewed in both directions. Disposable forward and populated reverse-guard tests passed through Django. The raw reverse DDL was retained for review only.

Initial verification exposed errors in the new fixtures and one route import. A non-persisted ledger field was removed from the first bulk-update list. The new late-upload route guard needed the conflict exception import. The master migration test was corrected to restore all current migration leaves after its reverse check. Accounting fixtures were corrected to provide verified deletion history, explicit Windows change markers and one independent balance row per ledger. The cutover harness initially refused an unapproved database alias and passed when rerun in the exact approved environment. The verification table uses the completed reruns.

The code graph was refreshed with `graphify update .`. Python parsing and `git diff --check` passed. Git reported a pre-existing line-ending warning for `frontend/public/sw.js`.

Run the backend labels using the verified scratch `test.ps1 -Postgres` fixture or its temporary SQLite mode. The broad app list is `apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification`. Focused correctness uses `apps.tally.test_master_sync.MasterSyncTests` and `apps.tally.test_accounting_incremental.IncrementalAccountingTests`. Use `test_matched_master_workloads` and `test_matched_financial_workloads` for capacity, with the cohort environment variables in the JSON. Set `STOCKFLOW_PHASE10C_BENCHMARK=phase12` for `test_financial_scale_and_contention` and `test_phase12_mixed_commercial_workload`. The combined commercial and lifecycle case selects `test_phase12c_populated_company_lifecycle` with `STOCKFLOW_PHASE12C_REHEARSAL`, `STOCKFLOW_PHASE12D2_RESTORATION` and `STOCKFLOW_PHASE12D3_COMMERCIAL_REHEARSAL` set to `1`. [Exact rehearsal commands and evidence](examples/PHASE_12D3_LARGE_SCALE_PERFORMANCE_AND_FINAL_INTEGRATION.json)

## Remaining release gates

- The 20-reader p95 and median remain elevated. Larger reports still process substantial retained billing and voucher evidence. The independent-session mixed replay used two simultaneous financial readers with business and background actors. The 1-, 5- and 20-reader measurement used separate reporting waves. A single representative contention ramp that combines 20 readers, current master and accounting increments and dispatch remains outstanding.
- The sustained incident workload proves bounded recovery in this fixture. Representative sustained claim capacity and concurrent worker saturation remain open. The verified delivery authority and pre-send checks remain in force.
- Master fingerprints still travel as one authorized component-census response. Accounting fallback uses pinned pages and reconstructs a full evidence census. Production retention, headroom and recovery bounds remain open, based on the exact source population and operating cadence.
- Installed XML ordering, equal-marker ties, explicit tombstones, snapshot-equivalent pagination, source reset and completeness remain unverified. The installed XML adapter leaves `fromAlterId` unused. StockFlow ODBC lacks verified company GUID, voucher and allocation operations in the required profile. Fingerprint fallback requires positive complete extraction for each installed profile.
- Before production acceptance, separately authorize the disposable restored provider company and independent reviewers. Verify actual installed release and transport, migration ordering, trusted writer roles, backup restoration, exact historical attribution, enrollment and drain, client compatibility and physical devices. Approve configured capacity, freshness, offline dispatch, notifications and retention separately. [Phase 13 prerequisites](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

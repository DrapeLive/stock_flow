# Phase 12A performance remediation and concurrency

Verification date is 1 December 2026. Rehearsals used a disposable loopback PostgreSQL instance, temporary SQLite, mocked broker and notification transports, and synthetic commercial and connector fixtures. All Phase 0 outbound holds apply.

**CONDITIONAL PASS for synthetic development.** Phase 12B can proceed with separate authorization. Production acceptance remains **NO-GO**. The 20-reader reporting median and delivery-claim latency rose in the matched tests, and representative capacity remains unverified. Phase 12D and the final integration and lifecycle regression are required release gates.

## Independent source audit

| Workstream | Root cause measured on the unchanged code | Selected correction |
| --- | --- | --- |
| Financial reports | The normal report entry point took exclusive locks on Brand, all its datasets, the user and the agent. Independent reads for the same agent serialized. The retained-voucher selector also sorts and deduplicates a wide result. | PostgreSQL report transactions use shared row locks in the existing order. Authorization and evidence selection retain the application writer fence. SQLite and transactions owned by an existing caller use the existing path. |
| Master finalization | For 500 existing customer ledgers, the finalization trace included 1,000 customer selects, 1,000 sequence selects, 500 sequence updates, 500 change inserts, and 1,004 savepoint statements. New records also checked potentially unresolved ledger CREATE per row. | Prefetch exact existing associations under lock, express the unresolved CREATE test in the ledger selection, and append the existing ordered customer change records in one scoped sequence allocation. Customer and ledger saves still execute their original hooks and database constraints. |
| Background incidents and delivery | One evaluation selected the same operational connection twice and repeatedly read the same eligible administrators and endpoints for each finding in a scope. Successful claims repeated separate technical, membership and endpoint lookups. | Reuse the already selected connection within its Brand lock. Materialize initial intents for a bounded finding batch with one endpoint query per channel. Successful authorization combines the exact technical and membership checks with endpoint retrieval. Denied paths keep the existing classifications. |

The Ponytail review kept the existing report selectors, connector batch limits, authoritative publication transaction, durable incident and notice models, Celery schedules, claim fences, notifications and database constraints. The selected work uses no new dependency, cache, persisted aggregate or schema. [Phase 12 assessment](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md) · [Phase 10C baseline](PHASE_10C_COMPLETE_SCHEDULER_AND_PERFORMANCE_VERIFICATION_REPORT.md) · [Phase 11A diagnostics](PHASE_11A_UNIFIED_DIAGNOSTICS_AND_READINESS_REPORT.md) · [Phase 11B incidents](PHASE_11B_DURABLE_INCIDENTS_AND_NOTIFICATION_DELIVERY_REPORT.md) · [Phase 11C operator workflow](PHASE_11C_ADMIN_DASHBOARD_ACKNOWLEDGMENT_AND_ESCALATION_REPORT.md)

## Authorization and the financial read boundary

Existing financial regression tests require a request to wait behind an admitted publication, membership or assignment change. A lock-free repeatable-read snapshot could authorize against earlier evidence while an unrelated table writer already holds the Brand fence. Moving the first query into a read-only transaction would change that contract. Phase 12A uses PostgreSQL READ COMMITTED with shared locks on Brand and dataset rows. It then locks and freshly reads the actor and, for an agent, that agent row before constructing the authorized customer queryset. The last necessary authorization lock precedes aggregation and pagination. The report retains those locks through full materialization of the response data. It avoids caching commercial authority at the connection or process level.

A fresh request checks the workspace, membership, selected technical connection and customer relationships again. The report reuses its resolved commercial context only within the shared lock boundary. Write transactions independently load their own context after acquiring the original exclusive locks. Connection, capture and voucher/bill selectors retain their original scope, current and archived boundaries, version selection and independent verified financial sources. The shared row locks protect against competing supported publication, assignment and lifecycle writes and against row updates to the authenticated actor or selected agent. The assertions apply to application transactions under those fences. Archived reads continue to require explicit company selection and historical administrator authorization.

The same-source test compared rendered response bytes using the caller-owned exclusive path and the standalone shared path for live overview, customer, agent, bill and voucher sections, plus an exact archived capture. Two requests using the same active agent completed concurrently. A rendering probe verified that the completed response performed zero deferred financial SQL. [Report authorization and aggregation](../../backend/apps/tally/financial_reporting.py) · [Original writer fence](../../backend/apps/business/datasets.py) · [Customer and nested-group scope](../../backend/apps/tally/customer_workflow.py) · [Exact financial authorization tests](../../backend/apps/tally/test_financial_reporting.py) · [Archived finance](../../backend/apps/tally/financial_archive.py)

## Master publication contract

Existing batches still seal and replay under the original rules. Prefetched customer rows come from the captured ledger IDs under the existing exact connection and workspace generation checks. Invalid reciprocal ownership still fails before a customer can be reassigned. The existing case-insensitive potential outbound CREATE match remains a hold and uses a correlated exact predicate. Customer saving continues to run the original GST propagation, classification, relationship triggers and signal behavior. Retired rows stay outside current ledger selection.

The master publisher temporarily collects only its own customer change records. The change sequence remains locked, versions remain assigned in signal order and events become visible on commit. Transactional incident work follows the original strict path. The batch uses ordinary inserts on fallback if optional sync bookkeeping fails. A partial batch failure rolls its sequence allocation back before fallback. Client-facing scope, event UUIDs, sequencing and audience remain part of the same change contract. The publication stays atomic, including verification, source pointers and preserved prior snapshots. [Finalization](../../backend/apps/tally/services.py) · [Customer publication](../../backend/apps/tally/customer_workflow.py) · [Change allocation](../../backend/apps/sync/events.py) · [Customer signals](../../backend/apps/sync/signals.py)

## Incident and notification contract

The worker selects the operational connection after taking the Brand lock. It reuses that scoped instance within the evaluation. Source evidence, occurrence and revision policy, recurrence, positive resolution, and current/superseded scope still derive from the existing source selectors. The bounded sweep and exact work cursors are unchanged. Eligible new or changed findings persist their endpoint intents inside the same transaction. Each recipient and endpoint remains checked against current authorized tenant membership at selection and independently at claim and preparation. Existing notice policy, acknowledgment, workspace, endpoint version, retry and ambiguous-send checks remain effective. Network I/O remains outside database transactions. [Incident worker](../../backend/apps/tally/incidents.py) · [Diagnostic projection](../../backend/apps/tally/admin_health.py) · [Claim and preparation](../../backend/apps/tally/incident_delivery.py) · [Reminders and escalation](../../backend/apps/tally/incident_notices.py)

## Reproducible benchmark method

Before editing implementation, the unchanged code ran the same fixture, Django API entry points, outbox operations, local database and indexes used for the selected changes. The financial workload includes 100, 300 and 750 customers and bills, with 100, 500 and 1,000 vouchers, and five single-request samples per size. The largest case ran three independent waves at each of one, five and twenty readers. Each wave revalidated the exact rendered body against its stable uncontended fixture. The master test published 500 ledgers three times at each 100/250/500 staging size. Wave one starts with new ledgers at size 100. The other publications recheck stable IDs and associations for the same 500 ledgers. A matched mixed workload exercises ledger groups, stock groups, units, HSN, stock masters and voucher type extraction as part of staging.

Separate incident runs each exercise one and twelve candidates, one and eight administrators, retries and duplicate rechecks, twelve claims, twenty-five recoverable items, reminder and escalation fan-out, and real application order and packing endpoints. The mixed workload uses a barrier for independent sessions with two financial readers, one diagnostics reader, order creation, packing, master and financial publication, incident discovery, notice scheduling, delivery claim and unrelated-tenant activity. Three waves ran on each implementation. Report timing includes authentication, serialization and the request transaction. The execution wrapper counts explicit SQL and savepoints, with in-transaction timings spanning first SQL to observed commit and Brand acquisition through commit. Phase 12A applies nearest-rank p95 only when there are at least twenty measurements.

The local machine was a Windows workstation with Intel Core i5-1235U, 10 cores, 12 logical processors and 16,890,978,304 bytes of RAM. PostgreSQL 18.6 used the same disposable alias and indexes. Full result hashes, SQL grouping, response bytes, lock timings, retained evidence row sizes and sample latency are in the captured JSON. Process peak memory was outside the sampled instrumentation. [Raw and summarized benchmark evidence](examples/PHASE_12A_SYNTHETIC_PERFORMANCE_AND_CONCURRENCY.json)

### Financial reporting

| Concurrent readers | Requests across three waves | Median request | p95 or observed maximum | Median wave completion | Throughput, requests/s |
| --- | ---: | --- | --- | --- | --- |
| 1 | 3 | 1.80 → 1.82 s | 1.94 → 1.91 s | 1.80 → 1.82 s | 0.541 → 0.544 |
| 5 | 15 | 7.25 → 5.93 s | 13.18 → 6.37 s | 13.06 → 6.09 s | 0.383 → 0.820 |
| 20 | 60 | 21.59 → 23.82 s | 52.13 → 26.40 s | 55.03 → 25.73 s | 0.409 → 0.773 |

The 20-reader row uses p95. The smaller cohorts use observed maxima. At 20 readers, maximum Brand lock acquisition fell from 52.12 s to 0.69 s. The first shared-lock trial used 27 SQL statements per report. Reusing the in-transaction commercial context reduced it to 17, compared with 16 before the change. The higher 20-reader median shows that concurrent report computation still needs work. The largest group completed sooner and its tail and lock waits improved. The retained-voucher plan still performs a sort and unique step over 1,600 retained versions. Its plan is captured separately from request latency. The equality and render-boundary tests used the actual authorized report API.

### Master publication

| Ledgers per staged upload | Finalization SQL, median | Finalization time, median | Brand hold through commit, median |
| --- | ---: | --- | --- |
| 100 | 4550 → 1058 | 10.44 → 4.36 s | 8.46 → 2.49 s |
| 250 | 4550 → 1058 | 9.60 → 4.52 s | 7.70 → 2.52 s |
| 500 | 4550 → 1058 | 10.50 → 4.59 s | 8.02 → 2.57 s |

The first 100-row staging case published 500 new ledgers. It went from 5050 to 1058 finalization statements. In the existing-ledger trace, customer selects fell from 1,000 to 501, sequence selects from 1,000 to two, sequence updates from 500 to one, and change inserts from 500 to two. Savepoint and release statements fell from 1,004 to six. Staging remains separately measured and unchanged. All nine publication comparisons matched stable ledger and customer identity, group, mapping-status and classification hashes across runs. The fixtures also tested exact and conflicting replay. The production 500-row limit and the authoritative publication transaction are preserved.

### Incidents and notifications

| Workload | Median SQL executions | Median elapsed |
| --- | ---: | --- |
| One candidate and one administrator | 21 → 20 | 168.08 → 140.74 ms |
| 12 candidates, eight administrators and 96 intents | 76 → 42 | 278.38 → 161.63 ms |
| Identical recheck, 12 candidates | 17 → 16 | 91.81 → 83.39 ms |
| 12 endpoint claims | 72 → 48 | 404.07 → 438.08 ms |
| 25 items recovered in two passes | 433 → 408 | 2422.44 → 2143.05 ms |
| Reminder, seven endpoints | 9 → 9 | 47.20 → 43.97 ms |
| Escalation, one endpoint | 9 → 9 | 43.10 → 40.14 ms |

Median time from Brand lock return through the 12-candidate transaction fell from 270.89 ms to 155.00 ms. The exact order overlap lock wait was 126.69 → 128.89 ms and the packing overlap wait was 128.20 → 123.32 ms. Claim round trips fell by a third. Standalone claim latency increased in the three-wave sample. Denial and preparation still independently check authorization. A separate optimized sample took 140.56 ms and 22 SQL executions to publish a material revision, including three statements to create intents. Positive source resolution took 104.75 ms and 22 SQL executions with no new intents. These transition timings have one sample each.

### Combined workload

| Operation | Median elapsed | Median Brand acquisition |
| --- | --- | --- |
| Order creation | 1857.92 → 1421.97 ms | 1594.67 → 994.22 ms |
| Packing | 1524.07 → 1444.73 ms | 1299.08 → 1136.89 ms |
| Master publication | 1976.65 → 1849.48 ms | 1527.16 → 1352.21 ms |
| Financial publication | 2047.02 → 1605.66 ms | 1718.06 → 1296.63 ms |
| Incident discovery | 2328.32 → 2058.45 ms | 1990.76 → 1764.92 ms |
| Reminder scheduling | 2195.30 → 2121.34 ms | 2023.35 → 1877.58 ms |
| Delivery claim | 193.78 → 188.28 ms | 0.00 → 0.00 ms |
| Unrelated-tenant diagnostics | 1318.02 → 1353.35 ms | 0.00 → 0.00 ms |

Median wave wall time was 2376.50 → 2141.27 ms across three waves each. All operations reached the expected outcomes and unrelated-tenant diagnostics completed independently. Pending synthetic source work was five, seven and nine after the same three waves in each implementation. The separate recovery test drained all 25 controlled work rows in two passes. These waves show the queue behavior at the tested size. Sustained arrival rates and production queue capacity require separate verification. The worst observed order request rose from 1867.95 to 2002.23 ms despite the better median. Writers still serialize under their original fences.

## Preservation, concurrency and rollback

The protected samples compare physical stock and price, the original invoice/customer/order/shipment scope and approved hash, existing ledger and invoice jobs, account history and the original report digest. Master publication preserved exact customer and ledger associations, group and classification and did not advance its prior source on failed finalization. Replaying the accepted publication produced zero extra customer events. The intentionally interrupted bookkeeping batch rolled back the sequence reservation and recovered through the original single-event path. Only the existing sync event table is bulk inserted. The application still saves accounting objects through their original paths.

Independent PostgreSQL sessions exercised financial publication, actor revocation, assignment and workspace movement. Two identical requests for the same agent could overlap while holding the shared read fence. The full lifecycle tests cover retirement, same-company restoration and stale evidence. The protected dispatch and phase 11 fixtures exercise packing, dispatch, exact source correction, acknowledgment, policy change, endpoint transfer, supersession, competing workers and durable recovery. Recorded rejected operations include stale-generation 409, unauthorized and out-of-scope 403/404, and conflicting staged replay 409. Unknown provider execution stays held. The captured samples report zero real push submissions and zero unauthorized outbound accounting operations. [Financial restoration and authorization regression](../../backend/apps/tally/test_financial_lifecycle.py) · [Incident race fixtures](../../backend/apps/tally/test_incidents.py) · [Protected reconciliation](PHASE_8C_COMPLETE_INVOICE_RECONCILIATION_VERIFICATION_REPORT.md)

## Files, schema and verification

- Implementation updates [financial reporting](../../backend/apps/tally/financial_reporting.py), [commercial context](../../backend/apps/business/datasets.py), [customer publication](../../backend/apps/tally/customer_workflow.py), [sync events](../../backend/apps/sync/events.py), [incident worker](../../backend/apps/tally/incidents.py), [diagnostic projection](../../backend/apps/tally/admin_health.py), and [incident delivery](../../backend/apps/tally/incident_delivery.py).
- Verification reuses [benchmark fixtures](../../backend/apps/tally/test_scheduler_performance.py), [financial reporting](../../backend/apps/tally/test_financial_reporting.py), [financial restoration](../../backend/apps/tally/test_financial_lifecycle.py), [master tests](../../backend/apps/tally/tests.py), [dispatch overlap](../../backend/apps/tally/test_dispatch_readiness.py), [disposable race barriers](../../backend/apps/tally/test_company_lifecycle.py) and [incident regressions](../../backend/apps/tally/test_incidents.py).
- The existing database indexes and schema are sufficient for the selected changes. Phase 12A has no new migration, data retention change or alternate deployment path.

### Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 974 | 940 | 0 | 34 |
| Broad SQLite | 974 | 754 | 0 | 220 |
| Unchanged benchmark core | 3 | 3 | 0 | 0 |
| Unchanged matched mixed workload | 1 | 1 | 0 | 0 |
| Unchanged incident wave, each of three runs | 1 | 1 | 0 | 0 |
| First optimized benchmark core | 3 | 3 | 0 | 0 |
| Optimized incident wave, each of three runs | 1 | 1 | 0 | 0 |
| Final financial waves | 1 | 1 | 0 | 0 |
| Final matched mixed workload | 1 | 1 | 0 | 0 |
| Final focused diagnostics, accounting and incident safety | 32 | 32 | 0 | 0 |
| Shared reader and application dispatch/packing overlap | 1 | 1 | 0 | 0 |
| Exact revision and resolution measurement | 1 | 1 | 0 | 0 |
| Existing notification tasks | 12 | 12 | 0 | 0 |
| Invoice Setup and approval | 47 | 47 | 0 | 0 |
| Finance, reporting, restoration and migration | 22 | 22 | 0 | 0 |
| Protected accounting and four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduling, fleet and fifth Windows bridge | 13 | 13 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Windows connector | 339 | 337 | 0 | 2 |
| Invoice recovery | 69 | 69 | 0 | 0 |
| Ledger recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 73 | 73 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |

Counts overlap. The ordinary Windows run skips the opt-in fleet loopback bridge and the live Tally check. The fleet suite exercised the opt-in bridge on the disposable local backend. The historical and financial tests require PostgreSQL relationship and lifecycle behavior. The benchmark tests are opt-in. TypeScript, Flutter analysis, desktop build, Django migration consistency, Graphify refresh and the local whitespace check passed. Targeted ESLint finished with zero errors and one unused-argument warning in the existing incident administration browser test. Live Tally, real notification providers, physical-device trials, production-sized data, and production deployments and migrations remain outside the authorized verification.

## Exact commands

The local harness pointer identifies the existing verified disposable PostgreSQL cluster. The wrapper sets the Django test database name explicitly, uses a loopback-only endpoint and memory broker, and keeps real Tally and accounting write flags disabled. Capture the baseline from the unchanged implementation. Run the candidate commands with the selected changes on the same workstation and local database configuration.

### Disposable benchmark setup

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$src="$r/11c-final-proof"
$dst="$r/12a-benchmark"
if(!(Test-Path "$r/db/PG_VERSION") -or (Get-Content "$src/port") -notmatch '^\d{5}$'){throw 'Disposable PostgreSQL is required'}
if(!(Test-Path $dst)){
  New-Item -ItemType Directory $dst -ErrorAction Stop | Out-Null
  Copy-Item -LiteralPath "$src/test.ps1","$src/port" -Destination $dst -ErrorAction Stop
  (Get-Content -Raw -LiteralPath "$src/phase0_isolated_settings.py").Replace('test_stockflow_phase3d_9b_11c_final_proof','test_stockflow_phase3d_9b_12a_benchmark') | Set-Content -Encoding utf8 -LiteralPath "$dst/phase0_isolated_settings.py"
}
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
```

### Unchanged financial, publication and incident measurements

Run from `backend/`.

```powershell
& "$dst/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_financial_scale_and_contention apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_master_batch_sizes apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2 *> "$dst/baseline.log"
$core=$LASTEXITCODE
for($wave=1;$wave -le 3;$wave++){
  & "$dst/test.ps1" -Postgres apps.tally.test_incidents.IncidentTests.test_repeatable_discovery_claim_and_contention_measurements --verbosity 2 *> "$dst/baseline-incident-$wave.log"
  $core=[Math]::Max($core,$LASTEXITCODE)
}
exit $core
```

### Matched unchanged mixed workload with all components

Run from `backend/`.

```powershell
& "$dst/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2 *> "$dst/baseline-mixed.log"
exit $LASTEXITCODE
```

### First optimized trial and selected master and incident measurement runs

Run from `backend/`.

```powershell
& "$dst/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_financial_scale_and_contention apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_master_batch_sizes apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2 *> "$dst/optimized.log"
$core=$LASTEXITCODE
for($wave=1;$wave -le 3;$wave++){
  & "$dst/test.ps1" -Postgres apps.tally.test_incidents.IncidentTests.test_repeatable_discovery_claim_and_contention_measurements --verbosity 2 *> "$dst/optimized-incident-$wave.log"
  $core=[Math]::Max($core,$LASTEXITCODE)
}
exit $core
```

### Final financial and matched mixed workloads

Run from `backend/`.

```powershell
& "$dst/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_financial_scale_and_contention --verbosity 2 *> "$dst/optimized-report.log"
$finance=$LASTEXITCODE
& "$dst/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2 *> "$dst/optimized-mixed.log"
exit ([Math]::Max($finance,$LASTEXITCODE))
```

### Isolated namespace for regression suites

Run from `backend/`.

```powershell
function New-Phase11CTestHarness([string]$Template,[string]$Name) {
    $r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
    $src="$r/$Template"
    $dst="$r/$Name"
    if((Get-Content "$src/port") -notmatch '^\d{5}$' -or -not (Test-Path "$r/db/PG_VERSION")){throw 'Disposable fixture is unavailable'}
    New-Item -ItemType Directory $dst -ErrorAction Stop | Out-Null
    Copy-Item -LiteralPath "$src/test.ps1","$src/port" -Destination $dst -ErrorAction Stop
    $dbName='test_stockflow_phase3d_9b_'+$Name.Replace('-','_')
    (Get-Content -Raw -LiteralPath "$src/phase0_isolated_settings.py") -replace 'test_stockflow_phase3d_9b_11b_\w+', $dbName | Set-Content -Encoding utf8 -LiteralPath "$dst/phase0_isolated_settings.py"
}
```

### Authorization, rollback, dispatch and transition cost

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$src="$r/11c-final-proof"
$dst="$r/12a-benchmark"
if(!(Test-Path "$r/db/PG_VERSION") -or (Get-Content "$src/port") -notmatch '^\d{5}$'){throw 'Disposable PostgreSQL is required'}
if(!(Test-Path $dst)){
  New-Item -ItemType Directory $dst -ErrorAction Stop | Out-Null
  Copy-Item -LiteralPath "$src/test.ps1","$src/port" -Destination $dst -ErrorAction Stop
  (Get-Content -Raw -LiteralPath "$src/phase0_isolated_settings.py").Replace('test_stockflow_phase3d_9b_11c_final_proof','test_stockflow_phase3d_9b_12a_benchmark') | Set-Content -Encoding utf8 -LiteralPath "$dst/phase0_isolated_settings.py"
}
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_BENCHMARK=''
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
$env:STOCKFLOW_PHASE11A_REHEARSAL='1'
$env:STOCKFLOW_PHASE11B_REHEARSAL='1'
& "$dst/test.ps1" -Postgres apps.tally.test_financial_reporting apps.tally.tests.SyncFlowTests apps.tally.test_incidents apps.tally.test_admin_health apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2 *> "$dst/targeted-final.log"
$status=$LASTEXITCODE
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12-overlap'
& "$dst/test.ps1" -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_concurrent_dispatch_creates_one_invoice_and_no_duplicate_history --verbosity 2 *> "$dst/dispatch-overlap.log"
$status=[Math]::Max($status,$LASTEXITCODE)
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
& "$dst/test.ps1" -Postgres apps.tally.test_incidents.IncidentTests.test_repeatable_discovery_claim_and_contention_measurements --verbosity 2 *> "$dst/transition-cost.log"
exit ([Math]::Max($status,$LASTEXITCODE))
```

### Broad PostgreSQL

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-final-regression' '12a-final-pg'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/12a-final-pg/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 2 --parallel 4 *> "$r/12a-final-pg/full.log"
exit $LASTEXITCODE
```

### Broad SQLite

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-final-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/12a-sqlite.log"
exit $LASTEXITCODE
```

### Financial lifecycle, reporting and migrations

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-acceptance' '12a-finance'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/12a-finance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/12a-finance/full.log"
exit $LASTEXITCODE
```

### Protected accounting and four Windows bridges

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-roundtrip' '12a-bridges'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests='test_phase7b_exact_readback_replay_conflict_and_atomic_rollback test_phase7b_competing_claim_expiry_and_holds test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot test_phase7c_complete_windows_lifecycle test_phase7c_stock_missing_discrepancy_and_duplicates test_phase7c_scope_rollback_and_duplicate_report_race test_phase7c_identity_and_atomic_observation test_phase8a_capture_exact_quantity_and_review_preserves_stock test_phase8a_scopes_missing_policy_and_legacy_fences test_phase8a_decision_and_observation_rollback_and_review_races test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock test_phase8b_complete_correction_and_explicit_settlement test_phase8b_replacement_authority_and_unknown_outcomes test_phase8b_optional_settlement_and_atomic_races test_phase8b_credential_workspace_and_identity_races test_phase8b_windows_replacement_connector_exports_only_the_original_voucher test_phase8c_reconciliation_journal_and_new_cycle'.Split() | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/12a-bridges/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/12a-bridges/final.log"
exit $LASTEXITCODE
```

### Scheduling, fleet and fifth Windows bridge

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-smoke' '12a-fleet'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
$env:PYTHONUNBUFFERED='1'
& "$r/12a-fleet/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/12a-fleet/full.log"
exit $LASTEXITCODE
```

### Historical acceptance and initial cutover

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/12a-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/12a-history.log"
$historyExit=$LASTEXITCODE
exit ([Math]::Max($cutoverExit,$historyExit))
```

### Windows connector, recovery and desktop

Run from the repository root.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/12a-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/12a-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/12a-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/12a-desktop.log"
exit $LASTEXITCODE
```

### Notification compatibility

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-final-sqlite/test.ps1" apps.notification --verbosity 2 *> "$r/12a-notification.log"
exit $LASTEXITCODE
```

### Invoice Setup and approval

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-focus' '12a-approval'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
& "$r/12a-approval/test.ps1" -Postgres apps.tally.test_approval --verbosity 1 *> "$r/12a-approval/full.log"
exit $LASTEXITCODE
```

### Flutter and analysis

Run from `mobile/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter test --no-pub test/tally_incidents_test.dart test/tally_diagnostics_test.dart test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/12a-final-flutter.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
flutter analyze --no-pub lib/features/tally/tally_incidents_screen.dart lib/features/tally/tally_diagnostic_navigation.dart lib/features/tally/tally_diagnostics_screen.dart lib/core/notifications/push_service.dart lib/core/router/app_router.dart test/tally_incidents_test.dart test/tally_diagnostics_test.dart *> "$r/12a-final-flutter-analysis.log"
exit $LASTEXITCODE
```

### Browser, TypeScript and targeted lint

Run from `frontend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/12a-final-browser.log"
$vitest=$LASTEXITCODE
npx tsc --noEmit *> "$r/12a-final-ts.log"
$ts=$LASTEXITCODE
npx eslint 'app/(admin)/admin/tally/incidents/[incidentId]/page.tsx' 'app/(admin)/admin/tally/health.ts' 'app/(admin)/admin/tally/page.tsx' 'app/(admin)/admin/profile/page.tsx' public/sw.js tests/lib/incidentPush.test.ts tests/lib/tallyIncidentAdministration.test.tsx *> "$r/12a-final-lint.log"
exit ([Math]::Max($vitest,[Math]::Max($ts,$LASTEXITCODE)))
```

### Migration consistency

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/12a-migrations.log"
exit $LASTEXITCODE
```

### Graph and patch integrity

Run from the repository root.

```powershell
graphify update .
git diff --check
```

## Phase 12B and production readiness

Phase 12B is ready for separately authorized synthetic workflow integration. Keep the verified writer and accounting fences and the Phase 0 holds. Measure report computation and retained version selection under realistic concurrency, confirm larger publication sizes, and capture sustained incident arrival and delivery processing. The 20-reader median and claim latency observation are separate capacity limits. A single workstation and three waves establish local behavior.

Phase 12D adds mandatory incremental synchronization and large-scale verification under separate authorization. GUID and AlterID are extractable identifiers in supported XML reads, and installed third-party ordering, tombstone visibility, paging and completeness still need positive proof. The current XML wrapper ignores its marker input and the current ODBC adapter rejects verified GUID lookup, vouchers and bill allocations. Live synchronization and production acceptance remain **NO-GO** pending installed-provider evidence, the outstanding capacity work, Phase 12D and a final integration and lifecycle regression after it. [Detailed Phase 12D gates](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md#12d-incremental-synchronization-and-large-scale-data-verification) · [Project roadmap](TALLY_INTEGRATION_COMPLETE_AUDIT.md#21-prioritized-development-roadmap)

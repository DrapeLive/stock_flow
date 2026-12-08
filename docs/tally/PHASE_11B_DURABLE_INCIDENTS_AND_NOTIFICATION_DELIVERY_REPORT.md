# Phase 11B durable incidents and notification delivery

Verification date is 1 December 2026. The implementation and rehearsals use disposable PostgreSQL, temporary SQLite, simulated broker failures and mocked push transports. [Captured lifecycle and performance evidence](examples/PHASE_11B_SYNTHETIC_INCIDENT_AND_DELIVERY_LIFECYCLE.json)

**CONDITIONAL PASS for synthetic development.** Phase 11B adds current and historical incident evidence, recoverable notification work and privacy-preserving incident navigation. Phase 11C can use this foundation for authorized synthetic development. Production use and actual Tally operations remain **NO-GO**. The Phase 11B processing gate and reason allowlist default to disabled.

## Phase 11A prerequisite audit

| Prerequisite | Assessment |
| --- | --- |
| Bounded diagnostics | The administration page still evaluates up to 24 candidates per source class. Summary counts apply to that evaluated set. The incident worker uses separately persisted discovery cursors and exact source batches, with scope-specific query filters beyond the page. |
| Snapshot authorization | Current diagnostic and incident reads share fresh authenticated administrator membership and the existing workspace precondition. PostgreSQL uses a read-only repeatable-read snapshot and takes no Brand write lock on either read surface. |
| Identity and evidence | Phase 11A numbering and tax-ledger findings can have identical evidence fingerprints. Incident deduplication uses the full diagnostic identity and lifecycle occurrence. This phase adds accounting period and relevant fleet installation references to identity. Separate reports held by the same installation remain distinct. |
| Correction assessment | The durable revision includes the detailed correction assessment in its material fingerprint. An updated evidence timestamp alone for previously observed catalog evidence does not create a new incident revision. The original finding remains open until the scoped settlement is committed. |
| Accounting and financial prerequisites | Invoice Setup keeps the read-only preview. Independent financial capture and verified master selection remain separate. Incident work calls Phase 11A selectors and proof helpers, with no provider calls or independent accounting rules. |

[Phase 11A verification](PHASE_11A_UNIFIED_DIAGNOSTICS_AND_READINESS_REPORT.md) · [Shared diagnostic rules](../../backend/apps/tally/admin_health.py) · [Incident evaluation](../../backend/apps/tally/incidents.py)

## Reuse and confirmed defects

The Ponytail review kept the Phase 11A selectors, commercial scope checks, Brand lock, registration and subscription storage, Celery and beat, FCM and web-push transports, sync change feed and corrective navigation. It found that the dashboard sample could miss eligible items, the evidence fingerprint could conflate independent reasons, and callback-only submission could lose delivery after a committed source change. A separate bounded work queue, an occurrence-and-revision identity, and transactional endpoint intents address those gaps without a second readiness engine or notification service. All changes use existing dependencies.

## Durable occurrences and exact evaluation

An occurrence has an opaque UUID, a deterministic diagnostic identity, a monotonically increasing occurrence number for that identity, and a current revision number. The scope includes Brand, dataset, connection and workspace revision. The retained finding contains the entity, reason, operation, review cycle, applicable period or pause, severity, effect and bounded proof. A database uniqueness constraint permits a single open occurrence for an identity. Separate revision rows retain opened, changed, resolved and superseded transitions. Repeating verified evidence updates the latest observation time. Material proof changes create a revision. Verified resolution retains its proof. A recurrence uses a new UUID and occurrence number. New review cycles and pauses have independent diagnostic identities.

The evaluator distinguishes present, cleared, incomplete, unsupported, unavailable, denied and superseded outcomes. A positive current source check or retained authorized settlement proves resolution. A bounded omission, a 404, failed read, missing connection, unsupported transport, or an incomplete later capture supplies no proof of clearance. An older held provider result remains held after credential changes. A changed pause or workspace supersedes obsolete work and pending deliveries. It does not record an accounting correction. When independent configured prerequisites or exact proof are missing, the system conservatively retains the open occurrence.

| Rehearsed source | Observed behavior |
| --- | --- |
| HSN beyond the page sample | Recovered from a bounded catalog sweep, committed one occurrence and intent, retained a material change, held through unverified replacement evidence, resolved on exact verified correction and opened a second occurrence on recurrence. |
| Sales numbering, tax ledger and customer ledger | Separately scoped findings and distinct diagnostic identities, including the two configuration findings that share an evidence fingerprint. |
| Invoice unknown CREATE and discrepancy | Unknown CREATE stayed held. A matching readback supplied a separate correction assessment. An authorized settlement audit resolved the discrepancy. Later contradictory evidence opened a separately scoped review cycle. |
| Financial failure and periods | Failed outstanding capture retained the preceding verified evidence. Current-generation financial capture manifests establish independent period identities. The exact period filter applies before the bounded recheck, so findings from other periods cannot displace an eligible resolution. |
| Fleet reports and pause | Pending ledger and invoice reports remained separate for the same enrolled installation. Replacement of the pause superseded the old pause incident while preserving its revisions. |
| Generation and access | Advancing the workspace kept prior incident history and superseded the open occurrence. A stale header returned 409. A fresh request using the original push identifier returned 404. Explicitly authorized historical access retained the old evidence. |

## Complete, bounded discovery

Existing commercial changes, invoice observation and settlement, fleet audits, approved stock mapping and setup changes, and master and financial publication persist scoped work when their source transaction is active. The existing sync change feed still supplies invalidation. Eligible transactional work is registered before commit, and a best-effort Celery kick runs after commit. Each coalesced work row carries the current generation, lane, exact entity when available and a queue version. A delayed or duplicate event requests another authoritative current evaluation. Its payload supplies no writeable evidence or observation timestamp.

A task on the existing Celery beat schedule recovers persisted work and delivery intents. A periodic sweep has durable lane, cursor, upper bound and completed-cycle metadata. It visits the current catalog, customers, invoices, jobs, operational orders, and scoped finance and fleet evidence in batches of at most 12. Current finance periods are discovered from capture manifests. The cursor holds the captured upper bound for each lane across interrupted runs, so appending records does not starve the rest of that pass. The worker also saves a cursor when more than 12 formerly open conditions in a source batch need exact rechecks, including when earlier conditions lack positive proof. Work without a transactional invalidation is found on subsequent sweeps. Conditions that open and clear entirely between committed evaluations can be missed. A completed sweep records traversal. Individual sources may still be unavailable or ineligible for clearance.

Workers lock the existing Brand row before locking their work and evaluating narrow source evidence. The commit reuses that generation fence. Tests exercise the application lock shared by commercial and accounting paths. Independent direct database writers are outside that guarantee. Provider calls and financial dashboard aggregation are absent from the incident transaction. [Sweep and evaluation](../../backend/apps/tally/incidents.py) · [Existing sync invalidation](../../backend/apps/sync/events.py) · [Recovery tasks](../../backend/apps/tally/tasks.py)

## Notification intent, policy and transport recovery

Opening or materially revising an eligible occurrence writes its revision and delivery intents in the same transaction. Each intent is unique by revision, authorized recipient, channel and enrolled endpoint. Multiple devices receive independent outcomes. Subscription or token content stays in the pre-existing models. The synthetic policy requires an explicit allowlist of blocking reasons and active tenant administrators who already have a destination. Agents, platform users without tenant notification approval, and assumed finance roles receive no automatic incident push. Informational approval, expected Optional status, and normal progress are ineligible. The feature and policy are disabled in default settings.

The existing web-push and FCM primitives supply the only transports. The worker uses a short per-endpoint database claim, then releases its transaction before external I/O. It checks fresh Brand, workspace, technical scope, incident revision, recipient membership and endpoint ownership before attempting delivery. The lease and claim token fence completion. A started attempt whose outcome is lost remains explicitly ambiguous after lease expiry. The prescribed synthetic retry delays are 15, 60, 300 and 900 seconds, with five attempts maximum. Permanent invalid endpoints are removed only if the original subscription identity and owner still match. An unavailable broker or process can leave work pending. The next periodic pass recovers it from the database.

Delivery states distinguish pending, processing, retry, accepted, permanent, exhausted, superseded, revoked and endpoint suppression. Successful provider acceptance is a transport result. The client may see duplicates if a push is accepted before the worker can commit the result. A stable revision identifier and opaque incident UUID keep duplicate taps safe, and web push uses the revision identifier as its notification tag. Authorization can change after the final pre-send check and before transport acceptance. Generic lock-screen text limits exposure during that race. The application reauthorizes before displaying incident data. Previously accepted notifications cannot be recalled. Existing unrelated notices retain their prior behavior. When the synthetic path owns an invoice observation or settlement, it registers durable work in place of the prior best-effort notice for that occurrence. [Delivery fencing](../../backend/apps/tally/incident_delivery.py) · [Shared transports](../../backend/apps/notification/tasks.py)

## Authorized incident surface

`GET /api/tally/incidents/` uses existing page and filter conventions. `GET /api/tally/incidents/<opaque-uuid>/` returns the occurrence, evidence, paginated revisions and aggregated delivery status. The default scope requires the current active generation. The administrator can explicitly request retained history using `history=true`. Membership and the current workspace are still revalidated. Historical detail suppresses corrective navigation. Explicitly scoped platform administrators may read. Assigned agents, former agents, foreign tenants and disabled administrators are rejected.

Flutter exposes **Tally Integration → Diagnostics → Incidents**, with current and retained lists and a read-only detail. Existing corrective screens open only after a fresh incident read. The Flutter push router and web service worker accept only a validated opaque incident ID for this destination. The browser incident page pins the current workspace and reauthorizes through the same API. Phase 11C acknowledgment, escalation and dashboard workflow are outside this implementation. [Incident views](../../backend/apps/tally/incident_views.py) · [Flutter incidents](../../mobile/lib/features/tally/tally_incidents_screen.dart) · [Web push routing](../../frontend/public/sw.js)

## PostgreSQL concurrency, rollback and preservation

Separate PostgreSQL sessions competed to consume one exact work row. Only one processed it and created an occurrence. The tests also fence material rechecks after concurrent source correction, expire claims before and after a possible send, suppress revoked recipients, reject old completion after supersession, and verify independent endpoints. Source-work failure, incident creation failure, revision failure, delivery intent failure, resolution failure, claim failure and terminal-result failure are injected. A failed transaction preserves the old evidence and recoverable work. The original physical stock, prices, approved invoice, ledger and voucher provenance, reconciliation decisions, prior published financial evidence and fleet records remain intact. Diagnostic and delivery operations create zero outbound accounting operations. No business push was sent.

## Performance and release gates

The final disposable PostgreSQL run measured catalog discovery, exact-source rechecks, endpoint intent creation, backlog recovery and overlap with real application order and packing endpoints on synthetic data. Batch timings include the database transaction. The intent submeasurement is included in the discovery total.

| Candidates / enrolled recipients | New intents | Discovery SQL / time | Intent SQL / time | Identical recheck SQL / time | Brand lock acquire / lock return through transaction |
| --- | ---: | --- | --- | --- | --- |
| 1 / 1 | 1 | 21 / 124.03 ms | 3 / 14.04 ms | 17 / 125.36 ms | 0.52 / 118.73 ms |
| 12 / 8 | 96 | 76 / 246.48 ms | 36 / 123.77 ms | 17 / 73.54 ms | 0.66 / 240.84 ms |

- Measured discovery throughput was 8.1 and 48.7 candidates/s in the two fixtures. Identical rechecks generated zero new delivery intents. Twelve endpoint claims used 24 SQL executions in 56.05 ms, about 214.1 claims/s.
- A 25-item backlog recovered in two runs of 20 and 5, costing 431 SQL executions and 2.468 s. This is a reconciliation measurement with the transport path stubbed.
- The order creation request returned 201 in 340.54 ms, including 177.95 ms in its Brand-lock acquisition. Packing returned 200 in 390.54 ms, including 197.88 ms acquiring that lock. The corresponding incident holder intervals from lock return through commit were 215.73 ms and 268.79 ms in the instrumented overlap.
- The fixture retained 38 incident rows (11,448 bytes), 38 revisions (49,952 bytes), and 97 intents (10,277 bytes), measured with PostgreSQL row sizes excluding indexes and table overhead.

These are measurements from one isolated run. Recipient enrollment affects intent write cost, and the same-Brand order and packing delays are material. The worker cap, the absence recheck cursor, and external I/O outside the locks bound the observed operations. Production capacity needs representative concurrency and recipient counts.

The Phase 11A read architecture remains bounded and read-only. Phase 10C financial reports reached 39.62 seconds p95 at 20 synthetic concurrent readers, and the 500-row master finalization sample used 4,550 SQL executions. Both remain production release blockers. Phase 11B introduces bounded write-side locking for verified incidents and measures its effect separately. An installed-provider rehearsal, approved tenant alert policy, operational rollout, and representative production capacity evidence are still required. Business owners still need to decide eligible reasons, offline and freshness thresholds, recipient cohorts, channel preferences, retention periods, and the owner of acknowledgment or escalation. [Phase 10C contention and queries](PHASE_10C_COMPLETE_SCHEDULER_AND_PERFORMANCE_VERIFICATION_REPORT.md#financial-reports-brand-lock-and-retained-evidence)

## Migration and implementation files

Migration 0050 adds the occurrence, revision, per-endpoint intent and coalesced work tables. Existing subscription storage has no occurrence, transition, endpoint delivery fence or recovery cursor. The additive migration keeps original user and subscription identities and starts with empty incident tables. Forward and reverse SQL were inspected. Django's reverse migration executes the Python evidence guard before any table drop, and the populated rehearsal confirmed that the guard rejects downgrading when evidence or queued work exists. Applying printed reverse SQL directly would bypass the Python guard. Existing delivery status and evidence retention policies require explicit business approval.

- [Migration 0050](../../backend/apps/tally/migrations/0050_diagnostic_incidents.py) and [incident persistence](../../backend/apps/tally/incident_models.py).
- [Discovery and lifecycle](../../backend/apps/tally/incidents.py), [delivery](../../backend/apps/tally/incident_delivery.py), [Celery recovery](../../backend/apps/tally/tasks.py), [incident routes](../../backend/apps/tally/urls.py) and [read surface](../../backend/apps/tally/incident_views.py).
- [Diagnostic identity](../../backend/apps/tally/admin_health.py), [fleet record scope](../../backend/apps/tally/fleet.py), [configured source invalidations](../../backend/apps/tally/incident_signals.py), [commercial events](../../backend/apps/sync/events.py), [master publication](../../backend/apps/tally/services.py), [financial publication](../../backend/apps/tally/financial_capture.py), [invoice observation](../../backend/apps/tally/invoice_rehearsal.py) and [settlement](../../backend/apps/tally/invoice_reconciliation.py).
- [Flutter route and lookup](../../mobile/lib/core/router/app_router.dart), [push routing](../../mobile/lib/core/notifications/push_service.dart), [navigation validation](../../mobile/lib/features/tally/tally_diagnostic_navigation.dart), [incident screen](../../mobile/lib/features/tally/tally_incidents_screen.dart), [web detail](<../../frontend/app/(admin)/admin/tally/incidents/[incidentId]/page.tsx>) and [service worker](../../frontend/public/sw.js).
- [Synthetic incident tests](../../backend/apps/tally/test_incidents.py), [reconciliation rehearsal](../../backend/apps/tally/test_dispatch_readiness.py), [Flutter tests](../../mobile/test/tally_incidents_test.dart) and [web routing tests](../../frontend/tests/lib/incidentPush.test.ts).

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 968 | 935 | 0 | 33 |
| Broad SQLite | 968 | 753 | 0 | 215 |
| Phase 11B incident and reconciliation rehearsal | 7 | 7 | 0 | 0 |
| Earlier focused PostgreSQL | 484 | 476 | 1 | 7 |
| Existing notification tasks | 12 | 12 | 0 | 0 |
| Invoice Setup and approval compatibility | 47 | 47 | 0 | 0 |
| Financial and migration | 21 | 21 | 0 | 0 |
| Protected accounting and four Windows bridges | 39 | 39 | 0 | 0 |
| Scheduler, fleet and fifth Windows bridge | 13 | 13 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Windows connector | 339 | 337 | 0 | 2 |
| Invoice recovery | 69 | 69 | 0 | 0 |
| Ledger recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 72 | 72 | 0 | 0 |
| Final Flutter incidents and diagnostics | 5 | 5 | 0 | 0 |
| Browser Vitest | 85 | 85 | 0 | 0 |

Counts overlap and should be read per row. The extra six PostgreSQL incident tests are skipped on SQLite. The ordinary Windows suite skips the opt-in fifth bridge and the live Tally check. The scheduler/fleet row ran the opt-in bridge against disposable PostgreSQL. The history and cutover commands used the existing isolated historical settings.

The earlier focused run and an aborted broad run exposed an incorrect fixture assumption that historical cleanup completes in a single pass. The corrected rehearsal verifies immediate rejection on the current route and consumes bounded batches until all obsolete occurrences are superseded. The PostgreSQL parallel runner aborted without aggregate results when it tried to carry that assertion traceback between workers without its optional traceback serializer. The clean 968-test broad rerun completed with zero failures.

During development, two delivery tests initially failed to enter their mocked context due to a test-expression typo. A legacy FCM mock also expected the token to be assigned after message construction, which the shared helper now preserves. A repeat reused a database name during teardown and the first backlog measurement counted two unrelated work rows. Distinct database names and an isolated item backlog corrected those fixture failures. A subsequent run exposed the finance period selection defect. Exact period filtering now precedes the bound. The final rehearsal passed both the delivery and independent period assertions.

Django migration consistency, forward and reverse SQL inspection, the Windows desktop build, TypeScript, targeted ESLint, and strict Flutter analysis passed. Graphify refreshed with warnings on generated C# and files outside its extractor's symbol model. `git diff --check` passed. Live Tally, real push providers and business recipients, installed-provider rollout, provisioning, production data operations and production-scale validation were outside the authorized scope.

## Verification commands

### Durable lifecycle, concurrency, rollback and performance

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
New-Item -ItemType Directory -Path "$r/11b-final-lifecycle" -ErrorAction Stop | Out-Null
Copy-Item -LiteralPath "$r/11b-final-bench-final/test.ps1","$r/11b-final-bench-final/port" -Destination "$r/11b-final-lifecycle" -ErrorAction Stop
$isolated=Get-Content -Raw -LiteralPath "$r/11b-final-bench-final/phase0_isolated_settings.py"
$isolated.Replace("test_stockflow_phase3d_9b_11b_final_bench_final","test_stockflow_phase3d_9b_11b_final_lifecycle") | Set-Content -Encoding utf8 -LiteralPath "$r/11b-final-lifecycle/phase0_isolated_settings.py"
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED='1'
$env:STOCKFLOW_PHASE11B_REHEARSAL='1'
& "$r/11b-final-lifecycle/test.ps1" -Postgres apps.tally.test_incidents apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2 *> "$r/11b-final-lifecycle/final.log"
exit $LASTEXITCODE
```

### Broad PostgreSQL

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
New-Item -ItemType Directory -Path "$r/11b-final-broad" -ErrorAction Stop | Out-Null
Copy-Item -LiteralPath "$r/11b-final-regression/test.ps1","$r/11b-final-regression/port" -Destination "$r/11b-final-broad" -ErrorAction Stop
$isolated=Get-Content -Raw -LiteralPath "$r/11b-final-regression/phase0_isolated_settings.py"
$isolated.Replace('"test_stockflow_phase3d_9b_11b_final_regression"','"test_stockflow_phase3d_9b_11b_final_broad"') | Set-Content -Encoding utf8 -LiteralPath "$r/11b-final-broad/phase0_isolated_settings.py"
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11b-final-broad/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 2 --parallel 4 *> "$r/11b-final-broad/full.log"
exit $LASTEXITCODE
```

### Broad SQLite and notification compatibility

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-final-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/11b-final-sqlite/full.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
& "$r/11b-final-sqlite/test.ps1" apps.notification --verbosity 2 *> "$r/11b-final-notification.log"
exit $LASTEXITCODE
```

### Focused PostgreSQL

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11b-focus/test.ps1" -Postgres apps.tally.test_incidents apps.tally.test_admin_health apps.tally.test_scheduler_verification apps.tally.test_scheduler_performance apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/11b-focus/full.log"
exit $LASTEXITCODE
```

### Invoice Setup and approval compatibility

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED='1'
& "$r/11b-final-focus/test.ps1" -Postgres apps.tally.test_approval --verbosity 1 *> "$r/11b-approval.log"
exit $LASTEXITCODE
```

### Financial and migration

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11b-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/11b-acceptance/full.log"
exit $LASTEXITCODE
```

### Protected accounting and four Windows bridges

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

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
& "$r/11b-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/11b-roundtrip/final.log"
exit $LASTEXITCODE
```

### Scheduler, fleet and fifth Windows bridge

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
$env:PYTHONUNBUFFERED='1'
& "$r/11b-smoke/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/11b-smoke/full.log"
exit $LASTEXITCODE
```

### Initial cutover and historical acceptance

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/11b-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/11b-history.log"
$historyExit=$LASTEXITCODE
exit ([Math]::Max($cutoverExit,$historyExit))
```

### Windows connector, invoice and ledger recovery, and desktop build

Run from the repository root with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/11b-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/11b-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/11b-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/11b-desktop.log"
exit $LASTEXITCODE
```

### Selected Flutter

Run from `mobile/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
dart format lib/features/tally/tally_diagnostics_screen.dart test/tally_diagnostics_test.dart
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter test --no-pub test/tally_incidents_test.dart test/tally_diagnostics_test.dart test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/11b-flutter.log"
exit $LASTEXITCODE
```

### Final Flutter screen, routing and analysis

Run from `mobile/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
dart format lib/features/tally/tally_incidents_screen.dart test/tally_incidents_test.dart
flutter test --no-pub test/tally_incidents_test.dart test/tally_diagnostics_test.dart *> "$r/11b-final-client.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
flutter analyze --no-pub lib/features/tally/tally_incidents_screen.dart lib/features/tally/tally_diagnostic_navigation.dart lib/features/tally/tally_diagnostics_screen.dart lib/core/notifications/push_service.dart lib/core/router/app_router.dart test/tally_incidents_test.dart *> "$r/11b-final-client-analysis.log"
exit $LASTEXITCODE
```

### Browser, TypeScript and lint

Run from `frontend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/11b-browser.log"
$vitest=$LASTEXITCODE
npx tsc --noEmit *> "$r/11b-ts.log"
$ts=$LASTEXITCODE
npx eslint 'app/(admin)/admin/tally/incidents/[incidentId]/page.tsx' public/sw.js tests/lib/incidentPush.test.ts *> "$r/11b-lint.log"
exit ([Math]::Max($vitest,[Math]::Max($ts,$LASTEXITCODE)))
```

### Django migration consistency and SQL

Run from `backend/` with the verified disposable test harness. The pointer resolves to the temporary harness root created for the isolated local PostgreSQL instance.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/11b-migrations.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
$env:STOCKFLOW_PHASE0_TEST_ROOT="$r/11b-acceptance"
$env:STOCKFLOW_PHASE0_POSTGRES='1'
$env:PYTHONPATH="$r/11b-acceptance"
$env:SECRET_KEY='isolated-stockflow-phase0-fixture'
$env:DEBUG='False'
$env:DB_NAME='unused'
$env:DB_USER='unused'
$env:DB_PASSWORD='unused'
$env:DB_HOST='127.0.0.1'
$env:DB_PORT='1'
$env:CELERY_BROKER_URL='memory://'
$env:CHANNEL_REDIS_URL='memory://'
$env:FIREBASE_CREDENTIALS=''
$env:TALLY_OUTBOUND_WRITES_ENABLED='False'
$env:TALLY_INVOICE_WRITES_ENABLED='False'
$env:TALLY_LEDGER_WRITES_ENABLED='False'
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0050 --settings=phase0_isolated_settings *> "$r/11b-sql-forward.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0050 --backwards --settings=phase0_isolated_settings *> "$r/11b-sql-reverse.log"
exit $LASTEXITCODE
```

### Graph and whitespace

Run from the repository root.

```powershell
graphify update .
git diff --check
```

## Phase 11C handoff

Phase 11C needs explicit synthetic authorization. The administrator dashboard can build on the scoped list, detail and history with visible coverage and delivery uncertainty. Acknowledgment needs its own actor, occurrence/revision and time, with authorization revalidation and replay handling. It cannot change the authoritative source condition. Reminders and escalation require approved recipients, timers, tenant and historical policies, and a durable scheduling and deduplication contract. [Phase 11C prerequisites](PHASE_11_ADMIN_DIAGNOSTICS_AND_NOTIFICATION_GAP_ANALYSIS.md#phase-11c-prerequisites)

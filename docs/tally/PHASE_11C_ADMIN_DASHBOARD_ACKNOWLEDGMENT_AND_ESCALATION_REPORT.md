# Phase 11C administrator dashboard, acknowledgment and escalation

Verification date is 1 December 2026. Tests use disposable PostgreSQL, temporary SQLite, deterministic synthetic clocks and mocked broker and push behavior. Actual Tally, all outbound accounting operations and production access remain **NO-GO**. [Executed synthetic evidence](examples/PHASE_11C_COMPLETE_DIAGNOSTIC_AND_NOTIFICATION_LIFECYCLE.json)

**Phase 11C and overall Phase 11 have a conditional pass for synthetic development.** Phase 12 may begin with separately authorized synthetic performance work. The worker gate, initial alert allowlist and notice registry default to disabled or empty. Production use, actual provider operations and live release remain **NO-GO**.

## Independent Phase 11A and 11B audit

| Requirement | Source and verification |
| --- | --- |
| Proactive readiness | The Phase 11A projection still calls the existing scoped checks for connector identity/contact, accounting setup, customer ledger, stock/HSN/GST/units, invoice approval/Optional state, reconciliation, independent finance, fleet and switching. Invoice Setup defaults to the read-only preview. Dispatch and approval retain their own authoritative gates. |
| Identity and material evidence | Diagnostic identities include exact reason, scope, source, review cycle, financial period or fleet record as applicable. An evidence hash can be shared by separate reasons. The incident occurrence and material revision constraints preserve one open occurrence per identity. Exact repeats write no extra revision or intent. |
| Bounded read and complete traversal | The live collection samples up to 24 candidates per source. The incident store uses separately persisted 12-candidate scoped pages and a resumption cursor for old open conditions. A current-tenant summary counts persisted incidents and uses the same read-only repeatable-read transaction as the sample. |
| Source and intent consistency | Existing transactional invalidations queue recoverable source work. Positive rechecks run under the current Brand fence. Committed transitions, revisions, initial endpoint intents and scheduled stages have one transaction boundary. Celery remains a latency optimization and periodic recovery mechanism. |
| Delivery and authorization | The original lease and claim fence still retain ambiguity if a worker loses a result after possible send. Phase 11C checks access at claim and at preparation. Endpoint version checks catch replacement, and separate intents retain independent outcomes. Transport acceptance and administrator acknowledgment have different records. |
| Generation and clients | Current access excludes obsolete scope immediately. Explicit historical review remains read only, including a current incident opened through the historical view. The client uses exact workspace and auth versions and suppresses stale asynchronous responses. |
| Disabled policy and related regression | Processing and automatic initial reasons remain disabled in default settings. The new notice-policy registry is empty. The exact corrected earlier focused PostgreSQL suite passed on the Phase 11B baseline, including bounded historical cleanup. |

[Phase 11A verification](PHASE_11A_UNIFIED_DIAGNOSTICS_AND_READINESS_REPORT.md) · [Phase 11B verification](PHASE_11B_DURABLE_INCIDENTS_AND_NOTIFICATION_DELIVERY_REPORT.md) · [Projection](../../backend/apps/tally/admin_health.py) · [Lifecycle](../../backend/apps/tally/incidents.py) · [Delivery](../../backend/apps/tally/incident_delivery.py)

The Ponytail review kept the existing diagnostic engine, scope and lock primitives, incident revisions, subscription storage, delivery worker and retry logic, Celery beat and admin navigation. Migration 0051 adds only the missing acknowledgment identity, staged notice identity, endpoint version and failure timestamp. Existing accounting engines, scheduling infrastructure and dependencies serve the new paths unchanged.

## Confirmed defects and corrections

- A Phase 11B HSN resolution kept the invalid finding and a Boolean. New resolved revisions keep the original evidence and a separate positive proof with exact item, mapping, verified stock master, current master publication, corrected HSN and unit, evidence digest, scope and evaluation time. Existing Phase 11B resolutions retain their original evidence and are labeled as lacking the newer proof format. There is no synthetic reconstruction of historical proof.
- A Phase 11B delivery could be leased before checking current recipient and endpoint ownership. The worker now checks both at claim and independently at preparation immediately before transport. New intents pin the endpoint update version. Previously recorded intents keep their original identity and use their existing ownership fence.
- The prior incident view exposed aggregate state without a durable operator action and had no explicit discovery or notice-policy overview. The authorized overview and details now combine current source, retained evidence, actor acknowledgment, stage state, delivery counts and paginated safe per-endpoint outcomes.
- A coalesced category invalidation could reset the periodic sweep cursor. It now wakes the existing sweep and preserves its high-water mark, recheck cursor and last completed traversal. A later successful or empty batch in the same lane retains the preceding partial coverage result.

Financial closure retains the exact verified capture/period evidence. Invoice discrepancy closure uses the retained settlement audit and exact finding audit, with separate corrected observations visible while settlement authority is still required. A newer verification may clear a single condition while separate stale or incomplete conditions remain. Unknown original CREATE remains held. A missing result, 404, unavailable source or a clean readback alone supplies no closure proof. Generation and pause supersession retain the historical finding with a supersession outcome. [Positive proof selection](../../backend/apps/tally/incidents.py) · [Source assessment](../../backend/apps/tally/admin_health.py)

## Administrator workflow

Flutter exposes **Tally Integration → Diagnostics**. The browser exposes **Profile → Tally integration health** and the same opaque incident destination for pushes. The overview labels live sample counts and durable incident totals independently. It shows verified connector enrollment and last contact where available, refresh and retry state, last verified master publication, bounded source findings, active and historical incident counts, discovery progress and notification failures. Open incidents, empty sample, evaluation failure, unavailable evidence, incomplete traversal and disabled processing have different visible states. Completing a traversal supplies no provider completeness guarantee. No full financial aggregation runs through the overview.

The incident surface filters severity, feature and state with bounded pagination. Details show exact reason, entity, severity, operational effect, detection and observation times, current scope, proof and retained transitions. Delivery shows channel, stage, endpoint attempt count and retained uncertainty, without provider tokens, addresses or endpoint details. Flutter reuses the original corrective routes after a fresh read. Browser revalidates before opening the existing order or customer page where available. Mobile-specific accounting correction paths use source guidance to direct the administrator to existing Tally administration. Navigation grants no permission or automatic mutation. Neither client offers a force-resolve action or saved offline accounting evidence. [Flutter diagnostics](../../mobile/lib/features/tally/tally_diagnostics_screen.dart) · [Flutter incidents](../../mobile/lib/features/tally/tally_incidents_screen.dart) · [Browser health](<../../frontend/app/(admin)/admin/tally/page.tsx>) · [Browser incident](<../../frontend/app/(admin)/admin/tally/incidents/[incidentId]/page.tsx>)

## Acknowledgment and notice policy

The acknowledgment POST takes the exact current material revision. A fresh active tenant administrator acts under the existing Brand fence and a lock on their current membership row. The immutable row binds the actor and server time to the exact revision and occurrence, with Brand and generation reached through the protected incident relation. A deterministic operation UUID and the unique actor/revision constraint make an exact current replay return the original record. Replay after material revision or resolution returns 409. Current access to an obsolete generation returns 404 with a fresh workspace header, or 409 with the old header. Agents, foreign or revoked memberships, platform administrators and history-mode writes are refused. Device identity is irrelevant to acknowledgment. Separate administrator rows remain independent. Viewing, delivery and acknowledgment leave dispatch, settlement, switching and source state unchanged.

Synthetic policy is explicit per Brand and workspace revision. A valid policy has an allowlisted blocking reason, version, explicit channel list, bounded reminder count and intervals, and separate administrator-ID cohorts for reminders and escalation. A policy digest fences any version or content change. The fixture uses 30 minutes for the first reminder, at most two reminders and a two-hour escalation. Informational Optional or approval progress is ineligible. A reminder suppresses only its own acknowledged recipient. Escalation follows its independently configured cohort while the source incident stays open. It does not infer finance or higher-level roles from names or assignments. Policy changes apply prospectively to new or materially revised incidents. They invalidate queued old-policy work and do not replay old alerts.

The existing worker polls due persisted stages. Scheduling one stage atomically materializes deduplicated endpoint intents and records its outcome under the Brand lock. A policy-approved recipient must still have active tenant membership when the stage is materialized and claimed. Only an endpoint registered and unchanged at the revision timestamp can receive a staged notice. Initial delivery uses devices enrolled when the initial intent is created. Newly registered devices receive no automatic replay. New or newly authorized administrators can appear only through a current eligible revision or an explicitly configured cohort with a previously eligible endpoint. Stage limits and the existing bounded five transport attempts are independent. Permanent or exhausted delivery alone generates no new stages.

The final authorization-to-transport race remains. All push payloads use a generic title/body, opaque incident UUID and stable revision/stage notification key. Transport acceptance says only that the service accepted the request. Earlier uncertainty is retained when a subsequent attempt succeeds. Already accepted pushes cannot be recalled. There is no database lock or transaction held over provider I/O. [Notice and policy](../../backend/apps/tally/incident_notices.py) · [Acknowledgment and authorized reads](../../backend/apps/tally/incident_views.py) · [Claim and result fences](../../backend/apps/tally/incident_delivery.py)

## Executed synthetic workflow and preservation

An HSN issue beyond the initial sample received one occurrence and one initial set of endpoint intents after a broker fault. Multiple endpoints belonging to one administrator reached mocked transport acceptance before acknowledgment. Repeating the source evidence produced no duplicate revision or initial delivery. A due reminder survived a simulated worker exit after scheduling. An administrator acknowledged the exact revision through the existing API, with duplicate replay preserving its operation UUID and another administrator still unacknowledged. Dispatch readiness remained blocked. A separate configured escalation stage ran. A changed source revision required a new acknowledgment, a verified mapping correction alone resolved the original occurrence, and recurrence obtained a different opaque ID. Superseded schedules and archived access retained evidence. The protected fixture data and historical invoice/report hashes were compared, with zero real pushes or outbound accounting operations.

The additional source cases cover unverified Sales numbering, missing or unverified tax ledger, unverified customer ledger, unknown CREATE, independent periods, failed financial capture retaining prior evidence, missing fleet acknowledgment, separate invoice and ledger reports on one installation and pause replacement. The reconciliation fixture shows a matching readback before authorized settlement and a later reopened review. The company lifecycle tests exercise a distinct dataset and fresh technical generation under same-company restoration, with old push, pending notice and history scopes isolated. [Captured workflow](examples/PHASE_11C_COMPLETE_DIAGNOSTIC_AND_NOTIFICATION_LIFECYCLE.json)

## PostgreSQL concurrency and migrations

Separate sessions share deterministic barriers for same-actor replay, source revision, resolution, membership change and competing materialization of a stage. Independent actors keep distinct rows. Claim and prepare rechecks handle acknowledgment, policy changes, endpoint transfer and supersession. Existing Phase 11B rollback and recovery paths cover source work, transition persistence, claim and terminal result. Phase 11C adds injected failures in acknowledgment, stage and stage-intent persistence. Original stock, commercial and accounting evidence remain outside acknowledgment and notification writes. Application-lock assertions apply to supported application operations.

Migration 0051 appends acknowledgment and notice tables, link and version fields on the existing outbox and a safe failure timestamp on work. A JSON flag on the incident cannot preserve independent actors or database-enforced replay. Reusing the initial delivery uniqueness alone cannot express repeated bounded stages. The new unique constraints retain initial intent identity and independently fence each scheduled recipient/channel/endpoint. The populated rehearsal verifies the original Phase 11B occurrence, pending intent and subscription survive, with zero fabricated acknowledgment or acceptance. Django's reversal checks evidence before dropping fields or tables. Printed reverse SQL omits the Python guard and would bypass it if executed directly. [Migration](../../backend/apps/tally/migrations/0051_diagnostic_acknowledgments_and_notices.py) · [Model constraints](../../backend/apps/tally/incident_models.py) · [PostgreSQL fixtures](../../backend/apps/tally/test_incidents.py)

## Performance and production gates

The final disposable PostgreSQL fixture produced the following observations. The read columns include serialization and scoped authorization. The timing sample for each row is one run.

| Operation | SQL executions | Elapsed | Brand lock acquire / lock return through transaction |
| --- | ---: | ---: | --- |
| Existing live diagnostic projection | 56 | 229.80 ms | No Brand lock |
| Integration health overview | 61 | 313.63 ms | No Brand lock |
| Incident list, size 1 | 7 | 18.82 ms | No Brand lock |
| Incident list, size 50 | 7 | 20.57 ms | No Brand lock |
| Revision and endpoint detail, size 1 | 16 | 28.62 ms | No Brand lock |
| Acknowledgment | 12 | 22.64 ms | 0.34 / 17.00 ms |
| Reminder materialization, seven endpoints | 9 | 16.44 ms | 0.30 / 13.94 ms |
| Escalation materialization, one endpoint | 9 | 15.64 ms | 0.31 / 13.17 ms |

The overview adds 5 SQL executions to the bounded projection. The 12-candidate, eight-admin fixture created 96 intents in 76 SQL executions and 108.64 ms. The 25-item backlog recovered in batches of 20 and 5 with 433 executions in 908.625 ms. Twelve claims used 72 SQL executions in 171.86 ms, compared with 24 executions in Phase 11B. Claim-time authorization adds exact scope and endpoint checks while the final pre-send check remains independent.

The exact source worker held the Brand fence through commit for 90.30 ms alongside order creation and 100.79 ms alongside packing. The writer's acquisition took 63.34 ms on order creation and 71.08 ms on packing. Those requests returned 201 and 200 in 164.44 ms and 182.85 ms respectively. The measurements are one isolated synthetic run and do not establish release latency or sustained capacity.

The authenticated overview stays read only. The Phase 10C 39.62 s p95 reporting sample, 4,550-SQL master publication sample and Phase 11 incident processing contention remain mandatory release blockers. The first Phase 12 workstream must remeasure and remediate all three. Business decisions still include operational eligibility and delivery timing, recipient assignment, freshness and offline thresholds, evidence retention, archive access, production deployment and accounting/provider authority. Installed-provider capability and independent fleet completion still require separate verification. [Phase 10C evidence](PHASE_10C_COMPLETE_SCHEDULER_AND_PERFORMANCE_VERIFICATION_REPORT.md) · [Phase 12 workstreams](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md)

## Files and regressions

- Backend scope, proof and APIs in [health projection](../../backend/apps/tally/admin_health.py), [incident lifecycle](../../backend/apps/tally/incidents.py), [incident models](../../backend/apps/tally/incident_models.py), [notice scheduling](../../backend/apps/tally/incident_notices.py), [delivery](../../backend/apps/tally/incident_delivery.py), [incident views](../../backend/apps/tally/incident_views.py), [routes](../../backend/apps/tally/urls.py), [worker](../../backend/apps/tally/tasks.py), and [default settings](../../backend/config/settings.py).
- Client work in [Flutter dashboard](../../mobile/lib/features/tally/tally_diagnostics_screen.dart), [incident detail](../../mobile/lib/features/tally/tally_incidents_screen.dart), [shared navigation](../../mobile/lib/features/tally/tally_diagnostic_navigation.dart), [browser dashboard](<../../frontend/app/(admin)/admin/tally/page.tsx>), [browser scope and status](<../../frontend/app/(admin)/admin/tally/health.ts>), [browser detail](<../../frontend/app/(admin)/admin/tally/incidents/[incidentId]/page.tsx>) and [browser profile link](<../../frontend/app/(admin)/admin/profile/page.tsx>).
- Regression coverage in [Backend incident tests](../../backend/apps/tally/test_incidents.py), [Flutter diagnostics](../../mobile/test/tally_diagnostics_test.dart), [Flutter incident tests](../../mobile/test/tally_incidents_test.dart) and [browser administration tests](../../frontend/tests/lib/tallyIncidentAdministration.test.tsx).

### Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 971 | 938 | 0 | 33 |
| Broad SQLite | 971 | 753 | 0 | 218 |
| Exact corrected Phase 11B focused suite | 484 | 477 | 0 | 7 |
| Same focused test labels against Phase 11C | 487 | 480 | 0 | 7 |
| Final diagnostic, incident, operator and reconciliation rehearsal | 14 | 14 | 0 | 0 |
| Existing notification tasks | 12 | 12 | 0 | 0 |
| Invoice Setup and approval | 47 | 47 | 0 | 0 |
| Financial and migration acceptance | 21 | 21 | 0 | 0 |
| Protected accounting and four Windows bridges | 39 | 39 | 0 | 0 |
| Scheduler, fleet and fifth Windows bridge | 13 | 13 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Windows connector | 339 | 337 | 0 | 2 |
| Invoice recovery | 69 | 69 | 0 | 0 |
| Ledger recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 73 | 73 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |

Counts overlap. PostgreSQL-only tests account for the three added SQLite skips. The ordinary Windows suite skips the opt-in fleet bridge and live Tally read. The selected scheduler/fleet run exercised the fifth bridge using the disposable backend. The live Tally read remains held. Final verification also passed the desktop build, TypeScript, targeted ESLint, Flutter analysis, Django migration consistency and forward/reverse SQL inspection. Graphify refreshed with existing extractor warnings on generated or unmodeled files. The local whitespace check passed.

Initial verification found a bad helper import before migration generation. The first endpoint fixture needed its synthetic clock to advance before creating a new device. The endpoint reassignment fixture then used the real model save path so it exercised the timestamp that registration updates. The first browser run used a matcher unavailable in this Vitest setup and reported 87 passed and one failed. The standard matcher fixed the test and TypeScript. The final targeted, client and regression runs passed. Actual Tally, installed-provider rollout, real business push, physical-device use, production scale and production data migrations were outside this verification.

## Exact verification commands

The harness pointer identifies the previously verified disposable local PostgreSQL instance. Its wrappers use the local Python environment, memory broker, disabled write flags and unique test database names. Run these commands against the disposal harness only.

### Disposable database namespace used by the Phase 11C suites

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


### The exact corrected Phase 11B focused suite

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$dst="$r/11c-prerequisite"
$src="$r/11b-focus"
if((Get-Content "$src/port") -notmatch '^\d{5}$' -or -not (Test-Path "$r/db/PG_VERSION")){throw 'Disposable fixture is unavailable'}
New-Item -ItemType Directory $dst -ErrorAction Stop | Out-Null
Copy-Item -LiteralPath "$src/test.ps1","$src/port" -Destination $dst -ErrorAction Stop
(Get-Content -Raw -LiteralPath "$src/phase0_isolated_settings.py").Replace("test_stockflow_phase3d_9b_11b_focus","test_stockflow_phase3d_9b_11c_prerequisite") | Set-Content -Encoding utf8 -LiteralPath "$dst/phase0_isolated_settings.py"
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11c-prerequisite/test.ps1" -Postgres apps.tally.test_incidents apps.tally.test_admin_health apps.tally.test_scheduler_verification apps.tally.test_scheduler_performance apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/11c-prerequisite/full.log"
exit $LASTEXITCODE
```


### Same focused test labels against Phase 11C

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$dst="$r/11c-final-focus"
$src="$r/11b-focus"
if((Get-Content "$src/port") -notmatch '^\d{5}$' -or -not (Test-Path "$r/db/PG_VERSION")){throw 'Disposable fixture is unavailable'}
New-Item -ItemType Directory $dst -ErrorAction Stop | Out-Null
Copy-Item -LiteralPath "$src/test.ps1","$src/port" -Destination $dst -ErrorAction Stop
(Get-Content -Raw -LiteralPath "$src/phase0_isolated_settings.py").Replace("test_stockflow_phase3d_9b_11b_focus","test_stockflow_phase3d_9b_11c_final_focus") | Set-Content -Encoding utf8 -LiteralPath "$dst/phase0_isolated_settings.py"
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11c-final-focus/test.ps1" -Postgres apps.tally.test_incidents apps.tally.test_admin_health apps.tally.test_scheduler_verification apps.tally.test_scheduler_performance apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/11c-final-focus/full.log"
exit $LASTEXITCODE
```


### Final Phase 11A/11B/11C and reconciliation rehearsal

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-focus' '11c-final-proof'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED='1'
$env:STOCKFLOW_PHASE11B_REHEARSAL='1'
$env:STOCKFLOW_PHASE11A_REHEARSAL='1'
& "$r/11c-final-proof/test.ps1" -Postgres apps.tally.test_admin_health apps.tally.test_incidents apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2 *> "$r/11c-final-proof/full.log"
exit $LASTEXITCODE
```


### Broad PostgreSQL

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-final-regression' '11c-final-pg'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11c-final-pg/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 2 --parallel 4 *> "$r/11c-final-pg/full.log"
exit $LASTEXITCODE
```


### Broad SQLite

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-final-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/11c-sqlite.log"
exit $LASTEXITCODE
```


### Financial and migration acceptance

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-acceptance' '11c-finance'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11c-finance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/11c-finance/full.log"
exit $LASTEXITCODE
```


### Protected accounting and four Windows bridges

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-roundtrip' '11c-bridges'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests='test_phase7b_exact_readback_replay_conflict_and_atomic_rollback test_phase7b_competing_claim_expiry_and_holds test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot test_phase7c_complete_windows_lifecycle test_phase7c_stock_missing_discrepancy_and_duplicates test_phase7c_scope_rollback_and_duplicate_report_race test_phase7c_identity_and_atomic_observation test_phase8a_capture_exact_quantity_and_review_preserves_stock test_phase8a_scopes_missing_policy_and_legacy_fences test_phase8a_decision_and_observation_rollback_and_review_races test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock test_phase8b_complete_correction_and_explicit_settlement test_phase8b_replacement_authority_and_unknown_outcomes test_phase8b_optional_settlement_and_atomic_races test_phase8b_credential_workspace_and_identity_races test_phase8b_windows_replacement_connector_exports_only_the_original_voucher test_phase8c_reconciliation_journal_and_new_cycle'.Split() | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/11c-bridges/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/11c-bridges/final.log"
exit $LASTEXITCODE
```


### Scheduler, fleet and fifth Windows bridge

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-smoke' '11c-fleet'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
$env:PYTHONUNBUFFERED='1'
& "$r/11c-fleet/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/11c-fleet/full.log"
exit $LASTEXITCODE
```


### Initial cutover and historical acceptance

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/11c-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/11c-history.log"
$historyExit=$LASTEXITCODE
exit ([Math]::Max($cutoverExit,$historyExit))
```


### Windows connector, invoice and ledger recovery and desktop build

Run from the repository root.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/11c-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/11c-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/11c-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/11c-desktop.log"
exit $LASTEXITCODE
```


### Notification compatibility

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-final-sqlite/test.ps1" apps.notification --verbosity 2 *> "$r/11c-notification.log"
exit $LASTEXITCODE
```


### Invoice Setup and approval compatibility

Run from `backend/`.

```powershell
New-Phase11CTestHarness '11b-focus' '11c-approval'
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
& "$r/11c-approval/test.ps1" -Postgres apps.tally.test_approval --verbosity 1 *> "$r/11c-approval/full.log"
exit $LASTEXITCODE
```


### Flutter tests and analysis

Run from `mobile/`.

```powershell
dart format lib/features/tally/tally_diagnostics_screen.dart lib/features/tally/tally_incidents_screen.dart lib/features/tally/tally_diagnostic_navigation.dart test/tally_diagnostics_test.dart test/tally_incidents_test.dart
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter test --no-pub test/tally_incidents_test.dart test/tally_diagnostics_test.dart test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/11c-final-flutter.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
flutter analyze --no-pub lib/features/tally/tally_incidents_screen.dart lib/features/tally/tally_diagnostic_navigation.dart lib/features/tally/tally_diagnostics_screen.dart lib/core/notifications/push_service.dart lib/core/router/app_router.dart test/tally_incidents_test.dart test/tally_diagnostics_test.dart *> "$r/11c-final-flutter-analysis.log"
exit $LASTEXITCODE
```


### Browser tests, TypeScript and lint

Run from `frontend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/11c-final-browser.log"
$vitest=$LASTEXITCODE
npx tsc --noEmit *> "$r/11c-final-ts.log"
$ts=$LASTEXITCODE
npx eslint 'app/(admin)/admin/tally/incidents/[incidentId]/page.tsx' 'app/(admin)/admin/tally/health.ts' 'app/(admin)/admin/tally/page.tsx' 'app/(admin)/admin/profile/page.tsx' public/sw.js tests/lib/incidentPush.test.ts tests/lib/tallyIncidentAdministration.test.tsx *> "$r/11c-final-lint.log"
exit ([Math]::Max($vitest,[Math]::Max($ts,$LASTEXITCODE)))
```


### Migration consistency and forward/reverse SQL

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11b-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/11c-migrations.log"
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
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0051 --settings=phase0_isolated_settings *> "$r/11c-sql-forward.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0051 --backwards --settings=phase0_isolated_settings *> "$r/11c-sql-reverse.log"
exit $LASTEXITCODE
```


### Graph and whitespace

Run from the repository root.

```powershell
graphify update .
git diff --check
```

## Final Phase 11 acceptance and handoff

- [x] Bounded live diagnostics and resumable durable discovery were independently exercised, including source invalidation, exact clearance and beyond-sample work.
- [x] Current and retained operator views distinguish source coverage, transport outcomes, per-actor acknowledgment and evidence revisions.
- [x] Revision, policy, scope, recipient and endpoint fences protect bounded reminders and escalation. Broker, worker and competing-claim recovery retain uncertainty and authorization.
- [x] Positive source verification and authorized settlement retain exact evidence. Unknown accounting execution remains held.
- [x] Retirement and same-company restoration preserve original incident, delivery, acknowledgment and accounting evidence. Physical inventory and protected hashes were compared.
- [x] The corrected focused suite, relevant regressions, additive migration checks, Graphify and whitespace verification passed.
- [x] The Phase 12 assessment defines repeatable integration workloads and the mandatory first performance workstream without implementing Phase 12.
- [ ] Production release requires resolved contention, representative capacity, independently verified installed-provider and fleet capability, and approved accounting, notification, archive and retention policies.

[Phase 12 integration and performance plan](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md)

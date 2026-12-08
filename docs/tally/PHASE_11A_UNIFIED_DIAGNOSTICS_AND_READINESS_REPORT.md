# Phase 11A unified diagnostics and readiness

Verification date is 1 December 2026. All accounting, provider, lifecycle and performance evidence in this report comes from disposable fixtures. [Captured evidence](examples/PHASE_11A_SYNTHETIC_DIAGNOSTICS_AND_READINESS.json)

**Phase 11A: CONDITIONAL PASS for synthetic development.** Phase 11B is ready for separate synthetic authorization under the durable incident and delivery contract. Installed-provider operations, actual accounting, historical migration, production switching and deployment remain **NO-GO**.

## Source audit

| Source | Classification and behavior |
| --- | --- |
| Connector registration, identity and master scheduling | **Existing and incomplete for administration.** The projection reuses dispatch connector identity evidence, exact current credential state, phase 10 schedule validation, due-work and lease state. Authorized contact, latest attempt, last verification and due time have separate facts. Absent contact or recorded transport failure gets review guidance. A production offline/freshness threshold requires approval. Unsupported scheduling and disabled policy are informational. A held lease or exhausted retry identifies the affected work, with no generic restart action. |
| Company accounting configuration | **Existing, with a defective boundary for read-only reuse.** Loading Invoice Setup automatically called the management validation GET, which can mark configuration verified and add an audit. Automatic loading now requests a read-only preview. The explicit validation action retains its existing semantics. Diagnostics directly calls shared no-write checks for current Sales and tax ledgers, voucher type, numbering, configuration audit, company/master freshness and stock-effect authority. Conditional tax/GST findings call for exact invoice review. |
| Customer and stock mapping | **Existing on dispatch, missing proactive discovery.** Current scoped customers and catalog items have bounded, bulk checks for two-way ledger ownership, ambiguous identities, contradicting imported facts, mapping precedence, verified master identity, HSN, piece unit and current master evidence. The overlapping GST check shares the accounting validator's predicate. Overlaps remain advisory until the exact invoice date and supply are known. The original exact dispatch readiness evaluator remains authoritative for selected lines and tax/price representation. |
| Master verification selection | **Defect corrected.** A later completed financial capture could qualify as the current master run and hide valid master evidence. The shared stock/dispatch selector now excludes financial-provenance snapshots. The rehearsal verifies that publishing independent financial streams retains the authoritative master run. |
| Invoice and reconciliation | **Existing source decisions with incomplete cross-feature visibility.** Approval and expected Optional progress use informational severity. Possible CREATE, negative verified voucher observations and material discrepancy remain held through the existing workflow. The current review audit, attempt, voucher identity, last settlement and new review cycle anchor each finding. A matching report supplies progress evidence. Targeted detail verifies current correction and settlement prerequisites using the authoritative review reader. |
| Financial reporting and archive | **Existing independently verified streams.** The projection uses current scoped capture and published bill selectors and existing attempt and provenance helpers. It surfaces no verified source, failed or incomplete attempt, unsupported transport, currency/sign/allocations, due dates, outstanding or ledger coverage, and period bounds without calculating totals. Earlier verified evidence stays referenced when a later attempt fails. The prior Phase 10C archive wording was defective. The captured matrix records 403 for assigned agents and former or unassigned agents. Existing archive authorization remains restricted to tenant administrators or explicitly scoped platform administrators. |
| Fleet and switching | **Existing source blockers.** The projection reuses fleet census, pause and blockers. Unredeemed invitations, missing acknowledgments, original windows, held work, pending reports and journals keep their source state. Positive drain describes one exact pause. Bounded current order, customer and accounting samples expose additional switching blockers. Signed lifecycle validation still checks the complete authoritative assessment, including historical scope and drain digest. |
| Delivery and installed-release policy | **Deferred to separate authority.** Phase 11B owns durable incidents and delivery. Installed-provider claims, live contact/freshness policy and release capacity still require independent approval and evidence. |

[Dispatch readiness](../../backend/apps/tally/dispatch_readiness.py) · [Account setup and GST](../../backend/apps/tally/services.py) · [Customer proof](../../backend/apps/tally/customer_workflow.py) · [Master selection](../../backend/apps/tally/stock_mapping.py) · [Invoice review](../../backend/apps/tally/invoice_reconciliation.py) · [Financial capture and selectors](../../backend/apps/tally/financial_capture.py) · [Archive verification and corrected wording](PHASE_10C_COMPLETE_SCHEDULER_AND_PERFORMANCE_VERIFICATION_REPORT.md#postgresql-races-and-preservation)

## Read contract and proactive readiness

The read-only collection is `GET /api/tally/diagnostics/`. Existing page-number conventions support `page` and `page_size`, with a default of 25 and maximum of 50. The endpoint filters by `feature`, `severity`, `entity_type` and optional `entity_id`. Detail is `GET /api/tally/diagnostics/<id>/`. Exact entity filters reach an eligible current record outside the default sample. The collection evaluates up to 24 candidates per source class and reports truncation. Summary counts cover the evaluated and filtered findings. They do not assert that the rest of the workspace is ready. Broad order or attribution history scans are absent.

Exact order checks require a current order and explicit `selected_sets` JSON keyed by order line ID. The evaluation uses current preflight time, the selected packed quantities and the order's customer context. Global setup and item/customer findings are scoped prerequisite checks for eligible work, with no assertion that a specific dispatch has passed. Financial period requests use the existing validated `from` and `to` parameters. The four streams keep their respective source as-of evidence. A financial capture with missing coverage supplies no inferred amount or zero. The financial screen remains the source for actual independently authorized values and coverage.

Each result includes scope, affected entity, source reason and operation, operational effect, severity, safe guidance and an allowlisted destination. References contain identifiers and evidence state, with no raw XML, signed grants, connector secrets or saved journal payloads. The stable SHA-256 identity hashes Brand, dataset, connection, workspace revision, feature, entity, reason, operation and cycle. The evidence fingerprint separately hashes allowlisted reference, state, freshness, as-of and effect. Correction detail can add a current source assessment while preserving the collection fingerprint. An exact replay returns the same identity and fingerprint. A changed source can keep its identity and change the fingerprint. A new pause or reconciliation cycle gets a new identity.

Absence from a sample, stale revision, unsupported source, permission failure or failed evaluation cannot establish resolution. Phase 11B needs an explicit, successful authoritative recheck on the exact entity and generation. A recurrent prerequisite in the same generation can reappear with the original deterministic identity. A durable incident sequence belongs to Phase 11B. [Projection and endpoints](../../backend/apps/tally/admin_health.py) · [Canonical digest](../../backend/apps/business/historical_ownership.py)

## Authorization, navigation and concurrency

| Disposable request | Result |
| --- | --- |
| Tenant administrator | 200 |
| Platform administrator with explicit Brand and matching workspace | 200 |
| Platform administrator without explicit Brand | 400 |
| Assigned agent, unassigned agent, foreign tenant, disabled account or revoked administrator | 403 |
| Closed workspace with current revision | 200 with current closure finding only |
| Commercial maintenance | 200 with maintenance blocker and current read scope |
| Archived dataset or retired connection selected explicitly after authorized synthetic retirement | 404 |
| Old generation token after advancement | 409 |
| Old finding ID with fresh workspace | 404 |

On PostgreSQL the reader uses a read-only repeatable-read transaction. The first fresh authorization read establishes the snapshot for actor membership, Brand, dataset, technical generation and evidence. It does not acquire the Brand write lock. A writer that commits during that snapshot leaves the entire in-flight result on its original authorized generation. Subsequent requests reauthorize against new state. The concurrent fixtures rehearse revocation, workspace advancement, changed HSN, financial publication, fleet pause replacement, reconciliation settlement and independent tenant reporting. Original write transactions and their existing locks remain authoritative.

Flutter exposes a Diagnostics entry in existing Tally administration. It renders issue, scope, operational effect, evidence and action. The screen pins requests and discards data on scope or authorization invalidation. Before opening an allowlisted existing route it fetches the finding again in the same workspace. It supplies only a validated numeric entity ID for exact order or invoice navigation. The corrective page uses its own existing authorization and requires an explicit action for any mutation. Invoice Setup requests `preview=true` on entry. The backend rehearsal checked both blocked and ready preview responses without creating a validation audit or changing configuration state. Browser agent financial and Windows connector screens retain their respective existing scopes. [Flutter diagnostics](../../mobile/lib/features/tally/tally_diagnostics_screen.dart) · [Invoice Setup](../../mobile/lib/features/tally/tally_accounting_screen.dart) · [Client workspace invalidation](../../mobile/lib/core/api/api_client.dart)

## Measured read-path performance and production blockers

The local PostgreSQL rehearsal used a 50-finding response page so the measurement includes serialization up to the maximum page size. Django's execution wrapper counts actual SQL statements and excludes implicit transaction commands. Each cohort is one end-to-end local request on the shared test workstation.

| Current customers | SQL executions | Response bytes | Request ms | Diagnostic Brand row locks |
| --- | ---: | ---: | ---: | ---: |
| 10 | 57 | 27,905 | 638.444 | 0 |
| 100 | 57 | 39,283 | 540.991 | 0 |
| 750 | 57 | 39,283 | 538.655 | 0 |

The 100- and 750-customer cohorts reported that the customer sample was truncated at 24. The fixed SQL count reflects bounded projections and lookup queries on this fixture. It does not establish installed-provider capacity or production latency. There was one latency sample per size.

Independent sessions held a diagnostic snapshot open until a competing operation completed. Normal order creation returned HTTP 201 in 79.964 ms, including a 0.892 ms Brand lock acquisition by the writer. Financial publication took 153.715 ms, fleet resume and repause 126.608 ms, and authorized settlement 189.511 ms. Their writer lock measurements are in the captured evidence. The original snapshot retained its prior capture, pause or review. Fresh requests used the new committed evidence. [Captured query and race measurements](examples/PHASE_11A_SYNTHETIC_DIAGNOSTICS_AND_READINESS.json)

The Phase 10C 750-customer, 750-bill, 1,000-voucher financial rehearsal measured 16 SQL executions, 1.22 seconds median for one reader, 14.46 seconds median for 20 readers, 39.62 seconds p95 and 42.79 seconds max. The 500-row master finalization sample used 4,550 SQL executions. Both are production release blockers. Phase 11A avoids calling full financial aggregation or history projection from diagnostics. It uses bounded metadata, current selectors and batch reads, with no locking change to existing financial, dispatch or publication paths.

Later integration needs repeatable staged measurements on authorized environments. Measure membership and generation stability before proposing a consistent-snapshot financial read, recheck exact historical and current authorization, and profile finalization query loops by validating bounded inputs and reducing repeated lookups within the existing atomic publish. Compare plans and lock hold times against Phase 10C under independently authorized workloads. Installed-provider capability, authorized fleet enrollment and positive completion remain separate gates. [Phase 10C baseline](PHASE_10C_COMPLETE_SCHEDULER_AND_PERFORMANCE_VERIFICATION_REPORT.md#financial-reports-brand-lock-and-retained-evidence) · [Future provider rehearsal](PHASE_10_CONNECTOR_SCHEDULING_AND_PERFORMANCE_GAP_ANALYSIS.md#proposed-installed-provider-capability-and-performance-verification)

## Preservation and Phase 11B boundary

The fixture compared physical stock, prices, approved snapshots, original invoice/customer/shipment and job references, original receipt and claim, financial capture state and pause evidence around diagnostic reads. Eligible resolution was exercised through the owner source and a separate settlement authorization. Original snapshots, observations and protected jobs remain preserved. No diagnostic read created an accounting job or outbound operation.

| Rehearsed scenario | Observed source result |
| --- | --- |
| Missing Sales numbering, HSN and tax ledger | `voucher_numbering_unverified`, `stock_master_hsn_invalid`, `tax_ledger_unverified`. Each points to the current setup or mapped item and its corrective screen. |
| Unverified category mapping and customer ledger | `stock_mapping_unverified`, `customer_ledger_not_verified` with different item and customer identities. |
| Unknown CREATE and verified accounting discrepancy | `OUTCOME_UNKNOWN` preserves original attempt guidance. `ACCOUNTING_DISCREPANCY` names the exact retained finding audit. |
| Fresh corrected evidence | The current review assessment supplies `settlement_authorization_required`, keeps the discrepancy open and preserves the original evidence fingerprint across list and detail. |
| Failed financial capture and unsupported transport | `capture_failed` references both the failure and earlier verified outstanding capture. `unsupported_transport` remains `UNSUPPORTED` for the ledger balance stream. |
| Missing fleet acknowledgment and pending protected report | `INSTALLATION_ACK_MISSING` and `REPORT_PENDING` retain separate installation IDs, exact pause and ledger journal classification. |
| Source correction and recurrence | Correcting HSN removed that exact finding. A recurrence used the original identity with a changed evidence fingerprint. Authorized accounting settlement removed the exact discrepancy and a later review opened a different cycle. |
| Workspace advancement | Old workspace rejected with 409 and the existing finding ID was unavailable at the new generation. |

[Scenario evidence](examples/PHASE_11A_SYNTHETIC_DIAGNOSTICS_AND_READINESS.json)

Existing invoice commit callbacks submit best-effort Celery notices through the current FCM and web-push transports. A committed decision can lose the enqueue attempt if the process stops in the gap. Sync events stay suitable for invalidation. Phase 11B should persist incident revisions and delivery intents transactionally, recover broker outages by polling persisted intent, apply recipient/channel deduplication and bounded retry, and check membership again on delivery and opaque navigation. Resolution and reopening depend on exact verified source evaluation. A delivery or future acknowledgment records delivery or operator action only. No durable incident store, notification acknowledgment, escalation or new delivery service was introduced. [Phase 11B prerequisites](PHASE_11_ADMIN_DIAGNOSTICS_AND_NOTIFICATION_GAP_ANALYSIS.md#phase-11b-contract-and-production-gates)

## Files and regressions

- API and DTO projection in [admin_health.py](../../backend/apps/tally/admin_health.py) and [urls.py](../../backend/apps/tally/urls.py). Automatic Invoice Setup preview in [views.py](../../backend/apps/tally/views.py), [repositories.dart](../../mobile/lib/data/repositories.dart) and [tally_accounting_screen.dart](../../mobile/lib/features/tally/tally_accounting_screen.dart).
- Reused source checks and preview in [dispatch_readiness.py](../../backend/apps/tally/dispatch_readiness.py), [stock_mapping.py](../../backend/apps/tally/stock_mapping.py), [services.py](../../backend/apps/tally/services.py), [fleet.py](../../backend/apps/tally/fleet.py), [switching_readiness.py](../../backend/apps/tally/switching_readiness.py) and [historical_ownership.py](../../backend/apps/business/historical_ownership.py).
- Admin entry, navigation and client read in [tally_settings_screen.dart](../../mobile/lib/features/profile/tally_settings_screen.dart), [app_router.dart](../../mobile/lib/core/router/app_router.dart) and [tally_diagnostics_screen.dart](../../mobile/lib/features/tally/tally_diagnostics_screen.dart).
- Coverage in [test_admin_health.py](../../backend/apps/tally/test_admin_health.py), [test_dispatch_readiness.py](../../backend/apps/tally/test_dispatch_readiness.py), [tally_diagnostics_test.dart](../../mobile/test/tally_diagnostics_test.dart) and [tally_accounting_screen_test.dart](../../mobile/test/tally_accounting_screen_test.dart). Persistence and schema checks required no migration.

| Independent suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 962 | 929 | 0 | 33 |
| Broad SQLite | 962 | 753 | 0 | 209 |
| Focused PostgreSQL | 478 | 471 | 0 | 7 |
| Final diagnostic and authoritative reconciliation rehearsal | 5 | 5 | 0 | 0 |
| Retired connection and archived diagnostic scope | 1 | 1 | 0 | 0 |
| Invoice Setup and approval compatibility | 47 | 47 | 0 | 0 |
| Financial and migration acceptance | 21 | 21 | 0 | 0 |
| Financial and invoice with four earlier Windows bridges | 39 | 39 | 0 | 0 |
| Scheduling and fleet with fifth Windows bridge | 13 | 13 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Windows connector | 339 | 337 | 0 | 2 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows durable ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 70 | 70 | 0 | 0 |
| Final targeted Flutter diagnostics | 3 | 3 | 0 | 0 |
| Browser Vitest, 14 files | 83 | 83 | 0 | 0 |

Windows desktop build, TypeScript, targeted ESLint, strict diagnostics Flutter analysis, Django migration consistency and `git diff --check` passed. Invoice Setup analysis found eight existing dropdown deprecation notices and passed with informational notices treated as non-fatal. Graphify refreshed with extractor warnings on generated C# and files without modeled symbols. Suite counts overlap. Broad regression discovery grew by four PostgreSQL lifecycle diagnostics tests, which the SQLite harness skips. Selected Flutter grew by three diagnostics tests. Windows retains the ordinary skips for the opt-in loopback bridge and live Tally. The separate loopback run exercised the fifth synthetic bridge. The live test, installed release, real fleet enrollment and production workload measurements were outside the run.

The first diagnostic fixture run failed two checks. Closing a dataset advanced the workspace under the existing integrity guard, and a fixture used a customer source outside the supported values. The completed rehearsal uses the actual closed workspace key and a valid local-source customer. Initial Flutter analysis flagged navigation after the asynchronous recheck and an unbraced router condition. Both were corrected. The reports and JSON use final successful samples. Injected rollback errors and expected non-2xx authorization responses are asserted in their respective tests.

## Exact commands

The PowerShell blocks run in fresh processes using the existing verified disposable test harness. `$r/db` is the isolated PostgreSQL data directory. Distinct `test.ps1` directories select independent test aliases and the disposable runner database role. The wrappers run the backend virtual environment and isolated settings with memory queues and outbound write flags held. SQLite uses temporary test state. The Windows tests use mocked provider exchanges and the explicitly enabled loopback fixture only.

### Financial and migration acceptance

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11a-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/11a-acceptance/full.log"
exit $LASTEXITCODE
```

### Broad PostgreSQL

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11a-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *> "$r/11a-regression/full.log"
exit $LASTEXITCODE
```

### Broad SQLite

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11a-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/11a-sqlite/full.log"
exit $LASTEXITCODE
```

### Focused PostgreSQL

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/11a-focus/test.ps1" -Postgres apps.tally.test_admin_health apps.tally.test_scheduler_verification apps.tally.test_scheduler_performance apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/11a-focus/full.log"
exit $LASTEXITCODE
```

### Flutter selected regression

Run from `mobile/`.

```powershell
dart format lib/features/tally/tally_diagnostics_screen.dart test/tally_diagnostics_test.dart
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter test --no-pub test/tally_diagnostics_test.dart test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/11a-flutter.log"
exit $LASTEXITCODE
```

### Scheduling and fleet with fifth Windows bridge

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
$env:PYTHONUNBUFFERED='1'
& "$r/11a-smoke/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/11a-smoke/final.log"
exit $LASTEXITCODE
```

### Django migration consistency

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/11a-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/11a-migrations.log"
exit $LASTEXITCODE
```

### Financial and invoice regression with four Windows bridges

Run from `backend/`.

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
& "$r/11a-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/11a-roundtrip/final.log"
exit $LASTEXITCODE
```

### Browser Vitest, TypeScript and targeted lint

Run from `frontend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/11a-browser.log"
$vitest=$LASTEXITCODE
npx tsc --noEmit *> "$r/11a-ts.log"
$ts=$LASTEXITCODE
npx eslint components/pages/agent/FinancialPanel.tsx tests/lib/financialPanel.test.tsx *> "$r/11a-lint.log"
exit ([Math]::Max($vitest,[Math]::Max($ts,$LASTEXITCODE)))
```

### Windows connector, recovery and desktop build

Run from the repository root.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/11a-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/11a-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/11a-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/11a-desktop.log"
exit $LASTEXITCODE
```

### Initial cutover and historical acceptance

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/11a-final-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/11a-final-history.log"
$historyExit=$LASTEXITCODE
exit ([Math]::Max($cutoverExit,$historyExit))
```

### Final diagnostic and authoritative settlement rehearsal

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE11A_REHEARSAL='1'
$env:PYTHONUNBUFFERED='1'
& "$r/11a-bench-final/test.ps1" -Postgres apps.tally.test_admin_health apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2 *> "$r/11a-bench-final/health-final.log"
exit $LASTEXITCODE
```

### Final Flutter diagnostics and analyzer checks

Run from `mobile/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
dart format lib/features/tally/tally_diagnostics_screen.dart test/tally_diagnostics_test.dart
flutter test --no-pub test/tally_diagnostics_test.dart *> "$r/11a-final-flutter-diagnostics.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
flutter analyze --no-pub lib/features/tally/tally_diagnostics_screen.dart lib/features/profile/tally_settings_screen.dart lib/core/router/app_router.dart lib/features/tally/tally_accounting_screen.dart test/tally_diagnostics_test.dart *> "$r/11a-flutter-analysis.log"
exit $LASTEXITCODE
```

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
flutter analyze --no-pub lib/features/tally/tally_diagnostics_screen.dart lib/features/profile/tally_settings_screen.dart lib/core/router/app_router.dart test/tally_diagnostics_test.dart *> "$r/11a-strict-flutter-analysis.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
flutter analyze --no-pub --no-fatal-infos lib/features/tally/tally_accounting_screen.dart *> "$r/11a-invoice-setup-analysis.log"
exit $LASTEXITCODE
```

### Invoice Setup compatibility regression

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
& "$r/11a-focus/test.ps1" -Postgres apps.tally.test_approval --verbosity 1 *> "$r/11a-presentation-approval.log"
exit $LASTEXITCODE
```

### Retired connection and archived scope

Run from `backend/`.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED='1'
& "$r/11a-acceptance/test.ps1" -Postgres apps.tally.test_admin_health.AdminHealthTests.test_authorization_and_closed_workspace --verbosity 2 *> "$r/11a-retired-scope.log"
exit $LASTEXITCODE
```

### Repository checks

```powershell
graphify update .
git diff --check
```

# Phase 10A configurable scheduling and lease coordination

**CONDITIONAL PASS for synthetic development.** Phase 10B is ready for separately authorized synthetic work on positive installation acknowledgment and fleet-wide drain. Production scheduling, installed-provider verification, actual Tally operations, historical migration, switching and deployment remain **NO-GO**.

## Independent audit

| Finding | Classification and result |
| --- | --- |
| The desktop wakes every 15 seconds and has a window-local non-overlap flag | Confirmed. The same wake-up loop now selects due ledger and invoice polls independently. |
| Legacy AutoSyncIntervalMinutes and AutoSyncEnabled are saved | Confirmed. They remain compatibility settings. Explicit policy is keyed to the authorized workspace revision. |
| Dashboard and queued master work could both enter extraction | Corrected. The dashboard and timer both acquire the same backend request before provider extraction. The dashboard no longer probes the provider when merely reloading its display. |
| The request was checked at upload admission but could expire before publication | Corrected for newly issued managed leases. Staging, publication, and terminal reports carry the same lease and current credential. |
| A late or lost acknowledgment could be converted to failure | Corrected for managed requests. Publication and the request's terminal state commit together. An authenticated exact replay returns the retained result. |
| Invoice and ledger recovery use durable scoped journals and local claim pause flags | Confirmed. The desktop processes existing ledger recovery before due polls. The specialized synthetic invoice recovery contract remains in its existing worker. |
| Stale-run cleanup, 15-minute claim expiry, and the process-local XML endpoint gate | Confirmed. Expiry fences publication. The managed request continues to block conflicting work when provider completion is uncertain. |
| Celery and synthetic finance and observations | Confirmed. Celery retains its preexisting maintenance jobs. The desktop does not route synthetic finance or accounting observations into provider scheduling. |

Ponytail reuse kept the WPF timer, worker methods, commercial Brand lock, connector registration, master Sync Now request, sync run, staged publication, and durable accounting journal. The backend uses one additional field on the existing request. There is no new worker process, dependency, timer per operation, or journal.

[WPF](../../tally-agent/src/StockFlowTallyAgent.Desktop/MainWindow.xaml.cs) · [Existing master pipeline](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs) · [Backend views](../../backend/apps/tally/views.py) · [Scheduling and lease contract](../../backend/apps/tally/scheduling.py) · [Phase 9D](PHASE_9D_COMPLETE_FINANCIAL_LIFECYCLE_VERIFICATION_REPORT.md)

## Operation and capability contract

| Operation | Authority and source | Execution and completion |
| --- | --- | --- |
| Ledger poll | Current workspace and registered connector. Existing ledger claim preconditions and local pause apply. | Optional configured polling cadence. The worker validates claims and retains scoped report recovery. Possible-send uncertainty stays held. |
| Invoice poll | Current workspace and registered connector. Existing sealed invoice, readback capability and claim requirements apply. | Optional configured polling cadence. Ordinary validation and eligible readback use the existing worker. Retry remains under the specialized accounting authority. |
| Durable ledger or invoice recovery | Exact original journal scope and existing immutable evidence. | Ledger recovery precedes new desktop work. Synthetic invoice recovery replays or holds its own original evidence. A generic scheduler never creates a replacement accounting attempt. |
| Ledger and group discovery, stock and associated masters | Exact authorized company and managed lease for the current desktop. Existing ODBC and XML capability and identity checks determine eligible components. | One combined master capture and lease. It reuses the staged sync run and publishes only after finalization. A compatible manual request has priority over a due automated request. |
| Outstanding, ledger balance, voucher and bill history | Separate verified company, authorized disposable database, current registered actor, positive capture capability and component-specific accepted source manifest. | Scheduling policy eligibility was exercised with synthetic clocks. Publishing those reports uses the existing independent Phase 9 capture suites. Installed XML completeness and operation-bound company proof remain prerequisites. ODBC verified voucher history remains unsupported. |
| Optional-to-Regular and reconciliation observation | Existing scoped job, observation authority, positive readback, and exact operation-specific evidence. | Synthetic policy eligibility and specialized mock regressions only. Neither ordinary master refresh nor scheduling grants observation settlement or accounting execution. |
| Full verification refresh | Policy disabled pending distinct supported component evidence and a coordination contract. | The existing manual master refresh covers its established components. A full accounting verification contract remains deferred. |
| Explicit Sync Now | Active tenant administrator submits the current connection in the existing admin API. The desktop claimant is independently authorized. | Existing request ID persists. Equivalent queued or active master requests coalesce. The desktop button consumes a server-authorized request and tells the operator how to queue one when the server has no eligible work. |

The scope is the Brand, commercial dataset, verified company GUID, technical connection, and workspace revision. Ledger and invoice work also retains its own claim identity and existing audit trail. New Phase 10A interval policy supports combined master and the two existing polls. Unsupported configurations cannot authorize a new operation or publish an empty result as verified. [Financial capture](../../backend/apps/tally/financial_capture.py) · [Durable journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs) · [Optional recovery](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/OptionalInvoiceRehearsal.cs) · [Reconciliation](../../backend/apps/tally/invoice_reconciliation.py)

## Configuration and due work

The server reads optional `TALLY_SCHEDULE_INTERVALS` JSON. It defaults to an empty map, with no automatic master schedule. The **synthetic** fixture used a scoped object such as `{"8:dataset:9@1":{"master":600,"invoice_poll":30,"ledger_poll":90}}`. The example IDs and intervals grant no production authority. Omitted polling entries retain preexisting behavior. Explicit null disables a poll or master schedule. Numeric seconds must be integral, within the operation's minimum and at most seven days. The two polling minima are 30 seconds and the combined master minimum is 300 seconds. Unsupported operation settings, booleans, strings, negative values and out-of-range frequencies are rejected. Legacy saved desktop settings cannot opt a tenant into additional work.

A configured operation is due on the first eligible startup. Polling cadence is measured from the last completed local poll. The desktop recomputes due work when interval settings change and clears old local cadence state when the workspace changes. Server master cadence measures from the last verified publication in the current scope. A compatible successful manual refresh satisfies the same due condition. There is no catch-up burst.

On each desktop tick, existing ledger recovery precedes new work. The loop admits one invoice poll and one ledger poll when due and at most one master refresh. Manual work precedes scheduled work at the master claim boundary. An independent request cannot interrupt active provider work. The long master path stays off the UI thread. It can delay subsequent cycles on that installation and safe scheduling does not run overlapping provider calls to compensate.

## Shared work ownership and fencing

The short Brand-locked transaction issues a single master claim. It records the existing durable request ID, claimed and expiry times, the connector and credential generation fingerprint, company and commercial scope, and the digest of a per-claim random lease. Only the successful claimant receives the opaque lease. Admin and connector status responses omit it. The worker presents it for start, staging, finalization and acknowledgment. Manual requests recheck the administrator at claim and publication. Two installations sharing a registration cannot claim two master requests, and a copy of the bearer credential alone cannot use the first installation's lease.

The lease remains effective across provider extraction and binds at most one sync run. Existing invoice and ledger claim routes honor an already claimed managed master request. Master selection observes running syncs and held accounting outcomes. The same technical connection retains the in-flight hold across a workspace revision. A configured master workspace requires a lease for ordinary sync admission. Existing unconfigured raw clients and legacy workspaces retain their previous transport behavior. Their pre-admission external time cannot be fenced by the new application lock.

Lease expiry rejects publication. An explicitly reported failure requires the same current lease owner, an allowlisted terminal read result and no running staged import. A provider timeout or unknown result has no automatic release path. A staged run can close safely through its scoped terminal routes. A completed newer publication remains authoritative when work is superseded. Publication and the request's completed or superseded result share one transaction. Django transactions finish before provider calls begin. These guards cover application routes.

The existing commercial checks still reject maintenance, incorrect workspace, standalone, closed, retired and preparation-only operational paths. A restored company must use its new technical generation and current credential. Existing transition tests require signed lifecycle evidence and verify retained historical information. The Phase 10A lease is not an installation census or evidence of fleet-wide drain.

## Retry, diagnostics and preservation

Known terminal read-only failures can receive **30, 60 and 120 second** retry delays. The fourth consecutive terminal failure pauses automatic retries. A successful compatible manual publication resets retry state. Permanent identity, unsupported transport and malformed evidence require action before another attempt. A new request cannot be acquired merely because an ambiguous attempt timed out. The desktop uses bounded connectivity delays of 15, 30, 60 and 120 seconds and resets on reconnect. Server 401 or 403 waits for changed enrollment or connection configuration. The timeout period has no effect on accounting creation authority.

The existing admin request list accepts an exact connection filter and exposes the current workspace, connection, operation, effective cadence, attempt and completion times, last verified success, next due time, retry delay, hold reason and corrective action for combined master refresh. Ledger and invoice polling due times are local to the installation. Their authoritative outcomes remain in the existing job and journal surfaces. Heartbeat remains independent from verified publication. The existing connector history preserves terminal import results. Full operator dashboards and notifications remain Phase 11.

Separate PostgreSQL sessions exercised competing claims and duplicate request creation. Failure injection covered request persistence and the transaction between publication and acknowledgment. The synthetic accounting hold blocked a refresh without creating a new job. Previous master evidence and the Phase 9 independently verified balances, retained voucher versions and archive survived. The fixture compares stock, price, customer, order, original shipment, approved invoice snapshot and original job evidence. Prior financial, lifecycle and durable recovery suites cover reservations and original creation receipts. [Executed evidence](examples/PHASE_10A_SYNTHETIC_SCHEDULING_AND_LEASE_COORDINATION.json)

## Migration and modified files

Migration 0048 adds only a JSON field to the existing Tally sync request. Existing rows receive an empty value with no inferred authority. Issued managed requests retain lease provenance. Reversing 0048 refuses to discard nonempty scheduling evidence. The earlier financial migration downgrade protections still apply. A managed claim already in flight at an upgrade must be accounted for before enabling scheduling on its connection.

Backend changes are in configuration, request views, workspace metadata, the scheduling module, request model and migration. Desktop changes are in the dashboard, existing loop, connection settings, HTTP client and worker entry points. The new test modules and this phase's documentation record the verification. [0048](../../backend/apps/tally/migrations/0048_sync_request_scheduling.py) · [Backend tests](../../backend/apps/tally/test_scheduling.py) · [Desktop tests](../../tally-agent/tests/StockFlowTallyAgent.Tests/ConnectorPollScheduleTests.cs)

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 947 | 918 | 0 | 29 |
| Broad SQLite | 947 | 753 | 0 | 194 |
| Focused PostgreSQL scheduling, finance, invoicing and security | 463 | 460 | 0 | 3 |
| Scheduling policy, concurrency, membership, retry and migration | 5 | 5 | 0 | 0 |
| Financial capture, reporting, migration and lifecycle | 21 | 21 | 0 | 0 |
| Targeted PostgreSQL and four opt-in synthetic Windows bridges | 39 | 39 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical attribution and workspace acceptance | 44 | 44 | 0 | 0 |
| Full Windows connector | 333 | 332 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Windows scheduler and provider admission evidence | 2 | 2 | 0 | 0 |
| Selected Flutter | 60 | 60 | 0 | 0 |
| Browser Vitest | 83 | 83 | 0 | 0 |

Each row is a separate run. Five new Django tests include four disposable PostgreSQL tests and one policy test that runs with either database. The focused run skipped opt-in bridges, which passed in the targeted run. The Windows suite adds two tests and leaves the opt-in live Tally test disabled. The Windows desktop build passed. Django migration consistency found no changes beyond the recorded migration. Targeted Flutter analysis, browser TypeScript, selected lint targets, the Graphify refresh and `git diff --check` passed. Installed-provider checks, a real installation fleet, full Flutter, and repository-wide frontend lint remain outside this synthetic verification.

The first scheduling run hit a test-only barrier that expected authentication to reach the Brand lock while the other session was holding the connector row. A start barrier let both independent sessions exercise the actual lock ordering. Superseded intermediate backend runs were stopped after replacement runs started. A smoke rerun collided with its previous disposable database teardown. A broader PostgreSQL run exposed a fixture assertion that used a balance row's primary key to look up its snapshot. The Windows parallel runner also failed to serialize that traceback, so the run gave no final suite totals. The assertion now follows the snapshot foreign key. The impacted PostgreSQL suites were restarted after that correction.

## Regression commands

Django commands run from `backend`. `$r` points to the verified disposable harness. Each `test.ps1` passes its arguments to the backend virtual environment with `--settings=phase0_isolated_settings --noinput`. Distinct PostgreSQL test aliases use loopback and the previously verified disposable data directory. SQLite, mail and broker services are isolated and the accounting write flags stay off.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/10a-checked-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *> "$r/10a-checked-regression/full.log"
& "$r/10a-release-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/10a-release-sqlite/full.log"
& "$r/10a-checked-focus/test.ps1" -Postgres apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/10a-checked-focus/full.log"
& "$r/10a-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/10a-acceptance/full.log"
& "$r/10a-checked-smoke/test.ps1" -Postgres apps.tally.test_scheduling --verbosity 2 *> "$r/10a-checked-smoke/full.log"
& "$r/10a-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/10a-migrations.log"
```

Specialized synthetic Windows bridges run through the same backend harness. The historical suites run sequentially with their existing isolated alias.

```powershell
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests=@(
    'test_phase7b_exact_readback_replay_conflict_and_atomic_rollback'
    'test_phase7b_competing_claim_expiry_and_holds'
    'test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot'
    'test_phase7c_complete_windows_lifecycle'
    'test_phase7c_stock_missing_discrepancy_and_duplicates'
    'test_phase7c_scope_rollback_and_duplicate_report_race'
    'test_phase7c_identity_and_atomic_observation'
    'test_phase8a_capture_exact_quantity_and_review_preserves_stock'
    'test_phase8a_scopes_missing_policy_and_legacy_fences'
    'test_phase8a_decision_and_observation_rollback_and_review_races'
    'test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock'
    'test_phase8b_complete_correction_and_explicit_settlement'
    'test_phase8b_replacement_authority_and_unknown_outcomes'
    'test_phase8b_optional_settlement_and_atomic_races'
    'test_phase8b_credential_workspace_and_identity_races'
    'test_phase8b_windows_replacement_connector_exports_only_the_original_voucher'
    'test_phase8c_reconciliation_journal_and_new_cycle'
) | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/10a-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/10a-roundtrip/full.log"
```

```powershell
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/10a-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/10a-history.log"
$historyExit=$LASTEXITCODE
```

Windows commands run from the repository root. Recovery and evidence filters overlap the full suite.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/10a-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/10a-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/10a-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/10a-desktop.log"
dotnet test $project --no-build --filter 'FullyQualifiedName~ConnectorPollScheduleTests' --logger 'console;verbosity=detailed' *> "$r/10a-desktop-evidence.log"
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/10a-desktop-final.log"
```

The following client commands run from `mobile` and `frontend`, respectively.

```powershell
flutter test --no-pub test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/10a-flutter.log"
flutter analyze --no-pub lib/features/tally/tally_financial_archive.dart lib/features/tally/tally_financial_panel.dart test/tally_financial_panel_test.dart *> "$r/10a-flutter-analysis.log"
```

```powershell
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/10a-browser.log"
npx tsc --noEmit *> "$r/10a-ts.log"
npx eslint components/pages/agent/FinancialPanel.tsx tests/lib/financialPanel.test.tsx *> "$r/10a-lint.log"
```

The repository checks run from the repository root.

```powershell
graphify update .
git diff --check
```


## Phase 10B readiness and production holds

Phase 10B requires positive per-installation acknowledgment of in-flight work, unacknowledged terminal reports and unresolved possible sends. It must link pause and resume to exact connections and generations, coordinate new admission, handle lost installations, and provide an approved recovery process for ambiguous or pre-upgrade claims and lost claim responses. Lease expiry, revocation or local pause alone supplies no drain proof. Installed provider capabilities, production scheduling policy and authorized operational rollout remain open. Actual Tally reads or writes, historical migration, switching and deployment remain **NO-GO**.

# Phase 10B fleet pause, positive drain and controlled recovery

**CONDITIONAL PASS for synthetic development.** Phase 10C is ready for separately authorized performance work using the retained synthetic evidence. Production rollout, installed-provider verification, live Tally operations, historical migration, and real company switching remain **NO-GO**.

## Independent Phase 10A audit

| Existing behavior | Verified result in Phase 10B |
| --- | --- |
| Managed master lease seals workspace, credential generation and request | Retained. The fleet protocol also binds the owning installation and provider window. The original lease token is required for master admission, staging and publication. |
| A bearer registration can be copied | Confirmed. Each enrolled installation must redeem an administrator-issued invitation with the durable journal identity. Shared bearer access alone cannot admit work. |
| Expired claims and lost claim responses remain held | Retained. A request receives a separate server checkpoint before provider extraction. Controlled recovery can release an expired request with positive idle evidence from the original installation and an absent provider checkpoint and staged run. |
| Publication and acknowledgment share a transaction | Retained. Recovery can close the original provider window from its exact authoritative publication after the application's original acknowledgment was lost. |
| Membership, credential and workspace changes fence publication | Retained. The fleet record contains the credential generation and exact workspace. Both control and report actions recheck the scope. |
| Local pause and ledger or invoice journals | Confirmed. During the fleet pause, the Windows worker prioritizes the existing ledger report path. The specialized invoice recovery contract retains its original journal and evidence guards. |
| Synthetic lifecycle accepted a caller-supplied drain reference | Corrected for monitored fleets. Their retirement grant requires a separate server-verified fleet digest. The earlier isolated lifecycle-only fixtures retain their original reference path outside fleet control. |
| Retry exhaustion could be hard to distinguish from a held lease | The scheduling diagnostic distinguishes an expired held provider lease, exhausted read retries and a permanent failure. |

Ponytail reuse retained the Brand lock, existing provider and import workers, master lease, invoice and ledger job actions, protected journal, commercial pause and signed retirement service. The implementation adds one scoped fleet record, one Windows provider lock file and no new SQLite database, queue, timer or accounting transport. [Phase 10A evidence](examples/PHASE_10A_SYNTHETIC_SCHEDULING_AND_LEASE_COORDINATION.json) · [Fleet service](../../backend/apps/tally/fleet.py) · [Existing Windows worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs)

## Installation inventory

The scoped record captures the Brand, dataset, technical connection, verified company GUID, workspace revision, registration and its credential fingerprint. Administrators create a short-lived invitation. The invitation can be redeemed once using the current registered bearer, exact workspace, current protocol and local journal UUID. A copied UUID cannot redeem a second invitation. The installation receives an independent random credential. The server stores its digest, and Windows stores the credential in its existing DPAPI-protected settings. No machine fingerprint or device name is required. The old bearer and a locally claimed UUID grant no fleet ownership by themselves.

Initialization and control actions require the explicitly isolated PostgreSQL rehearsal. Initialization requires synthetic isolation evidence. Existing registrations and data have no backfilled enrollment or positive drain. A census includes all outstanding invitations, enrolled installations and retained problems. An unused invitation or empty census blocks drain. The old implementation cannot infer how many external clients obtained pre-upgrade credentials. Adoption for a real fleet requires isolation and complete enrollment of that fleet, including control of unmanaged provider access. Software enrollment and DPAPI cannot attest a hostile clone with access to the same Windows user secrets. Multiple enrolled clients sharing a normal bearer have distinct server leases and acknowledgments. [Registration and report views](../../backend/apps/tally/views.py) · [Protected storage and local locks](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs)

## Pause and work admission

The active pause records its ID, purpose, current generation, actor, installation census and acknowledgments. Purposes are maintenance, retirement and credential replacement. The existing Brand lock serializes pausing with connected worker admission, enrollment, recovery and related mutations. The server derives a blocked or drained result from retained evidence. The pause retains active work and fences these paths.

| Path | Admission and continuation |
| --- | --- |
| Dashboard and scheduled master refresh | One local provider boundary and exact server window. New claims and the extraction checkpoint are fenced. An already admitted master extraction may stage through its exact window and finish with its original lease. |
| Ledger and invoice workers | New claims are fenced. Existing reports still require the original installation, current credential and workspace, claim attempt, and all earlier validation and write holds. |
| Financial captures | New manifests are fenced. A previously admitted capture uses its original source contract, exact installation and capture identity. |
| Company observation | New identity issue and provider observation admission are fenced. A previously admitted identity report remains tied to its window and exact challenge. Preparation-only identity observation stays within the separate lifecycle scope. |
| Specialized invoice observation and reconciliation | Fresh provider observation windows and mock execution admissions are fenced. Existing positively scoped report paths retain the existing analysis and accounting guards. |
| Direct, legacy and pre-admission paths | Enrolled work must carry installation authority. Managed Windows settings probes direct the operator to the scoped company observation. An unidentified legacy master claim is a retained blocker. Raw clients cannot attest the fleet. |
| Enrollment and rotation | A pause closes enrollment. The dedicated replacement path revalidates positive drain and the issuing administrator. The existing one-shot registration rotation then consumes the authorization, retains the former census and requires fresh enrollment. |

The fleet pause is kept separate from broad commercial maintenance so reports can settle. The existing signed commercial pause still applies immediately before retirement. Once that pause is set, existing lifecycle rules apply and any later evidence cannot republish through a closed workspace. Admitted work has no transaction held across a provider call. PostgreSQL serializes only the short admission and evidence transitions. [Connector scope](../../backend/apps/tally/operating_scope.py) · [Confirmation and identity](../../backend/apps/tally/observation_views.py)

## Positive acknowledgment and recovery

The Windows worker acquires one non-shared local provider lock before opening or acknowledging a window. The dashboard and timer share that lock. The existing durable SQLite journal retains its specialized worker lock and evidence. An acknowledgment contains exactly the provider idle flag and bounded ledger and invoice states. A missing, unreadable, open or possible-send journal cannot become a positive clear. Beginning a controlled master extraction, admitting an identity observation, completing a provider window and acknowledging a pause are distinct application transitions. A client crash, timeout, revoked token or elapsed lease supplies no automatic terminal result.

The server independently checks matching enrolled scope, all original census members, outstanding provider windows, retained staged runs, live or expired master claims, held accounting outcomes and unacknowledged observation windows. It accepts exact duplicate acknowledgment and rejects old pause IDs, conflicting positive evidence or cross-installation reports. A blocked installation can replace its blocked summary with positive evidence after eligible recovery. An unreachable enrollment remains on the census until it returns and acknowledges. An invalid or missing journal stays unresolved.

A completed master publication can recover the original window from the retained request and run in the same scope. The original installation still supplies its local lock and journal summary. This is the narrow recovery for a lost publication acknowledgment. A different path handles a lost master claim response or an expired unstarted request. The database must show no admission checkpoint or staged run, no active provider window and a positive idle acknowledgment from its original installation. The administrator obtains an expiring signed recovery authorization bound to the original request, exact pause, installation, scope and acknowledgment. Recovery records terminal failure and never issues the old lease or starts a replacement CREATE. An expired admitted extraction or inaccessible original journal stays held. The specialized accounting state machines continue to own possible-send and readback evidence. [Fleet control routes](../../backend/apps/tally/fleet_views.py) · [Windows acknowledgment](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/FleetWorker.cs) · [Optional observation evidence](../../backend/apps/tally/invoice_rehearsal.py)

## Readiness, retirement and resume

The signed retirement path requires a positive retirement-purpose drain. The grant includes the exact pause and a canonical digest of the scope, census, acknowledgment and retained window evidence. It revalidates those values, identity proof and preexisting switching findings under the existing locks before archival. A positively drained maintenance pause grants no retirement authority. Resume clears only the matching pause and preserves audit evidence and unknown accounting outcomes. A new pause has its own identity and needs fresh acknowledgments. A retired generation retains its historical fleet data. Restoring the same company uses the original commercial dataset with a fresh technical connection, registration and enrollment boundary. A Brand that has used fleet control cannot reuse older installation authority on the restored generation. [Switching readiness](../../backend/apps/tally/switching_readiness.py) · [Retirement](../../backend/apps/tally/company_lifecycle.py) · [Activation](../../backend/apps/tally/activation.py)

The disposable rehearsal used three distinct installations sharing one registration. A acknowledged while idle. B had a live master window when the pause began, finished through the existing eligible publication route and recovered its window from retained publication evidence. C remained an explicit unreachable blocker until it returned. The server rejected new claims, wrong-installation completion, stale acknowledgments and conflicting positive replay. The rehearsal also exercised pending ledger and invoice report recovery, possible-send protection, expired and legacy master holds, signed unstarted recovery, credential invalidation and positively drained replacement. An old pause grant failed after resume and a new pause. A signed retirement and same-company restoration followed verified drain. The before and after checks preserved inventory, prices, original order and shipment, approved invoice snapshot, and protected accounting provenance. The independent financial lifecycle and Windows recovery regressions preserved financial snapshots, retained voucher versions, original receipts and related evidence. [Executed fleet evidence](examples/PHASE_10B_SYNTHETIC_FLEET_DRAIN_AND_RECOVERY.json)

Independent PostgreSQL sessions raced pause with provider-window admission and submitted concurrent acknowledgments. They exercised the same Brand locks used by master, invoice, ledger, capture and enrollment access. Failure injection covered pause audit persistence, published-window recovery, signed unstarted recovery consumption and retirement audit creation. Existing suites cover financial publication rollback, late reports, workspace changes and unrelated tenants. These tests exercise application transactions. Direct SQL writers and installed-provider completion are outside their scope.

## Operator diagnostics

The current administrator Sync Now status shows the pause and guidance using the existing control, even with no queued request. It prevents submitting while the server reports pause. The Windows dashboard displays enrollment requirements and the server pause result. The fleet status API includes each installation's acknowledgment and distinguishes missing or unreachable acknowledgments, active windows, expired held or legacy claims, pending reports, missing journal evidence, possible sends and changed credentials. A heartbeat is not used to infer drain. Operators cannot force-clear uncertainty. Credentials, old lease values and raw journal or accounting contents are absent from status. [Flutter Sync Now control](../../mobile/lib/features/tally/tally_sync_control.dart) · [Windows dashboard](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/DashboardView.xaml.cs)

## Migration and files modified

Migration 0049 adds one fleet state table with a protected connection reference and unique connection-and-revision key. Existing request, job, registration and commercial data IDs retain their values. The PostgreSQL SQL inspection confirmed additive table, constraint and index creation. The reverse contains a guarded Python operation before the table drop. Fresh and populated synthetic exercises verified upgrade. The runtime reverse rejects a nonempty fleet table to preserve retained evidence. The prior Phase 10A migration test restores the current schema before exercising scheduling HTTP routes, retaining its original populated-data assertions. [Migration 0049](../../backend/apps/tally/migrations/0049_tallyfleetstate.py) · [PostgreSQL fixtures](../../backend/apps/tally/test_fleet.py) · [Windows fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/FleetWorkerTests.cs)

A single registration row could not represent separate installation ownership with a fixed census. The existing management audit retains transition history. The fleet row supplies the current bounded inventory and pause state under the Brand lock. Work requests, specialized job actions and the protected journal continue to supply their existing operation records.

The backend changes are in the fleet model, control and route services, connector scope, scheduling diagnostics, identity and financial admission, specialized invoice admission and switching readiness. The Windows changes reuse settings, HTTP transport, SQLite journal, worker loop, dashboard and installer Settings view. Flutter changes are confined to the existing Sync Now control and its test.

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 952 | 923 | 0 | 29 |
| Broad SQLite | 952 | 753 | 0 | 199 |
| Focused PostgreSQL fleet, scheduling, finance, invoicing and security | 468 | 465 | 0 | 3 |
| Fleet control and Phase 10A scheduling | 10 | 10 | 0 | 0 |
| Financial and migration regressions | 21 | 21 | 0 | 0 |
| Targeted PostgreSQL and four synthetic Windows bridges | 39 | 39 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical acceptance | 44 | 44 | 0 | 0 |
| Windows connector | 335 | 334 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Windows fleet boundary evidence | 2 | 2 | 0 | 0 |
| Selected Flutter including Sync Now | 67 | 67 | 0 | 0 |
| Browser Vitest | 83 | 83 | 0 | 0 |

Suite totals are separate and overlap. Five new fleet tests require disposable PostgreSQL. The focused run skips opt-in bridges, which passed in the targeted run. The Windows suite adds two fleet tests and skips the live Tally test. The Flutter selection adds the existing Sync Now suite and its new fleet pause coverage. The Windows desktop build, Django migration consistency, targeted Flutter analysis, TypeScript, selected lint targets, Graphify refresh and `git diff --check` passed. Full Flutter, repository-wide frontend lint and real provider or fleet checks were outside this rehearsal.

An early parallel PostgreSQL run overlapped the addition of the administrator fleet status field and stopped on a missing field in the new test. The Windows runner then failed to serialize the test traceback, so that run has no final suite totals. The dedicated rehearsal passed with the final field and assertion. New PostgreSQL regression aliases were started after the code and tests were fixed in place.

## Regression commands

Django commands run from `backend`. `$r` is the verified disposable test harness root. Each `test.ps1` uses the backend virtual environment and `--settings=phase0_isolated_settings --noinput`. The PostgreSQL aliases use loopback and their own disposable names. SQLite, mail and broker services remain isolated. The fleet setting is enabled inside the fleet rehearsal tests only.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/10b-final-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *> "$r/10b-final-regression/full.log"
& "$r/10b-verified-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/10b-verified-sqlite/full.log"
& "$r/10b-final-focus/test.ps1" -Postgres apps.tally.test_fleet apps.tally.test_scheduling apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/10b-final-focus/full.log"
& "$r/10b-checked-smoke/test.ps1" -Postgres apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2 *> "$r/10b-checked-smoke/full.log"
& "$r/10b-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/10b-acceptance/full.log"
& "$r/10b-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/10b-migrations.log"
```

Windows bridge and historical rehearsals use the same isolation harness. The cutover and historical acceptance share their established alias sequentially.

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
& "$r/10b-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/10b-roundtrip/full.log"
```

```powershell
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/10b-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/10b-history.log"
$historyExit=$LASTEXITCODE
```

The PostgreSQL migration SQL was inspected with the isolated settings on loopback. The reverse Python guard was exercised by the populated test.

```powershell
$env:STOCKFLOW_PHASE0_TEST_ROOT="$r/10b-acceptance"
$env:STOCKFLOW_PHASE0_POSTGRES='1'
$env:PYTHONPATH="$r/10b-acceptance"
$env:SECRET_KEY="disposable-sql-inspection"
$env:DEBUG='False'
$env:DB_NAME='unused'
$env:DB_USER='unused'
$env:DB_PASSWORD='unused'
$env:DB_HOST='127.0.0.1'
$env:DB_PORT='1'
$env:CELERY_BROKER_URL='memory://'
$env:CHANNEL_REDIS_URL='memory://'
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0049 --settings=phase0_isolated_settings *> "$r/10b-migration-forward.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
& ./.venv/Scripts/python.exe manage.py sqlmigrate tally 0049 --backwards --settings=phase0_isolated_settings *> "$r/10b-migration-reverse.log"
```

The Windows commands run from the repository root. The filtered recovery and fleet tests overlap the full Windows run.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/10b-verified-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/10b-verified-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/10b-verified-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/10b-verified-desktop.log"
dotnet test $project --no-build --filter 'FullyQualifiedName~FleetWorkerTests' --logger 'console;verbosity=detailed' *> "$r/10b-desktop-evidence.log"
```

The client commands run from `mobile` and `frontend`, respectively.

```powershell
dart format lib/features/tally/tally_sync_control.dart test/tally_sync_control_test.dart
flutter test --no-pub test/tally_sync_control_test.dart test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/10b-verified-flutter.log"
flutter analyze --no-pub lib/features/tally/tally_sync_control.dart test/tally_sync_control_test.dart *> "$r/10b-flutter-analysis.log"
```

```powershell
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/10b-browser.log"
npx tsc --noEmit *> "$r/10b-ts.log"
npx eslint components/pages/agent/FinancialPanel.tsx tests/lib/financialPanel.test.tsx *> "$r/10b-lint.log"
```

The final repository checks run from the repository root.

```powershell
graphify update .
git diff --check
```


## Phase 10C prerequisites and production holds

Phase 10C should measure census and blocker query costs, Brand lock wait and latency under simultaneous polling, claims and ownership checks, retained evidence growth, repeated provider exports, publication throughput, and long or ambiguous provider windows at representative volumes. The current window cadence gives a measurable baseline. Compare any optimization against existing exact owner, digest and scope fences. Provider version support, complete legacy installation accounting, operational removal of unmanaged provider access, and independent positive verification of real fleet behavior remain open. Actual Tally operations, historical migration, production switching and deployment remain **NO-GO**.

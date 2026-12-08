# Phase 9D complete financial lifecycle verification

**Phase 9D and overall Phase 9 receive a CONDITIONAL PASS for synthetic development.** The remaining conditions are installed-provider verification, business approval of reporting and archive policy, and operational readiness for a connector fleet. Actual Tally activity, production switching, historical migration and deployment remain **NO-GO**.

## Independent Phase 9A–9C audit

| Area | Finding |
| --- | --- |
| Amounts, currency and sign | The verified input rejects absent, malformed and excess-precision amounts. Explicit zero has positive evidence. The supported INR and USD fixtures preserve exact signed fixed-point values and independent credits. Installed-release sign and currency meanings require separate verification. |
| Publication and attribution | Existing sync runs, staged rows, receipts, original connector and workspace checks, and Brand transactions support atomic publication. A failed source or transport attempt preserves the last verified report. Stable company, ledger, voucher, posting and bill identifiers are used in the synthetic contract. |
| Receipts, payments and allocations | Verified active totals use the identified party posting and one latest eligible observation per voucher. Allocations and unallocated amounts stay related evidence. Corrections, cancellations and deletions are explicit. Real provider gross, net, reversal and credit definitions require business and installed-release approval. |
| Period and hold handling | The current projection could retain an earlier voucher when a newer hold fell outside the selected date range. A bill observation could imply complete customer activity coverage. Phase 9D resolves holds before filtering periods and reports observed subtotals. |
| Provenance and aging | Opening and closing amounts retain separate source evidence. A superseded opening is now explicitly labeled as a retained observation. The selected voucher period applies to activity. Bills use their own accounting date and verified due-date evidence. Unavailable aging leaves the pending amount visible. |
| Access and workspace | Current reporting rechecks authorized customer membership under a per-Brand transaction. Nested paths deduplicate. Phase 9D adds an exact retired-generation archive for administrators. Reopening a Tally company leaves old technical-generation data outside the operational queries. |
| Approval and reconciliation | Existing specialized invoice, ledger and reconciliation boundaries protect approved snapshots, claims, receipts and decisions. Financial reads and generic publication do not settle or enqueue accounting work. |

[Phase 9A report](PHASE_9A_FINANCIAL_CAPTURE_AND_SAFE_PUBLICATION_REPORT.md) · [Phase 9B report](PHASE_9B_VOUCHER_AND_BILLWISE_SYNCHRONIZATION_REPORT.md) · [Phase 9C report](PHASE_9C_CUSTOMER_AND_AGENT_FINANCIAL_REPORTING_REPORT.md) · [Amount contract](../../backend/apps/tally/serializers.py) · [Publication](../../backend/apps/tally/financial_capture.py)

## Reuse and confirmed corrections

Ponytail and Graphify located the existing financial selectors, archived Brand administrator authorization, ready-to-switch manifest, signed lifecycle services, version and bill models, and Flutter and browser financial views. Phase 9D adds a read projection and a historical tab to the existing financial surface. It reuses the reporting workspace guard, pagination, source metadata and hold state. No persistence model, external dependency, scheduler or accounting writer was added.

The current voucher selector checks published holds across the whole technical generation before applying the requested dates. Positive earlier versions remain retained for historical retrieval. Empty bounded captures and omissions leave older bill observations available and supply no deletion signal. Activity and bill coverage describe observed evidence. Currency and metric coverage count customers independently. An empty company capture supplies no customer balance. Source data now carries capture, company, dataset, connection, workspace revision, publication time and verification separately. [Version selector](../../backend/apps/tally/voucher_history.py) · [Current reporting](../../backend/apps/tally/financial_reporting.py)

## Archived financial access

The administrator outstanding summary supports an explicit archive report. A generation list exposes verified retired connections scoped to the selected Brand. Subsequent requests require the original dataset and connection and the financial component. A record page additionally requires the original capture UUID. Rows retain their original customer and source ledger foreign keys. Native ledger evidence, the original company GUID, captured workspace revision and original connection must agree. Restoration can move the current customer association without rewriting those rows.

The archive displays official outstanding, opening and closing observations, captured bills, retained voucher versions and their allocations. Each capture is a separate historical observation. Historical relationships require an exact native bill and customer within that capture. Missing original attribution stays unavailable. Captures held or failed before retirement appear as bounded status context. The archive returns allowlisted values, no-store responses and no write controls. Existing current routes keep their own authorization and scope. [Archive projection](../../backend/apps/tally/financial_archive.py) · [Historical administrator scope](../../backend/apps/business/historical_ownership.py)

| Rehearsed route or actor | Result |
| --- | --- |
| Tenant administrator with exact Brand, generation, component and capture | Read-only result, including after restoration of the original dataset on a new connection |
| Explicitly scoped platform administrator | Read-only result in the selected Brand |
| Current assigned agent, former or unassigned agent | Denied |
| Foreign tenant or incorrect original dataset | No matching result |
| Administrator disabled before the locked read | Denied |
| Previous workspace precondition | Workspace conflict |
| Active connection selected as archived, capture swapped across companies, or retained version swapped across captures | No matching result |
| POST to archived summary | Method unavailable |

Use `GET /api/tally/outstanding/summary/?report=archive&company=<brand>&part=generations` with the active workspace precondition. For `part=captures`, supply `dataset`, `connection` and `component`. For `part=balances`, `part=bills` and `part=vouchers`, also supply `capture`. Components are `OUTSTANDING`, `LEDGER_BALANCE` and `VOUCHER_HISTORY`. Native bill detail and related-voucher queries require `customer`. Voucher and version filters resolve only within the selected capture.

## Populated lifecycle and restoration

The actual signed synthetic retirement, preparation and activation services ran on disposable PostgreSQL. Company A began with INR 75,000 in official outstanding, INR 33,000 in closing balance and INR 30,000 in independently captured pending bills. It retained an INR 45,000 receipt with two allocations, a payment, an advance, two versions of the receipt, a USD 11.00 credit and protected invoice and review evidence. The readiness service listed its balances as informational. Open capture work blocked retirement until each specific run was explicitly failed through the existing application path. During the retirement pause reporting returned a maintenance conflict. A forced audit-write failure rolled back retirement, and the same valid authority then completed retirement.

Company B deliberately reused Company A's display name with a different verified GUID. It could activate only as the independent destination and started with unavailable current financial evidence. Its own capture published INR 22,000 while the authorized A archive still showed INR 75,000. After retiring B, the rehearsal restored A by the original GUID under a new display name. A kept its original commercial dataset and customer IDs, received a new technical connection and ledger, and started with unavailable operational finance. An explicit fresh zero became visible, followed by INR 60,000. A fresh version of the same native receipt counted once in the restored generation. The original voucher ID, older captured version and bill ownership stayed in the retired generation.

The revoked connector could not submit an old manifest, balance batch, outstanding batch, voucher batch, finalization or exact completed replay. The old financial invalidation was excluded from the current realtime audience. Ordinary integrated connection failure retained the integrated mode and last verified figures. A final authorized synthetic transition to standalone exposed no current Tally figures. Original A remained available only through the archive. [Lifecycle services](../../backend/apps/tally/company_lifecycle.py) · [Activation and continuity](../../backend/apps/tally/activation.py) · [Executed lifecycle fixture](examples/PHASE_9D_COMPLETE_FINANCIAL_LIFECYCLE.json)

## Reporting and preservation

The Phase 9A–9C regressions reproduced the INR 75,000 invoice fixture, INR 45,000 receipt and its INR 25,000 and INR 20,000 allocations. They verified INR 30,000 pending bills, INR 31,000 official outstanding, INR 33,000 closing balance, INR 10,000 with verified aging and INR 20,000 with unavailable aging, with the separate USD 11.00 credit. They also exercised explicit zero, missing customer evidence, failed and incomplete reports, unsupported transport and amounts, multiple receipts, held allocation evidence, advances, credits, debit adjustments, reversals and explicit corrections or cancellation. The signed INR −5,100 voucher and INR −5,000 customer posting preserve their distinct meanings.

The overlapping-period test applies a correction that changes accounting date, a newer held version outside the original selected period and an explicit empty bounded capture. Previously valid bill observations remain visible with their own accounting dates. It tests a reporting read racing the correction publication. Older data and delayed batches cannot overtake the latest authoritative capture.

Invoice exposure remains a set of distinct statuses and invoice references, with monetary exposure unavailable. The overlap fixture verifies one row per invoice across dispatched unapproved, approved awaiting import, execution held, unknown outcome, verified Optional, verified Regular and accounting discrepancy. These states stay outside official outstanding. The populated lifecycle hashes permanent item and variant records, physical stock and prices, original shipment and approved invoice evidence, original synthetic claim and receipt, review actions and archived capture and voucher observations. The fixture observed no outbound accounting operation. Actual provider workflows and fleet-wide drain were outside this rehearsal.

## Clients and diagnostics

The Flutter Tally data browser offers an archive tab clearly marked historical and read-only. It shows original company, dataset and connection, accounting and publication dates, held counts and captured amounts. Current financial results retain separate source periods and the retained opening label. The Flutter test confirms that a workspace revision transition releases displayed archive data. The browser agent panel continues to use current authorized finance and shows unavailable after restoration until refreshed. Neither client persists the new financial views offline. Reassignment and current workspace invalidation use prior scoped sync events and fresh HTTP authorization. They do not promise immediate client revocation while offline.

Failed attempts retain a fallback if the provider problem is missing. Stale observed figures retain provenance, missing capture is unavailable, and incomplete activity, held vouchers, unavailable bill aging and unverified historical attribution do not become zero. The archive includes only authorized status and provenance fields. Durable proactive alerts remain Phase 11. [Flutter archive](../../mobile/lib/features/tally/tally_financial_archive.dart) · [Browser finance](../../frontend/components/pages/agent/FinancialPanel.tsx)

## Concurrency, migration and policy

Independent PostgreSQL sessions exercised reporting versus retirement, archive access versus administrator revocation and old-connector requests during restoration. Existing tests cover agent reassignment, finalization versus workspace advancement, publication versus reconciliation, unrelated tenants and injected staging or publication rollback.

| Reporting fixture | PostgreSQL queries | Request wall time | JSON response |
| --- | ---: | ---: | ---: |
| 1 customer | 18 | 204.77 ms | 1,977 bytes |
| 61 customers, 60 bills and 60 vouchers | 18 | 186.68 ms | 4,017 bytes |

Pagination returned 10 rows at the requested limit. In the final contended test the measured reporting work inside the Brand lock took 285.92 ms. An independent order writer started after the report reached the synchronization barrier and completed in 90.68 ms. During an earlier run alongside broader local regressions, the corresponding measurements were 668.07 ms and 285.78 ms. These timings are synthetic observations with different local workloads. [Captured performance evidence](examples/PHASE_9D_COMPLETE_FINANCIAL_LIFECYCLE.json)

No new migration is required. Existing 0046 and 0047 migrations retain verified provenance, original voucher IDs and immutable observations. Their populated tests verify legacy preservation and reject unsafe reverse paths. A pre-0047 ordinary capture whose transport receipts lack staged voucher evidence cannot pass the current publication count invariant and needs a fresh capture. The guards can stop a reverse migration after a newer schema step was already reversed. A rollback plan must account for each individual migration transaction and the retained evidence. [0046](../../backend/apps/tally/migrations/0046_financial_capture_provenance.py) · [0047](../../backend/apps/tally/migrations/0047_voucher_capture_versions.py)

## Files changed

| Area | Files |
| --- | --- |
| Backend | financial_archive.py, financial_reporting.py, voucher_history.py, tally views, historical_ownership.py |
| Flutter | tally_financial_archive.dart, tally_financial_panel.dart, repositories.dart, financial panel tests |
| Browser | FinancialPanel.tsx, financial panel tests |
| Evidence and planning | Financial lifecycle tests, this report, lifecycle JSON, Phase 9 gap and verification plan updates, Phase 10 gap analysis, refreshed Graphify output |

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 942 | 913 | 0 | 29 |
| Broad SQLite | 942 | 752 | 0 | 190 |
| Focused PostgreSQL finance, invoicing, accounting and security | 458 | 455 | 0 | 3 |
| Phase 9D lifecycle, archive authorization, overlap and contention | 3 | 3 | 0 | 0 |
| Phase 9A–9D financial reporting, capture and migrations | 21 | 21 | 0 | 0 |
| Targeted PostgreSQL and four opt-in synthetic Windows bridges | 39 | 39 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Historical attribution and workspace | 44 | 44 | 0 | 0 |
| Full Windows connector | 331 | 330 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 60 | 60 | 0 | 0 |
| Browser Vitest | 83 | 83 | 0 | 0 |
| Browser financial scope evidence | 3 | 3 | 0 | 0 |

Each row is a separate run and the suites overlap. Three new lifecycle tests require disposable PostgreSQL and account for SQLite's three additional skips. The focused run skips the three opt-in invoice, Optional voucher and correction bridges in its test selection. The targeted run enables those bridges and the Phase 9B financial XML bridge. The Windows suite leaves the live Tally test disabled. The new Flutter archive test and browser restoration test each account for one additional discovery.

The Windows desktop build, targeted Flutter analysis, TypeScript and targeted ESLint passed. Django's migration dry run detected no changes. Full Flutter, repository-wide frontend lint, installed-provider capability tests and live or production verification were outside the selected runs.

Two early isolated archive rehearsals failed. The lifecycle fixture held an outdated connection object after binding its dataset. The archive GUID comparison then required an explicit text type for the PostgreSQL expression. Both were corrected and the lifecycle tests rerun. The first Flutter analysis reported one missing-braces style issue. The final analysis passed after the fix. A Windows file lock interrupted a Graphify rebuild, and the retry completed. The final `git diff --check` passed.

## Regression commands

The Django commands run from `backend` with the existing local isolation harness. Its settings use loopback PostgreSQL with the verified disposable data directory and distinct synthetic test aliases, or the repository's SQLite test settings. Mail and brokers stay local, and fiscal write flags remain off. `$r` is the run's temporary harness root. The `test.ps1` wrapper invokes the backend virtual environment's `manage.py test --settings=phase0_isolated_settings --noinput` with the passed arguments.

```powershell
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9d-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *> "$r/9d-regression/full.log"
& "$r/9d-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *> "$r/9d-sqlite/full.log"
& "$r/9d-focus/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *> "$r/9d-focus/full.log"
& "$r/9d-acceptance/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *> "$r/9d-acceptance/full.log"
& "$r/9d-smoke/test.ps1" -Postgres apps.tally.test_financial_lifecycle --verbosity 2 *> "$r/9d-smoke/complete.log"
& "$r/9d-acceptance/makemigrations.ps1" -Postgres --check --dry-run *> "$r/9d-migrations.log"
```

The synthetic Windows bridges run through the same backend harness.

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
& "$r/9d-roundtrip/test.ps1" -Postgres apps.tally.test_financial_lifecycle apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *> "$r/9d-roundtrip/full.log"
```

The initial cutover and historical acceptance runs use the existing historical database alias sequentially.

```powershell
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *> "$r/9d-cutover.log"
$cutoverExit=$LASTEXITCODE
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *> "$r/9d-history.log"
$historyExit=$LASTEXITCODE
```

The Windows connector commands run from the repository root. The recovery filters overlap the full Windows run.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal' *> "$r/9d-windows.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet *> "$r/9d-invoice.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet *> "$r/9d-ledger.log"
if($LASTEXITCODE -ne 0){exit $LASTEXITCODE}
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet *> "$r/9d-desktop.log"
```

The selected Flutter verification runs from `mobile`.

```powershell
flutter test --no-pub test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart *> "$r/9d-flutter.log"
flutter analyze --no-pub lib/features/tally/tally_financial_archive.dart lib/features/tally/tally_financial_panel.dart test/tally_financial_panel_test.dart *> "$r/9d-flutter-analysis-final.log"
```

The browser verification runs from `frontend`.

```powershell
npm run test:run -- --maxWorkers=2 --testTimeout=25000 *> "$r/9d-browser.log"
npx tsc --noEmit *> "$r/9d-ts.log"
npx eslint components/pages/agent/FinancialPanel.tsx tests/lib/financialPanel.test.tsx *> "$r/9d-lint.log"
npm run test:run -- tests/lib/financialPanel.test.tsx --maxWorkers=1 --testTimeout=25000 --disableConsoleIntercept --silent=false --reporter=verbose *> "$r/9d-browser-evidence.log"
```

The final repository checks run from the repository root.

```powershell
graphify update .
git diff --check
```


## Outstanding business decisions and Phase 10

Approve provider capabilities, exact accounting periods and calendars, superseded opening treatment, sign and credit policy, gross and net receipt reporting, reversal treatment, ageing ranges and thresholds, explicit coverage guarantees, archive access and retention, and operator escalation before production. The proposed controlled read-only plan remains unexecuted. [Phase 9 verification plan](PHASE_9_CONTROLLED_FINANCIAL_READONLY_VERIFICATION_PLAN.md)

Phase 10 can proceed as separately authorized synthetic design and development after reviewing the existing wake-up, job claims, retries, offline behavior, pause and drain coordination and measured contention. Its gap analysis is a plan. Actual Tally reads and writes, real business migration, company switching and deployment remain **NO-GO**. [Phase 10 gap analysis](PHASE_10_CONNECTOR_SCHEDULING_AND_PERFORMANCE_GAP_ANALYSIS.md)

## Final Phase 9 checklist

- [x] Independent monetary fields, periods, coverage and verified current versus archived sources.
- [x] Populated signed synthetic retirement and restoration, with fresh capture required.
- [x] Archived read authorization, workspace isolation, bounded retained versions and no accounting writes.
- [x] Preserved stock, original invoice, receipt, reconciliation and historical financial ownership.
- [x] Prior financial regressions, populated migration tests and four synthetic Windows bridges.
- [x] Observed client clearing, retired-generation exclusion and scoped diagnostics.
- [x] Phase 10 gaps documented and Phase 0 holds preserved.

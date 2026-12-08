# Phase 9C customer and agent financial reporting

**CONDITIONAL PASS for synthetic development.** The financial, authorization and client checks passed on disposable fixtures. Installed-release evidence and a populated archived-generation rehearsal remain open. Phase 9D is ready for separately authorized synthetic development.

## Phase 9A and 9B audit

Phase 9A establishes independent verified capture types for outstanding and ledger balances. Their rows require a current verified customer and ledger association, an explicit currency, and exact signed values. A completed capture can publish zero. An absent customer row remains unavailable. Superseded ledger-balance captures can supply a previously observed opening amount for the same customer and currency, with that amount's original provenance. [Phase 9A report](PHASE_9A_FINANCIAL_CAPTURE_AND_SAFE_PUBLICATION_REPORT.md)

The Phase 9B evidence confirms that deletion is explicit in the financial version while the legacy cancellation flag can be false. Verified voucher detail contains postings in the financial evidence and an empty legacy entries list. The gross amount of one receipt was −5,100.00 and its customer posting was −5,000.00. Reporting uses the identified posting for totals and gives both amounts distinct labels. Completed captures can contain held vouchers. Holds affect coverage and a newer hold excludes an earlier observation of that voucher from active totals. A failed attempt with no specific diagnostic now has a fallback. Bill accounting dates and capture timestamps are independent. Missing due dates leave the underlying bill amount available. [Phase 9B report](PHASE_9B_VOUCHER_AND_BILLWISE_SYNCHRONIZATION_REPORT.md) · [Phase 9B evidence](examples/PHASE_9B_SYNTHETIC_VOUCHER_AND_BILLWISE_LIFECYCLE.json)

## Reuse and corrections

The Ponytail review followed the existing customers, nested group authorization, financial selectors, voucher versions, invoice jobs, workspace locks, sync event delivery and application screens. Phase 9C adds a reporting projection over those records and extends the existing outstanding routes through the financial report parameter. The existing search and page-number conventions apply. The views remain read-only. Neither the capture engine nor its voucher storage was replaced.

The earlier agent overview gave insufficient coverage detail. Customer detail exposed voucher headers without the customer posting or bill relationship. The report scope now applies customer authorization before aggregation, search and pagination. It filters authoritative versions and uses their state and party posting. The clients pin the financial request to the active workspace and release the displayed result when its context changes.

## Report contract and route matrix

The report routes require the existing authenticated user and workspace precondition for managed tenants. The response carries the workspace key, availability, independent source and currency data, safe diagnostics and a no-store cache directive. Tenant administrators use their authorized Brand scope. Unbound platform administrators explicitly select a tenant. Agent reports use current active membership and the same customer resolver as operational access. Multiple paths for the same agent count once. Different agents on overlapping paths block both assignments until the conflict is resolved. [Report projection](../../backend/apps/tally/financial_reporting.py) · [Customer authorization](../../backend/apps/tally/customer_workflow.py)

| Route or operation | Authorized scope | Rejection and isolation checks |
| --- | --- | --- |
| Customer outstanding with financial report | Tenant admin, explicitly scoped platform admin, currently assigned agent | Unassigned and foreign customers return a missing result. A mismatched workspace returns a workspace conflict. |
| Customer financial overview and ledger balances | Same customer scope | Latest closing amount and historical opening remain independently sourced. |
| Customer bills and voucher history | Same customer scope with financial report and bills or vouchers part | Native ID, search, category and pagination operate within the authorized result set. |
| Bill or voucher allocation navigation | Same customer scope and verified same-ledger relationship | Unknown and out-of-scope native IDs return a missing result. Only the customer's posting and permitted allocation evidence are exposed. |
| Agent outstanding report | Own active agent or tenant admin selecting an authorized agent | Agent substitution and access to other agents' aggregates are blocked. |
| Admin summary and customer or agent breakdowns | Authorized tenant admin | Agent requests to the admin summary, ledger detail and global voucher routes are denied. |
| Existing global voucher detail and retained-version route | Authorized admin in the operational workspace | Agents cannot use a canonical voucher or a retained-version ID to bypass the customer route. |
| Search and page counts | Already scoped customer and financial rows | Unrelated customer search returns zero results. Deduplicated counts and paginated rows use the same scope. |
| Financial exports and archived viewer | Current route inventory has no financial export or separate archived viewer | Full archived presentation belongs to Phase 9D. |

## Accounting and coverage

- Official receivable and credit use verified outstanding rows. Ledger closing and opening come from the separate balance report. Pending bills are the sum of source observations and never feed official outstanding. Currency groups stay separate with exact decimal strings.
- Active receipt, payment and adjustment totals use one latest eligible version per voucher and the signed customer posting. The totals present magnitudes by category. Optional, cancelled and deleted observations remain available in history. Advances and on-account allocations are breakdowns. Reversals have their own classification and appear in applicable payment totals without changing the original receipt. Comparison of gross voucher and net customer effects needs provider and business approval before production use.
- The fixture separates ₹31,000 official receivable, ₹33,000 closing balance and ₹30,000 independent pending bills. One ₹45,000 receipt has two verified allocations and contributes once. A newer correction contributes only its latest posting amount. A failed attempt retains previous publication and carries its own diagnostic.
- Company-level verified-empty evidence is distinguishable from unavailable customer rows. Reports label incomplete outstanding and activity as covered subtotals. They show customers with verified, unavailable, stale or unverified association evidence. There is no currency conversion or combined outstanding and exposure amount.
- Bill identities use the verified native bill and ledger GUID. Pending and settled records keep their native date, due date and linked allocations. A missing original bill value stays unavailable. Age bands use the source's declared accounting date and the fixture-only overdue ranges. The original fixture has ₹10,000 with verified aging and ₹20,000 pending with aging unavailable.
- Explicit date filters use inclusive ISO accounting dates. The default comes from published voucher coverage. A complete-coverage label requires a positively observed customer in one capture spanning the requested range and both receipt and payment categories, with no unresolved held evidence in the range. The system has no implicit fiscal calendar. It retains independently timed sources across overlapping captures.
- Operational invoice exposure is shown separately, once per invoice and in mutually exclusive states. A verified or uncertain result uses existing job and review evidence. The administrative read surfaces report status counts and invoice references. They do not create a portfolio exposure formula.

## Clients, diagnostics and scope invalidation

Flutter adds customer finances to the existing customer detail and uses the existing Tally viewer for tenant, customer and agent reports. Browser/PWA agents use the existing dashboard and customer page. Both surfaces show coverage, grouped amounts, receipt and payment history, bills and related allocations where available. Admin reports include the pending invoice and discrepancy states. Client rendering preserves missing values, and a published zero remains visible.

The new panels keep results in memory and pin each request to user, workspace and resource scope. The browser discards late responses, aborts replaced requests and refreshes after focus, workspace or relevant realtime events. Its existing PWA service worker handles push and has no fetch cache. Flutter uses keyed asynchronous results, live workspace revisions and connectivity and session state. The older viewer discards replaced requests and protected legacy detail navigation is scoped to its opening session. Logout, stale workspace status and standalone mode clear access to the displayed financial result.

The existing commit-ordered sync log carries neutral, workspace-bound invalidation events for assignment changes and financial publication. The event carries no customer identifier or financial data. It prompts a newly authorized read, including for an agent whose former customer now belongs to another agent. Offline access is unavailable in the new financial panels. Client revocation depends on revalidation and event delivery. The server checks active membership and current scope on each financial read.

Administrators receive current and last verified source context and corrective guidance for failed, stale, missing, held, unsupported and incomplete evidence. Failed attempts without a problem code receive a safe fallback. Unavailable due dates and unverified customer associations remain actionable diagnostic conditions. Realtime invalidations use the existing delivery path. Escalation and durable alert workflows remain Phase 11.

## PostgreSQL concurrency and performance

Reporting reads hold the existing per-Brand commercial lock while resolving membership, source generations and response values. The acting account and the active agent row are checked within the read transaction. Reassignment, disablement, workspace advancement, customer attribution and publication are exercised with independent sessions. An unrelated tenant can report while a different Brand's transaction holds its lock. Safety is established for application entry points using the commercial transaction.

The benchmark used 18 queries for one customer and 18 for 31 customers with 30 verified vouchers and 30 bills. The larger response took 246.33 ms in the recorded run. Scoped reads use the existing snapshot, ledger and version keys and bulk-select source rows. The customer breakdown paginates after authorization. The latency measures the disposable PostgreSQL instance. [Executed evidence](examples/PHASE_9C_SYNTHETIC_CUSTOMER_AND_AGENT_FINANCIAL_REPORTING.json)

## Files and migration

| Area | Changes |
| --- | --- |
| Financial backend | financial_reporting.py, voucher_history.py, financial_capture.py, customer_workflow.py, tally views and services |
| Workspace invalidation | Sync event visibility and existing browser and Flutter sync clients |
| Flutter | Existing Tally viewer, protected detail routing, customer screen, repository and financial panel |
| Browser/PWA | Existing agent dashboard and customer detail, financial panel, workspace and response invalidation |
| Proof and documentation | Financial reporting tests, browser and Flutter scope tests, reports, synthetic example and Graphify |

No Django schema migration is required. Reports read the existing provenance in 0046 and 0047. There are no persisted reporting totals.

## Remaining decisions and readiness

Actual Tally access, accounting operations, historical migration, production switching and deployment remain **NO-GO**. Before production, agree on source availability, chronological and completeness guarantees, the reporting calendar, gross and net receipt meanings, reversal and eligible aging policy, credits and advances, freshness thresholds and rounding and currency coverage. The controlled verification plan remains unexecuted. [Verification plan](PHASE_9_CONTROLLED_FINANCIAL_READONLY_VERIFICATION_PLAN.md)

Phase 9D needs a separately authorized synthetic rehearsal for a fully populated original generation, retired and archived access, same-company restoration, and a new dataset that reports unavailable until a fresh verified capture. Phase 9C preserves original financial ownership and excludes past workspaces from current reports.

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 939 | 910 | 0 | 29 |
| Broad SQLite | 939 | 752 | 0 | 187 |
| Focused PostgreSQL | 455 | 452 | 0 | 3 |
| Financial reporting, capture and populated migrations on PostgreSQL | 18 | 18 | 0 | 0 |
| Targeted PostgreSQL with four synthetic Windows bridges | 36 | 36 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 331 | 330 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 59 | 59 | 0 | 0 |
| Browser Vitest | 82 | 82 | 0 | 0 |
| Browser evidence capture retest | 2 | 2 | 0 | 0 |

The results are independent. Django discovers five new tests, including four PostgreSQL integration tests that SQLite skips and one aging test that both databases run. PostgreSQL skip counts are unchanged. The focused run leaves the three previous opt-in Windows bridges disabled. The targeted run enables those bridges and the Phase 9B XML financial bridge. The selected Flutter run adds one scope test and the browser run adds two. The Windows suite skips the live Tally read. Full Flutter, unrestricted frontend lint, production-selectable provider tests and live environment runs were outside this verification.

The desktop build, TypeScript, targeted ESLint and focused Flutter analysis passed. Django reported no migration changes. Graphify refreshed the graph after a Windows file-lock retry and reported partial extraction for generated desktop files. Git whitespace checks passed.

## Verification commands

Backend commands used the existing local harness from the backend directory. It uses loopback PostgreSQL with distinct disposable aliases or the isolated SQLite settings. The 9C aliases share the already validated disposable financial rehearsal prefix. The harness uses local test mail and broker settings and keeps outbound accounting flags off.

```powershell
# Broad PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9c-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4 *

# Focused PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9c-focus/test.ps1" -Postgres apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1 *

# Four synthetic Windows bridges
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests='test_phase7b_exact_readback_replay_conflict_and_atomic_rollback test_phase7b_competing_claim_expiry_and_holds test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot test_phase7c_complete_windows_lifecycle test_phase7c_stock_missing_discrepancy_and_duplicates test_phase7c_scope_rollback_and_duplicate_report_race test_phase7c_identity_and_atomic_observation test_phase8a_capture_exact_quantity_and_review_preserves_stock test_phase8a_scopes_missing_policy_and_legacy_fences test_phase8a_decision_and_observation_rollback_and_review_races test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock test_phase8b_complete_correction_and_explicit_settlement test_phase8b_replacement_authority_and_unknown_outcomes test_phase8b_optional_settlement_and_atomic_races test_phase8b_credential_workspace_and_identity_races test_phase8b_windows_replacement_connector_exports_only_the_original_voucher test_phase8c_reconciliation_journal_and_new_cycle'.Split() | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/9c-roundtrip/test.ps1" -Postgres apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2 *

# Reporting and finance migration coverage
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9c-acceptance/test.ps1" -Postgres apps.tally.test_financial_reporting apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2 *

# Broad SQLite
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/9c-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 *

# Initial cutover and historical attribution
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1 *
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse *

# Migration consistency
& "$r/9c-acceptance/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$project = 'tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=normal'
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check

# mobile
flutter test --no-pub test/tally_financial_panel_test.dart test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
flutter analyze --no-pub lib/features/tally/tally_financial_panel.dart test/tally_financial_panel_test.dart

# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npm run test:run -- tests/lib/financialPanel.test.tsx --maxWorkers=1 --testTimeout=25000 --disableConsoleIntercept --silent=false --reporter=verbose
npx tsc --noEmit
npx eslint components/pages/agent/FinancialPanel.tsx lib/sync/syncClient.ts tests/lib/financialPanel.test.tsx
```


## Acceptance checklist

- [x] Existing selectors, authorization and application screens reused.
- [x] Scoped customer detail, native allocation navigation, nested assignment and deduplicated totals exercised.
- [x] Independent outstanding, balances, bill history, receipt postings, payments and corrections preserved.
- [x] Currency groups, unavailable coverage, source dates and verified aging kept distinct.
- [x] Operational exposure and protected reconciliation evidence keep their original ownership.
- [x] Final regression results and executed evidence recorded.
- [x] Actual Tally and production activity remain held.

# Phase 9B voucher and bill-wise synchronization

**CONDITIONAL PASS for synthetic development.** The capture and publication foundation passed the final regression suites. Installed-release evidence and full archived-generation financial verification remain open. Phase 9C is ready for separately authorized synthetic development.

## Phase 9A audit

- The financial serializers require explicit exact amounts and currency, preserve signed values, and distinguish an explicit zero from an unavailable amount. Signed amounts must agree with the source balance classification. The 18-digit, two-decimal contract covers the supported synthetic fixtures.
- Admission binds the operation to the commercial workspace, technical generation, verified company GUID and current connector credentials. Finalization checks expected batches, record counts, current scope and source chronology in a transaction. Failed captures leave the last verified snapshot available.
- Incomplete, ambiguous, unsupported and failed Phase 9A manifests entered RUNNING even though they could never satisfy finalization. They now enter FAILED together with their snapshot and cannot stage rows or publish. The existing stale-run sweep can fail abandoned runs in an active scope. An abandoned run from a previous revision or retired generation is excluded from current reads and from mutation and publication. Its stored status can remain RUNNING under the database guard.
- Nullable freshness renders as unknown. Historical snapshot headers with blank currency or unavailable scalar totals carry provenance. Reported balances come from positively attributed rows, grouped by currency. A verified empty capture leaves an unobserved customer's balance unavailable.
- Verified ledger balance, official outstanding and voucher history publish independently. ODBC provides no verified voucher or allocation coverage. [Phase 9A report](PHASE_9A_FINANCIAL_CAPTURE_AND_SAFE_PUBLICATION_REPORT.md) · [Financial capture](../../backend/apps/tally/financial_capture.py)

## Staging, publication and migration

The ordinary voucher batch path previously updated the published voucher and replaced its entries while the run was open. An in-flight or failed refresh could change what readers saw. Ordinary verified XML extraction could skip a row missing its native identity. Batches now persist candidate evidence and replay receipts. Malformed source rows fail extraction or verified admission. The existing Brand lock, sync run, snapshot, batch indexes and digest checks govern one transaction for finalized publication. Identical normalized batch and finalization retries are idempotent. A changed replay conflicts and a delayed capture cannot replace later publication.

The Ponytail review compared three persistence options. Turning the current voucher into a version row would change the stable ID and uniqueness relied on by invoice creation and reconciliation. Storing one JSON object per batch would make source-identity lookup and immutable per-voucher retention depend on scanning batches. Migration 0047 adds one per-voucher version table with atomically retained posting and allocation evidence. It gives existing bill rows optional ownership and source evidence. Ordinary published history still uses its existing voucher, entry and allocation models and retains compatible row IDs. A pre-0047 published record is archived on its first replacement. Evidence already superseded before 0047 cannot be recovered from the current projection.

The migration depends on 0046. It preserves rows without backfilling guessed identity, currency, sign or ownership. The reverse guard refuses downgrade while a retained version or bill evidence would be discarded. Forward and reverse SQL show the additive table, fields, indexes and uniqueness constraints and the inverse DDL. The evidence guard is Python and requires an actual migration rehearsal. An ordinary run that had received voucher batches before the upgrade needs a fresh capture because the earlier batch did not retain staged versions. [Migration](../../backend/apps/tally/migrations/0047_voucher_capture_versions.py) · [Populated migration test](../../backend/apps/tally/test_voucher_migration.py)

## Voucher, receipt and bill evidence

The registered synthetic XML contract declares a bounded accounting period, accounting date, source as-of, exact company GUID, supported categories, source completeness and separate voucher and bill counts. StockFlow issues the run identity. The Windows connector provides the response digest and sends explicit lists even when empty. Staging checks scope, the response digest and the batch replay digest. Transport counts alone establish delivery. Publication rechecks company, connector, workspace, chronology and ownership.

Authoritative history requires a nonzero normalized voucher GUID, a positive master ID and synthetic revision, stable scoped posting ledger GUIDs, one authorized party ledger and independent native bill identity. Bill identity combines the source ledger and bill GUID within the capture scope. Numbers, references and names remain display evidence. Historical Tally invoices and opening bills may be present without local StockFlow invoices. Duplicate or unresolved identity fails closed. A voucher or bill cannot silently transfer verified history to a different customer or ledger.

The supported synthetic categories are Sales, Receipt, Payment, Credit Note and Debit Note. Classification comes from the fixture. Capture conserves signed allocations against the verified party posting, checks the balancing postings and retains available transaction and base amounts. A related bill must belong to the same captured customer, ledger and currency. New bills, against-bill allocations, advances, on-account amounts and explicit full reversals retain their source classifications and amounts. A reversal requires the original voucher and allocation identities. Unsupported allocation coverage holds the voucher evidence and exposes a diagnostic. Missing allocations stay unavailable. Fixture signs require independent installed-release verification.

The published fixture contains ₹75,000 in three original invoices and a ₹45,000 receipt, split ₹25,000 and ₹20,000 against two identified bills. The source bill report independently shows ₹0, ₹10,000 and ₹20,000, for ₹30,000 pending. Source closing balance is ₹33,000 and official outstanding is ₹31,000. These values retain independent provenance. Local and Optional invoice amounts, invoice execution, discrepancies and corrections do not feed official outstanding.

Aging uses the declared accounting date and verified due date. Due on the accounting date is current. A missing or unsupported due date leaves aging unverified. Settled bills are outside pending aging. Credit periods are retained where supplied and are never converted to guessed due dates. Verified cancellation and explicit deletion create new observations on the same voucher identity. Bounded omission leaves prior evidence available. [Voucher service](../../backend/apps/tally/voucher_history.py) · [Executed synthetic evidence](examples/PHASE_9B_SYNTHETIC_VOUCHER_AND_BILLWISE_LIFECYCLE.json)

## Scope, protected accounting and read surfaces

Current reads recheck the original generation and current verified customer–ledger relationship. The admin can inspect voucher versions in the active generation. The customer endpoint admits agents through current customer assignment. Archived generations retain their original provenance and stay out of current reads. The full archived financial view and end-to-end restoration rehearsal remain later phase work. A restored active generation needs fresh positive capture. Outstanding alone remains informational for switching.

An exact Phase 7 association can receive read-only evidence on its existing identity. Financial capture does not edit its canonical voucher or invoice job. Contradictory evidence is retained as held and cannot clear a discrepancy or bypass Phase 8 observation, decision, correction or settlement. The protection fixture compares approved invoice, order, voucher, job and review hashes, customer and shipment identity, stock, price and outbound job counts before and after publication. Existing outbound holds remain in force.

The existing API, Flutter data viewer, ledger detail and voucher detail surface the latest attempt and retained history, bill status and missing due dates, source as-of, currency and posting and allocation roles. Legacy voucher evidence remains unverified. Held diagnostics use bounded codes and exclude credentials and unrestricted source XML.

## Windows transport

The cross-language rehearsal parses synthetic XML through the Windows parser and HTTP client, records its generated requests on mocked HTTP, then sends the resulting manifest and batch through the Django serializer, staging, finalization and read paths. It verifies the XML digest and published accounting evidence. The earlier Optional, observation and correction bridges also run on synthetic or mocked transports. No custom TDL was added. [Windows parser](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/SyntheticVoucherHistory.cs) · [Round-trip test](../../backend/apps/tally/test_voucher_history.py)

## PostgreSQL atomicity

Independent sessions exercise deterministic finalization ordering, duplicate finalization, stale capture rejection, workspace advancement, customer ownership invalidation and credential rotation. An unrelated tenant can complete synchronization while a voucher publication holds a different Brand lock. Injected staging and publication failures roll back before partial history becomes authoritative and preserve the prior publication. Verified invoice observation and reconciliation decisions race the financial finalization through the existing Brand lock. Database integrity guards remain enabled. The rehearsal covers these application paths.

## Files changed

| Component | Files |
| --- | --- |
| Backend | financial_capture.py, voucher_history.py, models.py, serializers.py, services.py, views.py, invoice_rehearsal.py |
| Schema and tests | migrations/0047_voucher_capture_versions.py, test_voucher_history.py, test_voucher_migration.py, test_financial_migration.py, test_dispatch_readiness.py, tests.py |
| Windows | SyntheticFinancialCapture.cs, SyntheticVoucherHistory.cs, XmlTallyDataSource.cs, TallyBackendClient.cs, TallyBackendClientTests.cs |
| Flutter | tally_data_viewer_screen.dart, tally_ledger_detail_screen.dart, tally_voucher_detail_screen.dart, tally_data_viewer_test.dart |
| Evidence and planning | This report, lifecycle JSON, Phase 9 gap analysis, controlled read-only plan and refreshed Graphify output |

## Production blockers and Phase 9C prerequisites

Actual Tally access, historical migration, production switching, accounting execution and deployment remain **NO-GO**. The installed release needs a separately approved read-only rehearsal for scope, native identifiers, change markers, completeness, reversals, credits, signs, currencies, precision and due dates. Agree on freshness, eligibility for aging, archival access, reporting calendars, and handling of unsupported records before rolling out verified provider reads.

Phase 9C needs separate synthetic authorization, a customer and agent route matrix, nested assignment and reassignment coverage, UI treatment of stale and missing evidence, and authorized aging grouped by currency. Phase 9D owns full lifecycle and restoration verification. [Proposed read-only plan](PHASE_9_CONTROLLED_FINANCIAL_READONLY_VERIFICATION_PLAN.md)

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 934 | 905 | 0 | 29 |
| Broad SQLite | 934 | 751 | 0 | 183 |
| Focused PostgreSQL | 450 | 447 | 0 | 3 |
| Financial capture and populated migration PostgreSQL | 13 | 13 | 0 | 0 |
| Targeted PostgreSQL with four synthetic Windows bridges | 31 | 31 | 0 | 0 |
| PostgreSQL publication race retest | 2 | 2 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| PostgreSQL historical WebSocket isolation retest | 1 | 1 | 0 | 0 |
| Full Windows connector | 331 | 330 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 58 | 58 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

These are independent results. Broad and focused Django discovery increased by nine tests. SQLite adds seven skips for PostgreSQL-only voucher history, populated migration and protected association coverage. The PostgreSQL and focused skip counts stayed at their Phase 9A baseline. The targeted suite adds eight tests and enables the new Windows bridge alongside the three existing bridges. Windows and the selected Flutter suite each add one test. The Windows skip is the explicitly disabled live read. Full Flutter, frontend lint and any live environment runs were outside this verification.

The desktop build and TypeScript check passed. Migration consistency reported no changes and the forward and reverse SQL was inspected. Both populated migration tests passed within the financial suite. The Phase 9A fixture was pinned to its own 0046 model state after a trial run showed that rejecting the 0046 downgrade can leave 0047 already reversed. Both evidence guards and their assertions remain in place. An earlier historical run passed 43 tests and hit a WebSocket receive timeout. The individual test passed, followed by the full isolated historical run in reverse order. Its assertions are unchanged. Graphify refreshed the code graph and reported partial extraction for generated desktop files. Git whitespace checks passed.

## Verification commands

The backend commands ran from the repository's backend directory. The local harness points PostgreSQL to a dedicated loopback test cluster with distinct disposable test aliases. It sets the broker and email backends to in-memory or local fixtures and leaves outbound accounting and invoice settings disabled. SQLite uses the existing isolated test settings.

```powershell
# Broad PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9b-complete-regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4

# Broad SQLite
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/9b-release-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1

# Focused PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9b-complete-focus/test.ps1" -Postgres apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1

# Four synthetic Windows bridges and targeted PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
$env:STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP="1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY="0"
$tests='test_phase7b_exact_readback_replay_conflict_and_atomic_rollback test_phase7b_competing_claim_expiry_and_holds test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot test_phase7c_complete_windows_lifecycle test_phase7c_stock_missing_discrepancy_and_duplicates test_phase7c_scope_rollback_and_duplicate_report_race test_phase7c_identity_and_atomic_observation test_phase8a_capture_exact_quantity_and_review_preserves_stock test_phase8a_scopes_missing_policy_and_legacy_fences test_phase8a_decision_and_observation_rollback_and_review_races test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock test_phase8b_complete_correction_and_explicit_settlement test_phase8b_replacement_authority_and_unknown_outcomes test_phase8b_optional_settlement_and_atomic_races test_phase8b_credential_workspace_and_identity_races test_phase8b_windows_replacement_connector_exports_only_the_original_voucher test_phase8c_reconciliation_journal_and_new_cycle'.Split() | ForEach-Object { "apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.$_" }
& "$r/9b-complete-roundtrip/test.ps1" -Postgres apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2

# Financial capture and populated migration PostgreSQL
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED="1"
& "$r/9b-complete-acceptance/test.ps1" -Postgres apps.tally.test_voucher_history apps.tally.test_voucher_migration apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2

# Publication race retest
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:PYTHONUNBUFFERED='1'
& "$r/9b-race-check/test.ps1" -Postgres apps.tally.test_voucher_history.VoucherHistoryTests.test_invalid_rows_rollback_and_publish_races apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it --verbosity 2

# Initial cutover, historical acceptance and migration inspection
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL="1"
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1

$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/9b-focus/makemigrations.ps1" -Postgres --check --dry-run

$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/9b-focus/sqlmigrate.ps1" -Postgres tally 0047

$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
& "$r/9b-focus/sqlmigrate.ps1" -Postgres tally 0047 --backwards
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL -ErrorAction SilentlyContinue
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1 --reverse
& "$r/9b-websocket-check/test.ps1" -Postgres apps.business.test_dataset_operating_context.WorkspaceRaceTests.test_websocket_delivers_only_current_commercial_audience_and_permanent_events --verbosity 2
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --logger 'console;verbosity=detailed'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check

# mobile
flutter test --no-pub test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart

# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

## Acceptance checklist

- [x] Existing capture, sync runs, locks, APIs and canonical accounting identities reused.
- [x] Running or failed captures preserve verified history. Identical replay and stale capture follow existing finalization rules.
- [x] Scoped identities, signed allocation conservation, explicit residuals, source currency and due-date availability verified on synthetic fixtures.
- [x] Official outstanding, ledger closing, pending bills, advances, credits and local invoice evidence remain separately sourced.
- [x] Protected invoice, review and stock state preserved in synthetic publication.
- [x] Final regression and migration results recorded with the executed Windows evidence.
- [x] Actual Tally, production and later-phase operations remain held.

Phase 9C can use the synthetic read contract when separately authorized. Existing observations remain on their original generation. An archived financial history view and full restoration rehearsal with populated voucher and bill captures remain Phase 9D work.

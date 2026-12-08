# Phase 9A financial capture and safe snapshot publication

## 1. Executive summary

Phase 9A receives a **CONDITIONAL PASS for synthetic development**. It separates master synchronization, verified ledger balances and verified outstanding. The existing sync-run and snapshot models stage explicitly scoped synthetic XML evidence until it is eligible for publication. Missing or malformed evidence leaves the last verified balance available. Genuine zero publishes with a verified currency. Generic voucher history remains unverified. Actual Tally operations, historical migration, production switching and deployment remain **NO-GO**. [Captured synthetic financial lifecycle](examples/PHASE_9A_SYNTHETIC_FINANCIAL_CAPTURE_AND_PUBLICATION.json)

## 2. Ponytail reuse assessment

Graphify located the existing sync-run, batch and outstanding models, company proof and connector registration, commercial lock, customer assignment, historical scoping and administrator viewer. The changes reuse those components and the existing start, ledger batch, finalize and fail routes. The synthetic financial contract uses the same database and status fields. The work adds no scheduler, parallel synchronization engine, accounting writer, bill-allocation service, dashboard, dependency or journal.

## 3. Independent financial source audit

| Stage | Classification and source result |
| --- | --- |
| Provider and XML | Defective for amount availability. Ledger and generic voucher parsers previously substituted zero when a value was missing or invalid. The XML ledger enrichment used a separate company check and so lacked operation-bound financial proof. ODBC ledger extraction could also synthesize zero and its voucher and allocation stubs returned empty sequences. |
| Windows wire payload | Defective. Generic ledger uploads assigned INR and communicated no sign or completeness proof. Verified amounts now use invariant fixed-point strings on the synthetic path. |
| Backend batch input | Defective. The legacy start, batch and model paths supplied fallback currency or fabricated zero, and posting amounts defaulted to zero. Posted ledger balances now remain unverified staging evidence. |
| Staging and finalization | Defective. Generic closing balance normalization fed official totals and mutable ledger balances could change during a run. A generic voucher batch can still replace prior mutable rows before finalization. New scoped financial rows publish only through completed verified captures. Generic voucher results from unfinished runs are suppressed. |
| Read selectors and clients | Defective. Old totals combined currencies and client fallbacks rendered unavailable as zero or displayed currency symbols without proof. Current reads now require completed current-scope evidence and matching customer ownership. |
| Provider classification, bill allocation and payment history | Deferred or requiring live provider verification. Phase 9A establishes a fixture contract and holds unsupported provider behavior. |

[Windows extraction](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [Capture and publication](../../backend/apps/tally/financial_capture.py) · [Legacy sync](../../backend/apps/tally/services.py) · [Financial API](../../backend/apps/tally/views.py)

## 4. Confirmed defects and corrections

Removed financial defaults that fabricated zero, INR or a debit type. Bound the verified path to an exact company response, authorized connector and call scope. Separated closing balance from outstanding. Current API aggregation groups by currency and omits a combined total. Voucher presentation now requires an eligible generic run and marks the resulting records unverified for finance. Existing invoice projection and historical evidence remain independently owned.

## 5. Strict financial amount parsing

Windows recognizes missing, empty, malformed, unsupported and out-of-range amounts separately from valid decimals and explicit zero. The supported contract is an invariant signed fixed-point decimal within the existing 18-digit, two-decimal database range. Scale or size in excess of that range is rejected. Valid values preserve their sign and numeric precision. Exponents, nonfinite values, currency or accounting suffixes and ill-formed tokens cannot pass as verified amounts. HTTP verification requires exact decimal strings for synthetic rows. Generic voucher entries and allocation amounts use nullable fields and remain unverified. Existing stock quantity and invoice matching parsers were kept separate.

## 6. Opening and closing balance integrity

Missing ledger values stage as unavailable. The master identity and metadata can complete independently. Current customer ledger balances read the separate verified ledger-balance snapshot. Missing opening evidence can show the last verified opening in the same currency and scope with its own as-of date. Legacy mutable monetary fields retain their stored data for provenance and are no longer the source for financial presentation.

## 7. Accounting sign semantics

The synthetic protocol requires both the signed value and explicit `DEBIT`, `CREDIT` or `ZERO`. It accepts positive debit and negative credit only when the classification corroborates the fixture sign, and exposes the signed source amount alongside any normalized outstanding. Missing classification, conflicts and unsupported representations cannot publish. This is a mocked convention. The installed-release convention remains a prerequisite.

## 8. Currency integrity

The fixture explicitly supports INR and USD. Uploaded rows require their own reported currency. Optional base amount and base currency are retained together as secondary evidence and do not feed the outstanding total. Totals group by verified currency, keep true zero visible and leave a scalar unavailable when currencies differ. The contract supplies no automatic conversion, fallback currency or inferred exchange rate.

## 9. Capture evidence contract

A server-issued sync ID binds Brand, dataset, connection, workspace revision and the authenticated registered connector. The manifest records protocol, operation-bound company GUID, XML transport, capture type, signed fixed-point representation, source as-of, source-envelope digest and declared provider completeness. Each batch echoes the company GUID and source-envelope digest and carries exact ledger identities. Existing batch indices, payload digests, record counts and ledger uniqueness establish transport completeness. A complete capture with one explicit empty batch can publish as verified empty. Failed, partial, ambiguous, unsupported, malformed or superseded captures do not establish balances. The synthetic manifest supplies no installed-provider completeness guarantee.

## 10. Company identity and scope

The capture requires the current operational Tally connection with the verified company GUID. It compares the parsed evidence and stored company GUID, rejects missing, zero, malformed and different identifiers, and checks the same company and envelope binding per batch. Stage, finalize and fail revalidate current workspace, connection and credential. Ordinary connector keys and preparation-only registrations lack financial capture authority. The synthetic path also requires the disposable localhost PostgreSQL database identity and existing lifecycle enablement. Legacy master sync is a separate path through the same operations.

## 11. Snapshot publication and rollback

The existing Brand transaction serializes writes. A batch validates before rows and receipt are committed together. An authenticated invalid batch closes its attempt after the rejected staging writes roll back, with a durable diagnostic and HTTP 400 response. This also holds when a valid earlier batch had satisfied the declared transport counts. Finalization checks staged customer links, indices, counts and completeness under lock, advances the completed snapshot and sync-run status atomically, and supersedes only a prior eligible capture of the same report type and scope. A concurrent or delayed older capture cannot replace the latest eligible balance. Duplicate finalize retrieves the existing committed result.

## 12. Last verified snapshot behavior

The fixture first publishes INR 75,000. Failed, malformed, missing, incomplete and unsupported attempts preserve its snapshot ID and balance. A final complete capture publishes explicit INR zero and keeps a separately grouped USD credit. A customer without any verified capture remains unavailable. The administrator can distinguish the last verified as-of date, latest attempt and transport status. A 15-minute freshness threshold applies only in the test fixture. [Captured lifecycle](examples/PHASE_9A_SYNTHETIC_FINANCIAL_CAPTURE_AND_PUBLICATION.json)

## 13. Ledger attribution

Financial attribution resolves a stable normalized GUID in the exact company and technical connection. Ambiguous, duplicate, foreign and missing identities fail closed. The customer and ledger must agree in both directions and satisfy current active scope and verification. StockFlow-origin customers require verified ledger association evidence. Staged rows retain the customer ID and validate it again on publication and read, so reassignment or conflicting links cannot silently attribute an old balance to a different customer. No names, GSTINs or automatic ownership repairs are used.

## 14. Ledger balance versus outstanding

The source report type is explicit and has independent current and historical snapshots. Ledger balance data can show source closing and opening values without providing official outstanding. Outstanding rows come from the synthetic outstanding report, with bill-wise unavailable. No local invoices, receipts, inferred bill references or native allocations supply authoritative totals.

## 15. Voucher publication limitations

Generic voucher batches currently replace voucher entries while the run is active. The list and detail omit pending and failed run rows and label eligible generic rows as unverified financial history. This also means an older generic row overwritten by an unfinished run can become temporarily unavailable. Retaining prior generic versions and publishing all voucher and allocation evidence atomically remain Phase 9B work. The protected invoice-voucher guard and its original receipt and reconciliation evidence remain active. Official outstanding does not read generic vouchers or their entries.

## 16. XML and ODBC capability boundaries

The Windows connector preserves nullable master financial amounts and their parse classification. Synthetic XML provides operation-bound scope and a manifest for the existing backend routes. ODBC master reads continue. Unsupported ODBC voucher and allocation calls report unsupported, and the connector logs that verified XML is needed. Empty legacy extraction cannot publish financial evidence. Operation-bound native XML, including provider completeness, is still unverified.

## 17. Pending exposure separation

Local unapproved dispatch, approved unimported invoices, unknown outcomes, Optional vouchers, Regular vouchers and discrepancies remain operational states. None feeds the official financial aggregation. The invoice and ledger durable workers keep their existing purpose and ownership. Neither failed invoice sync nor a reconciliation delta is treated as an authoritative financial balance.

## 18. Current and historical financial scope

Selectors require the current dataset, eligible technical connection, workspace revision, report type and completed verified capture. Archived and retired rows are preserved outside current totals. A new workspace or same-company restoration must supply fresh evidence. Outstanding balance records remain informational for switching. Phase 9A expands no historical finance presentation.

## 19. Administrator diagnostics

The existing admin viewer shows grouped amounts, verified zero, verified empty, unavailable, stale and last verified evidence. The latest attempt can explain incomplete transport, unavailable transport, amount, sign, currency, company and attribution issues without exposing credentials. Ledger detail separates verified ledger and outstanding values. Generic voucher detail shows its financial verification status. The authorized customer detail route uses the scoped current selector and reports unavailable explicitly. Group-based agent access stays on existing authorized customer rules.

## 20. Inventory and historical preservation

Tests compare stock, selling price, reservation, order and shipment references, approved invoice digest, retained original receipt and review before and after financial publication and failure. The financial path creates no ledger or invoice claims and has no connector accounting-write operation. Prior schema data survives the populated migration rehearsal. Ledger master defaults have no effect on the physical stock master or standalone workflows.

## 21. PostgreSQL concurrency

Independent sessions exercise the existing Brand lock against concurrent finalization, competing captures and workspace advancement. The suite injects failures during batch persistence and finalization. Tests distinguish application-level atomicity from arbitrary direct SQL writer guarantees. Scope and role are revalidated on use, and current snapshot reads remain separated from staged writes.

## 22. Files modified and migrations

- Backend capture contract, sync and summary paths in `backend/apps/tally/financial_capture.py`, `services.py`, `views.py`, `serializers.py`, `models.py`, `urls.py` and the existing synthetic isolation helper in `invoice_rehearsal.py`.
- Migration `0046_financial_capture_provenance.py` adds nullable snapshot customer attribution and row source evidence. It permits null numeric values where unavailable was previously indistinguishable from fabricated zero and changes default currency to blank. Existing IDs and historical amounts are preserved without labeling legacy data verified. The previous schema requires non-null amounts and has no row provenance columns. The Django reverse guard rejects any downgrade that would erase those distinctions. The generated SQL shows the old defaults and cannot execute the Python guard.
- Windows models in `Core/Models/FinancialAmount.cs`, `Ledger.cs` and `Voucher.cs`. Connector extraction and payload changes in `Http/XmlTallyDataSource.cs`, `SyntheticFinancialCapture.cs`, `TallyBackendClient.cs`, `Odbc/OdbcTallyDataSource.cs` and `Sync/TallySyncService.cs`. Tests in `TallyBackendClientTests.cs`, `XmlTallyDataSourceTests.cs` and `OdbcTallyDataSourceTests.cs`.
- Flutter presentation in `tally_data_viewer_screen.dart`, `tally_ledger_detail_screen.dart`, `tally_voucher_detail_screen.dart` and `tally_settings_screen.dart`, with `test/tally_data_viewer_test.dart`.
- Backend new tests in `test_financial_capture.py` and `test_financial_migration.py`. Existing coverage updated in `tests.py`, `test_customer_workflow.py`, `test_dispatch_readiness.py`, `test_finalize_postgres.py`, `test_lifecycle_verification.py`, `test_operating_modes.py` and `apps/business/test_dataset_operating_context.py`.
- This report, the evidence JSON, the financial gap analysis, the proposed verification plan and refreshed Graphify artifacts.

## 23. Exact regression results

Use the existing disposable runners and in-memory broker. The SQLite run starts without the PostgreSQL rehearsal environment. The connector bridge cases use the compiled Windows test project and mocked responses.

```powershell
# backend
$r = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = 'apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/9a-sqlite/test.ps1" @apps --verbosity 1
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
& "$r/9a-release-broad/test.ps1" -Postgres @apps --verbosity 1 --parallel 4
& "$r/9a-final-focus/test.ps1" -Postgres apps.tally.test_financial_capture apps.tally.test_financial_migration apps.tally.tests apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$r/9a-final-smoke/test.ps1" -Postgres apps.tally.test_financial_capture apps.tally.test_financial_migration --verbosity 2
$lifecycle = 'apps.tally.test_lifecycle_verification.LifecycleVerificationTests'
& "$r/9a-release-migration/test.ps1" -Postgres apps.tally.test_financial_migration "$lifecycle.test_phase_three_migrations_preserve_preexisting_records_and_reverse_where_safe" "$lifecycle.test_reversing_external_identifier_uniqueness_refuses_retained_generations" --verbosity 2
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$fixture = 'apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
$names = @(
    'test_phase7b_exact_readback_replay_conflict_and_atomic_rollback',
    'test_phase7b_competing_claim_expiry_and_holds',
    'test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot',
    'test_phase7c_complete_windows_lifecycle',
    'test_phase7c_stock_missing_discrepancy_and_duplicates',
    'test_phase7c_scope_rollback_and_duplicate_report_race',
    'test_phase7c_identity_and_atomic_observation',
    'test_phase8a_capture_exact_quantity_and_review_preserves_stock',
    'test_phase8a_scopes_missing_policy_and_legacy_fences',
    'test_phase8a_decision_and_observation_rollback_and_review_races',
    'test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock',
    'test_phase8b_complete_correction_and_explicit_settlement',
    'test_phase8b_replacement_authority_and_unknown_outcomes',
    'test_phase8b_optional_settlement_and_atomic_races',
    'test_phase8b_credential_workspace_and_identity_races',
    'test_phase8b_windows_replacement_connector_exports_only_the_original_voucher',
    'test_phase8c_reconciliation_journal_and_new_cycle'
)
$tests = $names | ForEach-Object { "$fixture.$_" }
& "$r/9a-final-roundtrip/test.ps1" -Postgres apps.tally.test_financial_capture apps.tally.test_financial_migration @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$r/9a-focus/makemigrations.ps1" -Postgres --check --dry-run
& "$r/9a-focus/sqlmigrate.ps1" -Postgres tally 0046
& "$r/9a-focus/sqlmigrate.ps1" -Postgres tally 0046 --backwards
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$project = 'tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=detailed'
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_data_viewer_test.dart test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 925 | 896 | 0 | 29 |
| Broad SQLite | 925 | 749 | 0 | 176 |
| Focused PostgreSQL | 441 | 438 | 0 | 3 |
| Financial capture and migration PostgreSQL | 5 | 5 | 0 | 0 |
| Populated financial and prior lifecycle migration compatibility | 3 | 3 | 0 | 0 |
| Targeted PostgreSQL with all three synthetic Windows bridges | 23 | 23 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 330 | 329 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 57 | 57 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

Counts are independent for each run. Broad discovery increased by five financial and schema tests. SQLite skips the three financial integration cases and populated migration rehearsal that require PostgreSQL. The focused suite adds the legacy Tally sync and viewer cases to the prior focus. The targeted suite adds five tests to the previous bridge run. Windows adds a parser matrix, an exact synthetic payload test and unsupported ODBC coverage. The selected Flutter run includes the financial data viewer.

Desktop build, TypeScript, migration consistency, forward and reverse SQL inspection, Graphify refresh and `git diff --check` passed. Graphify reported partial extraction for generated desktop files. The opt-in live Tally read, full Flutter run and frontend lint were outside this run. The opt-in read accounted for the sole Windows connector skip.

Development runs identified legacy assertions that treated ordinary closing balance input as verified outstanding, a diagnostic that rolled back with a rejected batch, and old downgrade fixtures that inherited the newly nullable defaults. The corrected tests verify the old evidence remains intact, report rejection durably, and retain the downgrade guard.

## 24. Live verification requirements

Verify installed build identity, operation-bound company and report evidence, source as-of and completeness, currency attribution, sign and precision, verified empty, independent outstanding, and stable ledger identity. Use a named operator and approver on an exact disposable company with before-and-after evidence and a read-only request allowlist. [Proposed verification plan](PHASE_9_CONTROLLED_FINANCIAL_READONLY_VERIFICATION_PLAN.md)

## 25. Remaining business decisions

Approve the production freshness policy and supported sign, classification, currency and precision contract. Approve how to represent different source periods, unavailable base representations, credit and advance records. Establish release-specific evidence for official outstanding, historical access and duplicate handling before expanding the financial scope.

## 26. Phase 9B prerequisites

The capture foundation is ready for separately authorized synthetic Phase 9B development. Phase 9B needs fixtures with stable voucher, ledger and bill identities, explicit capability boundaries, supported bill and allocation semantics, staged version retention and atomic publication. Installed-provider identity and completeness remain separate prerequisites for actual use. [Phase 9 gap analysis](PHASE_9_FINANCIAL_AND_BILLWISE_SYNCHRONIZATION_GAP_ANALYSIS.md)

## 27. Acceptance checklist

- [x] Final recorded regression results and retained evidence.
- [x] Exact amounts, explicit zero, currency grouping and corroborated synthetic signs.
- [x] Scope, completeness, immutable attribution, current history separation and atomic publication using existing sync structures.
- [x] Ledger balance and authoritative outstanding separated, with unsupported voucher and bill interpretation held.
- [x] Prior financial evidence, invoice history and physical inventory preserved within the synthetic scope.
- [x] Live Tally, actual historical migration, switching, deployment and further phases remain held.

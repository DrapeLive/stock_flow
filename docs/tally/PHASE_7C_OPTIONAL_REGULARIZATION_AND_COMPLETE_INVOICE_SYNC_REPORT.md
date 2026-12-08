# Phase 7C optional regularization and complete invoice synchronization

30 November 2026 · Disposable PostgreSQL, temporary Windows SQLite and mocked Tally exchanges

## 1. Executive summary

Phase 7C and overall Phase 7 earn a **CONDITIONAL PASS** for synthetic development. The disposable lifecycle seals a shipment approval, sends one mocked Optional Sales CREATE, verifies its readback and observes an external accountant's simulated Regular transition. PostgreSQL updates the existing job and voucher projection with the observation audit. The physical inventory, approved invoice and shipment retain their original values. [Captured lifecycle and review evidence](examples/PHASE_7C_COMPLETE_OPTIONAL_TO_REGULAR_LIFECYCLE.json)

## 2. Ponytail reuse assessment

The implementation extends the Phase 7B boundary, immutable approval, Windows voucher collection and comparison, PostgreSQL commercial locks, invoice job and audit, voucher projection, and existing mobile status views. The existing protected SQLite journal continues to own CREATE recovery. The read-only capture can be repeated under a new window without a second database, queue, scheduler, public route, reconciliation engine or dependency.

## 3. Independent Phase 7A and 7B verification

| Classification | Source and evidence |
| --- | --- |
| Verified | Dispatch approval seals the original snapshot SHA-256. The independent approval and import policies share the current accounting checks. Preparation leaves the original invoice and shipment tied to one held job. |
| Verified | The first approved synthetic claim permits only an Optional CREATE of the configured Sales voucher type. The Windows worker checks company identity on each exchange and correlates receipt master, stable voucher GUID and separate provider number. The PostgreSQL association and audit roll back together. |
| Verified | The temporary SQLite restart suite reran the possible-send checkpoint, exact report persistence and acknowledgment recovery. Invoice and ledger attempts with the same numeric ID remain isolated. Ambiguous work stays held. |
| Previously insufficiently verified | A stable Optional association did not prove subsequent Regular status, expected numbering changes, a full accounting comparison or complete-versus-incremental absence. Phase 7C adds these checks and exercises both representations through the Windows-to-PostgreSQL contract. |
| Defective | Generic voucher uploads could replace the verified projection. A prepared managed `VALIDATION_ONLY` job was considered settled for switching. Phase 7B also retained a digest and master but did not separately retain the parsed original receipt in PostgreSQL. |
| Deferred | Installed-release company proof, full data capture, numbering, provenance and actual stock and balance effects need separately authorized live verification. Ordinary execution remains held. |

The audit used the prerequisite, security, workspace, historical and lifecycle reports and captured examples. [Phase 0](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md) · [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Phase 3D](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md) · [Phase 5C](PHASE_5C_COMPLETE_CUSTOMER_SYNCHRONIZATION_REPORT.md) · [Phase 6C](PHASE_6C_COMPLETE_CATEGORY_MAPPING_AND_DISPATCH_VERIFICATION_REPORT.md) · [Phase 7A](PHASE_7A_OPTIONAL_SALES_APPROVAL_AND_JOB_PREPARATION_REPORT.md) · [Phase 7B](PHASE_7B_OPTIONAL_SALES_EXECUTION_AND_VERIFIED_READBACK_REPORT.md)

## 4. Confirmed defects and corrections

The generic voucher upload now fences the rehearsal-owned projection and its GUID and reference across the same dataset. The upload still accepts ordinary vouchers through the previous path. The readiness analysis counts prepared managed Optional jobs and review findings. The original job retains the exact receipt and readback, and the creation audit retains the digest. The observer checks the party's ledger group and GST classification, separate voucher-type identity and supported allocation rates and amounts. [Voucher upload](../../backend/apps/tally/services.py) · [Readiness findings](../../backend/apps/business/historical_ownership.py) · [Observation](../../backend/apps/tally/invoice_rehearsal.py)

## 5. Read-only voucher observation

The server issues one scoped capture window for the original registered installation, Brand, commercial dataset, current technical connection, verified company GUID and name, workspace revision, shipment, invoice, job, approval digest, voucher GUID and master ID. The original credential and its fingerprint must still match. The Windows method is available through the internal mock constructor and uses the existing XML collection export. The result contains an observation identity and capture time. There is no production route or scheduling entry for this method.

## 6. Stable voucher identity continuity

The same nonzero UUID is required. Braces and uppercase formatting are normalized. A matching number, master, reference or accounting amount alone cannot prove identity. The complete capture selects candidates by GUID, reference and master, then verifies a single match. Same-dataset collisions include retired connections and other invoice jobs. A changed master requires review even when the stable GUID still matches, pending provider verification.

## 7. Optional-to-Regular verification

An explicit active Regular flag with exact accounting evidence allows the existing job to become `SYNCED` and `REGULAR_VERIFIED`. The read-only Windows exchange does not perform a write. The created voucher GUID and original receipt, approval and shipment are retained. A later positively observed return to Optional enters review while keeping the prior verified association. A clean observation after an unresolved finding remains evidence for review. Phase 8 owns the decision that clears such a finding.

## 8. Provider numbering behavior

The local StockFlow invoice number, external reference, stable GUID, original master, initial Tally number and later Tally number have separate meanings. An unchanged or changed number is compatible with verified accounting. An empty provider number is represented separately from verified Regular status and does not independently block switching when all accounting and identity evidence is present. A different voucher's displayed number grants no identity match. Actual numbering behavior remains a live verification item.

## 9. Accounting content comparison

The Windows exporter normalizes amounts, unit-bearing quantities, rates, dates and UUIDs. It checks party identity and classification, configured voucher type and GUID, date, reference, representation, item GUID, actual and billed pieces, selling rate, HSN and unit, GST and tax rates, ledger identities and allocations, subtotal, tax, discount, rounding and total. Supported invoices carry zero unallocated discount and rounding. The accounting-only capture verifies one consolidated sales entry with zero inventory entries. Its grouped shipment is retained in the sealed approval and creation evidence. The extra XML classification and amount fields are deliberate mock contract fields pending installed-release proof. [Comparison source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/OptionalInvoiceEvidence.cs)

## 10. Discrepancy detection

The observer retains actual differing evidence in the invoice action and shows controlled field names and review state to the operator. A positive Regular flag with changed accounting is displayed as regularized with a discrepancy. The original approved facts and the last accepted voucher are retained. A missing required field produces an incomplete-evidence review. Neither a material change nor a missing fact allows another CREATE.

## 11. Missing, cancelled and duplicate voucher behavior

Absence in a partial capture is recorded without changing the job or projection. A positively complete mock capture with no candidate is a missing-voucher finding. Explicit cancellation and deletion are separate findings. Duplicate or conflicting identities remain under review. The system retains the original associated voucher, including after conflicting reports.

## 12. Observation ordering and freshness

The server serializes issuance and acceptance under the Brand and original job locks. One window at a time allows a scoped capture, and a report must be observed within the issued window and submitted before expiry. A previously committed digest returns its original result. A superseded or expired unaccepted window is stale. Changed evidence for the most recently completed identity is retained as a conflict. Workspace advance, retirement and credential rotation fence observation. This proves the ordering of scoped mock captures. The installed provider must prove its own source freshness and completeness before live use. No `AlterID` semantics were assumed.

## 13. Atomic status and audit persistence

The transaction validates the original approved job and its verified association, locks the voucher, evaluates the capture and saves status plus audit. Clean results update the existing voucher flag, observed number and last-seen time. A duplicate report cannot add a second transition. Injected errors in voucher, job and audit writes roll back the projection and status. The original creation receipt and digest remain usable in subsequent review.

## 14. Financial projection limitations

The observed voucher is visible in the scoped accounting list and carries its verified Optional or Regular state. Customer and agent outstanding use completed Tally snapshots through `current_outstanding` and `agent_outstanding`. The observer does not add local invoices to those balances or publish a new financial snapshot. The Windows round trip preserves the existing provider-supplied ₹37 outstanding row. Local dispatched order sales remain operational activity. A full Tally sales summary, accounting balance effect, bill-wise synchronization and pending exposure measures require Phase 9 or verified provider data. [Current financial snapshot publication](../../backend/apps/tally/services.py)

## 15. Physical inventory preservation

The test counts physical pieces across the stored size sets. The real reservation and dispatch paths reduce 500 to 400 for a 100-piece shipment. Optional and Regular observations, report replay, a discrepancy, an incomplete capture, confirmed absence and duplicate evidence preserve those 400 pieces. The test imports a synthetic Tally stock master balance of −100 after starting the provider fixture at zero. Neither that imported balance nor voucher review changes StockFlow prices, reserved quantities or shipment contents.

## 16. Durable recovery regression

The Windows suite reopens real temporary SQLite files through each protected CREATE stage, including claim, preflight and unsuccessful possible-send persistence, crash before and after possible send, lost response, receipt, verified report, pending report, acknowledgment, and failed acknowledgment persistence. Expired reports retain pending evidence. Existing ledger recovery and concurrent worker scenarios pass. A read-only observation uses the persisted installation identifier and leaves the existing CREATE journal intact. [Phase 7B recovery evidence](examples/PHASE_7B_SYNTHETIC_OPTIONAL_SALES_READBACK_AND_RECOVERY.json)

## 17. Company switching readiness

An unapproved Tally invoice, a prepared managed job, an unknown external outcome and a verified Optional awaiting regularization remain blockers. Review statuses, including missing or cancelled voucher and accounting discrepancies, remain blockers. The verified Regular observation clears the original invoice's blockers while preserving historical job and voucher records. Outstanding balances are informational. Company switching was not executed. [Readiness analysis](../../backend/apps/tally/switching_readiness.py)

## 18. Client status and operator diagnostics

Flutter keeps approval, preparation/held, processing and review in the invoice workflow. It distinguishes verified Optional awaiting an accountant, verified Regular including unconfirmed numbering, a Regular discrepancy, and missing, cancelled, conflicting or unexpected voucher observations. The invoice detail displays the StockFlow number separately from the latest observed provider number. Managed observation findings have no ordinary retry or regularization action. The Tally administration list shows the review reason. Existing archived order navigation and browser workspace handling were verified by the regression suite.

## 19. Complete synthetic lifecycle

Both representations exercise authorized customer creation and ledger readback, order creation, packing, dispatch readiness, immutable invoice approval, held job, real Windows worker with one mocked CREATE, Optional association and a later Windows export consumed by PostgreSQL. Each groups 30 at ₹330, 15 at ₹350 and five at ₹370. The subtotal is ₹17,000, synthetic GST ₹850 and the total ₹17,850. Each original association moves to Regular with a separate provider number. The stale Optional report is rejected and the exact Regular report replays. The original receipt, historic invoice hashes, and stock are preserved. [Captured lifecycle](examples/PHASE_7C_COMPLETE_OPTIONAL_TO_REGULAR_LIFECYCLE.json)

## 20. PostgreSQL concurrency and rollback

Independent sessions with a deterministic Brand-lock barrier cover duplicate submission, credential replacement, workspace advancement, and intervening stock master publication. The suite also checks subsequent contradictory evidence, wrong scopes, a retired technical row, another invoice with the same voucher identity, and injected transaction failures. Ordinary synchronization cannot overwrite a rehearsal-owned projection. These checks cover the application locking boundary. Arbitrary SQL writers and fleet-wide drain remain production responsibilities.

## 21. Files modified

- Backend observation and fencing in `backend/apps/tally/invoice_rehearsal.py` and `services.py`, readiness in `backend/apps/business/historical_ownership.py`, and client projection in `backend/apps/orders/serializers.py`.
- PostgreSQL fixture, lifecycle and race coverage in `backend/apps/tally/test_dispatch_readiness.py`.
- Windows observer in `Sync/OptionalInvoiceRehearsal.cs`, shared comparison in `Http/OptionalInvoiceEvidence.cs`, and export reuse in `Http/XmlTallyDataSource.cs`. Tests in `OptionalInvoiceRecoveryTests.cs`.
- Flutter in `core/utils/tally_invoice_status.dart`, `features/orders/dispatch_invoice_review_screen.dart`, `features/tally/tally_invoice_sync_screen.dart` and `test/dispatch_invoice_review_test.dart`.
- Phase 7C report, actual evidence, Phase 7 gaps, controlled verification plan, Phase 8 assessment, and Graphify artifacts.

## 22. Migration requirements

No Django migration, new table or connector database migration. Observations and their report digest use existing job JSON and the existing action audit. Earlier verified Optional rows can use the original action digest and retained master and voucher projection. Older receipts absent from PostgreSQL are never reconstructed from guesses.

## 23. Exact regression commands and results

```powershell
# Run the backend commands from backend using the disposable runner settings.
$r = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = 'apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
& "$r/7c-regression/test.ps1" -Postgres @apps --verbosity 1 --parallel 3
& "$r/7c-sqlite/test.ps1" @apps --verbosity 1
$fixture = 'apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
& "$r/7c-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
& "$r/7c-roundtrip/test.ps1" -Postgres "$fixture.test_phase7b_exact_readback_replay_conflict_and_atomic_rollback" "$fixture.test_phase7b_competing_claim_expiry_and_holds" "$fixture.test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot" "$fixture.test_phase7c_complete_windows_lifecycle" "$fixture.test_phase7c_stock_missing_discrepancy_and_duplicates" "$fixture.test_phase7c_scope_rollback_and_duplicate_report_race" "$fixture.test_phase7c_identity_and_atomic_observation" --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$r/7c-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$project = 'tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests'
dotnet test $project --no-build --logger 'console;verbosity=detailed'
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 909 | 881 | 0 | 28 |
| Broad SQLite | 909 | 747 | 0 | 162 |
| Focused PostgreSQL | 295 | 293 | 0 | 2 |
| Targeted PostgreSQL including both Windows bridges | 7 | 7 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 315 | 314 | 0 | 1 |
| Windows ledger safety and durable recovery | 48 | 48 | 0 | 0 |
| Windows invoice observation and durable recovery | 67 | 67 | 0 | 0 |
| Selected Flutter | 50 | 50 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

Suites overlap and results are separate. The two opt-in PostgreSQL bridge tests passed in the targeted run. The Windows desktop build, TypeScript, Django migration consistency, Graphify refresh and `git diff --check` passed. The opt-in Windows live Tally test, full Flutter suite and frontend lint are outside the executed scope.

## 24. Live verification requirements

The installed release must establish operation-bound company identity, receipt correlation, voucher GUID and master continuity, complete and partial export semantics, numbering, supported accounting facts, capture provenance, and the stock and financial effects of Optional and Regular entries. The proposed plan requires separate authority for the accountant and the read-only connector. [Controlled verification proposal](PHASE_7_CONTROLLED_OPTIONAL_SALES_TEST_COMPANY_VERIFICATION_PLAN.md)

## 25. Production blockers

Actual outbound execution remains **NO-GO**. Production still needs installed-release proof, approved business freshness policy, production database and least-privilege review, durable authenticated report authority, and verified fleet scheduling and drain behavior. Decisions also remain for unsupported discount and rounding representations, unexpected master changes, and when a discrepancy may be accepted following authorized review.

## 26. Phase 8 prerequisites

The original snapshot, observed facts, durable evidence and switching blockers establish the requirements for separately authorized synthetic design and testing. Phase 8 must define explicit review decisions, operator authorization, verified correction readback and audit. [Source-supported Phase 8 gap analysis](PHASE_8_INVOICE_RECONCILIATION_GAP_ANALYSIS.md)

## 27. Final Phase 7 acceptance checklist

- The existing application workflow was exercised through both mocked invoice representations and one verified stable voucher per invoice.
- Read-only observation separated numbering changes from accounting differences and preserved the original shipment, approval, inventory and audited receipts.
- Stale and duplicate reports did not replace newer evidence. Unresolved findings and verified Optional stayed held. Verified Regular cleared the invoice-specific blockers.
- Phase 8 is ready for separately authorized synthetic work. Actual outbound invoice execution remains **NO-GO**.
- No live Tally access, production switching, historical migration, deployment, commit or push occurred.

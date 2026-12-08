# Phase 7B — Optional Sales execution, verified readback and durable recovery

## 1. Executive summary

Phase 7B adds an isolated Optional Sales rehearsal through the existing Windows invoice worker, verified readback and the existing PostgreSQL job and voucher models. The ordinary runtime remains held. The rehearsal accepts only a first, exact Phase 7A approval and records an Optional voucher awaiting accountant regularization only after verified readback.

## 2. Ponytail reuse assessment

Reused the approved snapshot and audit, Brand and connection scope, connector lease, XML builder and collection requests, company/counter validators, existing voucher projection and the Phase 5C SQLite journal with DPAPI. The rehearsal has no HTTP endpoint, runtime toggle, new table, transport library, job queue or second database.

## 3. Phase 7A prerequisite verification

The unchanged approval and job preserve the exact SHA-256, existing audit, current company, Brand, dataset, connection and revision, stable invoice key, and separate approval and preparation policies. Modern managed evidence is rechecked before a rehearsal lease and its one permitted possible send. Historical, prepared and unresolved outcomes remain held outside the rehearsal.

## 4. Existing connector architecture

The Windows service uses the existing backend payload parser, selected-company voucher XML builder and source collections. The production constructor continues to support only existing explicit historical read-back jobs. An internal constructor available to the test assembly accepts an in-memory backend and mocked exchange. It has no dependency on the real Tally transport.

## 5. Confirmed defects and corrections

The old worker contained an unreachable creation branch and a historical read-back parser that can return a numeric master ID as the voucher identifier. The ordinary worker now has only the historical read-back path. The rehearsal requires a nonzero voucher GUID alongside the separately acknowledged master ID, and preserves a distinct Tally-assigned number. It also refuses incomplete counters, mismatched accounting and lost responses.

The historical acceptance run also exposed a pre-existing date-boundary regression. Dashboard analytics used the UTC date for its default range and filtered orders by the local date. The default now uses the same local date as the query. The added fixture verifies an active shipment and excludes the archived shipment just after midnight in India.

## 6. Optional-only XML contract

The existing writer renders explicit company, configured Sales voucher type, CREATE, affirmative `ISOPTIONAL`, the StockFlow reference, invoice date, party ledger and approved representation. Its accounting-only form carries one consolidated sales allocation and no inventory quantity. Inventory form carries exact pieces, rates, HSN and unit. The test checks that the StockFlow number does not populate Tally's voucher-number field. Unsupported allocations, additional discounts, fractional pieces and excess rate precision are blocked.

## 7. Claim and execution authorization

The backend requires the verified disposable PostgreSQL database identity and a current registered connector. The first untouched held job must match its approved bytes, audit, shipment and workspace. The lease binds the actor, credential, installation, company GUID, job and first attempt. Current accounting and authorization are rechecked just before granting one possible send. No send can occur before the local checkpoint commits.

## 8. Operation-bound company verification

The same company name and nonzero GUID must appear in every mocked ledger, voucher type, stock item, candidate, receipt and voucher read-back response. Missing, wrong, zero, repeated or changed company evidence is rejected. The response envelope and embedded stable references are test fixtures, pending installed-release verification. No extra identity fields were added to the outgoing voucher XML.

## 9. Duplicate prevention

Existing voucher references block preflight without establishing ownership. The backend checks previous jobs on a shipment and voucher, reference and master conflicts across current and retired technical connections for the same dataset. The registry's existing connection identity uniqueness and the Brand lock protect the verified association in the application boundary. Resubmission returns the original job.

## 10. Mocked import response handling

The reused creation-counter validator requires a single creation, zero conflicting alterations, deletions, exceptions and errors, and a positive master acknowledgment. Partial, empty, malformed, contradictory and timed-out responses remain in review. The receipt by itself cannot establish verified status.

## 11. Verified voucher readback

The readback must match the receipt's master ID, a nonzero voucher GUID, the same company, date, selected voucher type, reference, party GUID, Optional status, representation and approved accounting allocation. Inventory readback additionally matches each stock GUID, pieces, rates, HSN, unit, GST and Sales allocations. For accounting-only postings, the approved groups remain in the evidence and the actual readback verifies the consolidated allocation and absence of inventory entries.

## 12. Atomic backend association

The job and voucher projection commit with one verification audit under the Brand and invoice locks. Exact replay returns the original verified result. Different or stale evidence is rejected. Injected audit failure rolls back the projection and job update. Public invoice success reports remain held for managed Optional Sales.

## 13. Durable connector execution journal

The existing SQLite table stores invoice attempts under an invoice-prefixed scope. Claim, preflight, possible send, receipt, verified report, report pending and acknowledgment advance using the existing checked transitions. The exact report bytes are protected before transmission. A restarted process does not call the CREATE exchange for an existing attempt.

## 14. SQLite upgrade and DPAPI protection

The existing database, installation identity, SQLite transaction, stage constraint and DPAPI protector are reused. Added fields extend the encrypted JSON shape, with no table or index change. Temporary real database reopen tests verify both invoice and ledger records and confirm that receipt and report facts are absent from the unprotected SQLite text. Older connectors that ignore unresolved evidence are unsuitable for continued execution.

## 15. Crash recovery matrix

| Last durable stage or interruption | Recovery |
| --- | --- |
| Claim acknowledgment lost before local record | Server lease governs the held outcome |
| Claim or preflight, including a failed possible-send commit | Report review with zero CREATE |
| Possible send or lost response | Retain uncertainty and report review |
| Receipt without verified readback | Retain the receipt and report review |
| Verified result or report pending | Replay the exact persisted report |
| Acknowledgment lost or local acknowledgment write failed | Replay once the original authorization allows it |
| Expired report | Keep pending evidence for review |

Every captured restart case issued zero additional blind CREATE requests. [Test-captured evidence](examples/PHASE_7B_SYNTHETIC_OPTIONAL_SALES_READBACK_AND_RECOVERY.json)

## 16. Report replay

The original claim scope and report digest are checked before a replay can return a result. Recovery never changes attempt, digest or workspace. Cross-language integration passes a sealed PostgreSQL fixture through the Windows parser and mock XML exchange, then applies the Windows report through the backend verifier.

## 17. Existing ledger journal compatibility

An open invoice and an open ledger with the same numeric job ID are isolated by scope and retain the same installation. Existing ledger reopen, report replay and failed-upgrade regression coverage runs unchanged.

## 18. Unknown outcome protection

An expired, first consumed or unresolved attempt cannot mint another claim. The public poll marks actual claim expiry as unknown, while the original durable evidence is retained. A possible send without verified readback goes to review even if a later voucher might exist. The synthetic path does not reopen that attempt or promote a historical validation-only job.

## 19. Scheduler limitations

The local invoice pause stops new acquisition and keeps pending mock recovery first in its scope. The interprocess lock prevents competing local rehearsal workers. Old workspace evidence remains isolated. This is installation-level behavior. Other workers and the fleet-wide drain remain separate.

## 20. Client status semantics

Flutter distinguishes approved or held preparation, unresolved review, and a verified Optional voucher awaiting accountant regularization. A verified provider number is shown separately from the local invoice number. Synthetic evidence has no ordinary reconciliation action. The browser keeps existing workspace behavior and the Windows settings screen gains the local invoice pause.

## 21. Historical and physical stock preservation

The captured PostgreSQL result preserves the original invoice and shipment, stock and historical approval hash. The approved 50 pieces remain grouped as 30 at ₹330, 15 at ₹350 and five at ₹370. The subtotal is ₹17,000, GST is ₹850 and the total is ₹17,850. Synthetic transport cannot change actual Tally or StockFlow inventory.

## 22. Files modified

- `backend/apps/tally/` includes `invoice_rehearsal.py`, `views.py` and `test_dispatch_readiness.py`. `backend/apps/orders/serializers.py` exposes the verified Optional state.
- `backend/apps/dashboard/views.py` fixes the acceptance-run date boundary, with the regression in `backend/apps/business/test_dataset_operating_context.py`.
- Windows infrastructure changes include `Sync/OptionalInvoiceRehearsal.cs`, `Sync/TallyInvoiceSyncService.cs`, `Sync/TallySalesVoucherXmlBuilder.cs`, `Http/OptionalInvoiceEvidence.cs`, `Http/XmlTallyDataSource.cs`, `Http/TallyBackendClient.cs` and `Data/SqliteLedgerJournal.cs`.
- `Core/Models/ConnectionSettings.cs` and the desktop `Views/SettingsView.xaml` and code-behind expose the pause. Windows tests are in `OptionalInvoiceRecoveryTests.cs`.
- Flutter changes are in `mobile/lib/features/orders/dispatch_invoice_review_screen.dart` and `mobile/test/dispatch_invoice_review_test.dart`.
- This report, the Phase 7 gap analysis, synthetic evidence, controlled verification plan and Graphify artifacts accompany the code.

## 23. Migration requirements

No Django migration and no connector table migration. Existing voucher and job fields retain GUID, provider number, date, verification time and status. The existing reconciliation record retains the separate master ID, projection association and exact report digest.

## 24. Exact regression results

The disposable wrappers use an in-memory broker, held defaults and isolated database names. The PostgreSQL rehearsal separately checks its local server address, database name and exact disposable data directory.

```powershell
# backend
$runner = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = "apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification".Split()
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
$env:PYTHONUNBUFFERED = "1"
& "$runner/7b-acceptance/test.ps1" -Postgres @apps --verbosity 1 --parallel 1
& "$runner/7b-sqlite/test.ps1" @apps --verbosity 1
& "$runner/7b-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = "1"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
& "$runner/7b-roundtrip/test.ps1" -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase7b_exact_readback_replay_conflict_and_atomic_rollback apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase7b_competing_claim_expiry_and_holds apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$runner/7b-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
$project = "tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj"
dotnet test $project --no-restore --logger 'console;verbosity=detailed'
dotnet test $project --no-build --filter FullyQualifiedName~OptionalInvoiceRecoveryTests --verbosity quiet
dotnet test $project --no-build --filter FullyQualifiedName~LedgerSafetyTests --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

The suites overlap and totals are independent. The ordinary runner skips the opt-in Windows round trip, which is exercised separately.

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 905 | 878 | 0 | 27 |
| Broad SQLite | 905 | 747 | 0 | 158 |
| Focused PostgreSQL | 291 | 290 | 0 | 1 |
| Targeted PostgreSQL including Windows round trip | 3 | 3 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Complete Windows connector | 291 | 290 | 0 | 1 |
| Windows Optional invoice recovery | 43 | 43 | 0 | 0 |
| Windows ledger safety and durable recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 46 | 46 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

The Windows desktop build, TypeScript, Django migration consistency, Graphify refresh and `git diff --check` passed. The opt-in live Windows connector test was skipped. Full Flutter and frontend lint were outside the executed suites.

## 25. Live verification requirements

The installed release must prove operation-bound company selection, stable master and receipt correlation, exact voucher content, actual numbering, Optional status and before-and-after accounting and inventory effects. [Proposed controlled verification plan](PHASE_7_CONTROLLED_OPTIONAL_SALES_TEST_COMPANY_VERIFICATION_PLAN.md)

## 26. Remaining production blockers

Approved freshness decisions, verified live protocol behavior, operational drain, roles and privilege fencing, deployment approval and external recovery procedures remain pending. Phase 0 holds remain active.

## 27. Phase 7C prerequisites

Use the verified Optional association and original claim evidence as the starting point for separately authorized synthetic read-only observation. Accountant regularization must be external to StockFlow and shown as the same stable voucher identity before it changes accounting status.

## 28. Acceptance checklist

- Existing approval, worker, XML, job models, status, audit and journal reused.
- Exactly one Optional rehearsal request and one correlated, atomic association verified.
- Restart replays or holds original evidence with zero additional blind CREATE.
- Historical invoice evidence, shipment and physical stock preserved.
- Ordinary invoice creation and actual Tally operations remain held.
- Phase 7B is a conditional pass for synthetic development. Phase 7C can proceed as separately authorized synthetic work. Actual outbound execution remains NO-GO.

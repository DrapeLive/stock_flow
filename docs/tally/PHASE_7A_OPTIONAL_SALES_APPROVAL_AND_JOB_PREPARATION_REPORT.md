# Phase 7A — Optional Sales approval and job preparation

## 1. Executive summary

Phase 7A completes the synthetic path from a finalized shipment to an immutable Optional Sales approval and one held job. Approval and import preparation are separate. The prepared job preserves the exact snapshot and stays in `VALIDATION_ONLY`. Phase 0 continues to prevent connector CREATE claims and posting.

## 2. OpenCode handover assessment

The starting worktree contained legitimate changes from earlier phases, including the untracked Tally application and connector. The staged diff was empty. The Phase 7A report and evidence JSON were absent at handover. The existing Phase 7 gap analysis, Phase 6C fixture, Phase 6B and 6C reports and the Phase 0, Phase 1E, Phase 3D and Phase 5C safeguards established the baseline.

## 3. Requirements already completed by OpenCode

The shared approval entry point, manual administration, dispatch-time automatic hook, managed evidence marker and scope fields, identity/HSN/units comparison, policy values and regression cases were present. The original focused run across dispatch readiness, approval and Optional voucher tests passed 125 of 125. These paths and the Phase 6 dispatch transactions remain in use.

## 4. Requirements completed by Codex

Managed approval and first preparation now compare the dispatched evidence with current strict readiness. New jobs anchor the approved digest and keep the exact snapshot. The existing configuration and invoice review screens expose the two policy choices and distinguish preparation from synchronization. PostgreSQL fixtures exercise duplicate prevention, policy combinations, stale evidence and rollback.

## 5. Defects discovered in the partial implementation

The old preparation path replaced the selected Sales voucher type with a configured Optional type, changed the job snapshot after approval and could prepare against a stale workspace. Approval did not require complete customer, group, stock, tax and authorization evidence for a bound shipment. The alternate path could still treat the old default Regular intent as valid, and the legacy validation-only promotion could change a held job when an outbound flag was changed. The lifecycle regression also required the existing historical-connection rejection to precede Optional policy diagnostics.

## 6. Corrections implemented

The persisted dispatch evidence now includes material ledger, voucher, tax, party and stock-effect facts. Approval compares this evidence with a fresh check using the shipment's invoice date and actual packed sets. The approval digest is recorded on both the frozen payload and its audit. New preparation uses that exact payload and one stable invoice key. The old validation-only promotion is removed.

## 7. Ponytail reuse assessment

The implementation uses the existing invoice JSON, approval and job audits, Brand lock, job models, idempotency constraint, strict accounting readiness, workspace context and client routes. No new model, dependency, queue, journal or migration is introduced. Graphify located the inherited call paths and was refreshed after the changes.

## 8. Phase 6C prerequisite verification

Both dispatch branches retain their packed-set selection and existing transaction. Scope and exact line input are rechecked for managed approval. Missing evidence and changed mapping, same-ID master data, configuration or verified customer evidence block approval. Material GST, rounding and the grouped allocation are compared with the original dispatch facts. The prepared job never rebuilds an approved snapshot.

## 9. Optional-only authorization

Managed approval seals `OPTIONAL_SALES` with `sync_intent=OPTIONAL`. The selected Sales voucher type stays in the accounting configuration. A request cannot substitute Regular Sales or an unsupported operation. The existing controlled Optional policy is required to prepare a job. The connector poll still processes explicitly requested read-back only. Legacy internal validation fixtures retain their earlier queue label behind that reconciliation requirement.

## 10. Immutable approval evidence

The existing approval JSON records shipment, local invoice identity, invoice date, Brand, dataset, workspace revisions, company GUID, verified ledger and group identities, line mappings and actual sets, rates and GST, totals, Sales voucher type and stock-effect authority. Its SHA-256 digest is recorded in the audit and verified before preparation. An approved invoice retains the original evidence through replays and changed configuration.

## 11. Manual and automatic approval

Manual approval uses authenticated tenant admin authority. Automatic approval requires the explicit scoped policy and the controlled Optional capability. Both paths run the same managed readiness and freshness checks. Failed automatic accounting validation leaves a dispatched shipment awaiting review. Policy updates leave older invoices untouched.

## 12. Manual and automatic import

The approval and preparation policies are separately persisted. Under the write hold, “automatic import” means preparation only.

| Approval policy | Preparation policy | Expected local outcome |
| --- | --- | --- |
| Manual | Manual | Approval seals the snapshot and waits for a separate request |
| Manual | Auto | Approval and one held job commit together |
| Auto | Manual | Dispatch can seal the approval and leaves the job unprepared |
| Auto | Auto | A qualifying dispatch seals the approval and prepares one held job |

## 13. Durable job preparation

An automatic job and its audit commit with the approval in the database. Manual preparation locks the same invoice and Brand and creates the held job from the unchanged approved JSON. Repeat requests return the same job. An unresolved job on the same shipment blocks preparation even if its old invoice link or number is missing or different. An injected audit failure rolls back the new job and the approval together.

## 14. Historical invoice safety

Regular jobs, historical test jobs, earlier approvals, old technical generations and incomplete historical evidence remain in place. They are ineligible for managed preparation. A stale or missing master surfaces a diagnostic on a copy of the old snapshot. No legacy data is backfilled. No correction creates another shipment or invoice.

## 15. Unknown outcome protection

Existing expired leases enter review and the ordinary write retry remains held. Explicit reconciliation can claim eligible historical read-back work. A new-phase read-back that would finalize status requires a stable Tally voucher GUID. Preparing a job leaves the voucher identity and Tally-assigned number unset.

## 16. Grouping and accounting conservation

The fixture preserves 30 pieces at ₹330, 15 at ₹350 and 5 at ₹370. The base is ₹17,000, CGST and SGST are ₹425 each, and the total is ₹17,850. StockFlow and Tally identifiers remain separate. The existing XML builder uses the local invoice number as an accounting reference. The Tally voucher number comes from verified read-back and its real behavior remains a live verification item. [Synthetic evidence](examples/PHASE_7A_SYNTHETIC_OPTIONAL_SALES_INTENT.json)

## 17. Workspace and credential safety

Managed approval and preparation use the current dataset, verified company and actual operational technical connection. Credentials remain subject to existing enrollment, preparation-only and retirement guards. Missing or stale evidence blocks use. Standalone order and dispatch stay on their local path. Connector outages do not change operating mode.

## 18. PostgreSQL concurrency and rollback

Separate database sessions serialize approval against configuration edits and concurrent preparation against the same invoice. The dispatch and invoice row locks are retained. Readiness validates the selected lines and accounting facts at the approval and initial preparation boundaries. Production SQL privileges and writers outside the application locks require separate verification.

## 19. Client compatibility

The existing Flutter accounting screen exposes Optional preparation and distinct approval and preparation switches for managed test companies. Invoice review shows a held preparation and keeps Optional read-back and regularized status distinct. The browser retains the existing dispatch blocker and workspace handling. The Windows Phase 0 hold and connector transport are unchanged.

## 20. Files modified

- `backend/apps/tally/` includes `dispatch_readiness.py`, `services.py`, `views.py`, `test_dispatch_readiness.py` and `test_invoice_flow.py`.
- `backend/apps/orders/` includes `views.py` and `serializers.py`.
- Flutter changes are in the invoice review and Tally accounting screens and `mobile/test/dispatch_invoice_review_test.dart`.
- Documentation includes this report, the Phase 7 gap analysis, the test-captured JSON and Graphify artifacts.

## 21. Migration requirements

No Django migration or connector journal migration. The existing invoice approval snapshot, audit records, invoice job, scope and idempotency constraint carry the new evidence.

## 22. Exact regression commands and results

The local test runners use a verified disposable PostgreSQL directory or isolated SQLite, an in-memory broker, and held outbound defaults. The test-specific overrides exercise the existing gates using synthetic fixtures.

```powershell
# backend
$runner = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = "apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification".Split()
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/7a-handover/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval --verbosity 1
& "$runner/7a-acceptance/test.ps1" -Postgres @apps --verbosity 1 --parallel 1
& "$runner/7a-sqlite/test.ps1" @apps --verbosity 1
& "$runner/7a-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$runner/7a-evidence/test.ps1" -Postgres apps.tally.test_dispatch_readiness --verbosity 2
& "$runner/7a-activation/test.ps1" -Postgres apps.tally.test_activation --verbosity 1
$env:PYTHONUNBUFFERED = "1"
& "$runner/7a-evidence/test.ps1" -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase7a_optional_approval_prepares_durable_optional_job apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase7a_stale_manual_preparation_and_failed_auto_job_roll_back --verbosity 1
Remove-Item Env:PYTHONUNBUFFERED
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$runner/7a-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

The suites overlap. The Phase 6C reports used discovery rather than pass totals. The reconstructed Phase 6C baseline is 866 PostgreSQL and 747 SQLite passes. The final Phase 7A counts below come from the actual runner output.

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Initial handover focused PostgreSQL | 125 | 125 | 0 | 0 |
| Broad PostgreSQL | 901 | 875 | 0 | 26 |
| Focused PostgreSQL | 288 | 288 | 0 | 0 |
| Broad SQLite | 901 | 747 | 0 | 154 |
| Phase 7A and dispatch evidence PostgreSQL | 36 | 36 | 0 | 0 |
| Synthetic artifact capture PostgreSQL | 2 | 2 | 0 | 0 |
| Activation and restoration PostgreSQL | 5 | 5 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 43 | 43 | 0 | 0 |
| Windows connector | 248 | 247 | 0 | 1 |
| Selected Flutter | 45 | 45 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

The Windows desktop build, TypeScript, Django migration consistency, Graphify refresh and `git diff --check` passed. The opt-in live Windows connector test was skipped. Full Flutter and frontend lint were outside the executed suites.

## 23. Remaining business decisions

Approve production evidence windows and offline treatment, the accounting representation and stock-effect policy, and acceptable handling of exceptional discounts, currency, and tax treatments. The 5% fixture is synthetic only.

## 24. Production blockers

Live company, master, numbering and Optional stock-effect evidence, scheduler drain, role/privilege review and verified deployment procedures remain pending. Phase 0 holds remain active.

## 25. Phase 7B prerequisites

Reuse the Windows invoice worker, XML builder, credential-scoped polling and the Phase 5C SQLite ledger-journal pattern. Rehearse only an explicitly selected company and the approved Optional payload. Bind company evidence to each request, persist before possible send, record a stable voucher GUID and master ID, verify full voucher read-back, persist the report, and replay it idempotently after restart. Missing, ambiguous or conflicting outcomes need review. This phase supplies a held payload and approval digest for that work.

## 26. Acceptance checklist

- Existing valid Phase 6 and OpenCode work is preserved.
- Managed approval and preparation can only authorize an Optional Sales intent.
- Snapshot, approval provenance, job identity and custody are independently checked.
- Physical stock and historical approval evidence are preserved.
- All actual outbound execution remains held.
- Phase 7A is a conditional pass for synthetic development. Phase 7B can proceed as separately authorized synthetic work. Production and live Tally execution remain NO-GO.

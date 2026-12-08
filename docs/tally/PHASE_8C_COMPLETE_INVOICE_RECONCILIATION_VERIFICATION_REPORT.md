# Phase 8C complete invoice reconciliation and lifecycle verification

## 1. Executive summary

Phase 8C and overall Phase 8 receive a **CONDITIONAL PASS for synthetic development**. A verified invoice retains its discrepancy, receives a fresh matching readback, settles with independent authority and reopens on a later material observation. The captured lifecycle records the 50-piece approval, the discrepant 45-piece capture and two separately authorized cycles. Actual Tally operations, actual migration or switching, and deployment remain **NO-GO**. [Captured lifecycle](examples/PHASE_8C_COMPLETE_RECONCILIATION_LIFECYCLE.json)

## 2. Ponytail reuse assessment

Graphify located the existing operation locks, signed grants, scoped observer, original claim and receipt, action audits, notification helper, customer ownership and commercial lifecycle. Phase 8C uses those paths and the existing admin detail. It adds no state machine, accounting acceptance service, replacement CREATE worker, public grant issuer, database table or migration.

## 3. Independent Phase 8A and 8B audit

| Classification | Scope |
| --- | --- |
| Implemented and verified synthetically | Original approval, shipment, receipt and claim, stable scoped voucher evidence, exact evidence references, structured comparison, investigation, correction request, separate authorization and committed replay, replacement read-only observation, tenant-scoped alert registration and switching blockers. |
| Implemented with narrower verification | Historical authorization verifies bounded evidence and original ownership. Representative application races and rollback paths use PostgreSQL sessions. Provider chronology, delivery guarantees and exhaustive direct-write resistance remain outside those tests. |
| Confirmed defect | Mutable finding pointer could select a prior valid observation, prior review eligibility checked only its finding ID, operation consumption was too locally scoped, and structured diagnostics could miss repeated consolidated or missing posting rows. |
| Safely deferred | Previously unassociated uncertain CREATE, cross-generation recovery, durable notification delivery and the Phase 9 financial publication contract. |
| Requires business approval | Financial difference acceptance, production roles, missing provider number, changed master policy and historical UI detail. |
| Requires live provider verification | Installed-release query completeness, stable identity, chronological markers, document numbers, accounting signs, posting shapes, GST, and Optional and Regular effects. |

## 4. Confirmed defects and corrections

- Resolve the active finding from scoped observation and settlement audits and check the cached finding against that result. Bind the prior review to the full immutable evidence reference and carry original claim and receipt-report digests into settlement provenance.
- Check operation consumption within the Brand and purpose inside the existing commercial lock. Bind exact replay to both decision and signed payload. Use the originally retained correction reference, review, approver and authorization timestamp for eligible Phase 8B replay.
- Compare canonical line and tax lists with multiplicity and tolerate reordering. Pair exact inventory rows first, then the unique shared stock GUID and rate when available. Keep ambiguous repeated rows separate. Present sales and signed party amounts as observed, including absent or duplicated posting rows. The Windows observer retains raw posting rows and marks failed posting verification, including an empty raw list.

## 5. Evidence integrity

The original approved invoice, shipment, customer and retained job digest anchor the comparison. The review checks Brand, dataset, connection, positively observed company GUID, workspace revision, invoice, shipment, job, voucher GUID and master, observation UUID and report digest against the retained records. Recovery observations also reference a consumed authorized recovery window. The test substitutes an older valid finding's mutable pointer into the reopened job and expects HTTP 409. Existing scoped fixtures reject switched workspace, foreign tenant and mismatched identities. Raw scopes remain in retained audits and the explicitly synthetic example. [Evidence service](../../backend/apps/tally/invoice_reconciliation.py)

## 6. Structured comparison verification

The approval fixture is 50 pieces at ₹350, with ₹17,500 taxable, ₹875 GST and ₹18,375 total. The discrepant fixture is 45 pieces at ₹350, with ₹15,750 taxable, ₹787.50 GST and ₹16,537.50 total. The comparison also exercises changed values with equal totals, party/GST/place-of-supply, date and voucher type, rates, quantities, stock GUIDs, unit, HSN, representation, discount, rounding and posting/classification fields. Exact decimal comparison preserves differences below two decimal places. Matched format, reorder, displayed numbering and the Optional flag are handled independently. An accounting-only voucher verifies consolidated ledger evidence and omits inventory quantities. [Backend comparison](../../backend/apps/tally/test_dispatch_readiness.py) · [Windows evidence fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/OptionalInvoiceRecoveryTests.cs)

## 7. Review and settlement progression

The original 45-piece observation remains in the audit. The correction request remains linked to that exact finding. Matching readback retains the blocker until a separately authorized settlement. The first cycle commits one settlement and returns the same audit on exact replay. A new discrepancy raises a different finding, keeps prior decisions and permits a separate investigation and settlement. Replaying the first settlement during or after the second cycle returns the original audit. [Captured lifecycle](examples/PHASE_8C_COMPLETE_RECONCILIATION_LIFECYCLE.json)

## 8. Signed authorization integrity

Settlement uses the existing time-limited signing salt and a distinct current administrator approver and reviewer. Issuance and consumption validate scope and current authority. The grant binds purpose, operation, exact finding, prior review, fresh correction and original provenance. Recovery binds the current connector, credential, installation and exact challenge proof. Expired or altered authority fails signature or age validation. Current membership is revalidated for authenticated retrieval of an exact committed result. Differing content on a consumed operation and a different settlement of the same finding conflict. The ordinary admin endpoint never mints either grant. [Authorization primitives](../../backend/apps/tally/company_lifecycle.py)

## 9. Correction freshness and observation ordering

Eligibility requires a complete matching capture in a window issued for the current finding after the recorded review. A newer outstanding window blocks an older correction even after the window expires without a report. An incomplete terminal capture, newer discrepancy, expired evidence, credential rotation, superseding scoped company mismatch or workspace change can invalidate use. The current capture is checked again under lock before settlement. The synthetic observation window constrains the reports this server accepts. Installed-provider chronology and complete-result semantics require separate evidence.

## 10. Replacement connector recovery

Synthetic rotation and a fresh proof allow a different Windows installation with an empty local journal to read the original verified voucher on the same active technical connection. The operation authorizes an export window after validating the original claim, verified association and cryptographically correlated receipt/readback. Original credential, installation, claim attempt, invoice, approval and receipt remain retained. The Windows recovery path bypasses the execution worker and lacks a fresh claim or authorization for invoice or ledger CREATE. A distinct Windows security principal and actual DPAPI portability policies were not impersonated. The synthetic tests cover a separate `CurrentUser`-protected journal and installation.

## 11. Scoped export and duplicate detection

The XML collection selects original voucher GUID **or** original master ID **or** exact StockFlow reference within the proved company. It retains conflicting returned candidates under those keys, including a second GUID on the same reference, and omits accounting for mismatched identities. Backend classification holds duplicates, changed master, missing, cancelled and incomplete responses. The scoped backend also checks known voucher/GUID/reference and job/GUID/master collisions in the dataset. A reused display number outside this filter is not enumerated. Completeness beyond the filter and installed-provider behavior remain live prerequisites, with no authority for a company-wide scan. [Collection and parsing](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [Observation classification](../../backend/apps/tally/invoice_rehearsal.py)

## 12. Unknown and missing outcome protections

| Evidence | Disposition |
| --- | --- |
| Verified association and exact receipt | Eligible for scoped replacement observation after separate proof. |
| Durable verified report awaiting acknowledgment | Original authority replays the retained report through the existing journal. |
| Unknown CREATE with partial or absent receipt, or missing journal | `OUTCOME_UNKNOWN` remains held. Zero, one or several candidates, matching amount and displayed number provide insufficient execution provenance. |
| Missing, cancelled, deleted, ambiguous or changed stable identity | Immutable finding and switching hold. Ordinary matching-correction settlement is restricted to an accounting discrepancy. |

A future broader recovery needs a positively authenticated original execution record, stable company/voucher/master association, separate authority, evidence retention and installed-provider verification. Candidate absence never authorizes a new attempt.

## 13. Accounting acceptance policy proposal

`acceptance_policy_required` remains effective. Entries here require a separate business decision and describe no approved authority or accounting treatment.

| Finding | Proposed actors and required evidence | Projection and switching effect |
| --- | --- | --- |
| Display number or equivalent formatting | Scoped reviewer documents stable identity and supporting readback. Seek separate approval for any missing-number exception. | Display verified formatting or number only. Maintain the policy hold until the evidence and applicable rule support clearing it. |
| Quantity, price, party, GST, allocation or total | Accountant reviews discrepancy with original invoice, shipment and provider posting evidence. Independent approver confirms a verified correction or considers a separately approved exception. Require reason and scoped hashes. | Verified correction may clear only the invoice discrepancy. Any future acceptance requires its own approved projection rules, with physical history preserved. |
| Identity conflict, missing or uncertain evidence | Require positive source and original execution identity, current scoped operator and independent authorization. | Keep the affected record held until trustworthy attribution. No automatic reassociation or retry. |
| Existing verified Optional after correction | Current reviewer and independent settlement approver record the exact matching observation and its observed flag. | Clear the verified discrepancy decision only. The Optional switching blocker remains. |

## 14. Customer discrepancy independence

The approved invoice binds historical party identity. Current missing, changed, foreign, conflicting or unverified customer links remain in the customer and ledger workflow, including unresolved CREATE and group assignment conflicts. The settlement writes the invoice job, invoice audit and associated voucher only. It does not update customer, ledger, agent or group ownership. Switching calculates customer and invoice findings separately by record identity. [Customer workflow](../../backend/apps/tally/customer_workflow.py) · [Switching readiness](../../backend/apps/tally/switching_readiness.py)

## 15. Switching-readiness verification

Original discrepancy, investigation, correction request and clean readback leave the exact record held. Verified Regular settlement clears that hold. A correction with a verified Optional flag retains `OPTIONAL_VOUCHER_REVIEW`. The captured starting state has two Optional rows because the job and voucher each contribute one record-based finding. Reopening after verified Regular settlement restores the job's observation and unresolved-work holds. The unrelated unknown job and the customer review retain their own records. Ordinary completed invoices are eligible to leave the queue, with balances reported informationally. Regular without provider numbering remains a synthetic behavior pending production policy. Tests evaluate readiness with no actual switch. [Readiness evaluator](../../backend/apps/tally/switching_readiness.py) · [Blocker source](../../backend/apps/business/historical_ownership.py#L623)

## 16. Archived evidence protection

Historical access checks administrator scope and connection and dataset ownership. It records access with a reason and returns job status, workspace revision, attempt count, error code and external identifier. Archived records stay on their original connection. Active settlement and operational recovery require the active connection, dataset and workspace. Same-company restoration has a new technical generation and cannot redirect old observations. Standalone invoices lack managed Optional intent. A separately reviewed historical serializer could expose the invoice and voucher identifiers, approved and observed fields for the retained finding, and review outcome and date. It would need to redact raw grants, credential fingerprints and unrestricted accounting envelopes. [Historical access](../../backend/apps/tally/company_lifecycle.py#L359)

## 17. Administrator workflow and alerts

The existing Flutter detail shows invoice, voucher, discrepancies, review choice, correction evidence, authorization requirement and settlement. It now also labels capture completeness and explicitly identifies a reopened review. Alert registration occurs after the database commit, with exact replay avoiding another registration and rollback preventing callbacks from escaping. Recipients are active tenant administrators and delivery rechecks commercial scope. Messages contain a generic instruction and scoped record IDs. Registration is best effort. Durable delivery, escalation and production diagnostics remain Phase 11. [Flutter detail](../../mobile/lib/features/tally/tally_invoice_sync_screen.dart) · [Observation alert registration](../../backend/apps/tally/invoice_rehearsal.py)

## 18. PostgreSQL concurrency and rollback

The existing deterministic two-session harness exercises competing review and settlement, exact replay, a newer finding racing settlement, credential/workspace changes, generic voucher publication, and an unrelated Brand making progress under a held lock. The new lifecycle checks pending and incomplete capture rejection and consumed-operation reuse. Failure injection covers audit persistence and recovery consumption, projection writes, review pointer persistence and notification registration, with rollback retaining prior evidence. Application tests exercise the Brand lock and scoped relationships. They provide no guarantee for arbitrary direct SQL writers.

## 19. Physical and historical preservation

The synthetic checks compare the original customer, order and shipment, invoice and number, item quantities and prices, physical stock, reservation and order history, approved accounting and historical invoice digest, original receipt and claim. Missing, cancelled, discrepant, corrected and reopened accounting evidence remain accounting facts. Negative Tally stock does not alter local physical stock. No official outstanding row is created from the invoice discrepancy or settlement amount. The captured lifecycle shows the original report digest, unchanged fixture stock and zero additional eligible outbound jobs. The Windows fixtures independently count requests.

## 20. Durable connector recovery

The Phase 5C ledger and Phase 7B invoice journals are reused. The protected SQLite tests reopen the store around possible-send checkpoint, receipt and verified report, verify recovery after lost acknowledgments and replay, retain an expired rejected result, and isolate ledger and invoice job identities even when their numeric IDs match. Original installation ownership and DPAPI protection are exercised through the existing Windows fixtures. Replacement observation uses the verified association with an independent read-only ticket and leaves original CREATE authority untransferred. [Journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs)

## 21. Files modified

- Backend evidence, correction, observation and regression tests in `backend/apps/tally/invoice_reconciliation.py`, `invoice_rehearsal.py` and `test_dispatch_readiness.py`.
- Windows posting evidence and mocked regressions in `Http/OptionalInvoiceEvidence.cs` and `OptionalInvoiceRecoveryTests.cs`.
- Existing Flutter reconciliation detail and widget regression in `mobile/lib/features/tally/tally_invoice_sync_screen.dart` and `mobile/test/tally_invoice_reconciliation_test.dart`.
- This report, the captured lifecycle, the Phase 8 gap analysis, the controlled test-company proposal, the Phase 9 source assessment and refreshed Graphify artifacts.

## 22. Migration requirements

Django and SQLite require no new migration. Phase 8C uses existing JSON, audits and lock boundaries. Historical invoices, receipts and associations require no backfill.

## 23. Exact regression results

The backend commands use the local disposable runners and an in-memory broker. Build the Windows test project before enabling the three synthetic bridge cases.

```powershell
# backend
$r = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = 'apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/8c-sqlite/test.ps1" @apps --verbosity 1
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
& "$r/8c-regression/test.ps1" -Postgres @apps --verbosity 1 --parallel 3
& "$r/8c-verified-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$fixture = 'apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
$names = @(
    'test_phase8c_reconciliation_journal_and_new_cycle',
    'test_phase8b_replacement_authority_and_unknown_outcomes',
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
    'test_phase8b_optional_settlement_and_atomic_races',
    'test_phase8b_credential_workspace_and_identity_races',
    'test_phase8b_windows_replacement_connector_exports_only_the_original_voucher'
)
$tests = $names | ForEach-Object { "$fixture.$_" }
& "$r/8c-roundtrip/test.ps1" -Postgres @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$r/8c-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$project = 'tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --logger 'console;verbosity=detailed'
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 920 | 891 | 0 | 29 |
| Broad SQLite | 920 | 748 | 0 | 172 |
| Focused PostgreSQL | 306 | 303 | 0 | 3 |
| Targeted PostgreSQL with all three synthetic Windows bridges | 18 | 18 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 317 | 316 | 0 | 1 |
| Windows invoice observation and recovery | 69 | 69 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 52 | 52 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

Counts are independent for each run. The desktop build, TypeScript check, migration consistency, Graphify refresh and `git diff --check` passed. Graphify reported partial extraction for 18 generated desktop files. The Windows connector skip was the opt-in live Tally read. Full Flutter and frontend lint were outside this run.

Development runs caught incorrect test expectations for missing-posting diagnostics and the Optional blocker after reopening a Regular voucher. The corrected assertions passed. A focused retry collided with disposal of an earlier test database, so the final focused run used a separate disposable database.

## 24. Remaining business decisions

Approve production reviewer, approver, accountant and recovery roles. Define whether an accounting difference can ever be accepted, what evidence it requires and its effect on accounting projections and switching. Decide when missing provider numbering or changed master identity requires further proof, and what independently authenticated evidence permits any future unknown-outcome or cross-generation recovery.

## 25. Production blockers

Separately authorize a named, bounded disposable-company verification. Establish release-specific company proof, export completeness and chronology, stable GUID/master/reference and candidate handling, accounting posting representation, document numbering, tax and balance effects, and evidence quality for correction and restoration. Obtain an independent execution review with each of the required read, correction and write approvals. Outbound flags remain held.

## 26. Phase 9 prerequisites

Separate authorization for synthetic development, with verified read-only capture fixtures, stable source-ledger and bill identity, sound sign and currency handling, snapshot completeness, and clear pending-exposure and historical rules. Phase 9 remains an assessment only. [Financial gap analysis](PHASE_9_FINANCIAL_AND_BILLWISE_SYNCHRONIZATION_GAP_ANALYSIS.md)

## 27. Final Phase 8 acceptance checklist

- [x] Separate approval, receipt, observation and review evidence, with exact scoped references and settlement replay.
- [x] Fresh correction and independent authority required. Superseding evidence and reopened findings remain effective.
- [x] Bounded same-connection read-only replacement recovery and original execution provenance retained.
- [x] Unsupported financial acceptance, unresolved customer and invoice work, and cross-generation recovery remain held.
- [x] Physical stock, shipments and approved invoice history preserved through synthetic observation and settlement.
- [x] No live operations or production activation. Provider completeness, policy approval and durable alert delivery remain prerequisites.

The PostgreSQL tests exercise representative transaction boundaries. They do not exhaust every failure injection point or possible race ordering. A distinct OS account was not used for the Windows replacement test.

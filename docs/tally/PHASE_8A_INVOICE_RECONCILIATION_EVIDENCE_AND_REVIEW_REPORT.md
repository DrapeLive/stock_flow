# Phase 8A invoice reconciliation evidence and authorized review

30 November 2026 · Disposable PostgreSQL, temporary connector SQLite and mocked exchanges

## 1. Executive summary

Phase 8A earns a **CONDITIONAL PASS** for synthetic development. An active tenant administrator can inspect the retained difference between a sealed StockFlow invoice and a verified Tally observation. The administrator can record one investigation or correction request against the exact finding. Both actions leave the finding unresolved. The 50-piece shipment rehearsal preserved the invoice, stock and history while a synthetic Regular voucher reported 45 pieces and ₹15,750 in taxable value, a ₹1,750 difference. [Captured reconciliation evidence](examples/PHASE_8A_SYNTHETIC_INVOICE_RECONCILIATION.json)

## 2. Ponytail reuse assessment

The change reuses the existing invoice reconciliation route and administration detail screen, `DispatchInvoice` approval, Phase 7C observation records, invoice action audit, current workspace guards, synthetic database and admin authority, and notification service. Comparison reads the sealed and captured values in place. There is no second audit table, invoice workflow, connector journal, scheduler or dependency.

## 3. Independent Phase 7 prerequisite audit

The original approval SHA-256 and frozen job snapshot match the dispatch audit. The original receipt and verified Optional readback retain the company, stable voucher GUID, master and original provider number. An observation has a scoped window and digest, with distinct behavior for complete and partial capture. The mock Windows comparer validates the supported accounting fields. The PostgreSQL suite replays the Phase 7B and 7C bridges. The Windows recovery suite independently reopens real temporary SQLite files and verifies invoice and ledger journal isolation. Generic voucher publication still fences the protected GUID and reference. Readiness retains Optional and unresolved invoice blockers. [Phase 7A](PHASE_7A_OPTIONAL_SALES_APPROVAL_AND_JOB_PREPARATION_REPORT.md) · [Phase 7B](PHASE_7B_OPTIONAL_SALES_EXECUTION_AND_VERIFIED_READBACK_REPORT.md) · [Phase 7C](PHASE_7C_OPTIONAL_REGULARIZATION_AND_COMPLETE_INVOICE_SYNC_REPORT.md) · [Phase 5C](PHASE_5C_COMPLETE_CUSTOMER_SYNCHRONIZATION_REPORT.md) · [Phase 6C](PHASE_6C_COMPLETE_CATEGORY_MAPPING_AND_DISPATCH_VERIFICATION_REPORT.md)

## 4. Confirmed defects and corrections

- The legacy admin and connector routes relied in part on a synthetic marker. A managed Optional job without that marker could be queued for readback or have its reconciliation data replaced by an alternate report. The route guards now also use the sealed operation. Expiry still holds an unresolved original attempt.
- A changed observation replay could enter conflict review before its capture company and time were validated. The observer now validates both and fences the original window. Exactly replayed findings continue to return their original audit result.
- The general job listing serialized raw reconciliation envelopes and registration fingerprints. Managed jobs now expose a bounded status summary. The dedicated detail returns only scoped, bounded accounting differences and review evidence.

## 5. Original and observed evidence

The decision references Brand, dataset, technical connection, company GUID, revision, original invoice and shipment, job, approval SHA-256, voucher GUID and master, observation ID and digest, exact finding audit ID, and capture time and completeness. The evidence reader verifies the original approval audit, creation proof reference, matching job and voucher projection, and observation digest. It reads accounting values from the sealed approval and the retained observation without duplicating either snapshot. Older Phase 7C findings without the new reference use the matching scoped audit.

## 6. Field-level comparison

The server presents bounded scalar values and deterministic field codes. It consumes the normalized Windows evidence and the captured detailed posting rows on discrepancy. Discrepancies cover party and GST registration, place of supply, date, voucher type and representation, stock identity and names, billed and actual quantities, selling rates, units, HSN, GST, taxable value, sales and tax allocations, discount, rounding and total. Rows are compared exactly first, then by unambiguous stable identities. Unpaired rows remain separate evidence. Exact decimal comparison avoids rounding differences away. An unsupported or unavailable value is shown as unavailable. Approved shipment quantities are not part of the observed accounting-only voucher, which carries consolidated allocations.

## 7. Finding classifications

The existing observation outcomes distinguish a verified match, material discrepancy, incomplete capture or evidence, missing voucher, explicit cancellation, explicit deletion, duplicate or conflicting candidates, identity or master conflict, and unexpected return to Optional. An expired CREATE remains an unknown external outcome. A verified Regular voucher can separately have an unconfirmed number. A voucher absent from a partial capture retains its existing state.

## 8. Authorized review decision contract

`GET /api/tally/invoice-sync/{job}/reconcile/` reads current managed evidence with tenant, workspace and commercial protocol checks. The existing `POST` accepts an action, nonblank reason of up to 500 characters, finding audit ID, approval digest, observation ID and observation digest. The server takes Brand, job, invoice and current user locks, rechecks tenant membership and the exact unresolved finding, and uses the existing isolated PostgreSQL role and database gates. A tenant administrator can record investigation and eligible correction requests. The administrator cannot accept or settle a financial difference under Phase 8A.

## 9. Reviewable versus non-accepting decision matrix

| Evidence | Phase 8A action | Resolution prerequisite |
| --- | --- | --- |
| Matched accounting and expected number or Optional transition | Inspect verified evidence | No discrepancy decision is needed |
| Same verified voucher with material accounting changes | Investigate or record a request for the accountant to review a correction in Tally | Explicit authority and independently verified current evidence |
| Missing, incomplete, cancelled, deleted, ambiguous or conflicting voucher | Investigate where an exact observation is available | Trusted complete capture and the original stable identity, or an explicitly authorized reconciliation policy |
| Unknown external creation without a verified observation | Inspect the preserved attempt and retain the hold | Separate authorization for a read-only recovery |
| Acceptance of quantities, rates, tax or other accounting differences | `acceptance_policy_required` | An approved policy, actor authority and supported finding categories |
| Settlement after correction | `correction_verification_required` | Authorized verified correction workflow |

The matrix makes no legal or GST compliance determination. Acknowledgment retains the current review state.

## 10. Immutable decision and replay behavior

A decision creates one existing invoice action audit row with actor ID and authority, reason, outcome, timestamp, evidence reference and decision digest. A duplicate normalized request from the same actor returns its original audit result. A second different decision on the same finding conflicts. A new finding makes a new decision possible and retains previous audits. A stale decision cannot create a new audit. Replaying its original successful request does not affect the new finding. The audit and the current review pointer share one transaction.

## 11. Fresh evidence and correction prerequisites

A clean observation after review leaves the original unresolved finding and its decision in place. Phase 8B correction evidence must correlate the original job, sealed approval and unresolved finding with a newly authorized capture of the same voucher GUID and exact verified company, workspace revision, complete accounting facts, explicit Optional or Regular state and reliable source freshness. Resolving then requires its own explicit authorized decision. Issued mock windows establish rehearsal ordering. Installed-release evidence is required for actual provider chronology.

## 12. Credential replacement and recovery limitations

Phase 7C collection still binds the original current connector credential and protected SQLite installation. Revocation, rotation, reinstall, a different Windows profile, a lost journal, retirement or a restored technical connection can prevent a new capture. Admin review of an already retained observation uses its immutable audit and does not require a live original connector. A future single-purpose read-only recovery grant should bind the current trusted registration and installation to the exact original job, approval and voucher in the verified same-company scope. It must preserve original credentials and claim provenance in the audit, expire, forbid writes and refuse an unverified identity or archived operational scope. Full recovery authorization remains Phase 8B. [Connector scope and journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/OptionalInvoiceRehearsal.cs) · [SQLite journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs)

## 13. Missing and unknown outcome protections

Missing or expired reports preserve the attempt and provide no new CREATE permission. A numeric master, same reference, displayed number or total does not establish voucher ownership. A new observation can record capture ambiguity, cancellation or an explicit deletion without replacing the association. Investigation records the intent to review and leaves the outcome held. The synthetic lifecycle fixture showed no additional connector execution job during reconciliation.

## 14. Switching readiness

Prepared managed intents, unknown outcomes, verified Optional arrivals, material or identity discrepancies and missing or cancelled observations remain blockers when scoped to their active workspace. An investigation or correction request does not clear the relevant blocker or an unrelated one. Outstanding balances remain informational. The existing synthetic rule allows a verified Regular voucher with a missing number to clear its invoice-specific blocker. The regression verifies that behavior. Production must decide whether to retain it.

## 15. Tenant and historical isolation

Active evidence and decisions require a current tenant administrator and current Tally workspace. Archived workspaces and retired connections cannot issue active review decisions. The existing authorized historical route retains its scoped read-only evidence with an access audit. Same-company recovery must verify continuity explicitly before using a different technical registration. Standalone invoices do not enter the Tally review path. [Tenant and workspace guards](../../backend/apps/tally/operating_scope.py) · [Historical authorized evidence](../../backend/apps/tally/company_lifecycle.py) · [Historical verification](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Lifecycle verification](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md)

## 16. Admin presentation and notifications

The existing Flutter invoice-sync detail shows the local invoice number, observed provider number, last verified voucher and reconciliation states, approved and observed values and the next review action. A reason is required to submit either allowed decision. The current tenant admin receives a short notice once per audited finding, after commit, using the existing commercial notification scope. No accounting values are included in the notice. Delivery rechecks active membership and workspace. The review action itself does not send a Tally instruction. [Admin view](../../mobile/lib/features/tally/tally_invoice_sync_screen.dart) · [Existing notification eligibility](../../backend/apps/notification/tasks.py)

## 17. PostgreSQL concurrency and rollback

Independent sessions cover competing reviewers, duplicate replay, a newer observation, workspace advance, membership revocation, generic upload and unrelated Brand review. Intentional failures at audit insertion, review pointer update and notification registration roll back the affected unit of work. No pre-commit alert escapes. Tests exercise application locks and existing PostgreSQL relationship guards. Arbitrary direct SQL writers require separate controls.

## 18. Migration requirements

No Django or SQLite migration. The finding audit reference and current decision pointer extend the existing reconciliation JSON. The immutable decision uses the existing action audit. Prior approval values, observations, receipt and technical identities are preserved.

## 19. Files modified

- Backend comparison and decisions in `backend/apps/tally/invoice_reconciliation.py`, existing observation and notification hooks in `invoice_rehearsal.py`, API guards and detail in `views.py`, and managed response projection in `serializers.py` and `backend/apps/orders/serializers.py`.
- Backend scoped, accounting and transactional regressions in `backend/apps/tally/test_dispatch_readiness.py`.
- Mobile API and existing invoice-sync details in `mobile/lib/data/repositories.dart` and `mobile/lib/features/tally/tally_invoice_sync_screen.dart`, with `mobile/test/tally_invoice_reconciliation_test.dart`.
- Phase 8A report, captured example, Phase 8 gap analysis and Graphify artifacts.

## 20. Exact regression results

Run the backend suites from `backend` with the existing migration-enabled disposable PostgreSQL runner and local SQLite configuration. The test runner keeps external services disabled and uses a memory broker.

```powershell
$r = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
$apps = 'apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/8a-verified/test.ps1" -Postgres @apps --verbosity 1 --parallel 3
& "$r/8a-sqlite/test.ps1" @apps --verbosity 1
& "$r/8a-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
$fixture = 'apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$tests = @('test_phase7b_exact_readback_replay_conflict_and_atomic_rollback','test_phase7b_competing_claim_expiry_and_holds','test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot','test_phase7c_complete_windows_lifecycle','test_phase7c_stock_missing_discrepancy_and_duplicates','test_phase7c_scope_rollback_and_duplicate_report_race','test_phase7c_identity_and_atomic_observation','test_phase8a_capture_exact_quantity_and_review_preserves_stock','test_phase8a_scopes_missing_policy_and_legacy_fences','test_phase8a_decision_and_observation_rollback_and_review_races','test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock') | ForEach-Object { "$fixture.$_" }
& "$r/8a-roundtrip/test.ps1" -Postgres @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$r/8a-focus/makemigrations.ps1" -Postgres --check --dry-run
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
flutter test --no-pub test/tally_invoice_reconciliation_test.dart test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 914 | 886 | 0 | 28 |
| Broad SQLite | 914 | 748 | 0 | 166 |
| Focused PostgreSQL | 300 | 298 | 0 | 2 |
| Targeted PostgreSQL reconciliation and both Windows bridges | 12 | 12 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 315 | 314 | 0 | 1 |
| Windows invoice observation and recovery | 67 | 67 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 51 | 51 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

Suites overlap and counts are independent. Both opt-in Windows bridges passed in the targeted PostgreSQL run. The Windows desktop build, TypeScript, Django migration consistency, Graphify refresh and `git diff --check` passed. The opt-in live Tally test, full Flutter suite and frontend lint are outside the executed scope.

## 21. Business decisions still required

Approve who may accept a discrepancy, which accounting differences may be accepted, which require correction and when a second reviewer is necessary. Establish how to handle changed master identity, missing provider numbering, ambiguous capture and credential or installation replacement. Decide how much evidence an authorized review may expose in archived workspaces. Physical stock and selling prices remain separate operational records.

## 22. Production blockers

Actual Tally reads and writes, production switching, historical migration and deployment remain NO-GO. The installed release must establish operation-bound company continuity, reliable capture chronology and completeness, provider numbering, supported accounting facts, and actual stock and balance effects. Production roles, privileges, workflow authorization and fleet controls remain pending. [Proposed controlled verification](PHASE_7_CONTROLLED_OPTIONAL_SALES_TEST_COMPANY_VERIFICATION_PLAN.md)

## 23. Phase 8B prerequisites

Phase 8B is ready for separately authorized synthetic development. Define the explicit correction and read-only recovery authority, fresh same-voucher evidence and review outcomes. Reuse the exact Phase 8A evidence reference, immutable decisions and existing switching blockers. An authorized correction and its verification must have separate evidence. [Updated Phase 8 gap analysis](PHASE_8_INVOICE_RECONCILIATION_GAP_ANALYSIS.md)

## 24. Acceptance checklist

- Original approval, shipment, inventory and historical invoice remain intact.
- Scoped admin evidence shows original and observed values and keeps unresolved findings visible.
- Review decisions are atomic, immutable, idempotent and fenced by current authority and evidence.
- Acknowledgment and a later clean capture preserve the unresolved hold. Acceptance and correction settlement require separate authorization.
- The workflow uses synthetic fixtures and leaves all actual outbound holds in effect.

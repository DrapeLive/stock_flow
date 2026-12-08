# Phase 8B verified correction, settlement and read-only recovery

30 November 2026 · Disposable PostgreSQL, temporary Windows SQLite and mocked Tally exchanges

## 1. Executive summary

Phase 8B earns a **CONDITIONAL PASS** for synthetic development. A complete read-back of the original voucher can become correction evidence. A separately authorized reviewer can settle the exact reviewed discrepancy. The original invoice, shipment, receipt and prior decisions are retained. Replacement credentials and a new installation can obtain a scoped read-only capture on the same active technical connection. External CREATE outcomes without an established association remain held. [Captured correction and recovery evidence](examples/PHASE_8B_SYNTHETIC_CORRECTION_AND_RECOVERY.json)

## 2. Ponytail reuse assessment

The implementation uses the Phase 8A review and comparison, Phase 7C observer, Phase 3 signed-grant and company challenge services, existing invoice action audit, Brand transaction lock, and existing Flutter invoice detail. The Windows recovery observer uses the persisted installation identity and the same capture parsing and comparison. No new endpoint for grant issuance, accounting service, dependency, table, queue or connector database was needed.

## 3. Independent Phase 8A audit

The original approval digest, shipment, creation receipt, verified company and voucher identity and exact observation digest anchor the audit. The prior review actions remain immutable, replayable and gated by current Brand and workspace. Generic uploads cannot replace the protected projection. Legacy retry, connector report and historical readback routes cannot settle a managed finding. The active admin receives a scoped notification after a finding commits. Phase 8A had no authorized expression of settlement and kept all subsequent clean evidence under review. [Phase 8A report](PHASE_8A_INVOICE_RECONCILIATION_EVIDENCE_AND_REVIEW_REPORT.md) · [Phase 7C report](PHASE_7C_OPTIONAL_REGULARIZATION_AND_COMPLETE_INVOICE_SYNC_REPORT.md) · [Phase 7B report](PHASE_7B_OPTIONAL_SALES_EXECUTION_AND_VERIFIED_READBACK_REPORT.md) · [Phase 5C journal review](PHASE_5C_COMPLETE_CUSTOMER_SYNCHRONIZATION_REPORT.md)

## 4. Confirmed defects and corrections

An ordinary observation window previously recorded the original claim but did not record the finding it was issued to address or the credential that submitted its audit. A clean capture now binds both facts. The Windows observer previously requested an unfiltered voucher collection. The new replacement path requests only the original GUID, master and exact StockFlow reference, and rejects provider rows that fall outside those criteria. Raw recovery grant metadata stays out of the general invoice list. The existing outbound holds and original acquisition and report guards remain enforced. [Observation and recovery](../../backend/apps/tally/invoice_rehearsal.py) · [Settlement](../../backend/apps/tally/invoice_reconciliation.py)

## 5. Review decision progression

The first investigation or correction request is retained with its actor, reason, evidence and timestamp. A later complete matching observation can be shown as verified correction evidence. Until authorized settlement, the original finding remains open. Settlement records its own audit with the prior decision and before-and-after evidence references. A later material or identity finding reopens review and retains the settlement and all earlier actions.

## 6. Settlement authorization

The existing signed lifecycle format binds the reviewer, separate synthetic approver, Brand, dataset, workspace generation, same technical connection, verified company, original invoice and shipment, job, approval and finding digests, prior decision and exact correction audit and digest. The operation is distinct from recovery. The ten-minute grant requires both actors to remain authorized. The existing internal issuer uses a disposable database and synthetic role. The ordinary admin route consumes a signed grant and provides no issuance route. It rejects malformed, expired, wrong-purpose, foreign-scope and revoked authority.

## 7. Fresh accounting correction verification

The reviewed finding is a material accounting discrepancy on an existing verified association. The current correction is captured after the review and finding, and must be the latest completed observation for that finding. An in-progress capture defers settlement. The report must demonstrate the exact active company, voucher GUID and master, explicit active Optional or Regular state, complete accounting evidence and current credential. Settlement rechecks the existing normalized party, GST classification, date, configured voucher type, representation, stock item and quantity, rates, HSN, units, tax and sales allocations, discount, rounding and totals before applying the existing projection. Accounting-only evidence confirms consolidated allocations and the absence of inventory entries. Synthetic windows establish rehearsal ordering. Installed-release source chronology remains unverified.

## 8. Settlement integrity and replay

The review pointer, job state, voucher projection and immutable settlement action update atomically. The original approval snapshot and receipt remain unchanged. Repeating the exact authorized decision returns its existing audit and cannot restore an old result over a later finding. A second different settlement conflicts. A later material, incomplete or conflicting terminal capture invalidates the older correction candidate. A credential or workspace change fences an unapplied settlement. Signed authorization is checked before replay.

## 9. Accounting acceptance policy boundary

This workflow settles only a verified return to the approved accounting. A discrepancy acceptance request always returns `acceptance_policy_required`. Quantity, tax, rate, party and other accounting changes need approved policy, roles, evidence and review thresholds before the business can accept them. No legal or GST compliance determination is implied.

## 10. Replacement connector recovery

An authorized Brand administrator binds a fresh verified company challenge, currently registered connector credential and current protected installation to the same active technical connection and original verified voucher. The signed recovery grant includes the original approval, claim digest, receipt report digest, stable voucher GUID and master. A single committed audit consumes it for a short observation window. Replaying an already accepted identical report returns its audit. A changed credential, installer identity, workspace, proof, purpose or scope is rejected. Original connector and claim metadata are retained separately. The Windows recovery operation uses the mocked export only, never the import worker or local CREATE journal.

## 11. Retired connection and historical limitations

This authority covers same-active-connection credential rotation or reinstallation. A retired connection, archived dataset or restored dataset using a different technical connection cannot act on the original job under this grant. The original invoice job and voucher projection are never moved across connections. Historical evidence remains readable under the existing authorized historical workflow. Cross-generation proof and installed-release behavior remain separate dependencies. [Lifecycle report](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md) · [Historical authorization](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md)

## 12. Unknown outcome protections

An acknowledged Optional association with its original verified receipt supports recovery. A lost acknowledgment after a committed report already has exact original-report replay under the original authority. An expired or lost CREATE response with insufficient provenance stays unknown. A retained receipt alone, an unavailable original journal, a matching reference, amount or displayed number and zero or multiple candidates provide insufficient evidence for another association. Replacement grants require the positively correlated existing association. Supporting a previously unassociated outcome would require a separate authenticated handoff for the original protected receipt, stable voucher and full reconciliation evidence. Any such outcome remains held under Phase 8B.

## 13. Missing and conflicting voucher handling

A missing, cancelled, deleted, duplicated, wrong-company, wrong-GUID, changed-master, unexpected Optional or incomplete result cannot settle an accounting discrepancy. If an active identity or uncertainty finding supersedes the discrepancy, a previously clean observation or ordinary confirmation cannot resolve it. No automatic repair, replacement or relinking occurs.

## 14. Switching-readiness behavior

Investigation, a correction request and matching readback each retain the current blocker. Explicit verified Regular settlement clears the exact invoice review blocker. If the corrected voucher remains Optional, its independent Optional blocker remains. Unrelated unresolved invoices or customer findings and unknown outcomes stay held. A new discrepancy reintroduces review. Outstanding balances alone remain informational. Verified Regular with missing numbering retains the existing synthetic behavior pending production policy.

## 15. Administrator workflow and notifications

Flutter shows approved and observed differences, the investigation or correction request, corrected taxable value, GST, total and observed pieces when represented, current settlement eligibility and the signed authorization requirement. An authorized reviewer can enter a reason and separate signed grant to confirm verified resolution. The previous action log and last settlement remain visible. A pending request directs the operator to authorized read-only verification. Duplicated reports and decisions avoid repeated notification registration. Correction evidence and reopened findings notify scoped administrators after commit, and delivery checks recipient membership and workspace. The registration is best effort and does not establish durable delivery. [Admin view](../../mobile/lib/features/tally/tally_invoice_sync_screen.dart)

## 16. Physical and historical preservation

The fixture compares the sealed 50-piece shipment at ₹350, ₹17,500 taxable and ₹18,375 total with a 45-piece observation at ₹15,750 taxable and ₹16,537.50 total. The corrected read-back returns the approved 50-piece accounting values and same voucher GUID. The physical stock reading, original price and shipment identities, invoice number and snapshot, prior historical invoice digest, creation receipt and existing accounting balances are independent of the review. The controlled Windows recovery records zero additional CREATE, ALTER or DELETE requests. Synthetic GST values belong to the fixture.

## 17. PostgreSQL concurrency and rollback

Independent sessions exercise competing reviewers, duplicate settlement replay, a newer discrepancy, current approver loss, a replaced credential, a workspace advance racing recovery, and a generic voucher upload racing verification. The Phase 8A unrelated-tenant and observation versus review cases remain exercised. Failure injection covers recovery consumption, observation callback registration, settlement audit insertion, status persistence and notification registration. These are application transaction and relationship guard checks. Arbitrary direct SQL writer fencing remains a production control.

## 18. Durable connector recovery regression

The existing tests reopen the temporary protected SQLite store after each possible-send, receipt and report boundary. Unresolved invoice and ledger entries remain isolated, including equal numeric job IDs. Installation identity and protected evidence remain retained. Replacement observation reuses a new installation's existing identifier and performs only a scoped mock export. The durable CREATE attempt remains owned by its original authority and no replacement journal is created.

## 19. Files modified

- `backend/apps/tally/invoice_reconciliation.py`, `invoice_rehearsal.py`, `serializers.py` and `test_dispatch_readiness.py` implement and verify scope, correction, settlement, recovery and evidence presentation.
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/OptionalInvoiceRehearsal.cs`, `Http/OptionalInvoiceEvidence.cs` and `Http/XmlTallyDataSource.cs` extend the existing mock observer. `OptionalInvoiceRecoveryTests.cs` verifies the new installation and filtered request.
- `mobile/lib/features/tally/tally_invoice_sync_screen.dart` and `mobile/test/tally_invoice_reconciliation_test.dart` extend the existing workflow and its widget test.
- This report, captured evidence, the Phase 8 gap analysis, the proposed verification plan and Graphify artifacts accompany the code.

## 20. Migration requirements

No Django or SQLite migration. The existing invoice-action audit stores grant consumption, observations and settlement. Current pointers extend existing JSON, and previously approved snapshots and historical associations remain intact.

## 21. Exact regression results

Build the Windows test project before running the opt-in PostgreSQL bridge cases. The backend runners use the existing disposable test cluster and a memory broker.

```powershell
# Backend directory with the existing disposable PostgreSQL and local SQLite runner
$r = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$r/db"
$env:PYTHONUNBUFFERED = '1'
$apps = 'apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/8b-regression/test.ps1" -Postgres @apps --verbosity 1 --parallel 3
& "$r/8b-sqlite/test.ps1" @apps --verbosity 1
& "$r/8b-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.test_optional_voucher apps.tally.test_approval apps.tally.test_invoice_flow apps.tally.test_accounting_config_save apps.tally.test_accounting_safety apps.tally.test_gst apps.tally.test_sync_audit apps.tally.test_phase0_security apps.tally.test_invoice_http_postgres apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
$env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP = '1'
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
$fixture = 'apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
$names = 'test_phase7b_exact_readback_replay_conflict_and_atomic_rollback','test_phase7b_competing_claim_expiry_and_holds','test_phase7b_windows_report_matches_the_actual_sealed_backend_snapshot','test_phase7c_complete_windows_lifecycle','test_phase7c_stock_missing_discrepancy_and_duplicates','test_phase7c_scope_rollback_and_duplicate_report_race','test_phase7c_identity_and_atomic_observation','test_phase8a_capture_exact_quantity_and_review_preserves_stock','test_phase8a_scopes_missing_policy_and_legacy_fences','test_phase8a_decision_and_observation_rollback_and_review_races','test_phase8a_unrelated_tenant_can_review_without_crossing_brand_lock','test_phase8b_complete_correction_and_explicit_settlement','test_phase8b_replacement_authority_and_unknown_outcomes','test_phase8b_optional_settlement_and_atomic_races','test_phase8b_credential_workspace_and_identity_races','test_phase8b_windows_replacement_connector_exports_only_the_original_voucher'
$tests = $names | ForEach-Object { "$fixture.$_" }
& "$r/8b-roundtrip/test.ps1" -Postgres @tests apps.tally.test_dispatch_readiness.DispatchGroupingTests.test_phase8a_field_comparison_respects_precision_and_accounting_representation --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP, Env:STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$r/8b-focus/makemigrations.ps1" -Postgres --check --dry-run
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
| Broad PostgreSQL | 919 | 890 | 0 | 29 |
| Broad SQLite | 919 | 748 | 0 | 171 |
| Focused PostgreSQL | 305 | 302 | 0 | 3 |
| Targeted PostgreSQL and three synthetic Windows bridges | 17 | 17 | 0 | 0 |
| Initial cutover PostgreSQL | 15 | 15 | 0 | 0 |
| Historical attribution and workspace PostgreSQL | 44 | 44 | 0 | 0 |
| Full Windows connector | 316 | 315 | 0 | 1 |
| Windows invoice observation and recovery | 68 | 68 | 0 | 0 |
| Windows ledger safety and recovery | 48 | 48 | 0 | 0 |
| Selected Flutter | 52 | 52 | 0 | 0 |
| Browser Vitest | 80 | 80 | 0 | 0 |

Suites overlap and counts are independent. The three opt-in PostgreSQL bridge cases passed in the targeted run. The Windows desktop build, TypeScript, Django migration consistency, Graphify refresh and `git diff --check` passed. The opt-in live Tally test, full Flutter suite and frontend lint are outside this run.

## 22. Remaining business decisions

Approve financial acceptance roles, eligible discrepancy categories, required independent review and supporting evidence. Establish whether changing master identity, absent provider numbering or cross-generation recovery can ever clear a production blocker. Define who can authorize accountant correction and current connector recovery, and how an unresolved CREATE could transfer independently authenticated original evidence.

## 23. Remaining production blockers

Actual Tally activity remains NO-GO. Installed-release proof is needed for operation-bound company and stable voucher identity, correlated scoped collection completeness, numbering, chronology, accounting facts, and actual stock and balance effects. Production privilege and fleet controls, acceptance policy, review audit operational access and notification durability remain separate. [Proposed verification plan](PHASE_7_CONTROLLED_OPTIONAL_SALES_TEST_COMPANY_VERIFICATION_PLAN.md)

## 24. Phase 8C prerequisites

Phase 8C is ready for separately authorized synthetic work using the original finding, correction evidence, scoped grants and immutable decision trail. Financial acceptance and broader proof recovery require explicit policy and authorization before implementation. [Updated Phase 8 gap analysis](PHASE_8_INVOICE_RECONCILIATION_GAP_ANALYSIS.md)

## 25. Acceptance checklist

- Explicit verified correction settlement preserves the original approval, shipment, stock and prior evidence.
- Clean observations and the earlier review actions leave the original finding held until settlement. Stale evidence cannot settle a newer finding.
- Same-connection recovery authorizes only a read-only capture of the original verified voucher. Unknown creation and unsupported acceptance stay held.
- No real Tally, migration, company switch, production deployment, commit or push occurred.

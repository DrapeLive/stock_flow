# StockFlow–Tally Phase 2D complete migration verification

## 1. Executive summary

Phase 2D independently reviewed the Phase 2 source, PostgreSQL authorization boundary, migration history and operational APIs. The isolated rehearsal covers scoped preservation, atomic initial cutover, archived verification, rollback and a forward recovery pause. Actual historical migration and production deployment remain **NO-GO**.

## 2. Independent source review

Reviewed the ownership projections and graph policy, preservation fingerprints, role and trigger installer, SQL execution paths, lifecycle, working-tree migration definitions, order-list maintenance, customer scope, connector protocol, notification eligibility and realtime records. The prior Phase 1E and Phase 2 documents and three synthetic JSON examples supplied baseline evidence. The verification used the existing dirty working tree at `363d75c`. [Phase 1E report](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Historical design](PHASE_2_HISTORICAL_ATTRIBUTION_DESIGN.md) · [Phase 2A report](PHASE_2A_HISTORICAL_OWNERSHIP_ANALYSIS_REPORT.md) · [Phase 2B report](PHASE_2B_SECURE_ATTRIBUTION_EXECUTOR_REPORT.md) · [Phase 2C report](PHASE_2C_FRESH_START_MIGRATION_REPORT.md)

## 3. Original business requirement verification

The dataset model separates tenant-level inventory, agents and assignments from customer, order and accounting ownership. Different verified company GUIDs retain separate datasets. Initial cutover supports a newly prepared Tally population and preserving correctly linked same-company customer IDs. The database enforces one dataset per Brand and verified GUID. The architecture supplies the identity prerequisite for future reconnection to the same dataset. General company switching and restoration require later implementation. Tally remains optional.

## 4. Fresh-start migration scenarios

| Scenario | Evidence from the synthetic rehearsal |
| --- | --- |
| Known standalone history to new Tally | A standalone-only Brand has manually created customers and completed orders and invoices with existing, guarded positive standalone ownership. The rehearsal archives them and activates a staged Tally population. The guarded standalone assignments predate the rehearsal. It does not convert unknown null-dataset standalone rows into approved history. |
| Verified history to same company | The five-root rehearsal binds the corroborated historical graph in place, preserves the customer ID and invoice, and activates that same verified dataset. |
| Verified history from another company | A separately staged company becomes active. The original connection, orders, customers and invoices are retained in the archive. Unbound historical vouchers or balances without sufficient corroboration remain a blocker. |
| Standalone operation | A separate legacy Brand can continue during another Brand's application pause. The managed standalone test archives Tally history and exposes the explicitly selected standalone dataset. Existing tests cover untouched legacy scope with PREPARING datasets. |
| Ambiguous ownership | A Brand-anchored customer without corroboration stays visible in legacy and blocks approval. A fully unanchored fixture remains retained and outside the tenant census. |

## 5. Same-company history visibility decisions

The current policy keeps the same customer and dataset, so verified historical orders and invoices in that dataset remain eligible for normal historical queries. This retains audit and accounting continuity. If operations wants a clean order list, an independently approved visibility boundary within the same dataset could distinguish pre-cutover work from new work. Define how such a boundary affects navigation, analytics, open orders, approved invoices, balances and later exports. It would change presentation and reporting, while historical accounting ownership and customer IDs remain intact. A duplicate verified dataset would violate the current identity architecture. Phase 2D leaves this business decision open.

## 6. Historical ownership analyzer audit

The analyzer uses Brand-authorized, read-only repeatable-read PostgreSQL snapshots. Anchor selection, foreign-edge redaction, sorted record and component digests and historical corroboration remain in force. Positive standalone evidence is still required. Phase 2D closes a preservation gap by hashing invoice number and financial values separately from ownership evidence. Old Phase 2A example manifests retain their original version for historical reference. Current approvals require analyzer version 2A.2.

## 7. Attribution executor security audit

The procedure runs fixed, schema-qualified SQL under a definer owner. Its authorization checks the authenticated session user, protected approval, exact operation and execution identity, transaction ID, backend PID and immutable destination. The helper validates the permitted row transition. No session setting grants elevated capability. The source checkpoint is reconstructed by SQL under locks. Independent reviewer agreement still assumes the authorized reviewers are trustworthy. Privileged administrators can deliberately bypass role, ownership or audit protections.

## 8. Database privilege verification

Opt-in PostgreSQL tests exercised separate reviewer and executor sessions. The catalog test checked function ownership, security-definer status, the configured search path, ordinary app execution denial, executor permission, trusted-schema CREATE denial and lack of reviewer membership. The Phase 2B suite verifies direct SQL, protected staging and audit role denial, spoofed settings and temporary-schema shadowing. [Privilege matrix](PHASE_2B_DATABASE_PRIVILEGE_MATRIX.md)

## 9. Approval integrity

The cutover contract seals Brand, purpose, legacy workspace and revision, exact pause operation, datasets, root assignments, destination evidence, checkpoints, reviewer votes, execution identity and expiry. Tests reject an altered target, incomplete archive set, wrong pause ID and stale source. An attribution-only proposal cannot invoke lifecycle SQL or assign roots while a Brand is paused. Two independent logins must agree to the identical scope.

## 10. Commercial maintenance coverage

Customer CRUD and import, order workflow mutations, assignment and accounting writes and guarded connector claims, reports and publication follow the shared commercial guard. Lazy order-list cleanup previously made paused reads fail. It now skips cleanup during pause without deleting an expired draft or changing its reservations. Inventory reads and unaffected tenant operations remain available. Authentication heartbeat writes and unguarded direct SQL require operational planning and can affect the physical checkpoint.

## 11. Database fencing alternatives

Option A is a separately approved global isolation window using protected table locks and the physical checkpoint. It stops or serializes writes on captured tables and has a cross-tenant availability cost. Option B would need a demonstrated tenant-specific SQL fence for every relevant writer, phantom, relationship and inventory dependency. The scoped checkpoint alone does not provide such a fence. Phase 2D retains the proven disposable lock strategy and grants no authority for either production option.

## 12. Cross-tenant concurrency results

Independent PostgreSQL sessions show an unaffected tenant can edit a customer during target preparation and pause. That edit leaves the target review checkpoint unchanged and makes the broader physical approval stale. During the transaction, an unrelated stock update and a concurrent identical execution wait until commit. An unrelated noncommercial realtime record remains writable. The rehearsal did not measure every combination of packing, dispatch, accounting sync and reviewer-stage locking.

## 13. Complete migration rehearsal

Prepared archives and destination, generated and sealed the plan, paused the Brand, applied exact identity and ownership updates, verified final graph and preservation, and committed the intended lifecycle and audit together. A separate reader sees legacy workspace until commit. No prepared destination leaks into ordinary scope before activation. A timed scaled rehearsal exercised 2,005 direct roots.

## 14. Business-data preservation evidence

The normalized physical checkpoint hashes full captured rows, excluding only approved attribution, verification and lifecycle fields on the permitted IDs. Explicit comparisons include customer, order, invoice, connection and agent assignment IDs, order ancestry, stock, item and approved invoice hashes. The wider checkpoint covers asset values, variants, full order items and quantities, job state and eligible accounting evidence. Archival produces no stock restoration. [Synthetic rehearsal evidence](examples/PHASE_2D_FULL_MIGRATION_REHEARSAL.json)

## 15. Operational API verification

The focused test checks customer list, search and detail, customer order filtering, draft, pending and packed queries, invoice PDF input, dispatch invoice detail, dashboard and analytics, accounting ledgers and groups, customer and agent outstandings, master status, jobs, snapshots and replay. Direct archived order dispatch and invoice approval are denied. Invoice detail and approval retain the established HTTP 403 on archive access, while the other scoped IDs exercised return 404. The new internal archived verifier uses Brand-authorized read-only snapshots and returns only IDs and hashes for the selected archive. It has no public route. A full installed-client parity and production populated-balance rehearsal remains pending.

## 16. Workspace and client verification

Cutover establishes the durable managed marker and increments revision 0 to 1 once. Legacy connector calls, stale commercial provenance and the old realtime ticket fail. The previous-workspace notification predicate denies delivery. Existing Flutter and browser tests exercise cache and form behavior and the connector suite exercises the mock transport. Installed fleet compatibility, actual app restart across a real maintenance window and upstream scheduler drain still require rollout evidence.

## 17. Failure injection results

Phase 2D forces a protected audit insert to fail after ownership and lifecycle changes. The failure rolls the transaction back to the previous dataset, root ownership, stock and invoice state, retaining the pause. An intervening captured write invalidates the failed approval. New independent votes allow a fresh execution. The focused suites also cover early approval and readiness errors, later root failure, incomplete final graph and explicit pre-commit rollback.

## 18. Post-commit recovery design

The test simulates a wrong post-commit destination expectation and applies a separately authorized recovery pause in the disposable harness. It preserves managed revision 1 and a newly created draft, and rejects submission during recovery. Recovery remains a forward review of new descendants, financial evidence and notification history. Production re-pause authority and any compensating lifecycle need further authorization. No inverse executor or restore-over-newer-data path was added. [Runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md)

## 19. Idempotency verification

An identical committed cutover and an independently concurrent retry return the prior success. They do not create extra audit successes or increment revision. The Phase 2B replay tests cover expiry, invalid scope and failed attempts. Archived and active dataset statuses remain stable across the accepted replay.

## 20. Migration dependency and rollback analysis

Reviewed `business.0004` through `0009`, `customers.0013`, `orders.0024–0025`, `sync.0002–0003` and `tally.0040–0041`. The Phase 1 foundation and linked app migrations precede the relationship guards. Phase 1E workspace, order and Tally provenance precede the workspace triggers, and `business.0009` follows those guards. The repeated PostgreSQL suites rehearse historical forward, reverse and reapply, including preservation and the additive pause column. Reversing populated managed or ownership schema can erase attribution meaning, change visibility and break newer descendants. It is not an ordinary recovery operation.

## 21. Tally write-hold verification

Phase 2D adds no transport or integration job calls to rehearsal or recovery. Phase 0 backend and Windows connector tests ran with creation and controlled import holds and mock transport. The opt-in live read-only test remained skipped. Regular and Optional Sales and customer ledger writes stay held. Receipt, payment, purchase, journal and voucher deletion or regularization are outside the allowed migration path.

## 22. Performance measurements

| Fixture | Observed in disposable PostgreSQL 18.6 |
| --- | --- |
| 3,000 records, historical analyzer | 0.592 s with 51 client SQL statements in the broad run |
| Five direct cutover roots | 1.236 s for two reviews and 0.343 s for execution and commit |
| 2,005 direct cutover roots | 1.830 s fixture preparation, 0.869 s readiness inspection, 2.413 s two reviews, 1.712 s execution and commit, 0.044 s post-cutover verification |

The large fixture issued 66 inspection, 132 review and one execution SQL statement through the client cursor. Physical and scoped hashing and lock acquisition are included in the relevant wall-clock stages. Nested procedure queries, separate hash, activation and lock timings, and peak memory were not profiled. Independent sessions demonstrated actual lock contention. These local measurements provide no production duration estimate.

## 23. Confirmed defects and implemented fixes

1. Paused order GETs returned maintenance even when the response could be served read-only. Cleanup now runs only within the normal commercial fence and is skipped during pause.
2. The isolated attribution-only SQL could assign roots while a lifecycle pause was active. It now rejects that combination before staging.
3. Changes to unsnapshotted invoice numbers or totals could leave both previous read-only checkpoint digests unchanged. Invoice business values now contribute a preservation-only hash, retaining the separation from ownership evidence.

## 24. Files modified

Orders list maintenance, historical source and analyzer projections, cutover and disposable SQL helpers, historical and cutover tests, this report, the runbook, the example and the generated graph. No additional migration. Client production code was unchanged.

## 25. Exact test commands and results

| Suite | Result |
| --- | --- |
| Broad PostgreSQL | 788 passed, 26 opt-in cases skipped and covered separately |
| Phase 2D cutover and pause acceptance | 15 passed, including 12 opt-in cases |
| Historical role, analyzer and migration acceptance | 43 passed, including 14 opt-in attribution tests |
| Broad SQLite | 740 passed, 74 PostgreSQL-specific and opt-in skips |
| Windows connector | 213 passed, one opt-in live test skipped |
| Windows desktop build | Succeeded, zero warnings and errors |
| Flutter | 82 passed |
| Browser realtime and TypeScript | 7 passed, type check passed |
| Schema verification | No changes detected. SQL generated in both directions for all 13 Phase 1 and Phase 2 migration components. |

The suites overlap. Their counts are reported separately. The first two focused iterations found incorrect expectations in the new API rehearsal. The archive invoice route returns its existing HTTP 403 and the master status route requires an explicit connection query parameter. The verification now checks those existing contracts. No previous security assertion was relaxed.

The database runners use disposable settings and invoke `manage.py test --settings=phase0_isolated_settings --noinput` with outbound writes and controlled import disabled. The acceptance database exercises opt-in roles. The broad PostgreSQL run uses a separate disposable database without activating those roles.

```powershell
# From backend/
$runner = (Get-Content "$env:TEMP/stockflow-phase2d-current.txt" -Raw).Trim()
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
$env:STOCKFLOW_PHASE2D_EXPORT_EXAMPLE = '1'
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL,Env:STOCKFLOW_PHASE2D_EXPORT_EXAMPLE
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY
& "$runner/regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/makemigrations.ps1" -Postgres --check --dry-run
foreach ($migration in @(@('business','0004'), @('business','0005'), @('business','0006'),
    @('business','0007'), @('business','0008'), @('business','0009'), @('customers','0013'),
    @('orders','0024'), @('orders','0025'), @('sync','0002'), @('sync','0003'),
    @('tally','0040'), @('tally','0041'))) {
    & "$runner/sqlmigrate.ps1" -Postgres @migration
    & "$runner/sqlmigrate.ps1" -Postgres @migration --backwards
}

# From the repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check

# From frontend/
npx tsc --noEmit
npm run test:run -- tests/lib/syncClient.test.ts

# From mobile/
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
```

## 26. Remaining production blockers

Real data census and unanchored ownership review, positive evidence for unresolved standalone sources, actual company GUID verification, installed clients and connector rollout, backlog and notification drain, audited production role and database fencing decisions, backup and recovery drill, and independent authorization remain required. Same-company order visibility policy remains a separate business decision.

## 27. Phase 2 acceptance checklist

- Read-only analysis, reviewer separation, distinct protected execution and lifecycle scope verified.
- Synthetic atomic cutover, scoped archives, preservation, stale provenance, idempotency and rollback exercised.
- Forward recovery pause preserves the committed revision and new drafts.
- Conditional production limitations and business decisions are recorded. No actual attribution or operational deployment occurred.

## 28. Phase 3 development prerequisites

Separate authorization is required to start Phase 3 synthetic work. Carry forward stable verified identities, monotonic workspace revisions, independent activation and restoration approvals, and a verified tenant-level or authorized global write fence design. Complete the production gates before any real lifecycle action.

**Phase 2D** — CONDITIONAL PASS for the synthetic scope. **Overall Phase 2** — CONDITIONAL PASS. **Phase 3** — Ready for separately authorized synthetic development. **Actual migration** — NO-GO.

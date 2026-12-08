# StockFlow–Tally Phase 2C fresh-start migration report

## 1. Executive summary

Phase 2C rehearses initial attribution, historical archival and destination activation at one PostgreSQL commit boundary. It adds a tenant-specific application pause and read-only preparation assessment. The lifecycle SQL remains available only in the disposable harness. Actual historical migration remains **NO-GO**.

## 2. Initial repository state

The working tree was already dirty at `363d75c`. Prior changes were retained. The review covered the Phase 1E report, Phase 2 attribution design, Phase 2A analysis and example, Phase 2B design, report, privilege matrix and example, and the proposed Tally read-only verification.

## 3. Source verification

Phase 1E derives legacy visibility from the lack of managed state and active or archived datasets. Phase 2A analyzes historical ownership against a consistent snapshot. Phase 2B seals exact root scope with two independent database logins and verifies the captured source under a database-wide fence. Phase 2C reuses these boundaries and keeps the original integrity triggers enabled. [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2A](PHASE_2A_HISTORICAL_OWNERSHIP_ANALYSIS_REPORT.md) · [Phase 2B](PHASE_2B_SECURE_ATTRIBUTION_EXECUTOR_REPORT.md)

## 4. Initial migration state machine

Preparation is read-only analysis plus independently staged PREPARING datasets. Paused state is the Brand's persisted operation UUID. Approved state is the sealed Phase 2B contract with a distinct cutover purpose, destination and archives. Execution and validation are transaction-local. Completion is the protected audit and committed lifecycle. Failure before commit leaves the pause and previous visibility intact. Recovery after commit requires separately authorized action. No new approval table duplicates Phase 2B.

## 5. Legacy and destination dataset policy

Verified standalone history can remain operational in an approved standalone destination or be retained in an approved archive. Same-company history belongs to its verified Tally dataset. A different verified company remains distinct. Previously attributed roots retain their dataset and IDs. Conflicting or unresolved history blocks review. Newly staged customers are confined to PREPARING and become ordinary operational records only if their dataset is the approved active destination.

## 6. Same-company customer preservation policy

The approved Phase 2A graph checks historical order and invoice corroboration against exact ledger and company evidence. Existing same-company roots are assigned in place. The test retains the original customer ID across cutover. No name, GSTIN, alias or current ledger alone authorizes historical ownership. One verified dataset per Brand and GUID remains enforced.

## 7. Tenant commercial maintenance architecture

`Brand.commercial_pause_id` is nullable and non-editable. The shared commercial transaction checks it after locking Brand. Common customer, order and accounting mutations, connector claim paths and the guarded publication service reject with HTTP 409 and `commercial_maintenance`. The pause changes neither the managed marker nor workspace revision. Legacy reads and permanent inventory reads remain available. The disposable bootstrap operator sets the pause. No application endpoint or connector grants a toggle.

## 8. Database write-fencing design

Brand-row locking fences cooperating application writers, and PostgreSQL foreign keys and existing triggers add invariant protection. Neither proves coverage of every raw SQL, inventory, heartbeat, background or malformed cross-tenant write. Phase 2C uses the unchanged Phase 2B sorted table lock and complete physical checkpoint before mutating. Unrelated source writes can block during execution and can require reapproval if they complete after sealing. Production execution remains blocked pending a proven tenant-scoped SQL fence or an approved isolation boundary.

## 9. Tenant-scoped preservation checkpoints

The scoped checkpoint hashes complete stored rows for anchored target manifest records. It includes the four roots, inherited orders and invoice history, accounting projections and jobs, challenge and connector evidence, tenant users and agents, assignments, items, variants, stock, Brand and datasets. The ownership manifest contributes conflict and redaction signals. Global category and transport lookups remain independently shared. Unanchored rows require a separate census. This scoped digest is evidence for preparation. The final disposable write transaction still uses the broader physical checkpoint as its safety fence.

## 10. Migration readiness service

The Brand-authorized snapshot combines Phase 2A attribution conflicts and commercial readiness with initial legacy state, exact pause UUID, complete dataset layout, destination connection and protocol checks. It classifies attribution, cutover, production and informational findings. The operator-supplied protocol number in this rehearsal represents synthetic approval evidence. It does not stand for observed fleet compatibility. Unanchored ownership, queued notification drain and tenant SQL fencing remain production findings. Outstanding balances alone remain informational.

## 11. Destination preparation

Tests prepare a verified connection and fixture master group, ledger, agent assignment and customer in a second dataset. Ordinary APIs exclude that population until activation. The operational publishing service stays scoped to the operational connection. A supported internal staging publication workflow belongs to a later authorized phase. No live transport is involved.

## 12. Client and connector drain

New guarded commercial work is rejected during maintenance. Existing draft, split, claim and job outcomes remain represented as readiness blockers. The cutover invalidates a legacy realtime ticket and stale browser API and connector polling provenance. Actual external scheduler and notification drains require independent verification and are outside this rehearsal. Known-safe permanent reads remain available.

## 13. Atomic attribution and cutover

The opt-in SQL routine checks the separate lifecycle purpose, expires stale approval, takes the physical checkpoint, validates the paused legacy workspace and exact dataset scope, and invokes the Phase 2B staging and root transition. It validates final graph edges and assigned ownership, archives the approved populations, activates one prepared destination and records the first managed transition. One final preservation and lifecycle validation precedes the protected audit and commit.

## 14. Workspace revision transitions

Preparation and pause keep revision 0. Activation crosses the ACTIVE boundary while the Brand is still untouched, so the Phase 1E dataset trigger does not increment its revision. The transaction then sets first-managed time and revision 1 exactly once. Rollback restores revision 0 and the pause. Existing monotonicity and immutable marker protection continue.

## 15. Historical visibility verification

Tests exercise ordinary customer detail and scoped population, retained archived orders and invoices, and stale request paths. An independent session sees legacy scope while the cutover is uncommitted. Existing dataset and broad regressions cover additional invoice, analytics, accounting, realtime and notification routes. This phase did not run a production per-route acceptance exercise.

## 16. Inventory and agent preservation

The normalized physical preservation comparison excludes only approved lifecycle and attribution fields on the exact rows. Complete captured inventory, variants, stock, images, prices, agent records and assignments remain hashed. Tests compare stock, agent IDs, item assignment IDs, frozen invoices and retained order and customer IDs. The operation applies no stock adjustments. [Verified synthetic example](examples/PHASE_2C_SYNTHETIC_CUTOVER_RESULT.json)

## 17. Approval and security architecture

The distinct lifecycle contract includes purpose, exact archive decisions and target, pause operation ID, source revision, Phase 2A digests, physical and scoped checkpoints and expiry. Two authenticated reviewer logins must seal identical data. The restricted executor accepts only approval and execution UUIDs. The attribution-only routine rejects an initial-cutover contract. Production role separation and data minimization remain future work. [Privilege matrix](PHASE_2B_DATABASE_PRIVILEGE_MATRIX.md)

## 18. Failure recovery

Before commit, rollback restores legacy visibility, unassigned roots, datasets and the managed marker, with the pause preserved. Post-commit recovery requires a separately authorized pause and plan, without decrementing revision or rewriting accounting outcomes. [Proposed runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md)

## 19. Standalone compatibility

The unaffected standalone Brand retains its normal customer API during another Brand's maintenance. The managed standalone rehearsal keeps Tally history archived and exposes the selected standalone population. Existing compatibility suites cover untouched standalone and closed workspaces. Connectivity failures do not enter managed state or switch the operational dataset.

## 20. Files modified

The changes are in Brand and its migration, the shared commercial and historical snapshot helpers, the internal cutover planner and disposable executor SQL, and the Phase 2A and 2B test support. Phase 2C tests, the report, runbook, example and generated graph complete the deliverables.

## 21. New migrations

`business.0009_brand_commercial_pause` adds a nullable UUID to Brand. Its reverse removes only the pause column. PostgreSQL takes a Brand table DDL lock for each direction. The migration installs no executor, privileged role, audit schema or lifecycle operation. A real rollback requires accounting for any active pause before dropping its metadata.

## 22. Exact test commands and results

| Suite | Result |
| --- | --- |
| Phase 2C PostgreSQL acceptance | 9 passed |
| Historical PostgreSQL acceptance | 42 passed, including the 14 opt-in Phase 2B executor tests |
| Broad PostgreSQL | 786 passed, 21 opt-in executor and cutover tests skipped and covered in the focused suites |
| Broad SQLite | 738 passed, 69 skipped |
| Migration verification | No model drift. Forward and reverse SQL inspected. PostgreSQL round-trip passed. |
| Windows connector | 213 passed, 1 opt-in live test skipped |
| Flutter | 82 passed |
| Browser realtime and TypeScript | 7 passed, type check passed |
| Windows desktop build | Outside this run. Desktop production code was unchanged. |

The broad database suites use separate disposable runners and leave executor-role provisioning disabled. SQLite skips PostgreSQL-specific and opt-in rehearsal cases. The prior historical acceptance suite and Phase 2C acceptance use opted-in PostgreSQL on loopback. Client suites used synthetic or mocked transports.

```powershell
# From backend/
$runner = (Get-Content "$env:TEMP/stockflow-phase2c-current.txt" -Raw).Trim()
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = '1'
$env:STOCKFLOW_PHASE2C_EXPORT_EXAMPLE = '1'
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
Remove-Item Env:STOCKFLOW_PHASE2C_EXPORT_EXAMPLE
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY
& "$runner/regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/makemigrations.ps1" -Postgres --check --dry-run
& "$runner/sqlmigrate.ps1" -Postgres business 0009
& "$runner/sqlmigrate.ps1" -Postgres business 0009 --backwards

# From the repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
graphify update .
git diff --check

# From frontend/
npx tsc --noEmit
npm run test:run -- tests/lib/syncClient.test.ts

# From mobile/
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
```

## 23. PostgreSQL concurrency evidence

An independent reader observes the committed legacy workspace while the executor holds uncommitted new ownership and lifecycle state. A separate stock writer waits for the captured table lock and proceeds after commit. A committed foreign change during preparation leaves the scoped digest unchanged, while the disposable physical checkpoint rejects execution. These findings establish neither tenant-only SQL isolation nor production availability.

## 24. Cross-tenant availability results

The other Brand can edit a customer during the target's pause using a separate session. Its customer and inventory data remains independent of the target's scoped checkpoint. Database-wide locks still serialize writes on captured tables during the final synthetic transaction.

## 25. Performance measurements

| Workload | Preparation | Inspection | Two reviews | Execute and commit | Post-commit checks |
| --- | ---: | ---: | ---: | ---: | ---: |
| Five direct roots | — | — | 0.999 s | 0.264 s | — |
| 2,005 direct roots, archived Tally history and active standalone | 1.044 s | 0.599 s | 1.505 s | 1.439 s | 0.035 s |

The large fixture issued 66 inspection, 132 review and one execution SQL statement at the client cursor. Transaction driver boundaries and nested SQL inside functions are outside those counts. The Phase 2B 2,005-root regression measured 1.006 seconds for two reviews and 0.867 seconds for execution and commit. These samples include hash and lock overhead. Lock acquisition, graph and preservation subphases and memory were not measured independently. The separate concurrency tests demonstrate actual contention. These figures do not estimate a production duration.

## 26. Remaining production blockers

Prove a tenant-level SQL write and phantom fence or authorize a broader isolation window. Verify organizational role ownership, unanchored census, live Tally GUID, audited destination publication, actual client and connector compatibility, notification drain and post-commit recovery. Prove availability under realistic concurrency. Production cutover is unavailable.

## 27. Phase 2D prerequisites

Obtain separate authorization to independently verify the full architecture and rehearse failure recovery. Review the application and SQL write boundary, ownership coverage, unsupported source histories, actual visibility requirements and the effect of the broader disposable checkpoint before any decision about deployment.

## 28. Phase 2C acceptance checklist

- Synthetic preparation supports same-company identity preservation and a separately staged population.
- Paused target writes, active visibility, stale provenance, protected execution, preservation and rollback are tested.
- Tenant-scoped review checkpoints and database-wide execution limitations are documented.
- No actual attribution, dataset lifecycle, live Tally operation or production deployment occurred.

**Phase 2C** — CONDITIONAL PASS for synthetic development. **Phase 2D** — Ready for separately authorized verification and recovery rehearsal. **Actual historical migration** — NO-GO.

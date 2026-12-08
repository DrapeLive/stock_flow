# StockFlow–Tally Phase 3C activation and restoration

29 November 2026 · Disposable PostgreSQL and synthetic fixtures

## 1. Executive summary

Phase 3C is a **CONDITIONAL PASS** for isolated synthetic development. It implements an internal transaction for activating approved Tally or standalone destinations and restoring the original dataset for a known Tally GUID. It preserves historical accounting and issues no outbound work. Actual historical migration and production switching remain **NO-GO**.

## 2. Ponytail reuse assessment

The installed Ponytail skill was found in the user skill directory and applied in full. The implementation follows existing entry points and closes the missing activation, credential and customer relationship boundaries. It adds no model, package, API route, general synchronization engine or UI. A PostgreSQL-only trigger constrains changes to the existing customer relationship.

## 3. Existing components reused

Phase 3B supplies signed grants, locked tenant admin authorization, the closed-workspace check and append-only audit. Phase 1 supplies the verified connection binder, observation protocol, workspace trigger and current selection rules. The change reuses the existing group ancestry, inherited assignment and accounting readiness logic, and shares draft inspection with Phase 3A. [Phase 1B](PHASE_1B_COMMERCIAL_RECORD_RELATIONSHIPS_REPORT.md) · [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Phase 3A](PHASE_3A_CONNECTION_LIFECYCLE_READINESS_REPORT.md) · [Phase 3B](PHASE_3B_DISCONNECTION_AND_PREPARATION_REPORT.md)

## 4. Activation authorization

A PostgreSQL rehearsal must opt in to the existing synthetic lifecycle setting. A short-lived signed grant binds the active Brand admin, activation or restoration purpose, operation UUID, committed retirement, completed preparation, closed revision, destination dataset and connection, company GUID, verified evidence and preparation connector. The readiness digest binds the current credential fingerprint and master capture. Execution reauthorizes and recalculates the exact scope. A read-only result, preparation grant, stale or expired grant and foreign scope have no activation authority.

## 5. Destination readiness

The internal read-only assessment checks the current closed workspace, completed retirement and preparation, exact destination lifecycle and identity binding, one eligible technical candidate, current restricted credential and fresh scoped evidence. A synthetic capture explicitly attests completeness and names the exact challenge. It rejects invalid or duplicate stable identifiers, missing parents, group cycles, conflicting staged data, wrong owners, unresolved historical work, and unsafe outbound settings.

The assessment checks accounting configuration with the existing validator and reports missing verified category mappings and invoice-specific issues as operation-level findings. These findings continue through the existing later readiness checks. The capture is synthetic input and is never taken as proof of live Tally compatibility. [Identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 6. New-company activation

The destination must be the audited PREPARING dataset bound to the observed GUID and authorized technical connection. Existing staged rows must agree with the capture. The transaction publishes the validated synthetic customer population into that dataset. Drafts, archived populations and unrelated preparations remain scoped by the existing workspace rules. No stock or financial projections are fabricated to publish customers.

## 7. Same-company restoration

The existing resolver finds the original ARCHIVED dataset by Brand and verified GUID after a company rename. The new technical row was enrolled separately from the retired row. The transaction uses an internal, uncommitted PREPARING state to invoke the existing verified binding and continuity guards before making the original dataset ACTIVE. Group and ledger identifiers come from the approved capture. Missing or ambiguous customer ledger identities stop the operation.

## 8. Customer and ledger continuity architecture

`Customer.tally_ledger` remains the one-to-one operational pointer. The old ledger keeps its existing reverse customer reference, and historical jobs and invoice snapshots keep their original ledger references. The fresh ledger receives the reverse link to the same customer. Existing customer profile values and primary keys are retained. Only the current ledger pointer, current group ancestry and derived agent assignment are changed.

The PostgreSQL continuity guard requires the exact same dataset and tenant, a retired source, a verified fresh preparation destination in a closed workspace, matching nonzero ledger GUIDs, a matching reverse customer link, and current verified evidence and credential fingerprint. Existing relationship guards still check both directions. Retaining several validated technical generations is supported only for a single verified dataset with at most one unretired connection in the historical ownership analysis. No duplicate operational association model was needed.

## 9. Historical accounting preservation

Retired ledgers, groups, stock masters, snapshots, vouchers, entries, allocations, jobs, job actions, runs, challenges, evidence and audits keep their connection identities. The existing selector scopes current accounting reads to the operational connection. The PostgreSQL fixture retains a historical balance of 37 and demonstrates that ordinary accounting returns only the new fixture balance of 41. A managed invoice frozen against an older connection is explicitly refused for enqueue against the restored connection.

## 10. Agent-group assignment restoration

The latest retired technical generation supplies the assignment history. Matching uses a nonzero group GUID and the full stable parent path. Agent and user Brand and activity are rechecked. Eligible assignments are reused or appended on the new connection without modifying historical assignments. Missing groups, changed hierarchy, foreign ownership and conflicting inherited agents require review. A group label confers no identity.

## 11. Accounting and category mapping revalidation

Historical configuration stays on the retired connection. Activation copies no historical technical mapping IDs, configuration defaults, category assignments or deduction authorizations. Current category findings require verified configuration and stock-master ownership on the new connection. Existing accounting diagnostics cover Sales ledgers, voucher types, tax and GST. Missing mappings are reported for the existing operation-level gates. Full dispatch mapping coverage remains Phase 6. Warehouse quantities, selling prices and invoice snapshots are preserved.

## 12. Credential promotion

The transaction clears the preparation token and registration hash before the activation becomes visible. The connector registration remains tied to the exact destination. The existing authenticated admin registration-key endpoint and one-time exchange issue a new operational token after commit. If that response is lost, the tenant admin can issue and exchange a fresh registration key. No activation response, retry or audit contains a token. The preparation token and the previous retired token both fail ordinary authentication. Brand keys still require the ordinary connection selector.

## 13. Standalone activation

An explicitly prepared standalone dataset uses the same signed activation transaction without Tally proof, projections or credential. Exactly one dataset becomes active and no Tally connection is selected. Standalone customer creation works. Failure of a Tally heartbeat is unrelated to the activation decision. Phase 3B has no standalone retirement contract, so standalone-to-Tally switching requires a separately approved follow-up.

## 14. Atomic transaction and locking

The shared Brand lock serializes application writers, and current actor, dataset, technical connection, credential, customer, ledger and assignment rows are checked under the transaction. The existing challenge/evidence triggers preserve immutable observations. Evidence consumption uses the same Brand lock, and the continuity trigger checks the exact current evidence again. One commit covers binding, customer continuity, groups, token disposition, ACTIVE state, revision and audit. Preservation verification checks operational selection, old root IDs, approved invoice digests, job states and permanent inventory/assignment digest.

## 15. Workspace revision transitions

The fixture exercises A active at 1, A archived at 2, B prepared at 2, B active at 3, B archived at 4 and the original A dataset restored at 5. It then repeats A retirement and restoration at 6 and 7. Only the existing ACTIVE-boundary trigger increments revisions. No preparation, replay or recovery pause increments them. Existing archived-order visibility policy is unchanged. Old drafts keep their original generation. [Recorded synthetic example](examples/PHASE_3C_SYNTHETIC_COMPANY_RESTORATION.json)

## 16. Lifecycle audit and idempotency

An appended lifecycle result records the signed operation scope, actor, retirement reference, destination, previous technical connection, evidence, previous and new revision, continuity decisions, group and mapping disposition, credential state and readiness digest. Same-grant retries return that committed outcome after reauthorization. A changed capture requires fresh approval and a competing activation encounters the updated workspace.

## 17. Failure and recovery

Fault injection exercises binding, group, ledger, credential and final audit failure. Prior technical metadata, the archived dataset, the closed revision and the preparation credential survive rollback. Post-commit verification detects dataset or selector drift. A separate signed recovery pause fences the current activation without automatically undoing it, moving history or discarding newer drafts. This phase provides no general inverse transition.

## 18. PostgreSQL concurrency results

The tests use independent connections for identical restoration retries and competing activations. They also exercise Phase 3B retirement, claim and registration races and the existing nullable-lock regression suite. Direct SQL attempts to redirect a restored customer back to retirement history or clear retirement are rejected. These tests exercise application and selected database fencing within the disposable rehearsal.

## 19. Client compatibility

Flutter and PWA continue to use existing generation preconditions, cache refresh, and draft retention. Prior realtime tickets fail after activation. Connector claims and reports retain the Phase 1E workspace and attempt fences. No new Windows buffering or worker drain mechanism is introduced.

## 20. Files modified

- [Activation and recovery](../../backend/apps/tally/activation.py), [shared draft readiness](../../backend/apps/tally/switching_readiness.py), and [historical invoice enqueue fence](../../backend/apps/tally/services.py)
- [Historical ownership logic](../../backend/apps/business/historical_ownership.py), [scoped projections](../../backend/apps/business/historical_sources.py), and [isolated acceptance harness allowlist](../../backend/apps/business/test_synthetic_attribution.py)
- [Continuity migration](../../backend/apps/tally/migrations/0044_customer_continuity.py) and [activation regressions](../../backend/apps/tally/test_activation.py)
- This report, [lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md), [synthetic example](examples/PHASE_3C_SYNTHETIC_COMPANY_RESTORATION.json), and generated Graphify artifacts

## 21. Migration requirements

`tally.0044_customer_continuity` adds only a PostgreSQL trigger. It neither backfills records nor changes any lifecycle state. The reverse drops its trigger and function. Existing verified Brand/GUID uniqueness and the unretired external-ID constraint from 0043 are sufficient. SQLite supports existing compatibility paths and does not enable the synthetic lifecycle service.

## 22. Exact test commands and results

From `backend`, `$runner` points to the disposable PostgreSQL 18 rehearsal directory or its SQLite wrapper. Test settings disable Tally writes. The opt-in test database retains the existing role isolation.

```powershell
& "$runner/verified/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/verified-focus/test.ps1" -Postgres apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_commercial_relationships apps.tally.test_finalize_postgres --verbosity 2
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/sqlmigrate.ps1" -Postgres tally 0044
& "$runner/sqlmigrate.ps1" -Postgres tally 0044 --backwards
& "$runner/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
# From frontend
npx tsc --noEmit
npm run test:run -- tests/lib/syncClient.test.ts
# From mobile
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
# From the repository root
graphify update .
git diff --check
```

| Suite | Result |
| --- | --- |
| Broad PostgreSQL | 811 passed, 26 opt-in cases skipped out of 837 |
| Broad SQLite | 746 passed, 91 skipped out of 837 |
| Focused PostgreSQL lifecycle, relationship, identity and lock tests | 58 passed |
| Opt-in cutover and historical acceptance | 15 and 43 passed, respectively |
| Windows connector | 213 passed, one live test skipped |
| Windows desktop build and TypeScript | Passed |
| Flutter and browser realtime | 82 and seven passed, respectively |
| Migration SQL and model drift | Forward and reverse SQL inspected. No model drift. |

The suites overlap and their counts are independent. A cutover repeat encountered a scratch database creation and teardown collision before it executed any tests. The same command passed once the other isolated run released that database. Live Tally, production verification and client suites beyond the listed commands were excluded.

## 23. Remaining limitations

The source connector has bounded in-process report retries and no proven durable accounting report outbox or deterministic drain acknowledgment. The rehearsal requires recorded work to settle before retirement and uses mocked drain and projection evidence. Missing production reports cannot establish absence of a Tally side effect. Live identity, ledger and group GUID continuity, tenant-wide SQL privilege fencing and approved historical reconciliation are still prerequisites. Phase 0 regular Sales, Optional Sales and ledger creation remain held.

## 24. Phase 3D prerequisites

Obtain separate synthetic authorization. Validate live read-only identity and master provenance only under approved isolated conditions. Verify a durable connector and worker drain before considering release. Define standalone retirement, historical readback and operational support for configurations requiring explicit review. Full mapping and financial workflows remain on their own phase boundaries.

## 25. Acceptance checklist

- Grants, current evidence, readiness and credential scope are validated before the transaction exposes a destination.
- New, restored and standalone datasets use one ACTIVE boundary and preserve the existing triggers.
- Same-company customers retain identity while retired jobs, snapshots, invoices and vouchers keep their historical references.
- Assignments and accounting scope are verified. Missing mappings remain explicit findings.
- Disposable tests cover revision changes, stale requests, rollback, recovery, concurrency and permanent-data preservation.
- Production switching and actual historical migration remain **NO-GO**.

**Phase 3D development readiness** — Ready for separately authorized synthetic work. Production requires verified live identity and master continuity, proven connector and scheduler drain, and reviewed database fencing.

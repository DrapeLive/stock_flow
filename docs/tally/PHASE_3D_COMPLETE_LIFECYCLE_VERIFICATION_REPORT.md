# StockFlow–Tally Phase 3D complete lifecycle verification

29 November 2026 · Disposable PostgreSQL and mocked Tally transports

## 1. Executive summary

Phase 3D and overall Phase 3 receive a **CONDITIONAL PASS** for synthetic development. The disposable rehearsal exercised the complete existing lifecycle and hardened transition authority, connector enrollment, stable master matching and historical access. Phase 4 is ready for separately authorized synthetic development. Actual historical migration, production company switching and outbound Tally writes remain **NO-GO**.

## 2. Ponytail availability and reuse assessment

The installed Ponytail skill was available and used. Graphify located the dependency paths before source inspection. The changes reuse the signed grants, existing audit table, connection selector, sync publication, role isolation pattern and previous phase test fixtures. The new PostgreSQL trigger addresses an authorization gap. No model, package, endpoint, synchronization framework or report queue was added.

## 3. Independent source review

| Classification | Findings |
| --- | --- |
| Implemented and verified | One eligible connection, immutable retirement, exact verified dataset resolution, same-company customer continuity, archived scope, explicit standalone activation and monotonic revisions |
| Implemented with earlier coverage gaps | Enrolled credential exchange contention, multiple generations of accounting data, exact disconnected behavior, role-level continuity, and full preservation evidence |
| Confirmed defects | 0044 tested relationship validity alone. Brand keys could work before operational enrollment. Managed UUID spellings could diverge during refresh. Retired job review depended on the dataset staying archived. Completed preparation replay depended on the original closed revision. |
| Deferred dependencies | Standalone retirement and standalone-to-Tally transition, full dispatch mapping, historical accounting reconciliation and durable connector drain |
| Production prerequisites | Reviewed SQL privileges and writer fencing, live read-only identity and master continuity, approved drain evidence, and installed fleet compatibility |

Previous reports guided the review. The audit followed the repository's actual ORM, PostgreSQL triggers, endpoint selectors, worker scopes and connector retry and claim handling. [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Phase 3A](PHASE_3A_CONNECTION_LIFECYCLE_READINESS_REPORT.md) · [Phase 3B](PHASE_3B_DISCONNECTION_AND_PREPARATION_REPORT.md) · [Phase 3C](PHASE_3C_ACTIVATION_AND_RESTORATION_REPORT.md)

## 4. Complete company lifecycle rehearsal

A remained the same dataset through retirement, B preparation and activation, B retirement, and two restorations of A. The registered token was rotated through the existing one-time exchange. The standalone scenario activated an expressly approved standalone destination and exercised ordinary customer creation. The connectivity fixture uses a failed sync and expired API key and confirms the active dataset, technical row and revision remain stable. [Recorded synthetic rehearsal](examples/PHASE_3D_FULL_LIFECYCLE_VERIFICATION.json)

## 5. Customer continuity trigger audit

0044 checks the exact Brand, dataset, verified GUID and closed workspace. It requires a retired source, enabled fresh destination, current scoped retained XML observation, live matching preparation credential, exact nonzero ledger UUID and the fresh ledger's reverse link. The permitted update fields are restricted. This is relational validity. An ordinary writer able to assemble valid rows still needed an authorization check.

0045 requires an authenticated rehearsal database role and an append-only permit for the exact customer, old and new ledgers, destination, revision and restoration purpose. PostgreSQL stamps the permit with the transaction ID and backend PID. The signed service inserts it only after reauthorizing the restoration and validating the ledger plan. Other lifecycle audit actions also require an authorized writer. Existing 0044 and Phase 1 checks still execute.

The protected rows are schema-qualified. The guard uses `session_user` and takes no authorization from caller-controlled settings. Independent disposable logins exercise denial for the ordinary role and rejection of a stale permit. The delegated test role is trusted to author exact permits. Ordinary roles must never receive that delegation. Full production privilege and writer fencing remain unverified.

## 6. Customer publication and ledger continuity

A managed sync resolves parseable ledger and group UUID spellings to the existing current row and rejects ambiguous normalized identities. After restoration, customer-bearing input requires stable ledger and group UUIDs. The fixture refreshes uppercase and brace-wrapped GUIDs, retains the current ledger and customer IDs, and rejects a name-only replacement. Historical reverse links stay in place. Current publish and group assignment still use the existing connection-scoped customer forward link and group ancestry. Legacy account mapping outside the restoration path retains its existing rules.

## 7. Accounting scope verification

Current outstanding and agent balances use the operational connection and latest complete snapshot for its workspace revision. A missing current snapshot is explicit in the summary and remains stale. No retired balance is substituted. The fixture uses the same voucher identity on retired and current connections and exposes only the current row. Bill lines, groups, config, mappings, jobs and sync state use their existing scoped selectors. A retired job remains available through an authorized exact internal evidence read after its dataset is restored.

## 8. Historical invoice protection

The end-to-end test retains the original approved and item snapshot hashes, invoice identity and historical job references. A managed frozen invoice cannot enqueue against the fresh connection. Ordinary retry, reconciliation and claims stay scoped to current connection and workspace. Outstanding historical uncertainty remains an explicit reconciliation dependency. New invoices use the ordinary order and accounting scope.

## 9. Credential lifecycle verification

Before enrollment, current commercial data remains in the activated Tally dataset. Brand keys cannot claim or operate connector runs until the exact managed connection has a current registered credential. The invalidated preparation token fails authentication. The test races two exchanges for one registration key, verifies exactly one success, rejects a mismatched company, and reissues a fresh key after simulated response loss. Identity and dataset remain stable. Activation replay and audit return no plaintext credential. The original retired token remains revoked.

## 10. Lifecycle authorization and audit

Retirement, preparation, activation, restoration, pause cancellation and recovery retain their scoped signed grants and current administrator checks. Tests cover stale revision, cross-purpose grants, expiry, admin membership loss, conflicting observations, and changed master evidence. Completed preparation can return its existing outcome after later activation. An enrollment replay never remints the token. Append-only audit checks and retained historical foreign keys stay enforced.

## 11. Switching readiness completeness

Verified blockers include nonempty drafts, pending and editing orders, partial packing, packed dispatches, split remainders, required invoice review, unresolved invoice and ledger work, pending represented Optional vouchers, running masters, queued or claimed requests, conflicting identity and ownership. Completed orders and balances alone do not block. Empty drafts are retained with original provenance. An absent report or expired lease cannot prove absence of an external Tally side effect. Completeness for unrepresented voucher outcomes and live reconciliation remains deferred.

## 12. Connector and scheduler drain limitations

The Windows report paths use bounded in-process HTTP retry. Source inspection found no proven durable accounting-report outbox or deterministic worker drain acknowledgment. A later release must persist a report before network submission, replay idempotently with the connection, workspace generation and attempt, recover it after restart, and distinguish verified completion from unknown Tally outcome. Scheduler and worker pause acknowledgments must be linked to retirement readiness. Late and unknown outcomes require a scoped reconciliation route. Mocked evidence cannot satisfy these production criteria. [Connector client](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs) · [Initial migration runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md)

## 13. PostgreSQL concurrency results

Independent sessions exercise order, claim, report and registration behavior with the Phase 3B pause and retirement. Phase 3D races identity and staged ledger changes against activation, replays identical restoration, races competing activation and tests a customer pointer writer waiting behind restoration. Existing tests exercise another tenant continuing its own work. The role audit uses separate database logins, not `SET ROLE` as a substitute for an authenticated identity. These checks do not establish general tenant-level SQL fencing.

## 14. Failure rollback and recovery

Existing synthetic fault injection exercises retirement, revocation and archival, then binding, group restoration, ledger reconciliation, credential invalidation, final validation and audit. Pre-commit failure preserves the closed or prior active state, original identity and ledger links, retained stock and snapshots, and preparation access as applicable. Forward recovery is separately authorized and pauses the committed generation without replaying integration jobs or reverting the dataset. The recovery fixture retains a newer draft and its revision.

## 15. Workspace and client compatibility

The recorded revisions are 1 active A, 2 retired A and prepared B, 3 active B, 4 retired B, 5 restored A, 6 retired again and 7 restored again. Preparation, replay and recovery pause do not increment the revision. Existing backend, Flutter, browser and connector checks exercise stale workspace requests, offline draft retention, old tickets and claims, notifications and permanent inventory cache retention. Installed-client rollout parity remains a production requirement.

## 16. Historical and permanent-data preservation

The end-to-end fixture compares customer, order, split and invoice identities, the original ledger, voucher, job and group links, approved and item snapshot hashes, item identity and price, category, variant, QR and image reference, physical quantity, user, agent and permanent item assignment. The revised pointer and new group association are the intended operational changes. No stock is returned merely because an order's dataset became archived.

## 17. Migration and rollback verification

0042 added sticky technical retirement, 0043 introduced preparation-only credentials and unretired identifier uniqueness, and 0044 added relationship validation. 0045 adds an independent PostgreSQL authorization guard and no data backfill, schema model or privilege grant. The disposable runner alone provisions the rehearsal roles. The migration rehearsal verifies pre-Phase-3 credentials, roots, stock and frozen invoices against forward and reverse SQL, and retains ambiguous legacy rows. Reversing 0043 after two generations retain the same external identifier violates the previous unconditional uniqueness rule. The regression checks that the reversal is refused and both rows remain preserved.

## 18. Confirmed defects and targeted fixes

- A role and transaction-scoped authorization check now stands alongside 0044's exact relationship checks.
- The existing connector entry points require a registered operational token for key-based connector work on managed workspaces.
- Current UUID normalization prevents a fresh sync from recreating a restored customer or reclassifying its group by alternate spelling.
- Historical job evidence is scoped by retired connection even when the underlying dataset becomes active again.
- Completed preparation replay resolves its retained audit before evaluating whether the old workspace is still closed. Outstanding summary distinguishes missing current snapshots from completed snapshots with zero balances.

## 19. Files modified

- [Authorization migration](../../backend/apps/tally/migrations/0045_lifecycle_authority.py), [activation permit](../../backend/apps/tally/activation.py), and [lifecycle authorization and evidence](../../backend/apps/tally/company_lifecycle.py)
- [Connector and outstanding views](../../backend/apps/tally/views.py) and [master and snapshot services](../../backend/apps/tally/services.py)
- [Verification tests](../../backend/apps/tally/test_lifecycle_verification.py), [shared lifecycle fixtures](../../backend/apps/tally/test_activation.py), and [historical fixture isolation allowlist](../../backend/apps/business/test_synthetic_attribution.py)
- This report, [lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md), [verification JSON](examples/PHASE_3D_FULL_LIFECYCLE_VERIFICATION.json) and generated Graphify artifacts

## 20. Exact test commands and results

Each PostgreSQL command used an isolated loopback PostgreSQL 18 database. The scratch cluster alone held the NOLOGIN group `stockflow_lifecycle_rehearsal` and independent `phase3d_ordinary_app` and `phase3d_lifecycle_executor` logins. Only the executor was explicitly granted the group. The disposable setup verified the PostgreSQL data directory before provisioning roles. The Django runner used its scratch-cluster administrator. Backend commands ran from `backend`.

```powershell
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/release/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/release-focus/test.ps1" -Postgres apps.tally.test_lifecycle_verification apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_commercial_relationships apps.tally.test_finalize_postgres --verbosity 2
& "$runner/focus/test.ps1" -Postgres apps.tally.test_lifecycle_verification.LifecycleVerificationTests.test_valid_relationship_requires_authorized_session_and_transaction_even_in_raw_sql --verbosity 2
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
foreach ($m in '0042','0043','0044','0045') {
    & "$runner/sqlmigrate.ps1" -Postgres tally $m
    & "$runner/sqlmigrate.ps1" -Postgres tally $m --backwards
}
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
| Focused PostgreSQL lifecycle and authorization | 66 passed |
| Broad PostgreSQL | 819 passed, 26 opt-in cases skipped out of 845 |
| Broad SQLite | 746 passed, 99 skipped out of 845 |
| Independent PostgreSQL authorization regression | Passed |
| Opt-in initial cutover and historical acceptance | 15 and 43 passed, respectively |
| Windows connector | 213 passed, one live test skipped |
| Flutter and browser realtime | 82 and seven passed, respectively |
| Windows desktop build and TypeScript | Passed |
| Migration and repository checks | Forward and reverse SQL inspected, no model drift, Graphify refreshed, `git diff --check` passed |

Early reruns identified test fixture and assertion errors in the new coverage. The price fixture now compares persistent decimal values. The role fixture supplies existing row-lock privileges, respects the unique connection/customer pair, and expects the actual Phase 1 rejection for the foreign dataset. The first parallel run also reported a Django traceback serialization error while forwarding the fixture assertion. The final PostgreSQL run passed without weakening a database guard. Suites overlap and their counts are independent. Live Tally, production and client suites outside the listed commands were excluded.

## 21. Remaining production blockers

Production requires separately approved live read-only identity and stable master validation, a durable connector outbox and proven scheduler and worker drain, a staffed historical reconciliation path, reviewed role and writer boundaries, and installed-client compatibility. Phase 0 Sales, Optional Sales and customer ledger write holds remain unchanged. No lifecycle operation invokes an outbound Tally transport, receipt, payment, purchase, journal, voucher deletion, regularization or historical resubmission.

## 22. Phase 4 prerequisites

| Scope | Phase 3 outcome and Phase 4 dependency |
| --- | --- |
| Untouched standalone | Retains legacy workflows and Brand-owned inventory. Managed entry still requires the separately approved Phase 2 path where attribution applies. |
| Managed standalone | Explicit activation and ordinary customer/order scope work. Standalone retirement and subsequent standalone-to-Tally transition need their own decision and validation. |
| Managed Tally | One authorized connection, current operational projection, and scoped customer, order and accounting reads. Integration-dependent workflow and dispatch rules still need Phase 4 and Phase 6 review. |
| Temporarily disconnected Tally | Retains ACTIVE dataset and customer/order scope. Connector work depends on valid current enrollment. Missing balances remain explicit until a current snapshot exists. |
| Closed managed workspace | Archived customer, order, invoice and accounting routes remain fenced. Permanent inventory and agents remain available. |
| Invoices, packing and analytics | Existing workspace and role gates continue. No policy change to restored order visibility. Preserve current connection and revision in later dispatch, invoice creation, analytics and outstanding work. |

## 23. Phase 3 acceptance checklist

- Complete lifecycle, repeat restoration and explicit standalone activation checked on disposable PostgreSQL.
- Customer continuity separates authorization from relational validity. Retired rows and historical references stay intact.
- Enrollment, replay, current accounting visibility, readiness blockers and failure recovery checked.
- Original warehouse, user, agent, invoice and commercial identities retained in the fixture.
- Production blockers and open historical order visibility decision documented.
- Phase 0 write holds remain active. No production environment or actual business records were used.
- Phase 3D and overall Phase 3 are a **CONDITIONAL PASS** for synthetic development. Phase 4 requires separate authorization. Production readiness depends on the blockers in Section 21.

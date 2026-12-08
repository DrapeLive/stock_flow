# StockFlow–Tally Phase 3B disconnection and preparation

29 November 2026 · Disposable PostgreSQL and synthetic fixtures

## 1. Executive summary

Phase 3B is a **CONDITIONAL PASS** for isolated synthetic development. It implements explicitly authorized retirement of a managed source, connection-specific revocation, an atomic transition to a closed workspace, and verified destination preparation. The Phase 0 outbound hold remains active. Actual historical migration and production company switching remain **NO-GO**.

## 2. Ponytail reuse assessment

No installed Ponytail skill was found in the configured skills, plugin caches or checked user skill directories. The implementation applies its smallest-complete-change methodology manually. Phase 3A already supplied technical retirement metadata, operational selection, readiness and a GUID resolver. The missing pieces were authorization, a controlled pause and commit, source-scoped audit, and restricted preparation enrollment. Existing models store the pause, retirement marker, credential, dataset and audit. The schema changes are one credential-scope flag, a uniqueness adjustment for retained connections, and protection for lifecycle audit rows. There is no second readiness engine, observation protocol, maintenance mechanism, queue, public mutation API or customer publication architecture.

## 3. Existing code reused

The service uses the commercial Brand and dataset lock order, Phase 3A readiness and destination resolution, Phase 1E identity evidence and workspace fencing, the Phase 1B binding service, dataset preparation helpers and the existing management audit. Phase 2 still governs initial legacy attribution. The reviewed contracts are documented in the earlier phase reports and the read-only identity plan. [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Initial migration runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md) · [Phase 3A](PHASE_3A_CONNECTION_LIFECYCLE_READINESS_REPORT.md) · [Identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 4. New code and migrations

| Area | Source |
| --- | --- |
| Internal lifecycle, locking, audit and evidence reads | [company_lifecycle.py](../../backend/apps/tally/company_lifecycle.py) |
| Existing readiness, proof and identity API | [switching_readiness.py](../../backend/apps/tally/switching_readiness.py), [company_observations.py](../../backend/apps/tally/company_observations.py), [observation_views.py](../../backend/apps/tally/observation_views.py) |
| Operational and registration guards | [operating_scope.py](../../backend/apps/tally/operating_scope.py), [authentication.py](../../backend/apps/tally/authentication.py), [views.py](../../backend/apps/tally/views.py), [create_tally_agent.py](../../backend/apps/tally/management/commands/create_tally_agent.py) |
| Schema | [models.py](../../backend/apps/tally/models.py), [tally.0043_lifecycle_preparation](../../backend/apps/tally/migrations/0043_lifecycle_preparation.py) |
| Verification and design | [Lifecycle tests](../../backend/apps/tally/test_company_lifecycle.py), [disposable harness allowlist](../../backend/apps/business/test_synthetic_attribution.py), [lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md), generated Graphify files |

Migration 0043 adds the default-false, noneditable preparation credential flag. It preserves unretired uniqueness for exact Brand and external identifier pairs and permits a new connection using the canonical GUID of a retired row. It adds a PostgreSQL trigger that makes lifecycle audit actions append-only. The migration moves no history and does not retire, archive or revoke anything. A later downgrade to unconditional uniqueness requires reviewing duplicates retained by the new lifecycle. There is no automatic destructive downgrade procedure.

## 5. Lifecycle authorization

Internal calls require PostgreSQL, an explicit synthetic-only setting, and an active administrator of the exact Brand. A timestamp-signed grant binds the actor, operation UUID, purpose, scope, source connection and dataset, expected revision, fresh challenge, readiness fingerprint and mocked drain reference. The preparation grant also binds the committed retirement, closed revision, destination mode, selector and expected GUID where applicable. Grants expire after ten minutes. Execution reacquires locks and reauthorizes the actor. An expired grant can release only its own uncommitted pause through explicit cancellation. There is no new HTTP lifecycle mutation route.

## 6. Maintenance and drain contract

The Brand-level pause is installed only after the recorded operational, identity and historical checks pass. While a claim, master run, unresolved invoice or ledger job remains, its existing scoped report and reconciliation path stays available before pause. Scope, claim attempt and lease validation continue to apply. Once paused, normal customer, order, packing, dispatch, invoice, configuration, connector claim and publication mutations reject new work through the commercial guard. The pause does not advance revision, change mode or block unrelated Brand operations. Read-only inventory and ordinary permanent permissions continue.

The safety choice is to defer pause when recorded work is outstanding. A delayed replay during pause receives the existing maintenance denial. Phase 3B supplies no cross-pause reporting exemption and makes no job-state corrections to permit retirement. A production fence and durable queue-drain proof are still required.

## 7. Readiness revalidation

Retirement reuses the Phase 3A checks inside its own READ COMMITTED transaction. Locks are acquired on the Brand, administrator, datasets and exact source connection and connector. The workspace must be managed TALLY with the authorized ACTIVE dataset, connection, revision and pause operation. Identity proof is recent, matches the current credential fingerprint and scoped workspace, and has no superseding mismatch. The assessment ignores only that operation's own pause finding and compares the original readiness fingerprint. Operational, identity and historical ownership blockers are independently evaluated. Production-only findings remain in the audit and the synthetic drain reference cannot authorize a production transition.

## 8. Connection retirement

Retirement sets `retired_at` and disables the same technical row. The Phase 3A sticky retirement and eligibility guards remain effective. Masters, groups, mappings, balances, vouchers, audit, jobs and job attempts remain on the original connection. The transaction performs no business-data deletion or reparenting.

## 9. Credential revocation

The retired connector's registration secret and operational token are cleared and its registration is marked inactive and revoked. Its identifier, record, challenge evidence and history survive. Brand API keys are retained and must pass the operational selector, which excludes retired and preparation-only connections. A stale registration exchange cannot reactivate the old connection. Unconsumed challenges are retained and cannot be used with revoked credentials or an old revision.

## 10. Historical reconciliation

An internal Brand administrator can inspect one invoice or ledger job for an exact archived dataset and retired connection, with a reason. The service appends an access audit and returns bounded metadata such as status, reference, attempt count and revision. It supplies no raw XML, job snapshot, financial amounts, connector credential, customer publication or write capability. Live readback and resolution of uncertain historical outcomes require separately reviewed authorization and implementation.

## 11. Source dataset archival

One transaction records retirement, credential revocation, source archival, revision advancement and the audit, then clears the completed pause. With no ACTIVE dataset the Brand stays durably managed and closed. Ordinary archived commercial reads and writes fail closed. Permanent Brand-owned inventory and agent data remain available under existing permissions.

## 12. Workspace revision behavior

The pause and its cancellation leave revision unchanged. The existing PostgreSQL ACTIVE dataset trigger advances revision exactly once as the source becomes ARCHIVED. The service verifies the resulting value and does not call an additional increment helper. Preparation does not advance revision. Old tickets, draft requests, connector mutations and notifications are fenced by the existing revision contract.

## 13. Destination preparation

An approved Tally proposal can provision a fresh nonoperational technical row and a registered preparation-only credential. Its token is returned once and kept out of the audit. The token can use the existing company observation and workspace metadata endpoints. It cannot claim, publish or enter ordinary registration. The authorized expected GUID prompts the existing observation challenge, which requires trusted matching evidence before the dataset helper runs. A new company gets its own PREPARING dataset and verified connection binding. An existing PREPARING dataset is reused. A standalone proposal can prepare an empty standalone dataset in the closed scope. Synthetic ledger groups, ledgers, stock masters, voucher types and GST fixtures demonstrated that staged data stays outside ordinary routes.

## 14. Same-company restoration prerequisites

The same verified Brand/GUID resolves the original ARCHIVED dataset even after a rename and creation of a different technical connection. The old row and its credential evidence remain retired. The new technical row remains unbound for an archived destination during Phase 3B. A later authorized restoration must reconcile technical master identifiers and revalidate accounting configuration, customer/ledger relationships, group assignments, category and stock mappings, GST and voucher settings. History stays on its original connection and customer IDs are reserved. This phase does not decide how historical orders appear after restoration.

## 15. Customer and accounting preservation

The synthetic test retains the customer, order and invoice IDs, the approved invoice digest, original ledger and voucher links, the imported balance and historical job. It also preserves physical stock, QR code, Agent and permanent item assignment. An empty old draft remains stored and fenced by its revision. Different companies and matching names do not cause customer merges or transfers.

## 16. Audit and idempotency

The management audit binds actor, operation, source scope, evidence, reason, revision and credential disposition. Preparation entries link the committed retirement and proposed destination and record proof and outcome. Audits are appended against the retained source, so preparatory evidence does not appear as preexisting accounting history on a fresh unbound connection. A repeated committed call with the same valid grant returns its prior result. Concurrent access serializes on the Brand lock. A preparation retry can reuse an enrolled connection without issuing another token. Cancellation burns that retirement grant.

## 17. Failure and rollback evidence

Fault injection covers a failure after the retirement marker, after credential changes, after source archival and during audit insertion. The source, its credential, dataset, revision and absence of an outcome all roll back. The separately committed pause remains for explicit retry or cancellation. After success the model supports forward recovery only. Phase 3B provides no automatic restoration or reversal.

## 18. PostgreSQL concurrency results

Independent sessions exercise order creation waiting on pause, invoice claim, master request and registration exchange waiting on retirement, two retirement calls, and competing enrollment and preparation for one GUID. Reports for an outstanding attempt use the existing pre-pause path, with tests for stale and current attempt headers. The retirement tests verify another tenant can keep writing, stale readiness rejects, and a direct SQL attempt to clear retirement fails. These results verify application serialization and selected database guards. They do not establish a production-wide tenant SQL fence.

## 19. Client compatibility

The existing connector pins workspace for operations and adds attempt headers when it reports Invoice and Ledger work. The HTTP client retries idempotent reports within a bounded in-process loop. The inspected report paths have no durable on-disk accounting report outbox or deterministic scheduler/buffer drain acknowledgment. Master synchronization uses the existing request/run lifecycle. Delayed notifications, realtime tickets and cache refresh use existing revision checks. PostgreSQL tests cover stale tickets, draft retention, closed commercial scope and retained permanent inventory. No Flutter, PWA or Windows product changes were required.

## 20. Exact test commands and results

Backend tests ran from `backend` against a fresh loopback-only PostgreSQL 18 cluster or SQLite. `$runner` denotes the disposable Phase 3B harness. The wrappers use isolated settings and disable Tally writes. The Phase 2 suites use their opt-in disposable SQL roles only.

```powershell
& "$runner/regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/focus/test.ps1" -Postgres apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_commercial_relationships apps.tally.test_finalize_postgres --verbosity 2
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/sqlmigrate.ps1" -Postgres tally 0043
& "$runner/sqlmigrate.ps1" -Postgres tally 0043 --backwards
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
| Broad PostgreSQL | 806 passed, 26 opt-in cases skipped out of 832 |
| Broad SQLite | 746 passed, 86 skipped out of 832 |
| Focused PostgreSQL, including sync finalize and concurrency | 53 passed |
| Phase 2 initial cutover and historical acceptance | 15 cutover tests passed, 43 historical tests passed |
| PostgreSQL migration SQL and drift check | Forward and reverse SQL inspected, schema drift check passed |
| Windows connector | 213 passed, one live test skipped |
| Windows desktop build | Passed, zero warnings or errors |
| Flutter | 82 passed |
| Browser realtime | Seven passed |
| TypeScript | Passed |

These suites overlap and the counts are independent. Early focused runs identified an incomplete approved-invoice fixture and incorrect HTTP 200 expectations for the existing identity endpoint. The fixtures now supply the real invoice evidence fields and assert HTTP 201. The first broad PostgreSQL run used the same command without `--parallel 4`. Its sync-finalize regression flagged a nullable join from the preparation-only selector in SQL that locks the ledger. The selector now uses `NOT EXISTS` with unchanged eligibility rules and the existing regression assertion passed on retry. Live Tally, production verification and client suites beyond the named checks were excluded.

## 21. Remaining limitations

The broker and connector do not provide complete actual drain evidence. The synthetic grant requires a witnessed fixture reference and rejects unresolved persisted work. Production needs a verified scheduler, buffer and reconciliation protocol, along with review of all writer and SQL privilege boundaries. A lost preparation token has no automatic reset path. Live readback, staged customer publication, archived-history UI and restoration remain separate work. The internal lifecycle stays unavailable unless explicitly enabled in the disposable rehearsal settings.

## 22. Phase 3C prerequisites

Obtain explicit synthetic authorization for destination activation and restoration. Reauthorize the prepared destination and current revision, require fresh verified identity and scoped operational credential enrollment, and validate customer and accounting readiness without merging or reparenting history. Define client refresh, safe publication, retired-source reconciliation and forward recovery. Production switching still requires verified live read-only identity, an operationally proven drain, reviewed database fencing and a separately authorized release.

## 23. Acceptance checklist

- Existing readiness, commercial pause, projection ownership, identity challenge and Phase 0 gates are reused.
- Grant, pause, retirement and preparation bind the actor, Brand, source, revision and purpose.
- Orders and unknown outcomes block retirement. Balances alone are informational.
- Retirement retains source history, revokes connection-specific access and archives the existing dataset atomically.
- Fresh trusted evidence is required for preparation. Same-GUID restoration planning resolves the original dataset.
- PostgreSQL verifies rollback, idempotence, application races and immutable retirement. Ordinary routes exclude staged and archived projections.
- Actual historical migration, live Tally work, destination activation and production access were outside this work.

**Phase 3C development readiness** — Ready for separately authorized synthetic work. Production authorization depends on an independently verified connector and worker drain, live read-only identity evidence, and reviewed database fencing.

# StockFlow–Tally Phase 3A connection lifecycle and switching readiness

28 November 2026 · Local synthetic implementation

## 1. Executive summary

Phase 3A is a **CONDITIONAL PASS** for isolated synthetic development. It establishes one eligible operational Tally connection per supported workspace, constrains ordinary pairing to the existing company, protects connection history and provides read-only switch assessment and destination resolution. The Phase 0 outbound write hold remains in force. Production switching and actual historical migration remain **NO-GO**.

## 2. Initial repository state

The working tree was already dirty at HEAD `363d75c`. Earlier changes were preserved. Phase 1 supplied dataset identity, operating context, relationship guards, connector XML evidence and revision fences. Phase 2 supplied historical ownership analysis and an isolated cutover rehearsal. This implementation uses those contracts and checks them against the current code. [Integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md) · [Phase 0](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md) · [Phase 0B](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md) · [Phase 1A](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md) · [Phase 1B](PHASE_1B_COMMERCIAL_RECORD_RELATIONSHIPS_REPORT.md) · [Phase 1C](PHASE_1C_DATASET_QUERY_AUTHORIZATION_REPORT.md) · [Phase 1D](PHASE_1D_ARCHITECTURE_VERIFICATION_REPORT.md) · [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md) · [Phase 2 design](PHASE_2_HISTORICAL_ATTRIBUTION_DESIGN.md) · [Phase 2A](PHASE_2A_HISTORICAL_OWNERSHIP_ANALYSIS_REPORT.md) · [Phase 2B](PHASE_2B_SECURE_ATTRIBUTION_EXECUTOR_REPORT.md) · [Phase 2C](PHASE_2C_FRESH_START_MIGRATION_REPORT.md) · [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Initial migration runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md) · [Read-only identity plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 3. Existing connection lifecycle inventory

| Entry point | Ownership and effect |
| --- | --- |
| Admin registration key, Brand API-key mapping, `create_tally_agent` | The old paths could create another enabled row from a different external identifier. They now share an exact-identity pairing service under the Brand transaction lock. |
| Registered connector key exchange | Scopes and revalidates the one-time secret, connection and registered connector. Updates token and connection display metadata. |
| Admin accounting configuration, Tally Django admin | Config PATCH uses the operational selector. Django admin provides read-only model access. General ORM and privileged SQL remain maintenance surfaces. |
| Heartbeat, sync start, finalize and fail, stale run sweeper | Technical timestamps, health and workload state can change. These entry points do not initiate a workspace transition. |
| Brand connector key issue, revoke and rotate | Acts on the Brand credential row. It does not replace the company or its connection. |
| Identity challenge, evidence, verified bind | Phase 1E issues and consumes evidence for an exact connection and connector. The Phase 1B dataset bind requires verified evidence and respects existing history. The Phase 2 synthetic executor remains restricted to its disposable harness. |
| Admin removal and management audit | The API locks and checks the connection and preserves any related history. An unused connection removal writes an audit entry carrying its prior ID. |
| Master publication, invoice approval, invoice and ledger enqueue, connector claim/report | Ordinary access uses active workspace and operational connection selection. Operational jobs retain workspace and claimant provenance. |

[Views](../../backend/apps/tally/views.py) · [Authentication](../../backend/apps/tally/authentication.py) · [Services](../../backend/apps/tally/services.py) · [Observation protocol](../../backend/apps/tally/company_observations.py) · [Binding](../../backend/apps/tally/dataset_identity.py)

## 4. Connection and dataset identity architecture

Brand, dataset, technical connection, registered connector UUID, credential revision and workspace revision serve distinct scopes. CommercialDataset reserves one verified GUID per Brand. `external_id` identifies the configured technical company and allows normalized equivalent GUID spellings. Legacy aliases require an exact match but convey no verified ownership. `verified_company_identifier` remains a legacy transport and control hint. The XML evidence and bound observed GUID are the trusted commercial identifiers. Company labels are mutable display metadata. [Dataset and identity services](../../backend/apps/business/datasets.py)

## 5. Technical lifecycle design

`is_enabled` and the existing legacy `DISABLED` status control technical eligibility. Nullable, noneditable `retired_at` is the durable retirement marker. `PENDING`, `CONNECTED`, `SYNCING` and `FAILED` describe onboarding or connector health. Ordinary commercial eligibility follows dataset scope, verified binding and the single-connection invariant. Dataset status retains its independent PREPARING, ACTIVE and ARCHIVED lifecycle. [Connection model](../../backend/apps/tally/models.py)

## 6. Allowed state transitions

| Transition | Authority, evidence and effect |
| --- | --- |
| First legacy pairing | Tenant admin or Brand API credential via the existing scoped flow, or trusted local maintenance through the CLI. Creates a row only with no current legacy selection and no retired match. Registration completion requires the exact identifier and one-time secret. |
| Same-company re-pairing | Existing eligible row, matching identifier and current registration secret or scoped key. Preserves dataset, connector history and other evidence. |
| Technical observe and bind | Existing Phase 1E registered connector challenge, current token and exact GUID. A successful challenge retains evidence. Binding follows the existing protected preparation contract. |
| Connection health changes | Authorized synchronization operations and stale-run maintenance. Failure does not select standalone or archive the dataset. |
| Retirement, archived restoration or company switch | Future approved lifecycle transaction with audited actor, revisions, evidence and disposition of outstanding work. Retirement marker is reserved by the schema. |

## 7. Single operational connection invariant

The selector yields exactly one same-Brand eligible row from the current workspace or no row. A managed active TALLY selection additionally needs a matching verified GUID, verification source and timestamp. Standalone, archived, preparing, retired and disabled connections are excluded. In PostgreSQL the managed guard serializes by Brand and checks eligibility changes, ACTIVE destination transitions and the first managed boundary. The application serializes ordinary registration for both managed and legacy Brands. [Selector](../../backend/apps/tally/operating_scope.py) · [Managed guard](../../backend/apps/tally/migrations/0042_technical_lifecycle.py)

## 8. Existing legacy connection conflicts

An inherited legacy workspace can retain multiple enabled rows. Ordinary accounting selects none and pairing rejects ambiguity. Admin connection inventory can show existing rows within its authorized workspace. Legacy customer reads remain under their pre-cutover access rules. Existing rows, credentials and evidence are retained for explicit reconciliation. The migration performs no automatic correction.

## 9. Registration and replacement safeguards

Ordinary registration, mapping and token exchange require the configured identifier within the same Brand. A matching label or foreign key cannot substitute for it. Credential rotation and same-company connector reinstallation follow current pairing boundaries. Revoked registration requires an explicitly approved replacement path. Connecting a different company, recovering a retired identifier and changing dataset ownership require future lifecycle authority. PostgreSQL rejects changing the external identifier or Brand of an established connection with evidence or history. [Pairing service](../../backend/apps/tally/connection_lifecycle.py)

## 10. Historical connection retention

The admin DELETE endpoint checks both operational state and related records through unfiltered reverse managers. The ORM pre-delete guard also checks before the collector cascades. PostgreSQL rejects raw connection deletion with retirement, binding or retained protected history. That history includes imported masters and outstanding, vouchers, configurations and assignments, runs and requests, jobs and actions, audit, pairing and challenges. Child cascade declarations still exist. Arbitrary child-first privileged deletion or TRUNCATE requires database role restrictions and change control. No history was deleted by migration.

## 11. Credential lifecycle findings

Registered credentials are specific to one connection. Brand keys prove Brand scope and must independently pass operational selection. Under the Brand lock, commercial connector writes recheck token or key hash, revoke state and expiry where applicable. Ineligible registered connections cannot authenticate for ordinary work. Enrollment and observation are distinct, and an enabled preparing connection with a registered connector can collect authorized identity evidence. Rotation preserves historic challenge provenance, and invalidates unconsumed challenges tied to a previous token. Phase 3B needs an explicit controlled retirement revocation and historical reconciliation contract.

## 12. Switching readiness service

`switching_readiness(actor_id=..., brand_id=...)` requires an active administrator belonging to that Brand. It uses the Phase 2 read-only snapshot and blocker rules, then scopes operational findings to the current workspace. It returns machine codes and model/ID references in operational, identity, historical, production and informational groups. `eligible` denotes local operational and identity readiness. Historical ownership and production prerequisites are still reported for independent evaluation. [Service](../../backend/apps/tally/switching_readiness.py)

## 13. Order blocker matrix

| Source | Finding |
| --- | --- |
| DRAFT with quantities, a reserved line or a reservation snapshot | `DRAFT_ORDER` |
| Empty DRAFT | `EMPTY_DRAFT_RETAINED`, informational |
| PENDING, EDITING, PACKED | `PENDING_ORDER`, `ORDER_EDIT_IN_PROGRESS`, `PACKED_UNDISPATCHED_ORDER`, respectively |
| Open order line partly packed | `PARTIALLY_PACKED_ORDER` |
| Dispatched parent with an open split remainder | `PARTIALLY_DISPATCHED_ORDER`, alongside the remainder's applicable blockers |
| DISPATCHED without an unresolved remainder | The order state is complete. Invoice and accounting checks still apply. |
| Historical partial-dispatch log | `PARTIAL_DISPATCH_HISTORY`, informational |

The order model has no cancellation status. Readiness preserves order and reservation rows and stock quantities.

## 14. Invoice blocker matrix

| Source | Finding |
| --- | --- |
| Tally-relevant invoice awaiting review, correction or rejection resolution | `UNAPPROVED_INVOICE` |
| Standalone invoice with no Tally approval workflow | `STANDALONE_INVOICE_WITHOUT_TALLY_APPROVAL`, informational |
| Queued, claimed, failed, mapping-required, review or otherwise unresolved invoice job | `UNRESOLVED_INVOICE_JOB` |
| Review, required reconciliation, outcome unknown, or nominally synced with unknown voucher state | `UNKNOWN_VOUCHER_OUTCOME` |
| Optional pending job/voucher state or imported noncancelled Optional voucher | `OPTIONAL_VOUCHER_REVIEW` |
| Verified terminal and validation-only jobs | No job-state blocker unless contradictory evidence remains. |

Full Optional regularization and live Tally readback verification require separate later work.

## 15. Customer and accounting blocker matrix

| Source | Finding |
| --- | --- |
| Tally customer in REVIEW | `CUSTOMER_SYNC_REVIEW_REQUIRED` |
| Ledger creation job awaiting approval, mapped review, claim, retry, reconciliation or failure resolution | `UNRESOLVED_LEDGER_JOB` |
| Successfully verified or validation-only ledger job | No job-state blocker. |
| Active publication or master run | `ACTIVE_MASTER_SYNC` while the run is `RUNNING`. |
| Conflicting historical ownership or accounting relationships | Historical blocker group. Explicit review remains necessary where attribution is required. |

Duplicate and unknown ledger outcomes already represented by review, reconciliation or unresolved job states remain blockers. Phase 3A does not introduce a new duplicate detector for latent discrepancies.

## 16. Connector and background-work blockers

`OPEN_MASTER_SYNC_REQUEST` covers queued and claimed requests. Running master sync, held or claimed jobs, and unknown reports remain visible until conclusively resolved. Claim expiry alone supplies no success evidence. Notifications and stale-run maintenance do not constitute financial completion. A future lifecycle must fence new claims, drain connector buffers and schedulers, and explicitly reconcile late or uncertain reports. Phase 1E provenance rejects stale work from prior workspace revisions. Identity evidence remains separate from publish authorization. [Historical blocker policy](../../backend/apps/business/historical_ownership.py)

## 17. Outstanding balance policy

`OUTSTANDING_BALANCE_RECORD` is informational. A legitimate unpaid balance does not make switching ineligible. The service exposes references and does not return amounts or modify the financial records. Archived balance history stays with its company.

## 18. Readiness staleness and locking requirements

The result includes workspace Brand and dataset IDs, revision, mode, operational connection and lifecycle classification, verification timestamps and a canonical fingerprint. The hash includes the ownership snapshot, scoped connection eligibility state, observation changes and current claim metadata. New work, claim renewal, new identity evidence or a workspace revision change can invalidate a previous result. A later lifecycle transaction must acquire the agreed Brand, dataset, connection, credential and work locks and recheck authorization and readiness under its own fence. PostgreSQL guarded writes require READ COMMITTED. The standalone REPEATABLE READ, READ ONLY assessment is advisory and never serves as an authorization token.

## 19. Same-company restoration resolution

`resolve_switch_destination(actor_id=..., brand_id=..., challenge_id=...)` verifies scope, consumed evidence, nonzero current expected GUID at evidence time, XML source and time window. A conflicting newer observation invalidates an earlier proof for resolution. It returns `ACTIVE`, `ARCHIVED`, `PREPARING`, `NO_DATASET`, `CONFLICTING_IDENTITY_EVIDENCE` or `MISSING_TRUSTED_EVIDENCE`. For a known GUID, it returns the original dataset ID and requires activation revalidation. Retained groups, assignments and category mappings remain associated with their original technical connection.

## 20. Admin readiness API contract

Phase 3A keeps the service internal. A later read-only endpoint should derive Brand from the authenticated tenant admin, require explicit authorization for destination evidence, and return workspace metadata, reason codes, counts and scoped record references. Use pagination or bounded summaries if the tenant can have many blockers. Exclude raw XML, token or key material, reconciliation payloads and financial amounts. Ordinary agents, connectors and foreign tenants are outside this contract.

## 21. Files modified

| Area | Files |
| --- | --- |
| Connection and readiness | `backend/apps/tally/{models,connection_lifecycle,operating_scope,switching_readiness,authentication,company_observations,dataset_identity,views,services}.py` |
| Command and migration | `backend/apps/tally/management/commands/create_tally_agent.py`, `backend/apps/tally/migrations/0042_technical_lifecycle.py` |
| Shared policy and dispatch | `backend/apps/business/historical_ownership.py`, `backend/apps/orders/views.py` |
| Regression and test fixtures | `backend/apps/tally/{test_switching_readiness,test_approval,test_customer_workflow,test_phase0_security,tests}.py`, `backend/apps/business/{test_dataset_migration,test_commercial_relationships,test_initial_cutover,test_synthetic_attribution}.py` |
| Documentation and graph | This report, [company lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md) and the generated Graphify artifacts |

## 22. New migrations

`tally.0042_technical_lifecycle` depends on Tally 0041 and Business 0009. It adds a nullable timestamp, a retired-implies-disabled check and PostgreSQL-only trigger functions. Its reverse removes only the Phase 3A schema additions. Both directions were inspected on disposable PostgreSQL. SQLite uses the model check and application-level scope and provisioning guards. The migration has no data backfill or transition operations.

## 23. PostgreSQL constraint and concurrency results

The lifecycle tests race separate PostgreSQL sessions. Two competing first registrations must produce one creation and one rejection. Two eligible same-dataset enable attempts must commit only one change. Tests also cover sticky retirement, temporary `FAILED` health and the schema reversal and replay over ambiguous legacy history. The Phase 1 relationship test uses a direct SQL delete to check the database guard, independently of the ORM.

## 24. Exact regression commands and results

Verification used Windows and a disposable PostgreSQL 18 cluster bound to loopback. The test wrapper selected isolated settings and disabled Tally writes. Backend commands ran from `backend`. `$runner` denotes the disposable harness directory. The broad and focused PostgreSQL commands used separate scratch databases.

```powershell
& "$runner/release-check/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/verified-focus/test.ps1" -Postgres apps.tally.test_switching_readiness apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_commercial_relationships --verbosity 2
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/sqlmigrate.ps1" -Postgres tally 0042
& "$runner/sqlmigrate.ps1" -Postgres tally 0042 --backwards
& "$runner/makemigrations.ps1" -Postgres --check --dry-run
```

The repository code graph was refreshed with `graphify update .`.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
# From frontend
npx tsc --noEmit
npm run test:run -- tests/lib/syncClient.test.ts
# From mobile
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
```

The Phase 2D baseline was PostgreSQL 788 passed with 26 skips, SQLite 740 passed with 74 skips, cutover 15 passed and historical 43 passed. The focused and acceptance suites overlap the broad suites. Counts are reported independently.

| Backend suite | Result |
| --- | --- |
| Broad PostgreSQL regression | 797 passed, 26 opt-in cases skipped out of 823 |
| Broad SQLite regression | 746 passed, 77 skipped out of 823 |
| Focused PostgreSQL lifecycle, operating scope, identity and relationship guards | 33 passed, including two concurrent lifecycle tests and a migration replay |
| Opt-in initial cutover acceptance | 15 passed, including 12 opt-in cases |
| Opt-in historical and migration acceptance | 43 passed, including 14 opt-in cases |
| PostgreSQL migration SQL | Forward and reverse SQL inspected. Model drift check passed. |

Provisioning tests that previously expected a new company to replace an existing one now assert that the original rows are retained. Two cross-connection fixtures keep the second row ineligible while continuing to exercise cross-connection rejection. The standalone security test uses a fresh Brand with no accounting connection.

Windows connector passed 213 with one live test skipped. Desktop build passed with zero warnings and errors. Flutter passed 82. Browser realtime passed seven. TypeScript passed. Live Tally, production, and broader client suites outside the named regression commands were outside the verification scope.

## 25. Remaining risks and blockers

Ambiguous legacy tenants require explicit reconciliation. Brand-locked application code and the database guard support the managed invariant. Privileged operators still need appropriate roles and protection against child-first deletion. Readiness scans the tenant's history through the Phase 2 analyzer. Large tenant latency should be measured before exposing an endpoint. Verification of a live XML identity, coordinated client rollout, drain and historical reconciliation remains pending. Optional voucher completeness is limited to represented evidence.

## 26. Phase 3B prerequisites

Separate authorization is required. Build the tenant pause and drain contract, define authorized historical reconciliation, design restoration access and preparation without publication, and verify all writers and buffers at the commit boundary. Revalidate identity and accounting configuration before activation. Retain the Phase 0 write holds and conservative forward-recovery process. [Proposed full lifecycle](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md)

## 27. Phase 3A acceptance checklist

- Technical and commercial lifecycle are separately modeled. Temporary disconnection keeps workspace identity.
- Ordinary replacement and ambiguous operational selection are blocked. Historical IDs, records and connector evidence are retained.
- Readiness is tenant-authorized and read-only. Unfinished orders and unresolved accounting work block. Balances are informational.
- Verified same-company evidence resolves the reserved dataset. A different GUID does not reuse that dataset.
- Warehouse and agent ownership remain permanent Brand data. The migration performs no business data writes.
- Phase 0 holds remain effective. All actual migrations, Tally operations, production access and company transitions were outside the work.
- PostgreSQL concurrency and broader regression results are recorded in sections 23 and 24.

**Phase 3B development readiness** — Ready for separately authorized synthetic design and implementation. Legacy conflict reconciliation, live identity verification, and the drain and reconciliation contract remain production prerequisites.

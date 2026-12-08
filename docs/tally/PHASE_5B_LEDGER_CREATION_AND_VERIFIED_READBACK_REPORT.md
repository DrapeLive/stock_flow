# StockFlow–Tally Phase 5B ledger creation and verified readback

29 November 2026 · Synthetic fixtures, disposable PostgreSQL and mocked connector transport

## 1. Executive summary

Phase 5B is a **CONDITIONAL PASS** for synthetic development. It adds CREATE-only intent and validation, immutable accounting approval, correlation from a mocked import receipt to verified ledger readback, and atomic association of the original StockFlow customer. Uncertain outcomes remain held. Phase 5C is ready for separately authorized synthetic development. Actual ledger creation remains **NO-GO**. [Proposed live plan](PHASE_5_CONTROLLED_LEDGER_TEST_COMPANY_VERIFICATION_PLAN.md)

## 2. Ponytail reuse assessment

The installed Ponytail skill and Graphify identified the existing customer transaction, job and audit models, connector claim and report flow, XML builder and parser, and master publication pipeline. The phase uses those components with an internal mock transport seam. There is no new job model, migration, endpoint family, dependency, outbox framework or general customer identity system.

The review covered [Phase 0B](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md), [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md), [Phase 3D](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md), [Phase 4B](PHASE_4B_COMPLETE_OPERATING_MODE_VERIFICATION_REPORT.md), [Phase 5 gap analysis](PHASE_5_CUSTOMER_SYNCHRONIZATION_GAP_ANALYSIS.md), [Phase 5A](PHASE_5A_CUSTOMER_CREATION_AND_LEDGER_SNAPSHOT_REPORT.md) and the [company identity plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md).

## 3. Existing execution architecture

StockFlow creates a ledger intent under the commercial transaction. An admin reviews it and the connector claims a leased, versioned job. The Windows client already submits reports with the workspace and attempt headers. The XML builder and data source own the Tally payload and parser. Production workers validate payloads under Phase 0. The internal worker rehearsal pairs a mocked exchange with a mocked backend client, and the PostgreSQL fixture exercises committing the corresponding structured evidence through the existing job and customer models.

## 4. Phase 5A defects and coverage gaps

- Existing links produced UPDATE jobs and the builder could emit overwrite. Both controls now reject alteration while retaining historical rows.
- Approval read the stored snapshot alone. Claim and approval now compare it to current material fields and its scoped parent and duplicate checks.
- Manually entered ledger text or a negative candidate search could move an unknown job forward. Both leave the job in review.
- The dormant connector path could treat a same-name ledger as evidence and accepted an import count without verifying the exact new master. Mock execution now requires operation-bound company identity and master correlation.
- Customer lists and automatic GSTIN matching could conflate new intents and unrelated imports. Managed linking now needs explicit verified identity. Legacy matching retains its pre-existing rules for customers without a local ledger intent or an offline review state.

## 5. Customer intent durability

Single-customer and bulk creation use the existing locked transaction for customer and ledger intent. Configuration unavailability leaves the local record in `REVIEW` without a fabricated job. An enqueue exception rolls back customer, job and audit. The scoped snapshot digest and existing unique job key keep concurrent enqueue idempotent. Explicit re-request returns an earlier uncertain attempt or blocks if that attempt belongs to an old generation.

## 6. CREATE-only authorization

Only an unlinked, active StockFlow-origin customer can start a CREATE intent. The request, approval, retry, claim, connector worker, XML builder and result route enforce the supported operation. UPDATE rows remain visible as history. Direct connector success remains held even for a valid claim.

## 7. Approved snapshot integrity

The snapshot pins customer, Brand, dataset, connection, workspace revision, company GUID, operation, verified parent group and accounting fields. Phase 5B keeps contact information in StockFlow. Changed material data requires explicit re-request and fresh approval. The old snapshot stays intact. The claim quarantines stale queued work and records revalidation. During a possible external attempt, accounting edits are fenced while operational edits can continue.

## 8. Claim and execution scope

Normal validation claims retain the existing operational selector, authentication, holder, attempt, lease, workspace and tenant checks. The synthetic readback association additionally requires a current registered connector, an active managed Tally workspace, an approved CREATE claim, exact scope and matching receipt. Actual execution has no authorized runtime path.

## 9. Company identity checks

The mock response contract requires a single exact GUID and company name with each operation used to verify the group, check candidates, import and read back. The request selects `SVCURRENTCOMPANY` explicitly. Multiple Company nodes, same-name GUID mismatch, missing GUID and changed selection fail closed. Live support for operation-bound proof remains unverified.

## 10. Duplicate detection

Existing current ledger names, GSTINs, competing approved or unresolved jobs, and legacy reverse associations can block CREATE. These are review signals. The mock transport refuses local-looking and GSTIN-only collisions. After the import, identity requires both the acknowledged master ID and a stable, nonzero ledger GUID. Conflicting existing forward or reverse links remain untouched.

## 11. XML construction

The existing builder emits one `Create` ledger under the explicit company, one nonempty address block, selected group, supported GST registration type, and supplied state, country, pincode, PAN and GSTIN. It XML-escapes user text and emits neither overwrite nor phone/mobile fields. Missing registered GST type and unsupported values are rejected. `PRIMARYGSTTYPE` is omitted pending separate verification of its meaning on the installed release.

## 12. Mocked import response handling

Preflight refusals occur before send. A provider rejection is unsuccessful. The mock success path requires exactly one created ledger, zero alteration, error or exception counts, no contradictory counters or line errors, and a positive acknowledged master ID. Empty, malformed, partial or contradictory responses and lost acknowledgments after possible send leave the outcome unresolved.

## 13. Verified readback

Mock readback proves exact company and group, the correlated master ID, a single nonzero ledger GUID, and the approved name, GSTIN/type, address, state, country, pincode and PAN. The PostgreSQL transaction accepts only the matching scoped evidence and records its digest. An import response on its own cannot link or mark a job verified. [Synthetic evidence](examples/PHASE_5B_SYNTHETIC_LEDGER_CREATION_READBACK.json)

## 14. Unknown outcome handling

An expired unreported claim becomes `UNKNOWN_OUTCOME`. A matching candidate and an absent candidate both leave it held. Arbitrary admin reconciliation and an additional enqueue provide no authority to create again. A repeated accepted report from the same claimant and attempt is idempotent. An expired or superseded report cannot change the job.

## 15. Atomic customer-ledger association

Brand, job, current credential, customer, group and ledger scope are validated in one transaction. The existing forward and reverse links are updated consistently and a verification audit commits with the job status. The original customer primary key, order references and operational agent remain intact. An exact receipt replay returns the committed verification and creates no second audit.

## 16. Customer status semantics

Local customers use existing `source` and `import_status`. A local `REVIEW` customer without a resolved connection remains authorized for ordering and packing where normal permissions allow. Imported `TALLY` customers under ownership review keep their restrictions. Job states distinguish waiting, validation failure, claimed, uncertain and verified work. The customer sync timestamp and forward ledger link appear together after association.

## 17. Inbound publication compatibility

Inbound publication recognizes the verified original customer under its current ledger, preserves local contact and assignments, and avoids re-creating it on equivalent ledger GUID spelling. An inbound candidate that might be a held outbound attempt is retained for review. Direct Tally customers continue through existing group resolution and snapshot publication. Same-company restoration preserves the locally assigned agent and the original customer ID while updating the authorized operational ledger link.

## 18. Connector restart and report recovery

Existing local SQLite persists settings and sync progress. Ordinary HTTP report retries are in-process. Mocked worker tests cover loss after potential write and loss of acknowledgment after verified readback. An unresolved claim remains held by the backend, and the rehearsal refuses a subsequent send. A durable outbox is a production dependency. It must persist job/connection/workspace and claim identity before send, the possible-send stage, verified result, pending report and acknowledgment. Crash recovery must replay a report without recreating an accounting master.

## 19. Lifecycle safety

Pending and unknown ledger jobs remain switching blockers. Retired and archived generations remain outside claim, ordinary publication and report scope. Old invoice snapshots and stock were preserved in the synthetic run. Existing PostgreSQL relationship and lifecycle authority guards remain in force.

## 20. Client compatibility

Flutter retains the existing ledger job list and review status. Historical UPDATE jobs have no approval or retry controls. Unknown outcomes explain the need for evidence from the original attempt and no longer offer a misleading manual match or retry action. Ordinary customer selection remains available for pending local work. No browser source changed.

## 21. Files modified

- [Customer create, bulk and edit paths](../../backend/apps/customers/views.py), [job and readback service](../../backend/apps/tally/services.py), [ledger claim and review endpoints](../../backend/apps/tally/views.py), [inbound publication](../../backend/apps/tally/customer_workflow.py) and [same-company restoration](../../backend/apps/tally/activation.py)
- [Connector payload](../../tally-agent/src/StockFlowTallyAgent.Core/Models/OutboundLedger.cs), [claim parser](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs), [worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs), [XML builder](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerXmlBuilder.cs) and [XML data source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs)
- [PostgreSQL readback rehearsal](../../backend/apps/tally/test_ledger_readback.py), [backend job regression](../../backend/apps/tally/tests.py), [mocked Windows tests](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs), [Flutter ledger screen](../../mobile/lib/features/tally/tally_ledger_sync_screen.dart) and [Flutter regression](../../mobile/test/tally_ledger_sync_test.dart)
- This report, the proposed live plan, synthetic evidence JSON and generated Graphify artifacts

## 22. Migration requirements

Phase 5B uses existing fields and audit tables with no migration, automatic enqueue of old customers or backfill. Pending snapshots from before Phase 5B require an explicit fresh request and approval when they lack the new identity scope. Unresolved attempts and previous snapshots remain available for review. Future connector recovery requires an authorized persistence change using the existing SQLite boundary.

## 23. Exact test commands and results

All database commands use isolated settings, loopback PostgreSQL 18 or memory SQLite and held outbound flags. Run backend commands from `backend`. `$runner` is the verified disposable scratch root.

```powershell
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/5b-focus/test.ps1" -Postgres apps.tally.test_ledger_readback apps.tally.tests.LedgerSyncJobTests apps.tally.tests.LedgerHierarchyClassificationTests apps.tally.test_operating_modes apps.tally.test_customer_workflow apps.tally.test_activation apps.tally.test_lifecycle_verification apps.tally.test_switching_readiness apps.business.test_phase_one_cutover --verbosity 2 --parallel 3
& "$runner/5b-new/test.ps1" -Postgres apps.tally.test_ledger_readback --verbosity 2
& "$runner/5b-release/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/5b-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/5b-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# From mobile
flutter test --no-pub test/tally_customer_administration_test.dart test/tally_imported_masters_test.dart test/tally_ledger_sync_test.dart --reporter expanded
# From frontend
npm run test:run
npx tsc --noEmit
```

| Suite | Final result |
| --- | --- |
| Focused PostgreSQL lifecycle, ledger workflow and authorization | 97 passed, including the independent PostgreSQL role rehearsal |
| PostgreSQL readback and full pending-order workflow | 6 passed |
| Broad PostgreSQL | 836 passed, 26 skipped out of 862 |
| Broad SQLite | 746 passed, 116 skipped out of 862 |
| Initial cutover and historical acceptance | 15 and 43 passed, respectively |
| Windows connector | 232 passed, one opt-in live test skipped |
| Windows desktop build, TypeScript and migration consistency | Passed |
| Flutter and browser | 6 selected Flutter tests and all 80 browser tests passed |
| Repository checks | Graphify refreshed and `git diff --check` passed |

Early runs found a missing fixture balance field and a legacy inbound publication regression where pre-existing reverse mappings were rejected under the managed identity rule. The fixture now uses the full upload contract and the publication guard retains the earlier legacy behavior. Windows Django parallel traceback serialization obscured the same early failures in one run. Regression counts overlap. Live Tally, installed-client deployment tests, frontend lint and Flutter suites outside the commands above were outside this run.

## 24. Remaining live verification requirements

Separate authorization must identify the exact disposable target, installed release, connector build, job and synthetic payload. First verify read-only operation-bound company selection, stable parent group, correlating ledger master ID and all GST/address field semantics. A later approved one-ledger CREATE requires its own approval. [Proposed protocol](PHASE_5_CONTROLLED_LEDGER_TEST_COMPANY_VERIFICATION_PLAN.md)

## 25. Remaining production blockers

Actual outbound ledger creation remains **NO-GO**. Verified provider semantics and identity, operation-bound authorization and evidence, durable send/report recovery, historical reconciliation and audited production readiness remain pending. Phase 0 and the company switching and real historical migration holds still apply.

## 26. Phase 5C prerequisites

Carry forward the distinction between local pending and imported ownership review, verified stable ledger identity and exact workspace scope. Any later synchronization feature must preserve uncertain attempts and keep outbound ALTER, invoice submission and production ledger creation held. Phase 5C requires a separate instruction.

## 27. Acceptance checklist

- Verified standalone behavior and normal order placement and packing for pending local customers.
- Rejected unsupported operations and stale approval, and retained ambiguous outcomes for review.
- Verified synthetic company and ledger identity, atomic readback and idempotent replay.
- Preserved customer/order identities, invoice snapshots and stock across publication and lifecycle fencing.
- Recorded regression evidence and the separate proposed live plan. Actual outbound execution remains held.

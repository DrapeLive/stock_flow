# StockFlow–Tally Phase 4A operating modes and standalone lifecycle

29 November 2026 · Synthetic fixtures, disposable PostgreSQL, and mocked connector evidence

## 1. Executive summary

Phase 4A is a **CONDITIONAL PASS** for synthetic development. It adds signed retirement for managed standalone workspaces and exact-ID restoration of their archived datasets. It exposes authoritative operating mode and maintenance in existing workspace metadata, removes Tally prompts from local invoices and refreshes open browser order lists on a workspace change. Phase 4B is ready for separately authorized synthetic development. Actual historical migration, production company switching and outbound Tally writes remain **NO-GO**.

## 2. Ponytail reuse assessment

The installed Ponytail skill and Graphify located the existing context, locks, workflow endpoints, readiness, audits and client consumers. The implementation uses the current dataset and Brand fields, signed lifecycle grants, archival and activation services, PostgreSQL guards, rehearsal role, sync metadata and Flutter invoice screens. It adds no model, migration, endpoint, rules engine, privilege or dependency.

Reviewed [Phase 1E](PHASE_1E_CUTOVER_SAFETY_REPORT.md), [Phase 2D](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md), [Phase 3A](PHASE_3A_CONNECTION_LIFECYCLE_READINESS_REPORT.md), [Phase 3B](PHASE_3B_DISCONNECTION_AND_PREPARATION_REPORT.md), [Phase 3C](PHASE_3C_ACTIVATION_AND_RESTORATION_REPORT.md), [Phase 3D](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md), [lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md) and [initial migration runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md), together with backend, browser, Flutter and Windows connector source.

## 3. Existing operating-mode architecture

The active dataset determines managed mode. Brand workspace markers and revision distinguish managed scope from untouched tenants. Legacy scope uses the existence of an unretired, unattributed registration to identify integrated intent. An enabled flag, connector token or heartbeat affects accounting availability and leaves that intent intact. The server supplies `operating_mode` and `commercial_maintenance` alongside dataset and revision. Clients cannot set those values. The accounting selector independently requires one eligible connection. [Operating context](../../backend/apps/business/datasets.py) · [Accounting scope](../../backend/apps/tally/operating_scope.py)

## 4. Mode and capability matrix

| Condition | Commercial scope | Accounting |
| --- | --- | --- |
| Untouched standalone | Legacy, Brand-local customers and orders | No operational connection or Tally setup requirement |
| Legacy integrated | Legacy commercial records | Exactly one eligible technical row. Ambiguity fails closed |
| Managed standalone | Active standalone dataset | No operational Tally selection |
| Managed Tally | Active Tally dataset | Current verified technical generation, subject to enrollment and operation readiness |
| Tally connector unavailable | Same dataset, revision and local authorization | Connector work requires current authorized credentials and the relevant readiness checks |
| Closed managed | No operational commercial dataset. Inventory and agents remain Brand-owned | No operational Tally selection |
| Commercial maintenance | Existing reads remain scoped. Guarded commercial writes return HTTP 409 | Connector writes remain subject to the same maintenance fence |
| Preparing or archived history | Excluded from ordinary reads and mutations | Retained evidence and history remain scoped to their authorized internal paths |

## 5. Standalone workflow verification

The legacy and managed fixtures use ordinary endpoints for agent customer creation and editing, admin agent assignment and draft creation, line edits, placement, packing, partial dispatch, completion of the remainder, customer/order reads, local invoice detail and analytics. Packing and dispatch keep existing set arithmetic and stock deductions. The invoices have no Tally mapping or sync job. Existing role permissions still control who packs and dispatches. [Workflow tests](../../backend/apps/tally/test_operating_modes.py)

## 6. Tally workflow separation

An active Tally dataset can still create local customers and orders before ledger mapping. Phase 0 continues to hold outbound jobs and writes. Existing explicit invoice review and readiness cover the mapping and accounting configuration in use today. Complete dispatch prerequisites, Optional Sales and ledger publication stay in later phases. Physical stock and selling price remain StockFlow data.

## 7. Temporary connector unavailability

The backend rehearsal covers missing operational enrollment, expired Brand keys, revoked or replaced registered tokens, failed master synchronization and simulated Tally/network interruption. The connector suite exercises mocked Windows health and transport paths. Registered agent tokens are revoked or rotated and do not have a separate time-to-live field. The workspace remains active in Tally mode, and local work follows its existing authority. Missing current balances and old snapshots give distinct results. [Authentication](../../backend/apps/tally/authentication.py) · [Connector health](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs)

## 8. Standalone retirement implementation

`RETIRE_STANDALONE` binds Brand, active admin, source dataset, current revision, reason, expiry and readiness digest. The shared pause and retirement paths recheck authority and readiness under locks. Unfinished orders, stock-reserving drafts and unresolved local or ownership work block. Empty drafts and ordinary local invoices are retained. Outstanding balances are informational. Standalone retirement is recorded without a connection, connector credential or company challenge. The database advances revision exactly once and leaves the workspace explicitly closed. [Lifecycle](../../backend/apps/tally/company_lifecycle.py)

## 9. Standalone-to-Tally transition

The fixture closes standalone revision 3 at revision 4 and prepares a Tally destination with the existing restricted credential and mocked company identity. The preparing customer population remains hidden until activation at revision 5. A Tally customer with the same display name receives its own identity and dataset. [Synthetic round trip](examples/PHASE_4A_SYNTHETIC_OPERATING_MODE_TRANSITIONS.json)

## 10. Tally-to-standalone transition

The current Tally retirement requires settled represented invoice, ledger, master and Optional voucher outcomes and trusted source evidence. The technical row remains retained and revoked. Archived financial records do not contribute to standalone totals. The closed revision advances to 6 and the exact standalone dataset returns at revision 7.

## 11. Standalone restoration findings

Explicit fresh activation prepares a new standalone dataset. Explicit restoration selects an archived Brand-owned standalone dataset by its stable ID and uses a distinct activation purpose. Authorization and commit recheck selected ownership, lifecycle state, local-only customer links, settled work and current closed revision. Archived selection leaves history untouched until activation and requires no technical connection or republishing. The review path confers no permission to guess identities from labels.

## 12. Operation-level readiness findings

| Operations | Current enforcement and dependencies |
| --- | --- |
| Customer create/edit and order create/edit | Tenant, actor, dataset, maintenance and revision guards. Local customers have no ledger requirement. Editing Tally-linked customer projections checks the operational connection. Full customer publication belongs to later ledger work |
| Packing, dispatch and invoice generation | Current order, actor, state and inventory checks. Standalone invoices need no Tally review. Full Tally dispatch requirements for customer ledger, category mapping and accounting configuration belong to Phases 5–6 |
| Ledger and invoice sync | Current accounting connection and access fences, existing readiness and Phase 0 hold. Complete ledger synchronization, Optional Sales and reconciliation depend on Phases 5–7 |
| Financial sync | Current connection, claim scope, revision and snapshot integrity. Complete financial synchronization belongs to Phase 8 |

## 13. Dashboard and accounting scope

Order/customer totals, agent analytics, customer history and dispatch history use authorized customers and orders for the current dataset. The closed dashboard excludes archived commercial values. Item and agent records remain Brand-scoped. Outstanding summary distinguishes missing snapshots from empty current snapshots and marks outdated snapshots stale. Retired projections are excluded.

## 14. Client compatibility

Flutter invoice detail and dispatched-order labels use server mode to remove Tally instructions from ordinary invoices. Existing Flutter and browser sync logic uses server workspace generations for cache boundaries and stale-request preconditions. Flutter resets commercial caches separately from inventory. Browser admin and agent order lists now clear and reload on resync and discard responses from earlier requests. Stored draft headers keep their original generation. The PWA has no Tally invoice review flow or mode override. Full lifecycle and diagnostics UI remains Phase 11. [Flutter sync](../../mobile/lib/core/sync/sync_client.dart) · [Browser sync](../../frontend/lib/sync/syncClient.ts) · [Browser order-list regression](../../frontend/tests/lib/orderWorkspace.test.tsx)

## 15. Authorization and audit

The same isolated rehearsal role and active Brand administrator are checked on every signed lifecycle operation. Pause, cancel, retire, prepare, activate and restore bind their purpose. Committed grant replay repeats the audited result without incrementing revision or returning credentials. Archival and activation audits with no accounting connection are retained as lifecycle evidence. Their absence of a ledger is no longer mistaken for unattributed commercial work. Ordinary API clients have no lifecycle transition endpoint. Existing PostgreSQL audit and relationship guards remain in effect.

## 16. PostgreSQL concurrency

Independent sessions exercise customer creation and dispatch versus a sealed readiness snapshot, order creation versus maintenance, same-grant retirement, competing standalone and Tally activations, competing restorations and actor membership revocation. An unrelated tenant completes a write while the target Brand is paused. Changed revisions and grants are rejected. Application Brand locks cover participating entry points. Production-wide SQL writer fencing still requires independent verification.

## 17. Preservation and recovery

The round trip records customer, order, split, invoice and assignment identities, invoice numbers and item/approved snapshot hashes, stock, price, variant, QR/image references, user and agent, and historical ledger, voucher and job state. Retirement and restoration never replenish dispatched stock. Injected archival/revision and audit failures roll back the lifecycle write. A post-commit verification failure can use the separate existing forward-pause grant without moving revision backward.

## 18. Files modified

- [Operating context](../../backend/apps/business/datasets.py), [historical evidence](../../backend/apps/business/historical_ownership.py), [company lifecycle](../../backend/apps/tally/company_lifecycle.py), [switching readiness](../../backend/apps/tally/switching_readiness.py) and [activation](../../backend/apps/tally/activation.py)
- [Invoice response](../../backend/apps/orders/serializers.py), [invoice review endpoint](../../backend/apps/orders/views.py), [Flutter invoice detail](../../mobile/lib/features/orders/dispatch_invoice_review_screen.dart) and [Flutter dispatch status](../../mobile/lib/features/orders/order_status_screen.dart)
- [Browser admin orders](../../frontend/components/pages/admin/order_components/OrderList.tsx), [browser agent orders](../../frontend/components/pages/agent/orderList/OrderList.tsx) and [browser workspace tests](../../frontend/tests/lib/orderWorkspace.test.tsx)
- [Operating mode tests](../../backend/apps/tally/test_operating_modes.py), [cutover rollback assertion](../../backend/apps/business/test_initial_cutover.py), [Flutter invoice test](../../mobile/test/dispatch_invoice_review_test.dart), the lifecycle design, this report, synthetic JSON and generated Graphify artifacts

## 19. Migration requirements

Phase 4A adds no migration or backfill. It relies on the existing workspace and PostgreSQL relationship, technical retirement and authority migrations through `tally.0045`. The focused regression reruns migration preservation and safe reversal cases. Lifecycle writes remain isolated to the rehearsal role.

## 20. Exact regression commands and results

The Windows runners rebuild test schemas. `$runner` identifies the disposable loopback PostgreSQL 18 cluster directory. Its separate databases use the existing isolated settings, an in-memory broker and write/import flags disabled. The role rehearsal runs only after verification of the local data directory. Run backend commands from `backend`.

```powershell
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/focus/test.ps1" -Postgres apps.tally.test_operating_modes apps.tally.test_lifecycle_verification apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_commercial_relationships apps.tally.test_finalize_postgres --verbosity 2 --parallel 4
& "$runner/broad/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# From frontend
npm run test:run -- tests/lib/syncClient.test.ts
npm run test:run
npx tsc --noEmit
# From mobile
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
```

| Suite | Final result |
| --- | --- |
| Focused PostgreSQL lifecycle, operating modes and authorization | 73 passed, including the independent PostgreSQL role test |
| Broad PostgreSQL | 826 passed, 26 skipped out of 852 |
| Broad SQLite | 746 passed, 106 skipped out of 852 |
| Opt-in initial cutover and historical acceptance | 15 and 43 passed, respectively |
| Windows connector | 213 passed, one live test skipped |
| Windows desktop build and TypeScript | Passed |
| Flutter | 83 passed in the selected suites |
| Browser | 7 passed in the realtime suite and 80 passed in the complete Vitest run, including the two new order-list checks |
| Migration and repository checks | No migration drift, Graphify refreshed, and `git diff --check` passed |

Early runs exposed the standalone audit classification defect and fixture setup issues. The test item needed an existing sellable size group, the price assertion needed persisted decimal values, and the cutover rollback baseline needed to capture the already-paused state now visible in metadata. The opt-in cutover runner also needed its existing isolated database name and flags. Final suites passed. Counts overlap. Live Tally, installed-client and production tests, and Flutter suites outside the listed selection were outside this run.

## 21. Remaining dependencies

Production still requires live read-only company/master evidence, durable connector and scheduler drain, historical reconciliation ownership, installed-client compatibility, reviewed role/writer boundaries and explicit approval. Historical-order visibility after same-GUID restoration remains an open business decision. Optional voucher regularization and financial controls remain later work. Phase 2 remains the only initial legacy attribution route.

## 22. Phase 4B prerequisites

Preserve the active dataset and revision as the commercial boundary. Require the operation-specific integration capabilities when adding later customer, dispatch and financial workflows. Carry forward the Phase 0 outbound hold and the Phase 3 production prerequisites. Phase 4B requires separate authorization.

## 23. Acceptance checklist

- Verified both standalone paths and the complete mode round trip through existing workflow points.
- Verified current accounting scope, local work while the connector is unavailable, and explicitly closed workspace behavior.
- Verified exact-grant scope, replay, role isolation, PostgreSQL races, rollback and forward recovery.
- Verified retained commercial identities, invoice snapshots and permanent inventory.
- Phase 4A is a **CONDITIONAL PASS** for synthetic development. Production switching, actual history migration and outbound writes remain on hold.

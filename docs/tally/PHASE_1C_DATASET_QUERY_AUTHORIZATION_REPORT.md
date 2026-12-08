# StockFlow–Tally Phase 1C — Dataset-aware queries, authorization and realtime isolation

## 1. Executive summary

Operational customer, order, invoice, accounting, analytics and realtime access now resolves an authorized commercial workspace. Permanent stock and agent ownership remain tenant-level. A nullable realtime event marker records the source workspace for new commercial changes. Historical event rows and commercial records keep their existing values. All implementation and verification were local.

## 2. Initial repository state

HEAD was `363d75c` with the previous phase changes and reports already in the working tree. Phase 1C reused the Phase 1A Brand, dataset and verified-company identity model and the Phase 1B protected roots and PostgreSQL guards. The starting APIs normally checked Brand and agent ownership. Dashboard aggregates and live WebSocket delivery also needed scope checks. [Integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md) · [Phase 0](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md) · [Phase 0B](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md) · [Phase 1A](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md) · [Phase 1B](PHASE_1B_COMMERCIAL_RECORD_RELATIONSHIPS_REPORT.md)

## 3. Commercial access-path inventory

| Access path | Classification | Phase 1C handling |
|---|---|---|
| Customer list, detail, search, create, edit, deactivate and bulk import | Active commercial or permitted legacy | Implemented through customer authorization and write context. |
| Customer order counts/history, outstanding and grouped assignments | Commercial children and Tally projections | Inherited from the selected customer or operational connection. |
| Agent account, assignment catalog, product images, QR, sizes and stock | Permanent tenant-owned | Existing tenant and item rules. The commercial reservations used to compute the editing boost are scoped. |
| Agent deactivation impact and transfer | Permanent account with commercial effects | Counts use the operational context. A transfer that would affect out-of-context customers is blocked. |
| Orders, drafts, draft actions, editing, order lines, unpacked items, packing, dispatch, split orders, logs and viewed markers | Active commercial or permitted legacy | Implemented through order scope. Children use the parent. The age-based dispatch archive route uses the same workspace. |
| Invoice JSON, preview, client PDF, approval and audit | Commercial root and children | Protected at the invoice or order data endpoint. Audit and status inherit scope. |
| Client customer/order exports | Commercial presentation | Inherited from the authenticated data endpoints. No independent backend CSV or PDF download route was found. |
| Dashboard, trends and customer, agent and item sales | Active commercial or permitted legacy | Orders are scoped before aggregation. Stock and agent account access retain their own tenant scope. |
| Tally master, ledger, stock, rate, voucher, balances, bill and accounting configuration routes | Active accounting projections | Operational connection plus related ownership checks. |
| Tally assignments, mapping rules, test-company readiness and management audit | Commercial accounting configuration or operational evidence | Scoped to the operational Brand and connection. Legacy unattached audit rows keep tenant scope with linked-record checks. |
| Connector sync start, upload, finalize, signal, poll and report | Technical authentication with commercial targets | Caller credentials still govern the technical audience. Ordinary work requires the eligible workspace connection. |
| Connector key lifecycle and registration | Technical integration | Credential management remains tenant-level. Managed Brands may only register an existing operational connection through the ordinary flow. |
| Invoice and ledger jobs, claims, result reports and readback | Operational accounting history | Scoped to the eligible connection and related commercial roots. The write hold stays in place. |
| Historical dataset and connector evidence | Historical commercial | Retained in storage. Ordinary routes exclude it. A dedicated historical read context is deferred. |
| Old customer transition preview/apply/rollback | Legacy compatibility | Restricted to the existing unattributed workflow and eligible connection. |
| Realtime tickets, change log, WS and snapshots | Commercial metadata and permanent events | Implemented at production and delivery, with dataset scoping for commercial events and tenant scoping for permanent events. |
| Delayed notifications and stale-run recovery | Background commercial effects | New messages carry workspace context. Stale runs recheck the source connection. |
| Change-log pruning and physical inventory maintenance | Tenant-level sequence or permanent stock | Existing paths. Pruning advances tenant retention and can force resync. Item purge retains its existing historical safety checks. |
| Django staff console and maintenance seeds | Internal control plane | Commercial admin models have scoped readonly views. Technical key records and synthetic management scripts keep their existing purpose. |
| Transport, Indian-state lookup and account infrastructure | Shared platform | Independent of commercial datasets. |

## 4. Dataset operating context design

`actor_context` accepts an authenticated actor and an already-authorized Brand. Ordinary actors use their membership. Existing explicit platform-admin Brand selection remains authorized by the established Tally and customer helpers. The shared context holds actor, Brand, active dataset, mode, legacy state, and scope. No ordinary input field can select a dataset or turn on activation.

For writes, the common view adapter opens the transaction after authentication and authorization. It locks the Brand, then its dataset rows in primary-key order, then resolves the context. Existing business code acquires customer, order, accounting and inventory locks afterward. An HTTP error rolls back the commercial transaction, including reserved-stock changes and change-log entries. Brandless platform order compatibility is limited to records in the pre-cutover legacy scope.

## 5. Legacy compatibility rules

| Dataset state for the Brand | Ordinary commercial scope |
|---|---|
| One ACTIVE | Only that dataset. Unattributed, preparing, archived and foreign records are excluded. |
| No ACTIVE or ARCHIVED | Existing legitimate null-dataset records remain available. PREPARING alone is a staging state. |
| ARCHIVED exists and no ACTIVE | Commercial scope is closed, including the unattributed population. |
| More than one ACTIVE | Fails closed. The existing PostgreSQL constraint also rejects this state. |

ARCHIVED is the evidence of earlier managed use in this phase. A future lifecycle must retain that evidence or introduce durable cutover state before it permits deleting archive history or reversing state to PREPARING. The current phase creates no such lifecycle operations.

## 6. Customer API changes

Customer endpoints share the Phase 0 tenant ownership predicate with the dataset predicate layered on top. Superuser tenant selection remains explicit on endpoints that previously supported it. Group-based authorization remains nested and agent-specific, including assignment conflicts. Creation and bulk import set the dataset from the server and ignore client dataset fields. Same-tenant uniqueness checks in the bulk workflow apply within the current workspace. Editing an imported customer rechecks the authoritative ledger connection before updating ledger data. Archived or staged customer references cannot be used to place orders.

## 7. Order, packing and dispatch changes

Order lists, direct IDs, drafts, cleanup, packable lines, logs, viewed markers, dispatch queues and the age-based archive list share `tenant_orders`. Existing agent and business-type restrictions still apply. Ordinary creation derives ownership from the authorized customer. Partial dispatch keeps the direct dataset on the remainder and invoice. The surrounding workspace transaction covers authorized status changes, all stock work and invoice generation.

## 8. Invoice access changes

Order invoice/PDF input and dispatch invoice details check the authorized workspace. Invoice approval checks its commercial parents and scopes Tally ledger resolution. Preview and job presentation use operational connection scope. The detail GET models an expired claim conservatively in the response while job-control paths perform the actual state transition. PostgreSQL Phase 1B snapshot protections remain installed. No archived record is enqueued by an ordinary request.

## 9. Tally read synchronization changes

An active TALLY workspace requires exactly one enabled connection bound to the same Brand and dataset. Zero or multiple candidates close the operational accounting scope. An active STANDALONE workspace has no operational connection. Legacy mode retains its previous support for multiple unbound connections. Each connection uses the latest eligible COMPLETE snapshot ordered by snapshot timestamp and ID, and snapshot and run must agree about the tenant and connection.

Registered agents remain pinned to their own technical connection and API keys to their Brand. Ordinary claims, reports, imports and publication additionally resolve the operational connection. Existing historical Tally evidence stays in storage. A future explicitly authorized preparation or historical readback path can use that evidence. Current ordinary preparation and archived claim paths close.

## 10. Accounting projection integrity findings

Scope checks cover group and ledger parent ownership, voucher entry ledger ownership before serialization, outstanding lines and bill detail by snapshot and owning ledger, snapshot/run agreement, stock verification and mapping FK targets, and invoice/ledger job associations. Ingest resolves references through the scoped run connection. Voucher bill allocations inherit their filtered entry. GST and stock calculations retain connection-keyed lookups. Existing raw evidence and configuration JSON remains stored. PostgreSQL does not yet independently constrain every nested projection FK or arbitrary ID inside historical JSON. A separate data review is required before treating raw evidence as a normalized ownership source.

## 11. Dashboard and analytics changes

Placed orders, status counts, sales, top lists and dispatch metrics derive from the scoped order queryset. Agent counts use an aggregate by agent, and time metrics use a dispatch-log subquery instead of one query per order. Existing prices, pieces-per-set and inventory calculations are retained. Inventory quantity and catalog continue to be tenant-level.

## 12. Realtime and incremental synchronization design

New commercial events store `legacy` or `dataset:<id>` from their source row. Unmarked historical commercial events have unknown scope and trigger a full commercial resync rather than replay. Permanent item and agent events continue with tenant audience. The WS consumer checks company and current commercial workspace before delivery and rechecks agent audience against current authorization. Snapshot queries reuse ordinary customer and order scopes. Invoice updates invalidate the inherited order.

Tenant sequence numbers remain global within the Brand. Replay captures the current tail first and clamps selection to that high-water mark. A limited page advances through its last returned event. An exhausted page advances to the observed tail, including holes from omitted rows, and later commits remain eligible on the next poll. Cursor expiry, unknown commercial scope, or a provided workspace mismatch yields a resync response.

The v1 API adds an optional `workspace` token without changing existing event fields. Clients echo it on replay and mobile snapshot paging. The browser invalidates its realtime cursor and notifies subscribers when the workspace changes. Flutter resets the commercial mirror and cache namespaces, captures the authorized watermark, and fetches the new customer/order snapshot. The inventory cache remains independent. A future switch must activate this invalidation path before commercial screens use cached data and must force legacy unsupported clients to refresh. No switch was run.

## 13. Background task and notification protections

Stale sync recovery scopes itself by Brand and rechecks the source connection under the workspace lock before changing a run. Old jobs and audits are preserved. Newly queued customer and order notifications capture Brand, dataset and relevant order or agent. Workers revalidate workspace and recipient before sending, and order recipient selection is tenant-scoped. Worker delivery drops recognizable commercial notices from before the change if they lack provenance. No outbound accounting create capability was added.

## 14. PostgreSQL lock and query-performance findings

The write lock order starts with the Brand and sorted dataset rows. Sync publication, binding, and order writes reuse this guard. The existing Phase 1B joined-row restrictions are unchanged. The new race test proves PostgreSQL blocked a waiting API write and that the request re-resolved the workspace after the competing dataset update won. No stock change or customer insert resulted from that wait.

The analytics fixture compares execution with one shipped order and after adding another eligible shipment, and asserts the query count does not grow. The connection authority and serializer queries can still add work on larger lists. Brand serialization is conservative and may limit parallel writes for busy tenants. No production throughput or lock budget was measured.

## 15. Files modified

- [Operating context](../../backend/apps/business/datasets.py) and [write adapter](../../backend/apps/business/commercial_views.py).
- Customer views, serializers and admin, order views and serializers, agent views, item reservation projection, dashboard, and notification tasks and utility.
- [Accounting scope](../../backend/apps/tally/operating_scope.py), Tally views, serializers, admin, binding, customer workflow and services.
- Realtime models, migration, events, visibility, signals, views, and WebSocket consumer.
- Flutter sync client/store and browser sync client with its targeted test.
- PostgreSQL and compatibility tests, this report, and rebuilt Graphify artifacts.

## 16. Migration requirements

`sync.0002_commercial_event_scope` adds a nullable varchar to existing `sync_change` rows with no default or data operation. No historical rows are attributed. PostgreSQL takes the table DDL lock for the column addition but this change does not require a table rewrite or new index. Existing sequence indexing serves the replay range. Forward and reverse SQL and replay are checked on the disposable PostgreSQL cluster. Apply the migration before running Phase 1C workers or API instances.

## 17. New automated tests

[Mixed-dataset integration tests](../../backend/apps/business/test_dataset_operating_context.py) cover server-derived attribution, foreign and inactive customers, order and invoice rejection, no stock effect, analytics, cursor skips and refresh, notification eligibility, nested voucher isolation, accounting ambiguity, websocket delivery, and a real workspace race. [Realtime migration rehearsal](../../backend/apps/sync/test_commercial_event_migration.py) checks before, after and rollback. The browser test adds workspace rollover coverage.

## 18. Exact test commands and results

Django commands ran from `backend/`. The local wrapper uses `./.venv/Scripts/python.exe manage.py test --settings=phase0_isolated_settings --noinput`, an in-memory SQLite database by default and a fresh loopback PostgreSQL 18.6 cluster for `-Postgres`. The wrapper uses synthetic environment values, in-memory supporting services and disabled Tally outbound flags. The SQL commands use the same isolated settings.

```powershell
$p = Join-Path $env:TEMP 'stockflow-phase1c-local'
& (Join-Path $p 'test.ps1') -Postgres apps.business.test_dataset_operating_context apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') -Postgres apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync --verbosity=2
& (Join-Path $p 'sqlmigrate.ps1') -Postgres sync 0002
& (Join-Path $p 'sqlmigrate.ps1') -Postgres sync 0002 --backwards
& (Join-Path $p 'makemigrations.ps1') -Postgres business customers orders tally sync --check --dry-run
```

Windows connector command from the repository root

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
```

Flutter command from `mobile/`

```powershell
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart
```

Browser command from `frontend/`

```powershell
npm run test:run -- tests/lib/syncClient.test.ts
```

| Suite | Phase 1B baseline | Phase 1C final result |
|---|---|---|
| Focused PostgreSQL | — | 23 passed |
| Broad PostgreSQL | 728 passed | 736 passed, zero skipped or failed |
| Broad SQLite | 701 passed, 27 skipped | 701 passed, 35 skipped |
| Windows connector | 206 passed, 1 skipped | 206 passed, 1 skipped |
| Flutter targeted | 17 passed | 24 passed |
| Browser realtime client | — | 5 passed |

The eight additional SQLite skips are the PostgreSQL-specific mixed-workspace, locking and migration tests. The connector's live readonly Tally smoke test remained disabled. The Windows connector needed no source changes. Flutter and the browser changed only their realtime cache/cursor handling and its targeted coverage.

The first broad PostgreSQL run had three assertion failures. A pre-existing analytics fixture lacked tenant membership, the previous phase dispatch fixture used a preparing dataset for a normal API, and the realtime query resolved a related alias before it had been defined. The first SQLite run reproduced the analytics and replay issues. One earlier focused PostgreSQL run hit a missing required balance and timestamp in a new synthetic test fixture. The final fixtures retain the original financial assertions and cover both legacy and active scope. The migration check found no pending model changes.

## 19. Mixed-dataset isolation verification

The PostgreSQL fixture uses two Brands, standalone and Tally active contexts, staged and archived records, legacy customers, multiple agents, stock, invoice rows, voucher entries and completed accounting snapshots. It verifies server-owned dataset selection, that archive IDs and foreign association IDs fail, that current balances and sales exclude historical records, and that authorized stock events still advance the shared cursor.

## 20. Legacy tenant regression verification

Compatibility includes customers and agents, draft creation and lifecycle, packing and partial dispatch, invoice approval and job reconciliation, Tally read sync, inventory, and realtime. The earlier partial-dispatch test explicitly uses an ACTIVE dataset for its ordinary API scenario. The analytics test now supplies Brand membership for its synthetic same-tenant agents while retaining all existing amount assertions. The Phase 1A and 1B PostgreSQL migration and concurrency tests remain in the suite.

## 21. Remaining security risks

- A future trusted Tally observation issuer must verify authenticated XML provenance before any live binding. Existing test evidence is synthetic.
- Deeper projection database constraints and legacy attribution remain future work. The application scopes reviewed projection joins and excludes mismatching relations where it serializes them.
- Existing unscoped jobs with custom notification titles may lack enough provenance to classify. Coordinated rollout should drain earlier queues and refresh clients with legacy caches.
- Archive access, dataset switching, production contention and full offline migration are unverified in this phase.

## 22. Rollback considerations

Reverse the code and the sync migration together. Reversing drops scope markers on new events. It preserves existing event rows, tenant sequences and commercial records. A deployment rollback must account for replay with clients running different revisions and force commercial refresh before serving managed populations with older authorization logic.

## 23. Phase 1C acceptance checklist

- [x] Centralized workspace and mutation authorization based on authenticated tenant membership.
- [x] Active customer, order, invoice and financial reads exclude archived, staged and unattributed records.
- [x] Optional legacy access remains tenant-scoped, with no active-workspace fallback.
- [x] Operational writes validate workspace before packing, dispatch, approval, accounting or stock work.
- [x] Commercial analytics and realtime events are workspace-scoped. Inventory and agents remain permanent tenant data.
- [x] PostgreSQL guard, isolation, concurrency and migration rehearsal coverage remains active.
- [x] No historical data rewrite, real activation, Tally outbound write, production access, commit, push or deployment.

- [x] Final Django, connector, Flutter and browser compatibility runs passed.

**Phase 1C status** PASS.

**Phase 1D readiness** GO for separately authorized development.

## 24. Proposed Phase 1D scope

Under separate authorization, review operational role capabilities and lock ordering, plan client and worker rollout around the replay metadata change, and strengthen projection invariants where existing data can support them. Phase 2 historical attribution and Phase 3 switching and restoration remain separate.

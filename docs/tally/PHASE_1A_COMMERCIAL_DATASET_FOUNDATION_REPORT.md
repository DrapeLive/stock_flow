# StockFlow–Tally Phase 1A — Commercial Dataset Architecture Foundation

## 1. Executive summary

Phase 1A adds a Brand-owned commercial dataset and a tenant-scoped internal service. PostgreSQL enforces one active dataset per Brand and one dataset per verified Tally company GUID within a Brand. The migration creates one empty table. Existing standalone and Tally workflows continue using their existing ownership paths. This phase was executed locally using synthetic data.

## 2. Initial repository state

The working tree was already dirty at HEAD `363d75c` and included the previous phase changes and audit documents. Phase 1A was applied on top of that state. The starting evidence was the [integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md), the [Phase 0 report](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md), and the [Phase 0B report](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md). Current Django model declarations, migrations, and service paths determine the ownership design.

## 3. Existing model ownership inventory

The appendix records physical table names, declared ownership paths and nullability, Django deletion behavior, unique keys and indexes, current access paths, and the proposed dataset ownership for each relevant model. `Brand` is the tenant root. A missing Brand, missing Customer company, an ambiguous legacy Customer–Agent link, or a conflict between Customer, order and accounting parents has to be resolved explicitly before any future attribution.

## 4. Permanent versus commercial model classification

- Permanent tenant operations include Brand settings, items, variants, size stock, images, QR codes, agents and assignments to items. Item ownership is currently nullable. Variants and sizes inherit it. The category lookup is globally named and has no Brand FK. Category and fabric on Item are strings. A tenant-scoped product category would remain permanent if introduced.
- Customer is the proposed direct owner of a dataset reference for standalone and Tally customers. Its optional ledger supplements existing customer ownership. Order already has a required protected Customer parent and can inherit dataset from it if future reassignments enforce the original dataset. Order items, logs and view markers inherit from Order. DispatchInvoice and audit inherit through Order and invoice respectively, with explicit consistency checks across original order, dispatch order and customer before cutover.
- Packing and dispatch use order statuses, fields, logs and line quantities. Invoice lines and approvals live in stored invoice snapshots. There are no separate Django manufacturing, fabric, packing, dispatch, invoice-line or payment tables in this inventory. StockFlow's mirrored payments live among Tally vouchers, entries and allocations. Transports are shared reference data.
- Mirrored accounting data, group assignments and reconciliation history can inherit through a connection or its existing children. Dataset-wide configuration that must survive connection changes may need a direct dataset reference. Tenant accounts, credentials, shared reference data and general platform infrastructure remain outside dataset ownership.

## 5. Proposed database relationship diagram

Solid arrows show current relationships, including the new Brand–CommercialDataset FK. Dotted arrows show deferred direct relationships. Arrows point from the owner or parent to the dependent.

```mermaid
flowchart TD
    B[Brand] --> D[CommercialDataset]
    B --> I[Item]
    I --> V[ItemVariant]
    V --> S[ItemVariantSize]
    B --> U[User]
    U --> A[Agent]
    B --> C[Customer]
    B --> T[TallyCompanyConnection]
    D -.-> C
    D -.-> T
    C --> O[Order]
    O --> L[OrderItem and OrderLog]
    O --> DI[DispatchInvoice]
    DI --> DA[DispatchInvoiceAudit]
    T --> M[Accounting masters and configuration]
    T --> H[Sync jobs, vouchers and outstanding snapshots]
```

## 6. CommercialDataset model definition

`business.CommercialDataset` maps to `business_commercialdataset`. The `business` app already owns the tenant root and can provide standalone datasets without depending on Tally. The runtime model is defined in [business/models.py](../../backend/apps/business/models.py).

## 7. Field definitions and rationale

| Field | Type and purpose |
|---|---|
| `id` | Project-standard BigAutoField. Stable local identifier. |
| `brand` | Required indexed FK to Brand, protected against Django cascading tenant deletion. |
| `name` | Display name of up to 200 characters. Internal preparation checks for a nonblank trimmed name. |
| `mode` | STANDALONE or TALLY. |
| `status` | PREPARING by default, ACTIVE or ARCHIVED. |
| `verified_tally_company_guid` | Required nonzero UUID in TALLY mode. Null in STANDALONE mode. |
| `tally_identity_verified_at` | Time of the trusted observation used at creation with timezone-aware validation in the service. Null in STANDALONE mode. |
| `created_at`, `updated_at` | ORM creation and last save timestamps. |
| `activated_at`, `archived_at` | Nullable timestamps reserved for audited lifecycle transitions in a later phase. |

## 8. Dataset identity rules

The key is `(brand_id, verified_tally_company_guid)` across preparing, active and archived states. The same GUID within a Brand returns its existing row. A different GUID returns a different row even if the names match. The same GUID in a different Brand resolves only within that Brand. Tally display names, installation IDs and credential IDs are excluded from the key. Temporary disconnection, re-pairing, credential rotation and company rename do not change dataset identity or lifecycle.

The historical `TallyCompanyConnection.external_id` and `verified_company_identifier` fields can hold aliases and display names. Existing pairing can copy an expected identifier into the latter, and connector authentication also supports legacy name matches. The connector XML reader can compare observed Company GUIDs to an explicit expected GUID. The new bridge compares that kind of independently verified observation with the scoped connection's UUID-shaped external ID and rejects aliases, zero GUIDs and mismatches. It neither fabricates evidence nor translates stored aliases. The migration leaves every existing identifier intact. [Existing pairing and authentication](../../backend/apps/tally/views.py) · [Identity matching](../../backend/apps/tally/services.py) · [Dataset identity bridge](../../backend/apps/tally/dataset_identity.py)

## 9. Database constraints

| Database object | Rule |
|---|---|
| `dataset_one_active_per_brand` | Partial unique index on Brand where status is ACTIVE, across both modes. |
| `dataset_unique_guid_per_brand` | Partial unique index on Brand and UUID where the UUID is present, across all states. |
| `dataset_valid_status` | State belongs to the three supported values. |
| `dataset_valid_mode_identity` | STANDALONE requires both identity fields to be null. TALLY requires a nonzero UUID and verification timestamp even in PREPARING. Other modes fail the check. |
| `dataset_brand_status_idx` | Brand and state lookup index, in addition to the normal FK index. |

Multiple preparing and archived standalone rows are allowed. Multiple preparing and archived Tally rows are allowed for distinct GUIDs within a Brand. Archived Tally identity stays reserved for future recovery. The database enforces evidence shape and uniqueness. Trust in the observed GUID belongs to the authorized service caller.

## 10. Connector relationship design

Phase 1A implements a connection-scoped evidence bridge. The existing technical connection schema, tenant owner, and uniqueness by `(company, external_id)` remain in use.

The target design adds a nullable protected dataset reference from connection to dataset, with many historical connections per dataset. Binding will require the authorized Brand and verified GUID to match the dataset, and should be protected by database tenant consistency as well as service checks. Bind a connection permanently once it has commercial history. Preserve its runs, jobs and credentials when it is retired, and continue resolving the same dataset after credential rotation or a new installation. Enforce at most one eligible active connection per Brand after existing enabled rows have been inventoried and reconciled. Connector availability is independent of dataset activation. A previous dataset can be restored explicitly after a new verified observation matches it.

## 11. Dataset service implementation

`get_dataset` filters by authorized Brand before resolving a primary key. Missing and foreign identifiers both raise the same model-level absence. `get_active_dataset` returns the single active row or `None`. `get_dataset_by_verified_identity` requires same-Brand evidence and resolves across lifecycle states. The two preparation functions create only PREPARING rows. Tally preparation uses `get_or_create` backed by the unique identity index and preserves an existing row's name, original verification time and state. The connection bridge also scopes by Brand before reading a connection.

Existing request handlers do not call the dataset service. Future server callers must supply a Brand resolved through authorization and obtain trusted verification independently before constructing evidence. [Dataset service](../../backend/apps/business/datasets.py) · [Connection bridge](../../backend/apps/tally/dataset_identity.py)

## 12. Migration files and dependency analysis

`business.0004_commercialdataset` depends only on `business.0003_brand_deactivated_at_brand_is_active`. It adds a single CreateModel operation with a Brand FK, indexes and constraints. PostgreSQL SQL inspection showed DDL on the new table, including a reference to the existing Brand table. No cross-app dependency, data operation, backfill, status update, or DDL rewrite of an existing table is involved. [Migration](../../backend/apps/business/migrations/0004_commercialdataset.py)

## 13. Before-and-after migration verification

The rehearsal ran on a new, loopback-only PostgreSQL 18.6 cluster in a disposable directory. The database was migrated to the prior business revision, seeded through historical models, migrated forward, and rolled back. The synthetic fixture represents a standalone Brand, a Tally Brand, and incomplete legacy ownership. After applying the migration the new table contained zero rows. Two authenticated standalone detail requests returned 200 without dataset attribution, and the ambiguous legacy customer returned 404. After rollback, the new table was absent. [Rehearsal test](../../backend/apps/business/test_dataset_migration.py)

| Existing models | Before / forward / rollback count per model |
|---|---:|
| Brand, Agent, AgentItem | 2 / 2 / 2 |
| User, Customer | 4 / 4 / 4 |
| Item, ItemVariant, ItemVariantSize | 2 / 2 / 2 |
| ItemCategory | 1 / 1 / 1 |
| Order | 3 / 3 / 3 |
| OrderItem, DispatchInvoice, DispatchInvoiceAudit | 2 / 2 / 2 |
| TallyCompanyConnection, TallyLedgerGroup, TallyLedger | 1 / 1 / 1 |
| TallyInvoiceSyncJob, TallyLedgerSyncJob, TallySyncRun | 1 / 1 / 1 |

## 14. Existing record preservation evidence

The test compared serialized full rows across all 19 tables. The following recorded values are from the focused PostgreSQL run and match before, after forward migration, and after rollback.

| Evidence | Value in all three states |
|---|---|
| Full row-set SHA-256 | `a72abf167983be827cd714d3b46b2e3374e46d93f03be0889209b418af7fc20a` |
| Customer IDs | `1, 2, 3, 4` |
| Order IDs | `1, 2, 3` |
| Invoice IDs | `1, 2` |
| Stock by size ID | `1 → 13, 2 → 26` |
| Invoice 1 approved snapshot SHA-256 | `44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a` |
| Invoice 2 approved snapshot SHA-256 | `f1dc3014e8854aea52b00878ca84186f2121f9ce06cdbc79d0bdef950c247162` |
| Invoice 1 item snapshot SHA-256 | `76ea9f39a170b912164c94272010f2b36c71462f6909b39f71ed8bca130a7d24` |
| Invoice 2 item snapshot SHA-256 | `0aadcad1ed95d9f2e38f4126d09db529cfa594a59578cd2d06046324e9a9ec61` |

Exact row equality also covers assignment links, incomplete ownership, accounting identifiers and sync job history. The database test fixture was synthetic.

## 15. Files modified

- [business/models.py](../../backend/apps/business/models.py)
- [business/datasets.py](../../backend/apps/business/datasets.py)
- [business/migrations/0004_commercialdataset.py](../../backend/apps/business/migrations/0004_commercialdataset.py)
- [business/tests.py](../../backend/apps/business/tests.py)
- [business/test_dataset_migration.py](../../backend/apps/business/test_dataset_migration.py)
- [tally/dataset_identity.py](../../backend/apps/tally/dataset_identity.py)
- This report and generated `graphify-out/` artifacts.

Connector and Flutter production code required no changes because the dataset service is internal and the wire contracts are unchanged.

## 16. New tests

- Seven portable model and service tests cover standalone creation, Tally preparation and historical reuse, name and GUID changes, tenant-isolated IDs and evidence, malformed or missing identity, state checks, and allowed preparation and archival.
- Two PostgreSQL tests race separate database connections on Tally preparation and active dataset insertion.
- One PostgreSQL test exercises actual forward and reverse migrations against synthetic historical rows and checks post-migration standalone access and legacy isolation.

## 17. Exact test commands and results

The Django commands ran from `backend/` through the Phase 0B isolated-settings wrapper copied into a fresh Phase 1A temporary directory. The wrapper sets `PYTHONPATH` to that directory and runs `./.venv/Scripts/python.exe manage.py test --settings=phase0_isolated_settings --noinput` with the listed test labels. Its PostgreSQL switch uses the newly initialized loopback cluster and enables actual migrations. The default uses in-memory SQLite. The wrapper uses synthetic settings, in-memory supporting services and disabled Tally write flags.

```powershell
$p = Join-Path $env:TEMP 'stockflow-phase1a-b8d411'
& (Join-Path $p 'test.ps1') -Postgres apps.business --verbosity=2
& (Join-Path $p 'test.ps1') -Postgres apps.business apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') apps.business apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'makemigrations.ps1') -Postgres business --check --dry-run
& (Join-Path $p 'sqlmigrate.ps1') -Postgres business 0004
```

The last two wrappers replace the Django subcommand with `makemigrations` and `sqlmigrate`, respectively. The migration check reported no changes in `business`. SQL inspection showed creation of the new table and its constraints and indexes.

Connector command from the repository root

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
```

Flutter command from `mobile/`

```powershell
flutter test --no-pub test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart
```

| Suite | Phase 0B baseline | Phase 1A result |
|---|---|---|
| Focused PostgreSQL dataset suite | — | 10 passed, zero failures |
| Broad PostgreSQL | 708 passed | 718 passed, zero failures |
| Broad SQLite | 694 passed, 14 skipped | 701 passed, 17 skipped, zero failures |
| .NET connector | 206 passed, one skipped | 206 passed, one skipped, zero failures |
| Flutter targeted | 17 passed | 17 passed, zero failures |

The broad backend tests cover existing standalone workflows, Tally read synchronization, customer and group assignment, packing, dispatch, invoice generation, tenant isolation, write containment and realtime synchronization. The connector skip is the live read-only Tally smoke test.

## 18. PostgreSQL constraint and concurrency results

PostgreSQL enforced the named checks and rejected a duplicate active dataset and duplicate GUID in the same Brand. It allowed active datasets in separate Brands and allowed historical rows and isolated uses of the same company GUID. In a two-session race for the same verified GUID, both preparations returned the same primary key and exactly one reported creation. In a separate race for active state, one insert succeeded and the other hit `dataset_one_active_per_brand`. SQLite skips the three tests that require PostgreSQL.

## 19. Remaining architectural decisions

- Define how trusted, independently observed connector GUIDs are established, retained and audited for manual attribution of legacy aliases.
- Validate ownership histories before deciding whether Customer inheritance is sufficient for Order and every dispatch invoice. Preserve same-dataset relationships through edits, imports, reassignments and both invoice order links.
- Choose which accounting configuration must be dataset-owned directly for reuse across technical connections. Decide how to scope realtime delivery and retain read-only archived records.
- Define synchronized activation, archival and restoration, including the active-connection rule, stale job handling and audit timestamps.

## 20. Risks and blockers

Legacy connections can lack verified GUIDs, and nullable or conflicting legacy customer ownership needs explicit attribution. Phase 1A intentionally leaves those records on current paths. Dataset identity relies on caller authorization and a trusted observation because the bridge itself makes no Tally request. Linking historical connections later also requires evaluating their existing cascading children. The two PostgreSQL races validate the new invariants on a disposable cluster. Production lock duration and real-data attribution are outside this rehearsal.

## 21. Rollback considerations

The tested reverse migration drops the dataset table, its indexes and its FK. Existing business rows and schema are preserved. Once datasets are provisioned, reversing drops those dataset records. Future migrations that reference the new table must be accounted for before reversal. Forward DDL needs a PostgreSQL lock on the referenced Brand table to install the FK, even though the child starts empty. Reverse DDL also requires table locks. Neither operation rewrites existing business tables. The rehearsal used no production database.

## 22. Phase 1A acceptance checklist

- [x] Dedicated tenant-owned dataset model, stable same-tenant Tally GUID identity and internal tenant-scoped service.
- [x] Database-level state, identity and single-active rules, with actual PostgreSQL constraint and concurrency verification.
- [x] Additive migration with forward and rollback evidence for existing rows, IDs, quantities, invoice hashes and standalone access.
- [x] Existing inventory, agent, customer and order ownership paths, Phase 0 security and Tally write hold retained.
- [x] Relevant backend, connector and Flutter regression suites verified.
- [x] Work limited to the local Phase 1A foundation, without production actions, actual Tally writes, commits, pushes or deployment.

**Phase 1A status** PASS.

**Phase 1B readiness** GO for separately authorized development.

## 23. Proposed scope for Phase 1B

With separate authorization, design and test trusted GUID attribution and lifecycle operations against synthetic history. Review Brand and dataset consistency for a nullable connection association, and dry-run ambiguous customer and order ownership cases before proposing any existing-data attribution. Define per-tenant activation locking, protection for historical invoice relationships, stale-job handling and audit records. Production actions and lifting the Tally write hold are separate decisions.

## Appendix. Existing model inventory

Every row has a BigAutoField `id`. A question mark marks a nullable relation. UQ denotes declared uniqueness or a one-to-one key. Explicit indexes appear in the schema column. Django normally indexes FK columns and creates indexes for unique keys. The inventory excludes framework sessions, join tables and migration bookkeeping. Framework username, group and permission relationships are inherited on User. Owner paths with optional tenant parents require legacy attribution or describe deliberately shared or tenant-wide records. Access paths name the main features that use each model. [Declared schema reference](TALLY_INTEGRATION_COMPLETE_AUDIT.md#appendix-a-declared-schema-by-table)

| Table and model | Current owner and source | Declared relations and deletion | Unique constraints, checks and indexes | Target dataset ownership | Current access |
|---|---|---|---|---|---|
| `business_brand`<br>[business.Brand](../../backend/apps/business/models.py#L4) | Tenant root / StockFlow durable | — | — | Permanent tenant root | Tenant administration, authentication and authorization |
| `accounts_user`<br>[accounts.User](../../backend/apps/accounts/models.py#L9) | Nullable Brand / StockFlow identity | `brand? → business.Brand (SET_NULL)` | `UQ email`<br>`UQ username (inherited)` | Platform identity via Brand | Login, user administration and actor resolution |
| `accounts_passwordresettoken`<br>[accounts.PasswordResetToken](../../backend/apps/accounts/models.py#L44) | Via user / security lifecycle | `user → settings.AUTH_USER_MODEL (CASCADE)` | `UQ token` | Platform security via User | Password reset |
| `agents_agent`<br>[agents.Agent](../../backend/apps/agents/models.py#L6) | Via user Brand / StockFlow durable | `user → User (CASCADE)` | `UQ user` | Permanent via User | Agent administration, customer access and sales workflows |
| `agents_agentitem`<br>[agents.AgentItem](../../backend/apps/agents/models.py#L33) | Via agent and item; validate tenant agreement / StockFlow catalog assignment | `agent → Agent (CASCADE)`<br>`variant → items.ItemVariant (CASCADE)` | `UQ (agent, variant)` | Permanent agent–catalog cross-link | Agent item assignment and catalog visibility |
| `items_item`<br>[items.Item](../../backend/apps/items/models.py#L7) | Nullable Brand / StockFlow durable | `brand? → business.Brand (PROTECT)` | `Index catalog_updated_at` | Permanent via Brand | Catalog, inventory, packing and dispatch |
| `items_itemvariant`<br>[items.ItemVariant](../../backend/apps/items/models.py#L43) | Via item / StockFlow durable | `item → Item (CASCADE)` | `UQ qr_code` | Permanent via Item | Catalog images, QR workflows and inventory |
| `items_itemvariantsize`<br>[items.ItemVariantSize](../../backend/apps/items/models.py#L56) | Via variant and item / StockFlow durable stock | `item_variant → ItemVariant (CASCADE)` | `Index stock_updated_at`<br>`UQ (item_variant, size)` | Permanent via ItemVariant | Inventory, packing and stock deduction |
| `items_itemcategory`<br>[items.ItemCategory](../../backend/apps/items/models.py#L86) | Global catalog / StockFlow durable | — | `UQ name` | Permanent shared lookup | Item category API and catalog screens |
| `transports_transport`<br>[transports.Transport](../../backend/transports/models.py#L4) | Global reference / StockFlow durable | — | — | Shared reference | Transport lookup and order dispatch |
| `customers_customer`<br>[customers.Customer](../../backend/apps/customers/models.py#L7) | Nullable Brand or legacy agent Brand / StockFlow durable; imported identity uses protected ledger | `company? → business.Brand (PROTECT)`<br>`tally_ledger? → tally.TallyLedger (PROTECT)`<br>`agent? → Agent (PROTECT)`<br>`preferred_transport? → Transport (SET_NULL)` | `UQ tally_ledger` | Direct dataset FK proposed | Customer API, order creation, ledger import and agent scoping |
| `orders_order`<br>[orders.Order](../../backend/apps/orders/models.py#L10) | Via required Customer and optional agent / StockFlow durable | `customer → Customer (PROTECT)`<br>`agent? → Agent (PROTECT)`<br>`created_by? → get_user_model() (SET_NULL)`<br>`split_from? → self (SET_NULL)`<br>`preferred_transport? → Transport (SET_NULL)`<br>`transport_company? → Transport (SET_NULL)` | — | Inherited via Customer | Order API, packing, dispatch and invoice generation |
| `orders_orderlog`<br>[orders.OrderLog](../../backend/apps/orders/models.py#L69) | Via order / StockFlow business audit | `order → Order (CASCADE)`<br>`performed_by? → get_user_model() (SET_NULL)` | — | Inherited via Order | Order status history |
| `orders_orderitem`<br>[orders.OrderItem](../../backend/apps/orders/models.py#L93) | Via order / StockFlow durable | `order → Order (CASCADE)`<br>`item? → Item (SET_NULL)`<br>`variant? → ItemVariant (SET_NULL)` | — | Inherited via Order with a permanent catalog reference | Order lines, fulfillment and stock deduction |
| `orders_userviewedorder`<br>[orders.UserViewedOrder](../../backend/apps/orders/models.py#L122) | Via user and order / StockFlow auxiliary | `user → get_user_model() (CASCADE)`<br>`order → Order (CASCADE)` | `UQ ((user, order))` | Inherited via Order | Order view tracking |
| `orders_dispatchinvoice`<br>[orders.DispatchInvoice](../../backend/apps/orders/models.py#L135) | Via dispatch Order, original Order and Customer / StockFlow durable with frozen JSON | `original_order → Order (PROTECT)`<br>`dispatch_order → Order (PROTECT)`<br>`customer → Customer (PROTECT)`<br>`approved_by? → get_user_model() (SET_NULL)` | `UQ dispatch_order`<br>`UQ invoice_number`<br>`UQ (original_order, sequence) [uniq_dispatch_invoice_order_sequence]` | Inherited via dispatch and original Order after consistency checks | Invoice preview, approval and Tally invoice enqueue |
| `orders_dispatchinvoiceaudit`<br>[orders.DispatchInvoiceAudit](../../backend/apps/orders/models.py#L193) | Via invoice / StockFlow business audit | `invoice → DispatchInvoice (CASCADE)`<br>`actor? → get_user_model() (SET_NULL)` | — | Inherited via invoice | Dispatch invoice lifecycle audit |
| `sync_sequence`<br>[sync.SyncSequence](../../backend/apps/sync/models.py#L6) | Scalar company ID / StockFlow realtime transport state | — | `UQ company_id` | Platform tenant-level cursor | Realtime change sequencing and catch-up |
| `sync_change`<br>[sync.SyncChange](../../backend/apps/sync/models.py#L15) | Scalar company ID / StockFlow realtime change history | — | `Index company_id`<br>`UQ event_id`<br>`Index entity`<br>`Index scope`<br>`Index occurred_at`<br>`UQ (company_id, seq) [uniq_sync_change_company_seq]`<br>`Index (company_id, seq) [sync_change_company_seq_idx]` | Platform tenant-level transport with future dataset-aware commercial payload scope | Realtime publish and catch-up |
| `tally_tallycompanyconnection`<br>[tally.TallyCompanyConnection](../../backend/apps/tally/models.py#L12) | Brand / StockFlow retained control record | `company → business.Brand (CASCADE)` | `UQ (company, external_id) [uniq_tally_connection_company_external]`<br>`Index (company, is_enabled)`<br>`Index (status)` | Technical connection with a proposed direct protected dataset FK | Connector pairing, health, management and sync scope |
| `tally_tallyagent`<br>[tally.TallyAgent](../../backend/apps/tally/models.py#L70) | Via connection / StockFlow connector identity | `connection → TallyCompanyConnection (CASCADE)` | `UQ connection`<br>`UQ identifier`<br>`Index token_prefix` | Technical identity via connection | Connector authentication, heartbeat and polling |
| `tally_tallyconnectorapikey`<br>[tally.TallyConnectorApiKey](../../backend/apps/tally/models.py#L132) | Brand / StockFlow credential lifecycle | `company → business.Brand (CASCADE)`<br>`created_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `Index key_prefix`<br>`Index (company, revoked_at)`<br>`Index (key_prefix)` | Tenant technical credential | Connector API key issuance and authentication |
| `tally_tallyregistrationkey`<br>[tally.TallyRegistrationKey](../../backend/apps/tally/models.py#L182) | Brand / StockFlow credential lifecycle | `company → business.Brand (CASCADE)`<br>`created_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `Index key_prefix`<br>`Index (company, expires_at)`<br>`Index (key_prefix)` | Tenant technical credential | Connector registration |
| `tally_tallyledgergroup`<br>[tally.TallyLedgerGroup](../../backend/apps/tally/models.py#L228) | Brand + connection / Tally projection with retained assignment identity | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`parent? → self (SET_NULL)` | `Index path`<br>`UQ (connection, external_id) [uniq_tally_group_connection_external]`<br>`Index (company, path)`<br>`Index (connection, parent_external_id)` | Inherited via connection | Master sync, customer administration and group catalog |
| `tally_tallyledger`<br>[tally.TallyLedger](../../backend/apps/tally/models.py#L272) | Brand + connection / Tally projection with retained commercial identity and StockFlow links | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`parent_group? → TallyLedgerGroup (SET_NULL)`<br>`customer? → customers.Customer (SET_NULL)`<br>`linked_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `Index group_path`<br>`Index party_type`<br>`UQ (connection, external_id) [uniq_tally_ledger_connection_external]`<br>`UQ (connection, customer) where ~Q(customer__isnull=True) [uniq_tally_ledger_connection_customer]`<br>`Index (company, is_customer)`<br>`Index (customer)`<br>`Index (name)` | Inherited via connection | Master sync, ledger import into customers and invoice preparation |
| `tally_tallystockgroup`<br>[tally.TallyStockGroup](../../backend/apps/tally/models.py#L397) | Brand + connection / Tally projection | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)` | `UQ (connection, external_id) [uniq_tally_stock_group_connection_external]`<br>`Index (company, name)`<br>`Index (connection, name)` | Inherited via connection | Stock master ingestion and stock setup |
| `tally_tallyunitofmeasure`<br>[tally.TallyUnitOfMeasure](../../backend/apps/tally/models.py#L430) | Brand + connection / Tally projection | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)` | `UQ (connection, external_id) [uniq_tally_unit_connection_external]`<br>`Index (company, name)`<br>`Index (connection, name)` | Inherited via connection | Unit sync and invoice configuration |
| `tally_tallyvouchertype`<br>[tally.TallyVoucherType](../../backend/apps/tally/models.py#L461) | Brand + connection / Tally projection and evidence | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)` | `UQ (connection, external_id) [uniq_tally_voucher_type_connection_external]`<br>`Index (company, name)`<br>`Index (connection, name)` | Inherited via connection | Voucher type sync and invoice configuration |
| `tally_tallygstregistration`<br>[tally.TallyGstRegistration](../../backend/apps/tally/models.py#L497) | Brand + connection / Tally projection | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)` | `UQ (connection, external_id) [uniq_tally_gst_registration_connection_external]` | Inherited via connection | GST registration sync and invoice configuration |
| `tally_tallystockmaster`<br>[tally.TallyStockMaster](../../backend/apps/tally/models.py#L528) | Brand + connection / Tally projection with retained mapping references | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)` | `UQ (connection, external_id) [uniq_tally_stock_master_connection_external]`<br>`Index (company, name)`<br>`Index (connection, name)` | Inherited via connection | Stock sync, master lookups and invoice preparation |
| `tally_tallystockmasterconfiguration`<br>[tally.TallyStockMasterConfiguration](../../backend/apps/tally/models.py#L587) | Brand + connection / StockFlow control and verification | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`item? → items.Item (PROTECT)`<br>`verified_stock_master? → TallyStockMaster (PROTECT)` | `UQ (connection, item) where Q(item__isnull=False, is_active=True) [uniq_active_stock_config_connection_item]`<br>`UQ (connection, category) where Q(item__isnull=True, category__gt='', is_active=True) [uniq_active_stock_config_connection_category]`<br>`UQ (connection) where Q(item__isnull=True, category='', is_active=True) [uniq_active_stock_config_connection_default]`<br>`Index (company, connection, mapping_status)`<br>`Index (connection, category, is_active)` | Inherited via connection, candidate for dataset-wide durable policy | Stock master configuration and invoice readiness |
| `tally_tallymappingrule`<br>[tally.TallyMappingRule](../../backend/apps/tally/models.py#L664) | Brand + connection / StockFlow control | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`ledger? → TallyLedger (PROTECT)`<br>`inventory_group? → TallyStockGroup (PROTECT)`<br>`stock_master? → TallyStockMaster (PROTECT)` | `UQ (company, connection, rule_name) [uniq_tally_mapping_rule_company_connection_name]`<br>`Index (company, connection, is_active) [idx_mapping_rule_active]` | Inherited via connection, candidate for direct dataset-wide mapping | Invoice mapping management and preview |
| `tally_tallytaxledgerrule`<br>[tally.TallyTaxLedgerRule](../../backend/apps/tally/models.py#L736) | Brand + connection / StockFlow control | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`ledger? → TallyLedger (PROTECT)` | `UQ (company, connection, rule_name) [uniq_tally_tax_ledger_rule_company_connection_name]`<br>`Index (company, connection, tax_kind, is_active) [idx_tax_ledger_rule_active]` | Inherited via connection, candidate for direct dataset-wide configuration | Tax ledger configuration and invoice validation |
| `tally_tallygstrate`<br>[tally.TallyGstRate](../../backend/apps/tally/models.py#L786) | Brand + connection / Rate projection (source recorded on row) | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`stock_master? → TallyStockMaster (CASCADE)`<br>`stock_group? → TallyStockGroup (CASCADE)` | `Index (company, connection, effective_from)`<br>`Index (connection, component, effective_from)` | Inherited via connection | GST rate sync and invoice tax calculation |
| `tally_tallystockdeductionauthorization`<br>[tally.TallyStockDeductionAuthorization](../../backend/apps/tally/models.py#L881) | Brand + connection / StockFlow retained authorization | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`authorized_by? → settings.AUTH_USER_MODEL (SET_NULL)`<br>`last_reviewed_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `UQ (company, connection) [uniq_tally_stock_deduction_auth_company_connection]`<br>`Index (company, connection, is_authorized)` | Inherited via connection | Stock deduction configuration and invoice gating |
| `tally_tallyagentgroupassignment`<br>[tally.TallyAgentGroupAssignment](../../backend/apps/tally/models.py#L935) | Brand + connection through group / StockFlow assignment | `company → business.Brand (CASCADE)`<br>`agent → agents.Agent (CASCADE)`<br>`group → TallyLedgerGroup (CASCADE)`<br>`created_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `UQ (group) [uniq_tally_group_owner]`<br>`UQ (company, agent, group) [uniq_tally_assignment_company_agent_group]`<br>`Index (company, agent)`<br>`Index (company, group)` | Inherited via group, Agent remains permanent | Group assignment administration and customer visibility |
| `tally_tallymanagementaudit`<br>[tally.TallyManagementAudit](../../backend/apps/tally/models.py#L980) | Brand + optional connection / StockFlow retained audit by intent | `company → business.Brand (CASCADE)`<br>`connection? → TallyCompanyConnection (CASCADE)`<br>`actor? → settings.AUTH_USER_MODEL (SET_NULL)`<br>`ledger? → TallyLedger (SET_NULL)`<br>`group? → TallyLedgerGroup (SET_NULL)`<br>`old_customer? → customers.Customer (SET_NULL)`<br>`new_customer? → customers.Customer (SET_NULL)`<br>`agent? → agents.Agent (SET_NULL)` | `Index (company, -created_at)`<br>`Index (connection, -created_at)` | Inherited via connection when present, otherwise tenant-wide with optional future lifecycle reference | Tally management audit |
| `tally_tallyoutstandingsnapshot`<br>[tally.TallyOutstandingSnapshot](../../backend/apps/tally/models.py#L1069) | Brand + connection / Tally snapshot history | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`sync_run → TallySyncRun (CASCADE)` | `UQ sync_run`<br>`Index (company, status, -snapshot_at)`<br>`Index (connection, status, -snapshot_at)` | Inherited via connection | Outstanding ingestion and snapshot reporting |
| `tally_tallycustomeroutstanding`<br>[tally.TallyCustomerOutstanding](../../backend/apps/tally/models.py#L1116) | Brand + snapshot and ledger / Tally snapshot line | `company → business.Brand (CASCADE)`<br>`snapshot → TallyOutstandingSnapshot (CASCADE)`<br>`ledger → TallyLedger (CASCADE)` | `UQ (snapshot, ledger) [uniq_tally_outstanding_snapshot_ledger]`<br>`Check Q(receivable_amount__gte=0) [tally_outstanding_receivable_non_negative]`<br>`Check Q(credit_amount__gte=0) [tally_outstanding_credit_non_negative]`<br>`Index (company, snapshot)`<br>`Index (ledger, -last_synced_at)` | Inherited via snapshot with a related ledger | Outstanding ingestion and customer balance lookup |
| `tally_tallybilloutstanding`<br>[tally.TallyBillOutstanding](../../backend/apps/tally/models.py#L1168) | Via snapshot and ledger / Tally snapshot detail | `snapshot → TallyOutstandingSnapshot (CASCADE)`<br>`ledger → TallyLedger (CASCADE)` | `UQ (snapshot, source_identity) [uniq_tally_bill_snapshot_source]`<br>`Index (ledger, due_date)`<br>`Index (bill_date)` | Inherited via snapshot with a related ledger | Outstanding ingestion and bill detail |
| `tally_tallyvoucher`<br>[tally.TallyVoucher](../../backend/apps/tally/models.py#L1211) | Brand + connection / Tally accounting mirror | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`sync_run? → TallySyncRun (SET_NULL)` | `UQ (connection, external_id) [uniq_tally_voucher_connection_external]`<br>`Index (company, voucher_date)`<br>`Index (connection, voucher_date)`<br>`Index (voucher_type)` | Inherited via connection | Voucher sync, payment mirrors and accounting reconciliation |
| `tally_tallyvoucherentry`<br>[tally.TallyVoucherEntry](../../backend/apps/tally/models.py#L1263) | Via voucher / Tally accounting mirror detail | `voucher → TallyVoucher (CASCADE)`<br>`ledger? → TallyLedger (SET_NULL)` | `UQ (voucher, line_index) [uniq_tally_voucher_entry_line]`<br>`Index (ledger, voucher)` | Inherited via voucher | Voucher ingestion and ledger reconciliation |
| `tally_tallyvoucherbillallocation`<br>[tally.TallyVoucherBillAllocation](../../backend/apps/tally/models.py#L1298) | Via voucher entry / Tally accounting mirror detail | `entry → TallyVoucherEntry (CASCADE)` | `UQ (entry, line_index) [uniq_tally_voucher_allocation_line]` | Inherited via voucher entry | Voucher ingestion and bill reconciliation |
| `tally_tallyvoucherbatch`<br>[tally.TallyVoucherBatch](../../backend/apps/tally/models.py#L1322) | Via run / StockFlow ingestion history | `run → TallySyncRun (CASCADE)` | `UQ (run, batch_index) [uniq_tally_voucher_batch_run_index]` | Inherited via sync run | Voucher upload and batch replay protection |
| `tally_tallysyncrun`<br>[tally.TallySyncRun](../../backend/apps/tally/models.py#L1346) | Brand + protected connection / StockFlow integration history | `company → business.Brand (PROTECT)`<br>`connection → TallyCompanyConnection (PROTECT)`<br>`agent? → TallyAgent (SET_NULL)` | `UQ sync_id`<br>`Index (company, status, -source_snapshot_at)`<br>`Index (connection, status, -source_snapshot_at)` | Inherited via connection | Sync start, ingest, finalize and history |
| `tally_tallysyncrequest`<br>[tally.TallySyncRequest](../../backend/apps/tally/models.py#L1405) | Brand + connection / StockFlow queue and history | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`requested_by? → settings.AUTH_USER_MODEL (SET_NULL)`<br>`sync_run? → TallySyncRun (SET_NULL)` | `Index (connection, status, requested_at)`<br>`Index (claim_expires_at)` | Inherited via connection | Sync control and connector poll |
| `tally_tallyinvoicesyncjob`<br>[tally.TallyInvoiceSyncJob](../../backend/apps/tally/models.py#L1433) | Brand + connection / StockFlow queue with Tally result evidence | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`order → orders.Order (PROTECT)`<br>`invoice? → orders.DispatchInvoice (PROTECT)`<br>`customer → customers.Customer (PROTECT)`<br>`ledger? → TallyLedger (PROTECT)`<br>`requested_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `UQ (connection, idempotency_key) [uniq_tally_invoice_job_idempotency]`<br>`Index (company, status, -created_at)`<br>`Index (connection, status, -created_at)` | Inherited via connection with invoice consistency checks | Invoice enqueue, poll, result and status |
| `tally_tallyinvoicesyncaction`<br>[tally.TallyInvoiceSyncAction](../../backend/apps/tally/models.py#L1542) | Brand + connection and job / StockFlow retained audit by intent | `job → TallyInvoiceSyncJob (CASCADE)`<br>`company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`actor? → settings.AUTH_USER_MODEL (SET_NULL)` | `Index (company, -created_at)` | Inherited via invoice sync job, align connection and Brand | Invoice job review and recovery audit |
| `tally_tallyledgersyncjob`<br>[tally.TallyLedgerSyncJob](../../backend/apps/tally/models.py#L1558) | Brand + connection / StockFlow queue with Tally result evidence | `company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`customer → customers.Customer (PROTECT)`<br>`ledger? → TallyLedger (PROTECT)`<br>`requested_by? → settings.AUTH_USER_MODEL (SET_NULL)`<br>`approved_by? → settings.AUTH_USER_MODEL (SET_NULL)` | `UQ (connection, idempotency_key) [uniq_tally_ledger_job_idempotency]`<br>`Index (company, status, -created_at)`<br>`Index (connection, status, -created_at)` | Inherited via connection with customer consistency checks | Ledger planning, enqueue, poll and result |
| `tally_tallyledgersyncaction`<br>[tally.TallyLedgerSyncAction](../../backend/apps/tally/models.py#L1633) | Brand + connection and job / StockFlow retained audit by intent | `job → TallyLedgerSyncJob (CASCADE)`<br>`company → business.Brand (CASCADE)`<br>`connection → TallyCompanyConnection (CASCADE)`<br>`actor? → settings.AUTH_USER_MODEL (SET_NULL)` | `Index (company, -created_at)` | Inherited via ledger sync job, align connection and Brand | Ledger job review and recovery audit |
| `tally_tallysyncbatch`<br>[tally.TallySyncBatch](../../backend/apps/tally/models.py#L1649) | Via run / StockFlow ingestion history | `run → TallySyncRun (CASCADE)` | `UQ (run, batch_index) [uniq_tally_sync_batch_run_index]` | Inherited via sync run | Master upload and batch replay protection |

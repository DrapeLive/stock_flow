# StockFlow–Tally Phase 1B — Commercial record relationships and database integrity

## 1. Executive summary

Phase 1B adds nullable, protected dataset references to Customer, Order, DispatchInvoice and TallyCompanyConnection. PostgreSQL validates tenant and dataset relationships, prevents ordinary reassignment, and retains bound connections. The new links start null for existing records. Local verification used synthetic data and an isolated database. The Phase 0 outbound write hold remains in force.

## 2. Initial repository state

The work started at `363d75c` with existing local changes, including the Tally app and Phase 1A additions. Phase 1A already implemented Brand ownership, standalone and Tally modes, three dataset states, and PostgreSQL uniqueness for the active dataset and verified GUID. Phase 1B reuses that model, its verified identity type and tenant-scoped service. [Integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md) · [Phase 0](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md) · [Phase 0B](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md) · [Phase 1A](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md)

## 3. Direct versus inherited ownership analysis

The Phase 1A report proposed inheriting Order ownership from Customer and invoice ownership from Order. The Order API accepts a customer field, partial dispatch creates another Order with a `split_from` reference, and invoice generation walks that ancestry to allocate the invoice number. A dispatch invoice stores three links that can otherwise diverge: the root order, the shipment order, and the customer. A direct immutable dataset on each root makes those links independently checkable, lets later scoping use indexed IDs, and keeps a customer or connection edit from moving financial history. [Order serializer](../../backend/apps/orders/serializers.py) · [Partial dispatch](../../backend/apps/orders/views.py) · [Invoice generation](../../backend/apps/tally/services.py)

Line items, order logs, viewed-order markers and invoice audit records already hang from one commercial root. They inherit its ownership. Tally projections and processing history inherit via TallyCompanyConnection, directly or through a group, run, snapshot, voucher, entry or job. Keeping those paths avoids extra dataset FKs and preserves the technical source of imported records.

## 4. Final relationship architecture

| Direct root | Tenant or accounting consistency |
|---|---|
| Customer | Dataset Brand equals explicit customer company. Optional agent Brand and either direction of a Tally ledger link must agree. |
| Order | Customer and split parent agree with the order dataset. The order agent and referenced permanent inventory belong to the dataset Brand. |
| DispatchInvoice | Original order, dispatch order and customer agree with the invoice dataset. A bound invoice also requires the same customer on both orders. |
| TallyCompanyConnection | Company equals dataset Brand, mode is TALLY, and the verified observed GUID agrees with the dataset and connection. |

Brand, users, agents, agent-item links, items, categories, variants, size quantities, images and QR codes have no dataset FK. Existing Brand, company, customer and order links remain in place. The four commercial roots use null to represent legacy unattributed ownership.

## 5. Database relationship diagram

```mermaid
flowchart TD
    B[Brand] --> D[CommercialDataset]
    B --> U[User and Agent]
    B --> I[Permanent inventory]
    D -->|nullable protected| C[Customer]
    D -->|nullable protected| O[Order]
    D -->|nullable protected| V[DispatchInvoice]
    D -->|nullable protected| T[TallyCompanyConnection]
    C --> O
    O -->|original and dispatch| V
    C --> V
    O --> L[Order items, logs and view markers]
    I --> L
    V --> A[Invoice audit]
    T --> H[Accounting masters, vouchers, balances and sync history]
    H -->|ledger association| C
```

## 6. New model fields

- `dataset` is a nullable FK to `business.CommercialDataset` on all four roots. Django uses `PROTECT` and supplies an index on each FK. It is editable only through internal code.
- The connection also stores nullable `dataset_observed_guid`, `dataset_verified_at`, `dataset_verification_connector` and `dataset_verification_source`. The connector UUID is retained as evidence independently of token rotation or credential cleanup.
- Customer and Order serializers exclude the new internal field. Dispatch invoice and connection API payloads use their existing explicit fields.

## 7. Database constraints and their guarantees

Standard FKs enforce dataset existence and prevent an owner row from disappearing while it is referenced. The previous active-dataset and verified-GUID indexes remain. Django field checks cannot traverse joined rows, and a composite FK solution would need duplicated tenant or dataset columns across several parents, adapters for nullable legacy records, and separate guards for approval and history. Model validation would miss queryset updates, bulk writes and direct SQL. A reversible PostgreSQL trigger migration applies the joined checks on the actual write paths.

| Guard | Guaranteed on PostgreSQL |
|---|---|
| Customer and ledger | Same Brand for the bound customer and assigned agent. Matching ledger dataset in either direction. Standalone customers cannot acquire a Tally accounting link. |
| Order and order item | Same dataset through customer and split ancestry. Same-Brand agent and inventory, with item–variant consistency. Detached item references can still retain line snapshots. |
| Invoice | Dataset consistency for all three commercial parents. Bound invoice parent links stay fixed. Persisted nonempty approved snapshots and bound approved invoice snapshots cannot be overwritten. |
| Connection and direct accounting children | Complete evidence and Tally GUID match on binding. Binding and evidence are immutable. Bound connections reject hard deletion. Direct accounting children cannot move into or out of a bound connection via reassignment. Bound jobs check their customer and relevant order, invoice and ledger ownership. |
| Reverse parent changes | Dataset Brand, mode and GUID evidence are fixed. A tenant transfer or parent change on User, Agent, Item or ItemVariant cannot invalidate existing bound associations. |

The triggers run for normal database INSERT, UPDATE and protected connection DELETE operations, including Django bulk operations. Cross-table checks and reverse guards use the project's default PostgreSQL READ COMMITTED isolation. Guarded relationship writes fail closed at higher isolation levels because they require a current committed snapshot after waiting on parent locks. SQLite supplies the nullable schema and ordinary foreign keys. Its test suite exercises legacy behavior, and the internal relationship establishment services require PostgreSQL.

## 8. Application-level integrity protections

The internal customer creation and connection binding functions receive a Brand already authorized by the caller, scope lookups to it, take row locks, and map named database guard failures to validation errors. Unrelated constraint failures propagate normally. The standard Order create path derives ownership from the authorized customer, and dispatch copies the original dataset into the remainder order and new invoice. Existing customer publication derives the dataset for newly created customers from the scoped connection. Existing draft and invoice endpoints retain their current tenant authorization.

Manual and automatic ledger matching compare the dataset. Invoice approval and enqueue prevent an owned invoice from using a different connection. Legacy company-pick fallback remains limited to unattributed commercial roots and connections. The existing legacy customer transition excludes attributed records. These checks apply to associations on specific write paths. Ordinary list, detail and realtime reads still use the existing tenant scope.

## 9. Historical ownership protections

PostgreSQL rejects dataset changes on all three business roots, including an ordinary update from null to non-null. Bound orders also retain their customer and split ancestry. Bound invoices retain their customer and both order links. Existing frozen approval JSON cannot be overwritten through ordinary updates. Legacy invoices that only have the historical empty approval placeholder retain their existing behavior. Legitimate initial approval can still establish a snapshot.

The connection guard prevents clearing or replacing its dataset and evidence. A connection with existing history cannot be bound for the first time through Phase 1B, because doing so would implicitly attribute inherited history. A future attribution or correction procedure requires a separate authorized and audited migration. Permanent catalog quantities and existing snapshots were preserved in the rehearsal.

## 10. Trusted company identity design

The internal attestation requires an authorized Brand ID, its connection ID, a nonzero UUID independently observed in Tally XML, a timezone-aware observation timestamp, the `CONNECTOR_XML` source, and the authenticated registered connector's UUID. The observation must be within ten minutes and cannot be dated in the future. The active, nonrevoked connector must belong to the same connection. The expected UUID in the existing external ID is checked independently of the legacy display name or `verified_company_identifier`.

Existing connector and admin request payloads cannot issue these attestations. An authorized production observation path still needs to bind XML observation, authenticated reporter and precise byte or run provenance. Tests use synthetic observations. The database validates and retains the claim's shape and consistency. Cryptographic or external provenance relies on the future trusted server issuer.

## 11. Connection binding rules

The binding service accepts an explicitly scoped connection and dataset, locks both, validates and locks the connector registration, and persists the attestation as part of the same transaction. It requires a TALLY dataset with the same verified GUID and excludes archived destinations. The first binding requires a connection without retained commercial history. Repeating a valid bind to the same dataset preserves the initial evidence. Binding does not change lifecycle or enable outbound operations. Connection availability, replacement and re-pairing behavior remain future lifecycle concerns.

## 12. Connection deletion and historical preservation analysis

| Connection dependent | Existing Django deletion behavior |
|---|---|
| TallyLedgerGroup, TallyLedger, TallyManagementAudit | CASCADE from connection. Protected ledger references from imported customer or sync jobs can independently block deletion. |
| TallySyncRun | PROTECT on the connection, which already blocks deletion when a run exists. |
| TallyInvoiceSyncJob, TallyLedgerSyncJob | CASCADE from connection. Associated actions also cascade. A job's protected order, invoice, customer and ledger references protect those parents. |
| TallyOutstandingSnapshot and TallyVoucher | CASCADE from connection, with further cascades to snapshot lines and voucher entries and allocations. |

The administrative delete endpoint retains its earlier checks and rejects a bound connection immediately. The database also rejects direct hard deletion of any bound connection, rolling back ORM cascades if they were attempted. Connection retirement should keep the connection row, retain its original dataset and inherited history, and withdraw the old connector's ability to claim future work. That lifecycle is deferred. [Existing schema inventory](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md#appendix-existing-model-inventory)

## 13. Migration files and dependency graph

```mermaid
flowchart LR
    B[business 0004] --> C[customers 0013]
    B --> O[orders 0024]
    B --> T[tally 0040]
    C0[customers 0012] --> C
    O0[orders 0023] --> O
    T0[tally 0039] --> T
    C --> G[business 0005 PostgreSQL guards]
    O --> G
    T --> G
```

The three schema migrations depend on Phase 1A and each app's previous leaf. The guard migration depends on all three and reverses before any of their columns are removed. There is no cycle and no data backfill. [Customers migration](../../backend/apps/customers/migrations/0013_commercial_dataset.py) · [Orders migration](../../backend/apps/orders/migrations/0024_commercial_dataset.py) · [Tally migration](../../backend/apps/tally/migrations/0040_commercial_dataset.py) · [PostgreSQL guards](../../backend/apps/business/migrations/0005_commercial_relationship_guards.py)

## 14. Migration SQL and locking implications

PostgreSQL `sqlmigrate` showed nullable ADD COLUMN DDL, deferrable FK creation and regular `CREATE INDEX` on each dataset reference. There is no table rewrite for a nullable column with no default. The FK operations can validate the existing relation and require locks on both the root table and the dataset table. The regular index builds scan the roots, including rows with null dataset IDs. PostgreSQL holds the DDL locks to commit, and those locks can block concurrent access. Installing triggers also takes table locks on the participating tables. Trigger installation does not scan or alter existing rows.

The SQL preview showed 31 row triggers, including the shared guard attached to direct accounting children. The intermediate schema revisions provide nullable columns before the database triggers are installed. Use the complete migration graph before starting any dataset-aware writers. Local migration timings do not establish a production lock budget.

## 15. Before-and-after migration evidence

The rehearsal reverted a disposable PostgreSQL 18.6 database to the prior migration leaves, seeded historical Django models, applied Phase 1B, reversed it, and restored the latest schema for the test runner. The fixture includes a standalone and an integrated tenant, two Tally GUIDs, incomplete customer ownership, two assigned agents, historical jobs, and a partial dispatch with a remainder order.

All four new dataset references and all four new evidence fields were null after migration. The standalone customer, original order and remainder endpoints returned 200. The ambiguous customer returned 404. The test compared full rows across 21 existing tables before, after and after rollback.

| Synthetic evidence from the final PostgreSQL run | Before / forward / rollback |
|---|---|
| Full row-set SHA-256 | `8e5d67e5b774d47b3c8a13de393417a71f0709288fe497c953c311e1dccbbe04` in all three states |
| Customer IDs | `776, 777, 778, 779` |
| Order IDs | `553, 554, 555, 556` |
| Partial dispatch | Remainder `556` retains `split_from_id=553` |
| Connection IDs | `938, 939` |
| Stock by size row | `159 → 13`, `160 → 26` |
| Invoice 130 item snapshot SHA-256 | `76ea9f39a170b912164c94272010f2b36c71462f6909b39f71ed8bca130a7d24` |
| Invoice 130 approved snapshot SHA-256 | `44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a` |
| Invoice 131 item snapshot SHA-256 | `0aadcad1ed95d9f2e38f4126d09db529cfa594a59578cd2d06046324e9a9ec61` |
| Invoice 131 approved snapshot SHA-256 | `f1dc3014e8854aea52b00878ca84186f2121f9ce06cdbc79d0bdef950c247162` |
| Job and run states | Invoice job `38 NEEDS_REVIEW`, ledger job `9 VALIDATION_ONLY`, sync run `113 COMPLETED` |
| Dataset states | `38, 39, 40` all PREPARING |

| Existing models | Identical count per model at each checkpoint |
|---|---:|
| User, Customer, Order | 4 |
| CommercialDataset, OrderItem | 3 |
| Brand, Agent, AgentItem, Item, ItemVariant, ItemVariantSize | 2 |
| DispatchInvoice, DispatchInvoiceAudit, TallyCompanyConnection | 2 |
| ItemCategory, OrderLog, TallyLedger, TallyLedgerGroup | 1 |
| TallyInvoiceSyncJob, TallyLedgerSyncJob, TallySyncRun | 1 |

## 16. Existing record preservation

The rehearsal compares primary keys, foreign keys, stock quantities, both invoice snapshot hashes, approval and order status, ledger and connection references, job states, and dataset lifecycle states. Equality of complete pre-existing rows demonstrates that migration did not change inventory, assign owners, archive old records, or activate a dataset. [Rehearsal fixture and assertions](../../backend/apps/business/test_commercial_relationship_migration.py)

## 17. New automated tests

- Seven PostgreSQL tests cover tenant and dataset identity, agent and inventory graphs, direct and bulk ORM writes, approved snapshot preservation, partial dispatch, bound connection deletion, and fail-closed trusted evidence.
- Two independent-session tests exercise a binding race with accounting history creation and a customer creation race with an agent tenant transfer. Both require evidence of actual lock contention.
- One PostgreSQL test runs the complete forward and reverse migration on historical fixtures. The Phase 1A rehearsal still checks its original tables and standalone API behavior while accounting for the new migration leaves. [Relationship tests](../../backend/apps/business/test_commercial_relationships.py) · [Phase 1A rehearsal](../../backend/apps/business/test_dataset_migration.py)

## 18. Exact test commands and results

Django ran from `backend/`. The isolated wrapper loads local settings, sets synthetic test values and disabled Tally write flags, and runs `./.venv/Scripts/python.exe manage.py test --settings=phase0_isolated_settings --noinput`. The PostgreSQL switch uses an initialized loopback-only cluster and applies all migrations. The default uses in-memory SQLite.

```powershell
$p = Join-Path $env:TEMP 'stockflow-phase1b-local'
& (Join-Path $p 'test.ps1') -Postgres apps.business --verbosity=2
& (Join-Path $p 'test.ps1') -Postgres apps.business apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') apps.business apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'makemigrations.ps1') -Postgres business customers orders tally --check --dry-run
& (Join-Path $p 'sqlmigrate.ps1') -Postgres customers 0013
& (Join-Path $p 'sqlmigrate.ps1') -Postgres orders 0024
& (Join-Path $p 'sqlmigrate.ps1') -Postgres tally 0040
& (Join-Path $p 'sqlmigrate.ps1') -Postgres business 0005
& (Join-Path $p 'sqlmigrate.ps1') -Postgres business 0005 --backwards
```

Connector command from the repository root

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
```

Flutter command from `mobile/`

```powershell
flutter test --no-pub test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart
```

| Suite | Phase 1A baseline | Phase 1B final result |
|---|---|---|
| Broad PostgreSQL | 718 passed | 728 passed, zero skipped or failed |
| Broad SQLite | 701 passed, 17 skipped | 701 passed, 27 skipped, zero failures |
| Windows connector | 206 passed, one skipped | 206 passed, one skipped, zero failures |
| Flutter targeted | 17 passed | 17 passed, zero failures |

All 20 business tests, including the PostgreSQL rehearsals and relationship races, passed within the final PostgreSQL suite. SQLite includes 10 additional PostgreSQL-only skips. The migration check found no pending model changes. Forward and reverse PostgreSQL SQL previews succeeded.

The Windows connector and Flutter required no source changes because the new fields and evidence binding are internal. The connector skip is the live Tally read-only smoke test. The first focused PostgreSQL run surfaced a missing required timestamp in a new synthetic sync-run fixture. The fixture was corrected without changing application behavior.

## 19. PostgreSQL integrity and concurrency verification

The database rejects cross-dataset bulk inserts and updates, invalid reverse ledger associations, a foreign inventory variant, an agent or item ownership change that would invalidate an established relationship, and protected deletion. Competing writes were observed waiting in PostgreSQL. The history insert won the first-binding race and kept the connection unbound. The attributed customer creation won the agent transfer race and kept the original tenant owner. The losing write in each race was rejected under the named relationship guard.

## 20. Remaining legacy attribution issues

Legacy connection names and aliases still lack independently verified company identity. Some customers can be traced to a legacy agent and others have ambiguous ownership. Existing customers, orders, invoices, accounting projections and job history remain unattributed. Phase 2 requires preserving the existing IDs, ownership evidence and snapshots while resolving those cases.

## 21. Remaining risks and blockers

- The database supports the explicit root and association invariants listed above. Deeper Tally projection links such as voucher entry and balance line consistency still use their existing ingestion rules and FK parents. They need review before treating all projections as fully isolated.
- Database shape checks cannot authenticate an XML observation. Real binding needs the trusted observation workflow and its audit provenance.
- The triggers add row-lock coordination to related writes. Concurrent operations with conflicting lock order may be rolled back by PostgreSQL. Production DDL lock duration, new-write throughput and lock ordering under real workloads were outside this synthetic rehearsal.
- Phase 1C must scope reads and realtime events when a tenant has mixed dataset populations. The current Brand-first endpoints were retained for compatibility with all-null legacy data.

## 22. Rollback considerations

Reversing removes the triggers, functions, four FKs and indexes, and four verification evidence fields. On the rehearsed population, existing business rows, snapshots and stock remain unchanged. If populated ownership is present, rollback discards those associations and verification evidence even though Phase 1A dataset rows and business records remain. Take an explicit preservation decision before reversing populated schema. DDL locks also apply to reversal.

## 23. Phase 1B acceptance checklist

- [x] Nullable protected links and tenant and dataset integrity for the four commercial roots.
- [x] Permanent stock and agents remain independent of dataset ownership.
- [x] Historical ownership and approved snapshots protected through ordinary writes.
- [x] Connection binding requires scoped verified evidence and cannot attribute retained history.
- [x] Additive migrations and rollback rehearsed using synthetic data on PostgreSQL.
- [x] Legacy standalone and Tally operations passed relevant regressions, including Phase 0 security and write containment.
- [x] No production access, deployment, commits, pushes, actual Tally writes or Phase 1C implementation.

**Phase 1B status** PASS.

**Phase 1C readiness** GO for separately authorized development.

### Files modified

- [Customer model](../../backend/apps/customers/models.py), [customer serializer](../../backend/apps/customers/serializers.py), [order and invoice models](../../backend/apps/orders/models.py), [order serializer](../../backend/apps/orders/serializers.py), and [order dispatch and approval](../../backend/apps/orders/views.py).
- [Dataset service](../../backend/apps/business/datasets.py), [Tally connection model](../../backend/apps/tally/models.py), [binding](../../backend/apps/tally/dataset_identity.py), [customer workflow](../../backend/apps/tally/customer_workflow.py), [accounting services](../../backend/apps/tally/services.py) and [Tally admin views](../../backend/apps/tally/views.py).
- Four [migrations](#13-migration-files-and-dependency-graph), relationship tests, Phase 1A and 1B rehearsal tests, this report, and refreshed Graphify artifacts.

## 24. Proposed Phase 1C scope

Add dataset-aware query and mutation context for customer, order and invoice APIs and for realtime delivery. Define explicit handling for unattributed legacy rows, and test reads in a Brand with two populated synthetic datasets. Keep historical attribution in Phase 2 and switching, restoration, archive UI and retirement in later lifecycle work.

# StockFlow–Tally Phase 2A historical ownership analysis

## 1. Executive summary

Phase 2A **PASS** for the authorized synthetic scope. It implements an internal read-only analyzer, a canonical historical attribution manifest, and a structured comparison against a new snapshot. The service identifies supported destinations and separates uncertain ownership, conflicts, switch blockers and preservation drift. Its validation used disposable PostgreSQL and synthetic data. Actual historical attribution remains **NO-GO**.

## 2. Initial repository state

The work began at HEAD `363d75c` with the preceding phases and other local changes already in the working tree. The source on disk governed the analysis. The architectural review used the [integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md), [security and tenant isolation report](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md), [regression stabilization report](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md), [dataset foundation](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md), [relationship guards](PHASE_1B_COMMERCIAL_RECORD_RELATIONSHIPS_REPORT.md), [query authorization](PHASE_1C_DATASET_QUERY_AUTHORIZATION_REPORT.md), [architecture verification](PHASE_1D_ARCHITECTURE_VERIFICATION_REPORT.md), [cutover safety](PHASE_1E_CUTOVER_SAFETY_REPORT.md), [historical attribution design](PHASE_2_HISTORICAL_ATTRIBUTION_DESIGN.md) and [read-only Tally verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md).

## 3. Existing historical ownership graph

```mermaid
flowchart TD
    B["Brand holds workspace marker and revision"]
    D["CommercialDataset under Brand"]
    C["Customer"]
    O["Order and split ancestry"]
    I["DispatchInvoice"]
    T["TallyCompanyConnection"]
    B --> D
    D -- "nullable protected FK" --> C
    D -- "nullable protected FK" --> O
    D -- "nullable protected FK" --> I
    D -- "nullable protected FK" --> T
    C --> O
    O --> I
    C --> I
    O --> O1["Lines, order logs, viewed markers"]
    I --> I1["Invoice audits"]
    T --> TP["Masters, configuration, ledgers, groups and assignments"]
    T --> TF["Runs, requests, batches, balances, vouchers, jobs and actions"]
    T --> TE["Registered connector and challenge evidence"]
    C --- TP
    I --- TF
    B --> P["Users, agents, assignments and permanent inventory"]
    P -. "validate Brand without joining components" .-> O1
```

Direct ownership resides on Customer, Order, DispatchInvoice and TallyCompanyConnection. Customer and order links constrain each other, and invoice ownership depends on the customer and both orders. The corresponding descendants include `OrderItem`, `OrderLog`, `UserViewedOrder` and `DispatchInvoiceAudit`. Stock, images, QR codes, item categories, variants, users, agents, assignments, transport lookups and permanent settings remain independent. Connector credentials and challenges serve technical authentication and audit. Realtime rows retain their original recorded scope and need no new dataset foreign key.

Accounting descendants are enumerated in section 9. The read model follows the explicit FKs and the Phase 1B and 1D guards. Brand revision, challenge consumption and evidence retention follow the Phase 1E PostgreSQL guards. [Commercial models](../../backend/apps/business/models.py) · [Orders and invoices](../../backend/apps/orders/models.py) · [Accounting models](../../backend/apps/tally/models.py) · [Ownership guards](../../backend/apps/business/migrations/0005_commercial_relationship_guards.py) · [Projection guards](../../backend/apps/business/migrations/0006_accounting_projection_guards.py) · [Workspace guards](../../backend/apps/business/migrations/0008_workspace_guards.py)

## 4. Evidence policy

| Evidence level | Application |
| --- | --- |
| Verified | An already consistent guarded ownership relationship or a consumed registered-connector observation with an exact Brand, connection, expected and observed GUID, evidence source, bounded server-time window and digest. Verification retains the observation's actual scope. |
| Corroborated | A viable unassigned component supported by current trusted identity and consistent historical records. The analyzer requires matching immutable approved invoice provenance for Tally order history and verifies each connected root and ledger edge. |
| Insufficient | Legacy null ownership, a bare UUID, alias, current ledger, current company observation without historical coverage, unsupported historical format, or only weak evidence. These cases remain in review. |
| Conflicting | Contradictory Brand, dataset, ancestry, ledger, connection, voucher, or historical GUID evidence. No destination is proposed. |

Names, GSTIN, phone numbers and connector installation identity supply no accounting ownership by themselves. A customer source label, import timestamp, present assignment or current ledger cannot by itself assign an order. Identity evidence and snapshots are evidence inputs for review. Their hashes serve comparison.

## 5. Analyzer implementation

`analyze_historical_ownership(actor_id=…, brand_id=…)` reads scoped projections, validates links and classifies components. `validate_historical_manifest` re-runs the same analysis to report drift. Both are internal. There is no REST, admin, task, management command or persistent manifest storage path. [Analyzer](../../backend/apps/business/historical_ownership.py) · [Scoped source projections](../../backend/apps/business/historical_sources.py)

## 6. Tenant authorization design

The service checks an active persisted administrator with membership in the exact requested Brand from inside its snapshot. Another Brand, a Brand-less administrator, an agent and invalid IDs do not authorize reads. Internal callers must derive the actor ID from trusted identity. Explicitly foreign rows discovered along broken edges are omitted and scoped references are redacted. Local records retain reason codes and aggregate redaction counts. Fully unanchored legacy rows cannot be associated with one tenant through these reads and are outside its census.

## 7. Customer classification rules

Scope includes explicit company, legacy agent Brand, dataset owner, forward ledger and reverse ledger or job evidence. An otherwise unowned customer exposed through a legacy agent remains unresolved. Conflicting explicit and inherited ownership, incompatible direct and reverse links, and evidence for more than one company produce review. A Tally proposal requires explicit tenant anchors, imported source and timestamp, a valid forward ledger and corroborated historical invoice evidence for connected orders. Existing compatible standalone roots provide positive standalone evidence. Duplicate names and contact information do not merge customers.

## 8. Order and invoice classification rules

The analyzer checks customers, agents, inventory and variant edges, split roots and cycles, order logs, viewed markers, invoice audits and original/dispatch ancestry. Approved invoice JSON must supply recognizable frozen invoice, customer, original order, dispatch order, connection, ledger and GUID fields consistent with the surrounding rows. Changes are detected by a hash of the complete approved snapshot. An unsupported shape needs review. Invoice job checks include customer, connection, ledger, order and invoice consistency, frozen identity agreement, outcome state and duplicate external voucher identifiers within a connection. In-progress orders and uncertain job outcomes become readiness findings.

## 9. Accounting projection classification rules

| Inherited through | Projections |
| --- | --- |
| Technical connection | Ledger groups and ledgers, stock groups and masters, UOMs, voucher types, GST registrations and rates, mapping and tax rules, stock master configuration and deduction authorization |
| Related account/data parent | Group-to-agent assignment and management audit, outstanding snapshots and customer/bill lines, vouchers and their run, ledger entries and bill allocations |
| Sync request, run and job ancestry | Master requests and runs, ledger/voucher batches, invoice and ledger sync jobs and actions |
| Registered connector challenge | Connector provenance and CompanyIdentityChallenge/Evidence, retained as technical evidence |

Cross-connection edges, group cycles, unresolvable parents and inconsistent mappings require review. For an unbound connection, the analyzer requires at least one corroborating approved historical invoice, exact accepted observation and coverage of its other financial records. The covered records are the frozen invoice's referenced ledger and jobs agreeing with the frozen invoice. Existing runs, vouchers, snapshots and unexplained projections lack independent historical GUID coverage in this schema. Their presence prevents a single-company proposal even after a current verification. Conflicting accepted and mismatched observations, or differing historical GUIDs, can indicate connection reuse. Existing verified bindings remain constraints.

## 10. Graph component design

Components follow customer, order, split, invoice, item/log/view, audit, ledger-link and job edges. An invoice contradiction can block the whole affected component. Shared permanent agents and inventory do not connect components. Shared technical connections constrain identity separately from the customer graph. Independent accounting projections retain their own classifications, with the connection history evaluated as a separate aggregate. A connection-level identity conflict can constrain several components without joining their record sets.

## 11. Dataset destination planning

Supported outcomes are an existing verified dataset ID, a proposed Tally dataset keyed by the verified GUID, inherited technical evidence, or manual review. An existing standalone root can establish a standalone destination. Current schema evidence cannot substantiate a new legacy standalone dataset solely from null attribution, so unproven legacy populations remain in review. A referenced dataset's status stays visible in the manifest. References to PREPARING or ARCHIVED datasets are descriptive and confer no authority to assign, activate or move records.

## 12. Manifest format and digest calculation

Schema version 1 and analyzer version 2A.1 include authorized Brand, workspace revision, managed timestamp, dataset states, connection evidence references, graph component IDs, records and related parents, current and proposed ownership, stable reason codes, counts and readiness. Canonical JSON uses sorted object keys, UTF-8 and compact separators. Stable component IDs hash sorted model/ID membership. A SHA-256 digest covers the attribution evidence, excluding the digest field and independent preservation checkpoint. The format has no volatile generation timestamp. Credentials, raw XML, customer contact and tax identifiers, and unrestricted invoice snapshots are excluded.

## 13. Stale-manifest detection

A fresh scoped analysis compares added and removed keys, changed row evidence and parent fields, changed company observation rows, dataset states, connection histories and current revision. A separate checkpoint reports changed stock or other preservation evidence. For example, a stock quantity adjustment invalidates the preservation checkpoint without making the historical ownership digest stale. Digest validation is an integrity check. Formal approval and the eventual locked revalidation remain separate controls.

## 14. Read-only transaction verification

PostgreSQL starts the service's top-level transaction with `REPEATABLE READ, READ ONLY` before authorization reads. A test checked both server settings, inspected the SQL trace and confirmed that an insert committed by an independent synthetic writer remained invisible until the next analysis. The analyzer contains no writes, signals, outbox, transport or notification calls. SQLite compatibility uses its ordinary read transaction. It is not evidence of PostgreSQL transaction guarantees.

## 15. Synthetic manifest examples

The example is exported from a test fixture with one authorized Brand, one accounting connection, a consumed GUID observation, a linked imported customer, two orders in a split chain, and one frozen invoice. Six records have a deterministic proposed Tally destination and three technical records are retained for inherited evidence. No dataset is created. The example digest is `8e6222151d5bb1f59bd55370ee26e9428713bf08191f3760254735e73804cad8`. Supplemental tests cover an existing standalone dataset, existing Tally destination, unresolved legacy customers and a contradictory component. [Synthetic manifest](examples/PHASE_2A_SYNTHETIC_ATTRIBUTION_MANIFEST.json)

## 16. Preservation evidence

The manifest reports root IDs, relationship and inventory fingerprints, approved and item snapshot hashes, permanent and commercial counts, and job IDs and states. Agent IDs, assignments, catalog IDs and quantities contribute to the permanent checkpoint. Synthetic tests compared source rows before and after analysis and verified isolated staleness behavior for stock, a missing record and an altered frozen payload. Pre-guard corruption scenarios were simulated in the read projection. The live PostgreSQL triggers remained in effect.

## 17. Cutover blocker classification

Attribution findings cover unreviewed or conflicting ownership and foreign relationships. Company-switch findings cover unfinished draft, pending, editing, packing and dispatch state, unapproved invoices, master work, unresolved outbound jobs and uncertain or pending Optional vouchers. Production findings identify the unverified client rollout and live Tally prerequisites. Historical partial dispatch logs and outstanding balance rows are informational. A still-open split remainder is a switch blocker.

## 18. Legacy visibility and migration sequencing plan

Legacy screens continue to use authorized null-dataset records until an approved commercial pause. Dry-run manifests and review happen in advance. A future approved transaction stages the entire graph, revalidates preserved state, and commits any operational legacy attribution together with the authorized dataset and first-managed workspace transition. Assigning visible active business roots to PREPARING before that boundary would hide them from ordinary screens. Keep archived and foreign data under their existing access boundary. A failure before commit restores legacy visibility through rollback. After commit, preserve the monotonic marker and revalidate any proposed recovery with newer dependencies.

## 19. Performance measurements

The synthetic scale sample analyzed 1,000 customers and 2,000 orders with 51 SQL statements, the same count as the empty fixture. The broad run measured 0.308 seconds and the focused acceptance run measured 0.365 seconds on loopback PostgreSQL 18.6. Projection fetches use 1,000-row iterator chunks. The analysis retains rows, edges and the manifest in memory, so batching fetches does not bound total memory. Runtime also depends on join selectivity, invoice payload size and graph size. No production throughput, index sizing or memory capacity was measured.

## 20. Files modified

- `backend/apps/business/historical_sources.py`, `historical_ownership.py` and `test_historical_ownership.py`.
- This report, the synthetic JSON example, and the Phase 2B secure executor design under `docs/tally/`.
- Generated `graphify-out/` knowledge graph.

Windows connector, Flutter and PWA production code were outside the changed files.

## 21. Database migration requirements

No database migrations or database roles are introduced. The analyzer uses existing Phase 1E fields and tables. The underlying broad suites exercise the previous PostgreSQL migrations and concurrency tests.

## 22. Exact test commands and results

| Suite | Phase 1E baseline | Phase 2A result |
| --- | ---: | ---: |
| Broad Django, PostgreSQL 18.6 | 773 passed | 784 passed |
| Broad Django, SQLite | 728 passed and 45 skipped | 737 passed and 47 skipped |
| PostgreSQL focused acceptance, including 11 analyzer tests and existing migration and concurrency tests | — | 28 passed |
| Migration drift | — | No changes detected |
| Windows connector, desktop build, Flutter, PWA and TypeScript | Prior results in Phase 1E | Unchanged production code. These suites were outside the Phase 2A regression run. |

The SQLite skips require PostgreSQL trigger, migration, planner or isolation behavior. The two new skips cover the analyzer's PostgreSQL transaction and performance checks. The runners used a fresh scoped loopback cluster and separate disposable test databases. They invoke `manage.py test --settings=phase0_isolated_settings --noinput` with explicit Phase 0 write and import holds.

```powershell
# From backend/
$runner = (Get-Content "$env:TEMP/stockflow-phase2a-current.txt" -Raw).Trim()
$env:STOCKFLOW_PHASE2A_EXPORT_EXAMPLE = '1'
& "$runner/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/focused/test.ps1" -Postgres apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
$env:STOCKFLOW_PHASE2A_EXPORT_EXAMPLE = '0'
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/makemigrations.ps1" -Postgres --check --dry-run

# From the repository root
graphify update .
git diff --check
```

## 23. Remaining risks and blockers

A current connector observation cannot verify older unscoped runs or financial projections. Unanchored records need separate reconciliation. The analyzer cannot prove provenance against a compromised registered connector. The deliberately conservative rules may create substantial review work. An authorized production-data review, actual read-only identity verification, rollout rehearsal and a preserved rollback plan remain separate decisions.

## 24. Phase 2B executor prerequisites

Require independently approved scope and digest, a short-lived restricted executor role, safe fixed search path, transaction-bound exact authorization, complete graph validation and independently reviewed trigger integration. Preserve append-only approval and execution evidence. Multi-root null-to-target attribution must validate staged final relationships before making an atomic change. [Design-only Phase 2B security plan](PHASE_2B_SECURE_ATTRIBUTION_EXECUTOR_DESIGN.md)

## 25. Phase 2A acceptance checklist

- Read-only Brand authorization, deterministic classification, canonical manifests and stale detection are implemented.
- Synthetic examples cover positive, insufficient and contradictory evidence. PostgreSQL runs include preservation, transaction isolation and concurrency checks.
- Existing Tally write controls and integrity triggers were exercised by the regression suite.
- Actual attribution, Tally verification and production access are outside this phase. Phase 2B implementation requires explicit authorization.

**Phase 2A** — PASS on synthetic fixtures. **Phase 2B development** — Design-ready for isolated synthetic work upon explicit authorization. **Actual historical attribution** — NO-GO pending the separately approved prerequisites.

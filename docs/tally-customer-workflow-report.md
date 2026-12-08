# StockFlow / XL Apparals: Tally-managed customer workflow

## Skills
Karpathy Guidelines was read from `.opencode/skills/karpathy-guidelines/SKILL.md`
and applied through scoped edits, explicit identity rules and regression checks.
Ponytail was not found in repository or installed skill locations and was not used.
The requested fallback of reporting its absence was followed. No delegation was used.

## Implementation and modified files
- `backend/apps/customers/models.py`, `serializers.py`, `views.py`, `tests.py`:
  explicit company/source, stable ledger identity, published ancestry, sync/import
  status, deletion reason, safe active filtering, Tally master edit protection and
  authorized group/outstanding fields. Reuses is_active/deactivated_at.
- `backend/apps/customers/migrations/0010_customer_company_customer_deleted_reason_and_more.py`:
  schema only. Removes global customer-name uniqueness; names are not identities.
- `backend/apps/tally/customer_workflow.py`: complete-sync publication, effective
  group access, overlap detection, migration preview, execution and rollback.
- `backend/apps/tally/customer_workflow_views.py`, `urls.py`: Admin-only company-
  scoped group and migration APIs.
- `backend/apps/tally/models.py`, `migrations/0020_alter_tallymanagementaudit_action_and_more.py`:
  exclusive group ownership constraint and migration audit action choices.
- `backend/apps/tally/services.py`, `views.py`: reuse finalization and assignment
  APIs, remove name-based adoption, isolate GSTIN matching to tenant-owned legacy
  identities, preserve published access on failed sync, use stable imported
  identity in accounting lookups, and lock identity verification/assignment changes.
- `backend/apps/tally/test_customer_workflow.py`, `tests.py`: new workflow and updated
  identity/isolation regression expectations.
- `backend/apps/orders/serializers.py`, `views.py`, `tests.py`: tenant/group/active
  validation for customer selection and placement; historical order FKs and stock
  calculations remain intact. Test fixtures now explicitly own tenants, provide
  required approval PINs, and seed stock for successful add-item expectations.
- `mobile/lib/features/profile/tally_customer_administration.dart`,
  `tally_settings_screen.dart`: embedded Customer Groups & Agent Assignment and
  Customer Migration sections in the existing Tally Integration configuration.
- `mobile/test/tally_customer_administration_test.dart`: group preview without GSTIN
  and migration confirmation/cancellation coverage.
- `docs/tally-customer-migration.md`: relationship inspection and transition plan.
- Graphify outputs refreshed after code changes.

## Classification, import and synchronization
The existing cycle-safe Sundry Debtors ancestry classifier remains authoritative:
direct/nested descendants are customers without needing GSTIN; creditors are
suppliers. Published customer masters use the unique Customer.tally_ledger FK,
which points to a ledger already unique per Tally connection/external identity.
No customers are matched or merged by similar or identical names.

Successful finalization publishes customer details and ancestry inside a
transaction. Failed/incomplete syncs leave published customer identity, group
access and outstanding visibility unchanged. Reclassified ledgers require review;
missing ledgers remain active with MISSING status for explicit reconciliation.
Tally balances remain in the existing outstanding snapshots and are not written
into customer financial fields. Cleared master GSTIN/contact fields are respected.

## APIs and Admin UI
Existing assignment APIs remain: GET/POST `/api/tally/assignments/`, DELETE
`/api/tally/assignments/{id}/`, POST `/api/tally/assignments/bulk/`.
A group has one direct owner enforced by a DB constraint. Multiple groups and
same-owner nested scopes work; conflicting overlaps return explicit conflicts.
Changing a direct owner requires confirm_change=true. Assignment changes lock the
company and cannot run while the connection is syncing.

New Admin APIs:
- GET `/api/tally/customer-groups/?connection={id}`: hierarchy, customer preview,
  direct/effective agents, mapping/conflict status, last sync; optional search and
  unassigned filters.
- GET `/api/tally/customer-migration/?connection={id}`: dry-run counts, legacy rows,
  verified replacements, conflicts, prior audit IDs and signed preview token.
- POST `/api/tally/customer-migration/`: connection, preview_token, confirm=true.
- POST `/api/tally/customer-migration/{audit_id}/rollback/`: confirm=true.
Existing `/api/tally/ledgers/{id}/link/` performs explicit Admin identity verification,
including customers without GSTIN. UI verification shows stable imported ledger
identity and GSTIN and requires the Admin to select the exact business identity.

The embedded Flutter UI supports connection selection, group search, unassigned
filtering, expanded customer previews, assign/change/remove, overlap errors,
migration preview/conflict review, verified identity linking, confirmation and
rollback. No separate Tally management page was introduced.

## Agent selection and orders
The existing customer API now supplies active imported customers through exactly
one effective authorized group owner. Existing legacy customers remain available
until explicit migration. Inactive customers are excluded from selection. Imported
masters expose address, GSTIN, authorized outstanding and group/connection details.
Backend creation and draft placement validate access; submitted agent IDs do not
override the authenticated agent. Admin can create across agents inside its tenant;
existing superuser privilege is retained. Historical orders keep original
customer/agent IDs when groups move or assignments change.

## Migration safety and rollback
Schema migrations contain no customer deactivation. Preview includes eligible
legacy count, linked count, historical order count, assignments, identity conflicts,
unsafe/unmatched records, imported replacements and before states. Only explicitly
verified, successfully imported replacements qualify. Name similarity never qualifies.
Confirmation is signed, time-limited, company/connection-bound and tied to the
current data fingerprint. Execution is transactional, audited and idempotent per
preview operation. Legacy activation/deactivation metadata alone changes.
Orders, order items, invoices, outstanding lines and their foreign keys remain
attached. No standalone payment model was found in the inspected customer/order
relationships; this workflow does not alter payment or accounting tables.

Rollback restores original activation metadata only when the migration-owned
state and agent assignment have not subsequently changed. Later changes or tenant
moves are skipped and reported. Historical ownership is never reassigned.
Bulk legacy deactivation has NOT been executed.

## Validation
- Django system checks: pass.
- Migration drift (`makemigrations --check --dry-run`): pass; schema migrations
  generated, not applied to application/production data.
- Django Tally/customer/order suites: 259 run, 248 passed, 11 skipped using in-memory
  SQLite and a fast test-only password hasher. Includes 18 new workflow tests plus
  existing classification/cycle/isolation and order/financial regressions.
- Flutter targeted widget suites: 6 passed (two new administration tests plus four
  existing Tally tests).
- Flutter analysis: targeted configuration/admin widget/test analysis passes.
- .NET connector: 110 tests passed; desktop Release build passes with 7 warnings.
- `git diff --check`: passed (existing line-ending notice only).
- No commits, pushes, production imports, Tally master writes or outbound feature
  enablement occurred.

## Known limitations and manual verification
SQLite tests do not establish PostgreSQL concurrency behavior; skipped database-
specific checks need staging validation. Existing duplicate direct group owners
must be explicitly resolved before applying the new uniqueness constraint; no data
migration silently chooses an owner. Unowned legacy customers require tenant
ownership review and are excluded rather than guessed into a company. Missing or
reclassified imports remain visible for reconciliation, with no automatic deletion.
No live Tally or production deployment verification was performed.

In staging:
1. Back up the database; review unowned legacy identities and duplicate group owners.
2. Apply both schema migrations and run a complete Tally customer sync.
3. Open Tally Integration, select the correct Tally company, expand a debtor subgroup
   and verify a customer without GSTIN is present; suppliers must be excluded.
4. Assign a parent group, log in as its agent and create an order. Confirm another
   agent cannot select or submit that customer. Check Admin selection as well.
5. Move a ledger between groups in a test Tally company, sync successfully, and
   verify access updates while old order ownership remains intact. Repeat with a
   failed sync and verify published access stays unchanged.
6. Preview Migration. Review every conflict and explicitly verify replacement
   identities. Cancel first and confirm no legacy state changed.
7. Only after Admin approval, confirm a small verified staging migration, inspect
   old order/invoice/outstanding references and test rollback with and without a
   later assignment/state edit. Leave the production bulk action unexecuted until
   separately authorized by the Admin.

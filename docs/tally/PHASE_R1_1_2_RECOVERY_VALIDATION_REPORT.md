# StockFlow Phase R1.1.2 — Database Identity & Migration Recovery Validation

**Audit date:** 2026-11-09  
**Existing database access:** read-only only  
**Disposable migration test:** isolated PostgreSQL 16.15 container, tmpfs data directory, internal Docker network; removed after tests  
**Decision:** **NO-GO for R1.2 integration or applying migrations to an existing database**

## Executive result

- There are **three distinct existing PostgreSQL endpoints**: host PostgreSQL 17 (`localhost:5432/postgres`), the running Compose application database (`backend-db-1`, internal `db:5432/postgres`, PostgreSQL 16), and the E2E database (`sf-e2e-pg`, host port 5433, database `stockflow_e2e`). Their schemas and Tally migration histories differ.
- The host-side `0031` migration target is strongly identified as the Windows PostgreSQL 17 service based on `manage.py`’s default settings, the host-side command history, current effective settings, and the host server response. Its **business ownership and production/test classification remain UNKNOWN**.
- The deleted migration source files were not recovered from Git refs/reflogs/worktrees, unreachable Git blobs, local migration artifacts, database dumps, or inspected Docker images. The current Tally migration files are untracked in this checkout.
- R1.1 migration logic passed clean-install and simulated destructive-0031 recovery tests on the isolated PostgreSQL 16.15 instance. The recovery simulation proved that `0033` restores the missing column as blank and preserves tax-rule rows and ledger references; it cannot restore the prior pattern value.
- Existing databases were not changed. Host pending migrations remain `0032` and `0033`; Docker application DB remains at `0029`; the pre-existing E2E database remains at `0026`.

## 1. Database identity

### Running Django web and Celery workers

The running containers `backend-web-1`, `backend-celery-1`, and `backend-celery-beat-1` use image `stock-flow-backend:latest` and effective environment values `DB_HOST=db`, `DB_PORT=5432`, `DB_NAME=postgres`. Compose service `db` is `backend-db-1`, image `postgres:16-alpine`, PostgreSQL 16.15, persistent volume `backend_pgdata`. The DB port is internal to Compose, not published on the host. Web and workers therefore connect to this Docker database, not host `localhost:5432`.

Read-only SQL against this DB showed Tally migrations only through `0029_tallystockmaster_balances`; R1.1 rule tables are absent. The inspected runtime image contains migration sources only through `0029`. The app is an operational Compose stack, but its business ownership/environment classification is **UNKNOWN**.

`backend/Dockerfile` runs `python manage.py migrate --noinput` in its default web startup command. A future updated web image restart could therefore apply migrations automatically. Do not restart/redeploy a changed image before an approved migration plan. Compose overrides the command for the Celery worker and beat.

### Host-side Django commands

`backend/manage.py` defaults to `DJANGO_SETTINGS_MODULE=config.settings`. Current effective settings are PostgreSQL at `localhost:5432`, database `postgres`; the server responded from `::1` as PostgreSQL 17.9, Windows service `postgresql-x64-17`, data directory `C:\Program Files\PostgreSQL\17\data`. `listen_addresses` is `*`. A host-side `python manage.py migrate tally` was used in the earlier R1.1 work; the host’s migration recorder contains that run’s migration timestamps. Thus the prior command targeted this host-side instance with high confidence, not the Docker DB.

The host DB role remains **UNKNOWN / potentially production**. Current catalog results list `postgres`, `stockflowdb`, `template1`, and `xlapparals`; the cluster contains multiple databases and is not proven to be a development-only instance. `localhost` is a network fact, not evidence of business ownership. Do not apply migrations here until the responsible data owner confirms the target.

### Configured E2E/test environment

`config.settings_e2e` points at `127.0.0.1:5433/stockflow_e2e`. That endpoint is currently served by container `sf-e2e-pg` (PostgreSQL 16.15), with a persistent Docker volume. Its recorder ends at `0026_tallycompanyconnection_accounting_config_state_and_more`; it has no R1.1 rule tables. Although settings describe a throwaway E2E pair, the running container has persisted storage, so it was treated as an existing DB and not used for migration validation.

`config.settings_local_test` uses in-memory SQLite and disables app migrations; it is not suitable for PostgreSQL migration-path validation. The host PostgreSQL cluster also has an existing `test_postgres` database. It was not used.

No credentials are included in this report. None of these technical observations determines a database’s business owner or production classification.

## 2. Migration provenance

### Git refs and worktree

- Local branches include `main` and `dev`; remote branches include `origin/main`, `origin/dev`, and feature/fix branches. `git log --all --full-history` for `0030_add_rule_models.py` and `0031_add_rule_models.py` returned no commits.
- `git rev-list --objects --all` contained neither deleted migration path.
- The reflog has no entries around the Nov. 9 migration creation/application; its latest recorded local history is Nov. 3. `git worktree list` reports only the main worktree. No stash or tags were present.
- Git reports `backend/apps/tally/migrations/` and `docs/tally/` as untracked in this checkout. The current migration sources are therefore not versioned here.
- `git fsck --full --no-reflogs --unreachable` found 1,261 unreachable blobs. Their content was scanned for Tally rule migration/source signatures; no candidate source blob was found.

### Artifacts and images

- Filename search found no alternate copies of the deleted migration source. Existing SQL gzip snapshots and PostgreSQL dumps predate the R1.1 rules; earlier inspection found no rule tables in those dumps. The SQLite `agent_pre4b8_20261108-122041.db` contains only `settings` and `sync_logs` tables.
- Inspected local backend images (`stock-flow-backend:latest`, saved Nov. 8 tags, `backend-web:latest`, `backend-celery:latest`, and `backend-celery-beat:latest`) contain no migration sources after `0029`. The currently running backend image also contains only `0020`–`0029` migration files.
- Database dumps contain schema/data, not the deleted Python migration source. No inspected deployment image or local artifact recovers those files.

**Provenance conclusion:** the original source of `0030_add_rule_models` and `0031_add_rule_models` is unavailable in inspected repositories/artifacts. Do not reconstruct or rewrite those historical files from assumptions. Preserve their host recorder rows.

## 3. Existing database data and schema integrity

### Host PostgreSQL 17 (`postgres`)

- Tally recorder contains the ordinary sequence through `0029`, plus orphan `0030_add_rule_models` and `0031_add_rule_models`, `0030_add_rule_models_v2`, and `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more`.
- Recognized current graph nodes `0030_v2` and `0031_remove_…` are applied; `0032_tallyinvoicesyncjob_invoice_representation_and_more` and `0033_restore_legacy_tax_pattern_column` are pending.
- `tally_tallymappingrule`: 1 row; no mapping ledger/group IDs set; company/connection ownership is consistent. There are no invalid or cross-connection ledger/group references in the current row. It was created after `0031`; its business ownership/content was not inspected.
- `tally_tallytaxledgerrule`: 0 rows. The `ledger_id` FK to `tally_tallyledger(id)` exists and is validated; no orphan tax-ledger FK rows exist. There are currently no tax ledger mappings to recover from table rows.
- `tally_tallyinvoicesyncjob`: 0 rows.
- Physical schema has no `ledger_match_pattern`, despite current migration/model state retaining it. `invoice_representation`, `sync_intent`, and `voucher_state` are absent pending `0032`. Tax `ledger_id` is nullable bigint/FK; mapping `ledger_id` and `inventory_group_id` are nullable integers without FKs.
- Existing table/column/constraint inspection is detailed in `PHASE_R1_1_1_DATABASE_RECOVERY_AUDIT.md`.

### Docker application PostgreSQL 16

- Tally recorder ends at `0029`; no `0030+` records, mapping rule table, or tax rule table. Invoice-sync job remains pre-R1.1 shape.
- Pending current graph: `0030_add_rule_models_v2`, `0031_remove_…`, `0032`, `0033`.

### E2E PostgreSQL 16

- Tally recorder ends at `0026`; no rule tables. Persistent E2E volume was not used for recovery tests.

### Data-loss conclusion

The originally applied version of `0031_remove_…` dropped `ledger_match_pattern`; the host physical schema confirms its absence. The current host tax-rule table is empty, but that does not prove it was empty before the column/table changes or that rules were never deleted. Inspected backups predate rule-table creation; host `archive_mode` is `off` and `pg_stat_archiver` reports zero archived segments. No trustworthy pre-drop pattern values were found. Historical value loss is **possible and unrecoverable from the inspected artifacts**. Never derive replacement mappings from current ledger names or rates.

## 4. Isolated migration validation

### Isolation controls

The pre-existing host `test_postgres`, Compose DB, and persisted `sf-e2e-pg` were excluded. A new container `stockflow-r1112-pg-20261109` was created from the already-cached PostgreSQL 16 image with:

- a newly created Docker network marked `internal=true`, containing only this disposable database;
- a tmpfs data directory (`/var/lib/postgresql/data`, 512 MiB), no persistent volume, and no published host port;
- new databases `stockflow_r1112_clean` and `stockflow_r1112_recovery`;
- a transient migration-runner container on that internal network, with the repository backend mounted read-only.

The test runner’s effective connection was checked: PostgreSQL 16.15 at the new container address, database name exactly `stockflow_r1112_clean` or `stockflow_r1112_recovery`. Both the disposable container and network were stopped/removed after verification. The host migration state was re-read after teardown and remained at `0031` with `0032`/`0033` pending. The test runner was attached only to the internal network; it did not connect to the existing Compose or E2E databases.

### Clean `0029 → 0033` path

Command (executed only against `stockflow_r1112_clean` in the isolated container):

```text
python manage.py migrate --noinput
```

**Result:** all project migrations applied successfully; Tally `0030_add_rule_models_v2`, `0031_remove_…`, `0032`, and `0033` each returned `OK`. Read-only assertions confirmed the legacy column existed, all three invoice-concept columns existed, and all four R1.1 migration records were present. `0033` no-oped safely when the column was already present.

### Reproduced destructive-`0031` schema path

Commands (executed only against the newly created `stockflow_r1112_recovery` database):

```text
python manage.py migrate tally 0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more --noinput
python manage.py shell -c "...seed one test TallyLedger, TallyTaxLedgerRule and TallyMappingRule; ALTER TABLE tally_tallytaxledgerrule DROP COLUMN ledger_match_pattern..."
python manage.py migrate tally --noinput
```

The inserted rows and `ALTER TABLE` were confined to the disposable tmpfs database. This reproduces the R1.1-relevant Tally schema delta, not a full clone of unrelated host data or the host’s orphan migration rows. Before `0032`/`0033`, read-only checks confirmed the pattern column was absent, one tax rule and one mapping rule existed, and both test ledger references resolved without cross-connection mismatches.

**Result after `0032` and `0033`:** both migrations returned `OK`; the legacy column was restored; the tax row remained, its `ledger_id` still referenced the same ledger, and the mapping row/reference remained. The restored string was empty: the deliberately seeded pre-drop sentinel was not recovered. This validates that `0033` restores schema but cannot recover dropped values. All expected current-graph migration records were present; no `--fake` was used. The host’s orphan rows were not copied or synthesized in this test.

### Django model/migration checks

- `python manage.py test apps.tally.test_rule_engine --verbosity=1` — **11 passed**, system check clean. Django created/destroyed its test database inside the disposable isolated PostgreSQL container.
- `python manage.py makemigrations tally --check --dry-run` — `No changes detected in app 'tally'`.
- `python manage.py showmigrations tally` on the isolated recovery DB — all migrations through `0033` marked applied.
- The full `apps.tally` suite was not rerun in this phase; the prior stabilization attempt timed out after numerous failures/errors.

## 5. Non-destructive recovery plan

### Host PostgreSQL 17 history (orphans + v2 fake + destructive `0031` recorded)

1. **Do not apply migrations yet.** First obtain written confirmation from the database owner that `localhost:5432/postgres` is the intended R1.2 target and determine whether the database contains production/customer data.
2. Under DBA approval, create and verify a full point-in-time backup of the host cluster/database. Preserve the current DB unchanged. Test restore only to a separately created isolated database.
3. Capture a schema-only inventory, current recorder rows, and row counts/keys for all R1.1 tables from the approved target; compare with this report. Do not delete orphan migration rows and do not use `--fake`.
4. If the target remains at the audited physical state and the operator approves the current migration graph, apply in order: `0032_tallyinvoicesyncjob_invoice_representation_and_more`, then `0033_restore_legacy_tax_pattern_column`. This was validated on the reproduced schema in isolation. `0033` adds a blank pattern value only; it does not recover prior values. The orphan `0030_add_rule_models` / `0031_add_rule_models` rows will remain and must be documented as historical exceptions.
5. After each migration, verify recorder rows, column definitions/default/nullability, FK/constraint validation, invoice job counts, rule row counts, and ledger references before proceeding. Stop on any difference from the isolated-test schema.

**Rollback/cutover:** These are additive forward steps; do not reverse/drop columns. If a migration fails, stop and retain logs. Restore only to a separate database from the verified pre-change backup; use an approved cutover plan if restoration is needed. Do not restore over the source DB during recovery.

### Docker application PostgreSQL 16 history (clean through `0029`)

1. Resolve with the owner whether this is the canonical runtime DB; do not infer that from `backend-db-1` alone.
2. Under DBA approval, take and validate a full backup and an isolated restore. Confirm the target still matches the inspected state: through `0029`, no R1.1 rule tables, no R1.1 invoice fields, and no orphan R1.1 migration rows.
3. In a controlled migration window, apply in order: `0030_add_rule_models_v2`, `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more`, `0032_tallyinvoicesyncjob_invoice_representation_and_more`, `0033_restore_legacy_tax_pattern_column`.
4. Verify the created tables/fields, removal of the one-active-rule constraint, tax ledger FK, three invoice-concept columns, preserved legacy pattern column, and migration recorder. Current clean path passed in isolation.
5. Do **not** restart/redeploy a web image that auto-runs `migrate` until the exact image and target DB are approved. Prefer an explicit, logged migration step and then deploy the approved application image.

**Rollback/cutover:** Do not use reverse migrations to drop R1.1 data. If migration fails, stop deployment, leave the source DB untouched where possible, and investigate in the clone. Full restore/cutover requires DBA and change-owner approval.

### E2E PostgreSQL 16

`sf-e2e-pg` is a separate persistent test DB ending at `0026`. It is not a recovery target and was not modified. Keep it out of the production/runtime migration sequence; provision a fresh tmpfs/isolated DB for future migration tests.

### Approvals required

- Named data/database owner confirms which DB is canonical and its production/test classification.
- DBA approves and verifies full backups, isolated restore, and migration window.
- Application release owner approves migration source/sequence and prevents unreviewed startup migration.
- Accounting owner approves any explicit replacement tax mappings if they are required; no mapping should be inferred or automatically restored.

## 6. R1.2 readiness

**Not ready.** The focused tests and isolated migration paths validate database mechanics, not business readiness:

- `resolve_tax_ledger_rules()` has no caller beyond its definition and tests; GST/tax ledger rules are not integrated into readiness or approval.
- `invoice_representation`, `sync_intent`, and `voucher_state` currently appear only in model/migration definitions; they are not integrated with enqueue, approval, or readback flows.
- `rule_snapshot` is not persisted by an integrated resolution/approval path; immutable invoice resolution snapshots are not proven.
- Mapping `ledger_id` and `inventory_group_id` remain plain integer columns, not typed imported-master FKs. API validation/audit remains incomplete.
- Rule engine and Tally write gates remain disabled; no existing database data was changed. Test fixture rows existed only in the disposable tmpfs database and were discarded with it.
- Full Tally suite had prior failures/errors and timeout; only the focused 11-test suite was run here.
- Corrected implementation spec remains absent, so product semantics for rule modes and optional voucher state still require confirmation.

## 7. GO/NO-GO

**NO-GO for R1.2 integration and any existing-database migration.** Clean and simulated destructive-column restoration paths pass on an isolated PostgreSQL 16.15 server, and the focused rule-engine tests pass. Existing host and Docker databases remain divergent; host ownership is unconfirmed, two applied migration sources remain missing, historical pattern values are unrecoverable from inspected artifacts, and runtime business flows do not yet consume the new rule/state fields. Confirm the canonical database and required approvals before any existing database change.

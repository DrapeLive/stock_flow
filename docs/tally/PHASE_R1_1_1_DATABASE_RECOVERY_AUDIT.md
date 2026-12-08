# StockFlow R1.1.1 Database & Migration Recovery Audit

**Audit date:** 2026-11-09  
**Mode:** Read-only against existing databases  
**Decision:** **NO-GO — identify canonical database and resolve history/data uncertainty before R1.2**

## 1. Database identity

### Database targeted by the prior `0031` migration command

| Property | Observed value |
|---|---|
| Django engine | PostgreSQL |
| Configured host / port | `localhost:5432` |
| Server address / port from read-only SQL | `::1:5432` |
| Database name | `postgres` |
| Server | PostgreSQL 17.9, Windows build |
| Windows service | `postgresql-x64-17` (running) |
| Docker service/container | None; the prior `python manage.py migrate tally` was run by a host-side Windows process, not `docker exec` |
| Classification | **UNKNOWN; treat as potentially production** |

Evidence: `backend/config/settings.py` gets `DB_NAME`, `DB_HOST`, and `DB_PORT` from environment; the current effective settings are `postgres`, `localhost`, and `5432`. The local `backend/.env` modification time is 2026-11-07, before the `0031` recorder timestamp of 2026-11-09 08:39:51 UTC. A read-only connection reported a Windows-compiled PostgreSQL 17.9 server at loopback `::1`. The previous migration command was launched from the Windows host using `python manage.py migrate tally`. This strongly identifies the host PostgreSQL instance as the migration target, although the exact process environment at that historical instant was not separately archived.

`DEBUG=False`, the allowed-host list includes `backendtest.xlapparals.in`, and the database is the generic name `postgres`. None establishes whether the host database is a local development copy, a test/staging copy, or production data. Therefore its environment classification is **UNKNOWN** and it must be handled as potentially production.

### Separate running Docker application database

`backend/docker-compose.yml` configures the web and worker containers with `DB_HOST=db`; the Compose service is `db`, container `backend-db-1`, image `postgres:16-alpine`, internal port `5432`, database `postgres`, persistent volume `backend_pgdata`. The running web container is `backend-web-1` (`stock-flow-backend:latest`). Its database is separate from host `localhost:5432`.

Read-only inspection of `backend-db-1` reported PostgreSQL 16.15. Its `django_migrations` table has Tally migrations only through `0029_tallystockmaster_balances`; it has no `tally_tallymappingrule` or `tally_tallytaxledgerrule` table. This Docker database is also classified **UNKNOWN**: local Compose deployment is evidenced, but its data’s business/environment role is not established.

No passwords, users’ credentials, or credential-bearing connection strings are included in this report.

## 2. Migration source and recorder inventory

### Current Tally migration source files relevant to this change

| Migration | Current source status | Current dependency / operation summary |
|---|---|---|
| `0029_tallystockmaster_balances` | Present | Adds four balance/unit columns to `TallyStockMaster`. |
| `0030_add_rule_models` | **Missing** | Recorder row exists in host DB. Original source unavailable in current tree. |
| `0031_add_rule_models` | **Missing** | Recorder row exists in host DB. Original source unavailable in current tree. |
| `0030_add_rule_models_v2` | Present | Depends on `0029` and `business.0003`; adds `invoice_mode`, `optional_voucher`, `rule_snapshot`; creates mapping/tax rule tables and their initial constraints/indexes. |
| `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more` | Present, but edited after application | Depends on v2; removes the overly restrictive active-rule uniqueness constraint, adds fields and a tax-ledger FK. The **current** file retains `ledger_match_pattern`; the version previously applied also removed that column. |
| `0032_tallyinvoicesyncjob_invoice_representation_and_more` | Present | Adds `invoice_representation`, `sync_intent`, and `voucher_state`. |
| `0033_restore_legacy_tax_pattern_column` | Present | `SeparateDatabaseAndState` plus a conditional `RunPython` that adds `ledger_match_pattern` only if the physical column is absent. |

Current on-disk graph is linear after `0029`: `0029 → 0030_add_rule_models_v2 → 0031_remove_… → 0032 → 0033`. The deleted migration names are not graph nodes. No graph cycle or multiple leaf was found in the current source graph.

### Host database recorder (read-only SELECT)

The host database records all the normal Tally migrations through `0029`, plus:

| Recorded name | Applied UTC | Source file now present? |
|---|---:|---|
| `0030_add_rule_models` | 2026-11-09 08:07:56.496750 | No |
| `0031_add_rule_models` | 2026-11-09 08:07:56.583991 | No |
| `0030_add_rule_models_v2` | 2026-11-09 08:10:16.307206 | Yes |
| `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more` | 2026-11-09 08:39:51.617824 | Yes, but source was edited afterward |

At audit time, `showmigrations tally` on the host database marked through `0031_remove_…` applied and listed these as pending:

- `0032_tallyinvoicesyncjob_invoice_representation_and_more`
- `0033_restore_legacy_tax_pattern_column`

The Docker database records Tally migrations only through `0029`; its pending current graph is `0030_add_rule_models_v2`, `0031_remove_…`, `0032`, and `0033`.

The host’s ordinary recorded sequence before the four exceptional rows is: `0001_initial`, `0002_tallyagent_revoked_at_tallyregistrationkey`, `0003_tallyconnectorapikey`, `0004_tallysyncrun_previous_status`, `0005_tallyledger_link_fields`, `0006_alter_tallycompanyconnection_external_id_and_more`, `0007_tallyledger_address_tallyledger_alias_and_more`, `0008_tallymanagementaudit`, `0009_rename_tally_manag_company_8cb1f8_idx_tally_tally_company_8a2975_idx_and_more`, `0010_tallyledger_mapping_fields`, `0011_stage3_sync_requests_invoice_jobs`, `0012_rename_tally_invoi_company_64d31c_idx_tally_tally_company_8fb5aa_idx_and_more`, `0013_tallyinvoicesyncjob_invoice`, `0014_tallycompanyconnection_auto_invoice_sync`, `0015_tallycompanyconnection_accounting_config`, `0016_test_import_configuration`, `0017_tally_stock_master_configuration`, `0018_remove_tallystockmasterconfiguration_uniq_active_stock_config_connection_item_and_more`, `0019_tallyledger_party_type`, `0020_alter_tallymanagementaudit_action_and_more`, `0021_tallycompanyconnection_connector_last_seen_at`, `0022_tallyinvoicesyncjob_reconciliation_details_and_more`, `0023_alter_tallyledgersyncjob_status`, `0024_tally_master_import_models`, `0025_rename_tally_stock_company_name_idx_tally_tally_company_2335fc_idx_and_more`, `0026_tallycompanyconnection_accounting_config_state_and_more`, `0027_tallyinvoicesyncjob_reconciliation_only`, `0028_voucher_inventory_capability_nullable`, and `0029_tallystockmaster_balances`.

### History inconsistencies and duplicate operations

- Host `django_migrations` includes two migration records whose source files are missing. Django’s current graph ignores those orphan rows; their presence does not prove what the current graph applied.
- The earlier execution log records that the hand-written `0030_add_rule_models` and generated `0031_add_rule_models` were applied, then their source files were deleted. The v2 migration subsequently failed on an already-existing `invoice_mode` column and was marked applied with `--fake`.
- Thus the v2 migration’s table/column operations duplicated operations already performed by the older migrations in the host database. The fake recorded the v2 node without executing those operations. The current physical tables exist because the older operations were executed; they must not be attributed to the fake.
- The source for the old migration operations cannot be reconstructed from current files or `git log` in this workspace. The host’s migration rows do not store migration-file contents or checksums.
- The current `0031_remove_…` file differs from the version applied to the host. Migration recorder rows do not detect that source edit. The actual effect is confirmed by the missing physical pattern column and the prior application log, not by the current file.

## 3. Physical schema inspection and model comparison

The host schema was inspected with `information_schema`, `pg_constraint`, and `pg_indexes` queries in a transaction explicitly set `READ ONLY`. The host contains 29 `tally_*` tables. The Docker database contains 27; the two R1.1 rule tables are absent there.

### R1.1 tables and invoice job fields — host PostgreSQL

**`tally_tallyinvoicesyncjob`** has the legacy R1.1 columns `invoice_mode varchar(20) NOT NULL`, `optional_voucher varchar(255) NOT NULL`, `rule_snapshot jsonb NOT NULL`, and the `0031` fields `expected_state varchar(20) NOT NULL`, `tally_is_optional boolean NOT NULL`. Its `0032` fields (`invoice_representation`, `sync_intent`, `voucher_state`) are absent. It retains the ordinary company/connection/order/customer/ledger/requester/invoice foreign keys, the `(connection_id, idempotency_key)` unique constraint, and the expected company/status/created and connection/status/created indexes. No SQL column defaults were present for these fields; Django defaults are application-level.

**`tally_tallymappingrule`** exists. It has `company_id` and `connection_id` foreign keys; unique `(company_id, connection_id, rule_name)`; and the active-rule index on `(company_id, connection_id, is_active)`. The erroneous `uniq_active_mapping_rule_company_connection` constraint is absent. `ledger_id` and `inventory_group_id` are nullable **integer columns, not foreign keys**. One mapping row exists, created and updated at 2026-11-09 08:43:04 UTC, after `0031` was recorded. No invoice jobs exist.

**`tally_tallytaxledgerrule`** exists with `company_id`, `connection_id`, and nullable `ledger_id bigint`; the ledger FK references `tally_tallyledger(id)`. It has the unique `(company_id, connection_id, rule_name)` constraint and the `(company_id, connection_id, tax_kind, is_active)` index. The physical `ledger_match_pattern` column is absent. There are currently **zero tax-ledger rule rows**.

**`tally_tallyledger`** and **`tally_tallyvouchertype`** exist with company/connection FKs and their normal per-connection uniqueness/indexes. The voucher type’s `is_inventory_voucher` column is nullable.

Read-only column metadata was collected for all 29 host Tally tables. Inventory: `tally_tallyagent`, `tally_tallyagentgroupassignment`, `tally_tallybilloutstanding`, `tally_tallycompanyconnection`, `tally_tallyconnectorapikey`, `tally_tallycustomeroutstanding`, `tally_tallyinvoicesyncaction`, `tally_tallyinvoicesyncjob`, `tally_tallyledger`, `tally_tallyledgergroup`, `tally_tallyledgersyncaction`, `tally_tallyledgersyncjob`, `tally_tallymanagementaudit`, `tally_tallymappingrule`, `tally_tallyoutstandingsnapshot`, `tally_tallyregistrationkey`, `tally_tallystockgroup`, `tally_tallystockmaster`, `tally_tallystockmasterconfiguration`, `tally_tallysyncbatch`, `tally_tallysyncrequest`, `tally_tallysyncrun`, `tally_tallytaxledgerrule`, `tally_tallyunitofmeasure`, `tally_tallyvoucher`, `tally_tallyvoucherbatch`, `tally_tallyvoucherbillallocation`, `tally_tallyvoucherentry`, and `tally_tallyvouchertype`. Physical column metadata was collected for all tables; formal model/migration comparison and constraint/index detail here focus on the R1.1-touched tables and their ledger/voucher references.

The host schema is therefore not at the current migration state: it lacks the three `0032` columns and the legacy pattern column represented in the current migration state/model. It has physical changes from the older applied `0031` version and v2 schema, including the new `ledger_id` FK.

The Docker DB’s `tally_tallyinvoicesyncjob` is still at the pre-`0030` shape and does not contain `invoice_mode`, `optional_voucher`, `rule_snapshot`, `expected_state`, or `tally_is_optional`; the two rule tables are absent. This matches its migration recorder ending at `0029`.

## 4. Tax mapping data-loss assessment

- The physical host column `ledger_match_pattern` is absent.
- Prior command history shows the applied version of `0031_remove_…` included `RemoveField(ledger_match_pattern)`. Its recorder time is 08:39:51 UTC. The current source was subsequently edited to omit that operation.
- The current host tax-rule table has zero rows. The one current mapping-rule row was created at 08:43:04 UTC, after the column drop; it is not a tax-ledger rule.
- These facts do **not** establish whether any tax rules/pattern values existed between creation of the rule tables (08:07–08:10 UTC) and the column drop (08:39 UTC), or whether records were later deleted. No row audit for tax-rule history is present in the inspected table.
- Existing archive files found in the workspace are dated before 2026-11-09: SQL gzip snapshots from 2026-09-06 through 2026-09-25 and PostgreSQL custom dumps dated 2026-11-03 and 2026-11-08. Read-only `pg_restore --list` on the custom dumps found no `tally_tallytaxledgerrule` or `tally_tallymappingrule` relation. The newest dump predates the R1.1 rule tables and cannot contain their mapping values. The only inspected `.db` backup (`agent_pre4b8_20261108-122041.db`) is SQLite and contains `settings`/`sync_logs` tables only, not rule tables. No post-drop backup/dump or alternate source of tax-rule values was found in the inspected workspace.
- Therefore historical value loss is **possible but not proven**. If a pattern value existed at the time of the drop, the migration removed it. The available inspected backups cannot restore those values.
- `0033_restore_legacy_tax_pattern_column` can restore the **column only**. It does not restore previous row values. For an existing row, the field’s empty-string default cannot reconstruct the prior accounting mapping. Never infer mappings from ledger names or rates.

## 5. Migration repair strategy validation

| Path | Assessment |
|---|---|
| Fresh database at `0029` | Current graph is linear. `0030_v2` creates the rule tables and initial fields; current `0031` removes the active-only uniqueness constraint and adds fields/FK while retaining the pattern field; `0032` adds three distinct invoice concepts; `0033` detects the already-present pattern column and no-ops. A prior phase’s fresh focused PostgreSQL test applied the current chain successfully. |
| Host DB with destructive `0031` already recorded | Current migration state treats the legacy field as present because `0031` source was edited; actual schema lacks it. `0033` is designed to detect absence and add the column. This recovery branch has **not** been tested on a disposable clone of the exact pre-repair schema in this audit. Adding it cannot recover removed values. |
| Host DB with orphan `0030_add_rule_models`/`0031_add_rule_models` records | Current graph does not include those nodes and has no operation to reconcile their history. Applying `0032`/`0033` would not remove those rows. Do not delete rows or fake migrations. |
| Docker DB through `0029` | It has no R1.1 tables/columns and no orphan rows. The current clean-install graph is applicable in principle; application compatibility and schema rollout remain unverified. |

The `0032` AddField operations are absent physically on both databases and do not duplicate columns in the observed schemas. The `0033` conditional `add_field()` avoids a duplicate column when one already exists. Its schema-only nature is intentional, but it is not a data recovery operation. Current `0031` changes the recorded migration’s source semantics and is a maintainability/history risk even though the bridge is designed to support both schemas.

No migration command, fake migration, schema-altering SQL, backup restore, or database write was run during this R1.1.1 audit. No disposable migration test was run during this audit.

## 6. Exact pending migrations

**Host PostgreSQL (`localhost:5432/postgres`):**

1. `0032_tallyinvoicesyncjob_invoice_representation_and_more`
2. `0033_restore_legacy_tax_pattern_column`

**Docker PostgreSQL (`backend-db-1`, Compose host `db:5432`, database `postgres`):**

1. `0030_add_rule_models_v2`
2. `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more`
3. `0032_tallyinvoicesyncjob_invoice_representation_and_more`
4. `0033_restore_legacy_tax_pattern_column`

No migration was applied to either database in this audit.

## 7. Non-destructive recovery recommendations

### A. No data loss and schema is consistent

- **Evidence:** Exact database identity established; full backup; recorder and physical schema match the reviewed migration graph; legacy column values and row counts reconcile.
- **Safe next action:** No corrective schema work. Reconcile migration sources/history in a reviewed deployment plan; test on a disposable copy first.
- **Backups:** Verified full database backup and a successful isolated restore test before any production change.
- **Approval:** DBA/database owner and application change owner; accounting owner confirms tax mapping values.
- **Verification:** Post-change recorder, schema, constraints/indexes, row counts, and rule-to-ledger IDs match the approved plan.
- **Rollback:** Prefer forward-only correction; if restoration is required, restore the full verified backup to a separate database and perform an approved cutover—never overwrite the existing database during audit.

### B. Column missing, historical values recoverable

- **Evidence:** A backup/dump/WAL or other trusted record from after the rules were created and before the drop contains the exact row IDs and pattern values; independently compare against current rule identities.
- **Safe next action:** Restore that artifact only into a newly created isolated database; compare values and mappings; design an explicitly reviewed additive recovery that adds the column and performs row-keyed restoration. Do not restore into the existing database.
- **Backups:** Preserve immutable pre-change and current snapshots; validate the isolated restore and archive checksums.
- **Approval:** DBA plus accounting/configuration owner and production change approver.
- **Verification:** Every restored value is traceable to a trusted source; counts and row IDs reconcile; no automatic inference; migration recorder and physical schema agree.
- **Rollback:** Retain the original snapshot and make the recovery reversible by a new forward correction; use a separately restored snapshot for full rollback.

### C. Column missing, historical values unrecoverable

- **Evidence:** All available archives predate rule creation or lack the relation/values, and no audit/event record contains them. This is the current evidence for the inspected workspace; whether values ever existed is unknown.
- **Safe next action:** Add/retain an empty legacy column only through a reviewed additive migration if compatibility requires it. Leave tax mapping unresolved and blocked; require an authorized operator to configure explicit imported ledger references from current Tally data. Never recreate pattern values by inference.
- **Backups:** Preserve a verified snapshot of each candidate database before any eventual change.
- **Approval:** DBA and accounting owner approve re-entry of any tax mapping; production change approval for schema work.
- **Verification:** New values are explicitly approved and connection-scoped; no unresolved tax rule passes readiness; column/schema and migration state reconcile.
- **Rollback:** Restore only from a separate verified snapshot if necessary; otherwise use a forward correction to clear incorrectly re-entered values while keeping the schema.

### D. Migration source files missing but records applied

- **Evidence:** Recorder has `0030_add_rule_models` and `0031_add_rule_models`, but current source tree and `git log` do not contain them; compare any release artifact/CI image that deployed those files.
- **Safe next action:** Freeze migration application. Recover the exact historical source from a trusted commit/deployment artifact if possible. If impossible, design a new forward-only compatibility/state reconciliation migration after exact schema review. Keep orphan recorder rows; no deletion, renaming, or `--fake`.
- **Backups:** Full snapshots of all affected DBs and a verified isolated restore before repair planning.
- **Approval:** DBA, application migration owner, and production change approver.
- **Verification:** Fresh install, database that recorded the historical migrations, and Docker DB through `0029` all converge on one reviewed schema without duplicate operations or data loss.
- **Rollback:** Use forward-only migrations. For irrecoverable schema/data issues, restore a separate full snapshot and cut over only with approval.

### E. Production identity uncertain

- **Evidence:** Current identity data is insufficient to distinguish local/test/staging/production, as in this audit. Resolve via accountable database owner, deployment inventory, hosting account, and application connection map.
- **Safe next action:** Treat as production; stop all migration/schema/data actions and do not apply pending migrations until the owner identifies the canonical database and authorizes a change window.
- **Backups:** Obtain a verified pre-change full backup only under database-owner approval; test restoration into a separate isolated database.
- **Approval:** Named data owner/DBA and production change approver, plus accounting owner for mapping changes.
- **Verification:** Signed-off endpoint/host/database identity, comparison against the running application’s actual connection, completed migration/schema/data reconciliation, and post-change checks.
- **Rollback:** Approved full restore to a separate database and controlled cutover; never restore over the source database as part of audit/recovery investigation.

## 8. Required approvals before R1.2

1. Identify the canonical runtime database: current host PostgreSQL or the separate Docker `backend-db-1` database.
2. Acknowledge and investigate the prior host-side `0031` application and its removed column; confirm whether the host DB contains data subject to production retention.
3. Approve a backup/isolated-restore plan before any migration-path testing of the previously destructive schema.
4. Approve explicit tax mapping re-entry if no trusted pre-drop values are found.
5. Approve migration history/source reconciliation without deleting records or using fake migrations.

## 9. GO/NO-GO

**NO-GO for R1.2 migration/application work.** The host-side migration target is strongly identified as Windows PostgreSQL at `localhost:5432/postgres`, but its environment role remains UNKNOWN. The running Docker app points at a different PostgreSQL 16 database, which is only migrated through `0029`. Host migration history includes orphan rows and a previously faked migration; the current `0031` source was changed after application. The host’s legacy pattern column is missing and no inspected backup contains the rule table or values. Current tax-rule count is zero, but prior values cannot be ruled out. No recovery or migration application was executed during this audit.

## Audit inputs

- Read `docs/tally/PHASE_R1_1_STABILIZATION_REPORT.md` and `docs/tally/PHASE_R1_2_EXECUTION_PLAN.md`.
- `docs/tally/STOCKFLOW_R1_CORRECTED_IMPLEMENTATION_SPEC.md` is absent from the workspace.
- The host table count is 29 based on the full column-inventory query; the earlier count of 28 is superseded by this correction.

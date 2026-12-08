# StockFlow Phase R1.2 — Revised Execution Plan

**Status:** NO-GO to start integration or migrate an existing database. The clean and simulated recovery migration paths were validated on disposable PostgreSQL 16.15, but existing database ownership/history and application-flow gaps remain.

## Guardrails

- No Tally XML writes, master/voucher changes, imports, finalization, or deployment in this plan.
- Do not change any write gates; keep the rule engine disabled until separately approved.
- Do not use `--fake`, delete `django_migrations` rows, or rewrite applied migration files.
- Do not run `migrate` from the current web-container startup path during recovery; the Dockerfile starts with `migrate --noinput`.
- Never infer historical tax mappings. `0033` can restore only a blank legacy column.
- Treat the Windows PostgreSQL host database as potentially production until its owner says otherwise.

## Phase 0 — Resolve target and authority (blocking prerequisite)

1. A named data owner confirms whether the canonical runtime database is:
   - host PostgreSQL 17 at `localhost:5432/postgres`, or
   - Compose PostgreSQL 16 at `backend-db-1` / `db:5432/postgres`.
2. Record business owner, environment (production/staging/test/local), application connection, and approved change owner. Do not infer classification from `localhost`, database name, or Compose project.
3. Confirm the E2E DB (`sf-e2e-pg`, `stockflow_e2e`, port 5433) remains test-only; do not reuse it for migration recovery.
4. Stop any application image/startup path that could auto-apply migrations until an approved operator runs the explicit plan.

**Gate:** signed target identity and authorization for the selected database. If uncertain, stop and treat it as production.

## Phase 1 — Back up and preserve evidence

- For each candidate DB, capture a full, consistent backup and schema/recorder inventory under DBA control.
- Verify archive integrity and restore each backup only to a newly created isolated database; never restore over the source.
- Preserve all original `django_migrations` rows and current migration source files. Archive the current untracked migration folder and file hashes with the change record.
- Search release artifacts for historical `0030_add_rule_models.py` and `0031_add_rule_models.py` again if a deployment artifact becomes available. Current Git refs/images inspected did not contain them.
- Capture tax-rule counts, row IDs, ledger FKs, and approved mappings from any genuine pre-drop source. Current inspected backups predate the rule tables; if no trusted source exists, mark prior values unrecoverable and require explicit accounting re-entry.

**Gate:** verified backups, tested restore to separate databases, approved schema/recorder snapshots, and accounting owner’s data-loss decision.

## Phase 2 — Select one migration history; keep the other untouched

### If the host PostgreSQL 17 DB is canonical

Observed state: old records `0030_add_rule_models` and `0031_add_rule_models` remain; `0030_add_rule_models_v2` and current-name `0031_remove_…` are recorded; the physical `ledger_match_pattern` column is absent; `0032` and `0033` are pending.

1. On a fresh restore clone of the approved backup, verify the starting schema/row counts against the current report.
2. Apply `0032_tallyinvoicesyncjob_invoice_representation_and_more`.
3. Apply `0033_restore_legacy_tax_pattern_column`.
4. Preserve the orphan migration records. They are not nodes in the current graph; do not delete them or add fake records. Record the historical exception in release notes and DBA runbook.
5. After each step, compare the migration recorder, columns/types/null/defaults, constraints/FKs/indexes, row counts, and ledger references with the approved pre-change snapshot.

Expected end state: legacy column exists with empty values where it was previously dropped; the three `0032` columns exist; tax/mapping row identities and ledger FKs are unchanged; orphan recorder rows remain documented. This sequence does **not** recover old pattern values.

### If the Compose PostgreSQL 16 DB is canonical

Observed state: clean recorder through `0029`, no R1.1 rule tables/columns, no orphan R1.1 records.

1. On a fresh restore clone, apply in order:
   1. `0030_add_rule_models_v2`
   2. `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more`
   3. `0032_tallyinvoicesyncjob_invoice_representation_and_more`
   4. `0033_restore_legacy_tax_pattern_column`
2. Verify the new tables, uniqueness constraints, indexes, tax-ledger FK, legacy pattern field, and invoice concept fields; ensure exactly one expected current graph record per migration.
3. Keep the current web image stopped/unchanged until explicit migrations have succeeded on the approved target and deployment is separately approved.

Expected end state: R1.1/R1.1.2 tables and fields exist with the reviewed current model state; no legacy tax values are invented; no migration is faked.

**Gate for either history:** clean-install and restored-copy upgrade tests pass, row/ledger checks reconcile, and DBA plus data owner sign off. The current simulation passed the clean path and schema-recovery path, but did not copy the host’s orphan recorder rows or real customer data.

## Phase 3 — R1.1 foundation correctness before R1.2 integration

1. Decide whether to keep the two orphan migration rows as historical records or document a forward-only state reconciliation. Do not rewrite source or recorder history without a separately approved migration design.
2. Decide whether `ledger_match_pattern` remains for compatibility. It must not be used for resolution. Recover old values only from a trusted artifact; otherwise leave blank and require explicit accounting configuration.
3. Replace mapping rule plain integer `ledger_id`/`inventory_group_id` with correctly scoped imported-master relationships, once target master models are agreed.
4. Finish API payload validation, ledger/group connection ownership checks, and audit logging.
5. Confirm rule mode, matching, priority, place-of-supply, and optional voucher semantics against the corrected spec. That spec is currently absent.

**Gate:** reviewed models/API, matching semantics, tenant/connection isolation, and tests for missing, ambiguous, prohibited, and cross-connection references.

## Phase 4 — R1.2 integration (after gates 0–3)

1. Integrate rule resolution into shared invoice readiness/approval and enqueue paths; tax resolver currently has no callers outside tests.
2. Validate GST ledgers with explicit tax-kind/rate rules and imported Tally ledger FKs; block unresolved/ambiguous rules.
3. Persist immutable invoice-resolution snapshots with rule versions and imported master IDs before approval/enqueue.
4. Integrate `invoice_representation`, `sync_intent`, and `voucher_state` with invoice state transitions. They currently exist only in models/migrations and are not consumed by runtime flows.
5. Keep all ERP write execution and optional voucher finalization disabled; only test read-only readiness and approvals.

**Gate:** end-to-end approval tests prove blocking and immutable snapshot behavior; no write code path is exercised.

## Phase 5 — Verification and release decision

Run on isolated PostgreSQL for both clean and recovery schema paths:

```text
python manage.py migrate --noinput
python manage.py migrate tally 0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more --noinput
python manage.py migrate tally --noinput
python manage.py showmigrations tally
python manage.py makemigrations tally --check --dry-run
python manage.py test apps.tally.test_rule_engine --verbosity=1
python manage.py test apps.tally --verbosity=1
```

The first five migration/test checks passed on a new isolated PostgreSQL 16.15 database in R1.1.2; 11 focused tests passed. The full suite remains unverified because an earlier full run timed out with failures/errors. Repeat and triage it before GO.

Before an existing DB migration, verify the target endpoint/database in the same operator session, stop accidental startup migrations, verify backups, and receive DBA, data-owner, accounting-owner (for mapping changes), and release-manager approval. Roll back by stopping deployment and restoring a verified full backup to a separate database followed by approved cutover; do not reverse/drop columns or restore over the source during investigation.

## R1.2 readiness decision

**NO-GO.** The migration repair mechanism works on isolated clean/recovery schemas, but target ownership is unknown; the host history includes missing sources and orphan rows; legacy tax values are not recoverable from inspected backups; mapping references/API remain incomplete; tax/GST, invoice snapshot, approval, and optional-voucher fields are not wired into runtime paths; and the full Tally test suite is not green/verified.

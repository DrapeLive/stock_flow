# Phase R1.1 Stabilization Report

**Audit date:** 2026-11-09  
**Decision:** **NO-GO — stabilization is incomplete**

## Findings

### Migration history and database state

- The repository originally contained `0029_tallystockmaster_balances.py` and `0030_add_rule_models_v2.py`; migration sources `0030_add_rule_models.py` and `0031_add_rule_models.py` had been deleted after their records were applied to the configured database.
- The database migration recorder showed both deleted names and `0030_add_rule_models_v2` recorded as applied. The v2 migration had previously been marked applied with `--fake` after a duplicate-column failure. These records remain; no history cleanup was attempted.
- A new `0031_remove_tallymappingrule_uniq_active_mapping_rule_company_connection_and_more.py` was generated and applied to the configured default database. **Its original version dropped `ledger_match_pattern`.** That column existed before the migration; its contents were not inspected, so possible data loss is unresolved.
- The source migration was then amended to retain that legacy column, and `0032`/`0033` were added. `0033_restore_legacy_tax_pattern_column.py` conditionally restores the column for databases that already applied the earlier destructive version. These later migrations were not applied to the configured default database.
- A fresh focused test database applied the current migration sources successfully. This verifies a clean database path, not reconciliation of the configured database’s migration records/schema.
- The configured default database’s environment classification was not independently verified before applying migration `0031`. Confirm its identity and inspect affected rule rows/schema before any further database operation.

### Corrected implementation items

- Removed the document-type fallback from `resolve_voucher_type()`; exact imported voucher type lookup is connection/company-scoped. Inventory invoices block when capability is unknown or false.
- Replaced tax-ledger name matching with an explicit imported `TallyLedger` FK. Resolution now filters by tax kind/rate, checks ledger ownership, and blocks multiple matches.
- Mapping conditions now compare values; snapshots record matched IDs; missing matches, prohibited rules, and equal-priority conflicting values produce blocking diagnostics.
- Added distinct `invoice_representation`, `sync_intent`, and `voucher_state` fields. The first R1.1 `invoice_mode`, `optional_voucher`, `tally_is_optional`, and `expected_state` fields remain for compatibility and are not yet cleanly retired or integrated.
- Updated the tax-rule endpoints to read/write explicit `ledger_id` references and reject a ledger from another connection. Full API validation and audit logging remain unimplemented.

## Verification

- `python manage.py check` — passed.
- `python manage.py makemigrations tally --check --dry-run` — reported no model changes at the time run.
- `python manage.py test apps.tally.test_rule_engine --verbosity=1` — **11 tests passed** against a fresh test database; current migration sources applied successfully.
- `python manage.py test apps.tally --verbosity=1` — timed out after emitting numerous failures/errors; full suite is not validated.
- The earlier `showmigrations` output showed `0032` and `0033` unapplied in the configured database. Do not infer schema consistency from the empty output of `migrate --check`; verify `showmigrations`, actual columns/constraints, and migration recorder together.

## Remaining blockers

1. Reconcile the deleted migration records with the committed migration graph without deleting migration history or using `--fake`.
2. Confirm the configured database is non-production and inspect whether `ledger_match_pattern` held values before migration `0031`; the prior migration dropped that column.
3. Validate `0033`’s conditional schema repair against both an untouched fresh database and a disposable database that has the earlier `0031` applied.
4. `resolve_tax_ledger_rules()` is not wired into invoice approval/readiness, and `place_of_supply_code` is currently only recorded, not used for rule matching.
5. Mapping rule endpoint validation, audit logging, and mapping actions’ typed Tally-master references remain incomplete; `ledger_id`/`inventory_group_id` on `TallyMappingRule` are plain integers.
6. Run and triage the complete Tally suite; the focused tests do not establish end-to-end approval/sync safety.
7. The corrected implementation spec requested for this audit is absent. Confirm the product’s intended mapping-rule semantics before treating any behavior as final.

## GO/NO-GO

**NO-GO.** Focused resolver tests pass, but migration-history/data integrity, endpoint auditability, integration coverage, and the full Tally suite remain unresolved. No production write gate was enabled and no Tally ERP write was issued.

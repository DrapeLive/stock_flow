# Phase 4B.7 — Stock-Master Mapping & Inventory Data Completion (Source Only)

Status: **COMPLETED (source + isolated tests; nothing deployed, no migration executed)**
Date: 2026-11-08
Predecessor: `PHASE4B6_FIRST_MASTER_IMPORT_RESULT.md` (GO for mapping phase, NO-GO for writes)

## Safety compliance

- No live synchronization, no connector runs, no Tally reads or writes.
- Migration `tally/0029_tallystockmaster_balances.py` was **created but not executed**
  against the development/production database (only the isolated test DB applied it).
- No automatic item mapping was added; `TALLY_INVOICE_WRITES_ENABLED` /
  `TALLY_LEDGER_WRITES_ENABLED` remain `False`; agent `AutoSyncEnabled=False` untouched.
- Production data untouched; the five imported stock masters are unchanged.

## Task 1 — Balance support (zero vs unknown)

Root cause: the connector already parsed `OPENINGBALANCE`/`CLOSINGBALANCE` but dropped
them from the upload payload, and the backend had no fields for them.

- `TallyStockMaster` (`backend/apps/tally/models.py`): added
  `opening_balance` / `closing_balance` (`DecimalField(18,6)`, **NULL = Tally did not
  report it; 0 = real zero**) plus `opening_unit` / `closing_unit`.
- Migration `0029_tallystockmaster_balances` (file only; run it at deploy time).
- `TallyStockMasterInputSerializer` accepts `guid`, `alter_id`, `opening_balance`
  (nullable), `opening_unit`, `closing_balance`, `closing_unit`; the admin read
  serializer now exposes all of them.
- `upsert_stock_masters` updates the new fields through `_non_empty_update_values`:
  an absent/`null` balance never overwrites a known value, while an explicit `0` does.
- Connector: `StockMaster.OpeningBalance/ClosingBalance` became `decimal?` plus
  balance-unit strings; `ParseQuantityParts` treats missing text and the
  `Not Found`/`Not Applicable` sentinels as **unknown (null)**, parses the numeric
  token (sign preserved, e.g. `-5 nos`) and keeps the unit token.

## Task 2 — GUID / AlterId extraction fix

Root cause of the empty `guid`/`alter_id` columns on the five imported rows:
the connector folded GUID into `ExternalId` only and never sent `guid`/`alter_id`;
the sync-input serializer did not accept them (`upsert_stock_masters` already did).

- XML path: `ParseStockMasters` now sets `Guid` (from `GUID`) and `AlterId`
  (from `ALTERID`, sentinel-normalized); the stock-item collection request now
  requests `ALTERID`. `ExternalId` stays `GUID ?? name`, so existing rows keep
  their identity.
- ODBC path: `GetStockMastersAsync` selects and maps `$GUID` and `$AlterID`.
  `shortcut: ODBC fallback reports no stock balances (left null/unknown); XML path is primary.`
- `UploadStockMastersAsync` payload now includes `guid`, `alter_id`,
  `opening_balance`/`opening_unit`, `closing_balance`/`closing_unit`.

Effect after the next approved master sync: the five connection-2 rows backfill
`guid` (same value as `external_id`) and `alter_id` plus opening/closing balances
(`Juniour Shirt` expected `1000 pcs` open/close; HSN stays empty because Tally
reports `Not Found` — only fixable in Tally itself).

## Task 3 — Mapping workflow audit

Audited `AdminStockMasterConfigurationView` / `DetailView`, `AdminStockMasterVerifyView`,
`AdminStockMasterAutoMatchView`, `TallyStockMasterConfigurationSerializer`, and the
model constraints.

- **Tenant isolation: sound.** Every admin stock/mapping view filters
  `company=admin_company(request)`; the serializer rejects foreign `connection`/`item`;
  verify scopes the master to `company` **and** the config's connection. Tests confirm.
- **No auto-verification by name: holds.** Auto-match uses exact name match only
  (multiple candidates → `ambiguous`, never applied), refuses masters lacking HSN or
  unit (`master_incomplete`), rejects HSN/unit conflicts with the configured mapping,
  and even with `apply=true` sets status **UNVERIFIED**, never VERIFIED. Verification
  always requires the explicit verify endpoint by an admin.
- **Duplicate assignment: gap found and fixed.** Nothing previously stopped one stock
  master being verified/assigned to several mappings. Now:
  - `POST .../verify/` returns 400 when the master is already assigned to another
    active mapping on the same connection.
  - Auto-match (dry-run and apply) reports `master_assigned` and skips such candidates.
- Existing unique constraints still guarantee at most one active mapping per
  (connection, item), per (connection, category), and one connection default.

## Task 4 — Inventory-readiness diagnostics

- New codes in `diagnostics.py`: `stock_mapping_incomplete` (already emitted, now in
  the contract), `stock_masters_not_imported`, `stock_mapping_coverage`,
  `stock_item_unit_missing`, `stock_balance_unknown`.
- `accounting_config_readiness()` now emits non-blocking warnings for: no imported
  masters, unmapped/unverified masters (`n of m`), masters missing HSN or unit, and
  masters whose closing balance Tally never reported (`stock_balance_unknown`,
  info — explicitly **not** invoice-blocking, since no business rule depends on it).
- `GET /api/tally/master-sync-status/` now also returns `stock_masters`,
  `stock_masters_verified` and an "unverified mappings" warning.

## Task 5 — Tests (all green)

- Django: `python manage.py test apps.tally` → **235 passed** (5 new in
  `StockMasterBalanceMappingTests`: upload persists guid/alter_id/balances, unknown
  never overwrites and `0` records zero, verify duplicate guard, auto-match never
  verifies and skips assigned masters, readiness codes present and non-blocking).
  Test run used `DEBUG=True` + source mount (the container image bakes code and the
  env default `DEBUG=False` enables `SECURE_SSL_REDIRECT`, which 301-redirects the
  test client). This is a test-runner environment note, not a product change.
- .NET: `dotnet test` → **154 passed**, updated `stock_items_response.xml`
  (GUID/ALTERID/zero-vs-empty balances) and assertions to the new semantics
  (empty `<CLOSINGBALANCE/>` is now `null`, not `0`).
- `makemigrations tally --check` clean (0029 matches models exactly).

## Remaining blockers for invoice writes (unchanged NO-GO)

1. All five Tally stock masters have no HSN — must be fixed in Tally, then re-synced.
2. Mappings still need to be created/verified manually in the admin.
3. Voucher-type inventory capability still NULL in Tally data.
4. Deploy steps pending approval: run migration `tally 0029`, rebuild/redeploy the
   connector, then one approved master sync to backfill guid/alter_id/balances.

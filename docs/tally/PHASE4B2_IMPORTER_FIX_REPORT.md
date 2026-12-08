# Phase 4B.2 — Importer Fix Report

Date: 2026-11-08
Scope: smallest safe fixes for the defects root-caused in Phase 4B.1, plus tests and an admin diagnostics contract.
Verdict: **GO for deploying the importer fixes to the test backend; NO-GO for live invoice writes / production.**

## Safety constraints honored

- No production VPS or database changes.
- No Tally master or voucher create/modify operations.
- No invoice approval, enqueue, or import actions.
- No write-gate environment changes.
- No live sync was run; `AutoSyncEnabled` remains `false`.
- Tests use captured XML fixtures, not the live Tally endpoint.

## Root causes addressed

1. **Stock export silently returned zero items.**
   `List of Stock Items` produced `<RESPONSE>Unknown Request, cannot be processed</RESPONSE>`, which `ThrowIfTallyFailed` did not classify as an error. The sync completed with zero stock masters.
2. **HSN was always empty.**
   The working stock collection exposes `GSTHSNCODE`; the parser read `GSTHSNNAME|HSN|HSNSAC`. Tally also returns the sentinel `Not Found` for unset HSN.
3. **Tally sentinels and attributes were not normalized.**
   Names resolve through `NAME` attributes; empty fields carry `&#4;` and text sentinels such as `Not Found` / `Not Applicable`.
4. **Voucher inventory capability was invented as `false`.**
   Tally omits `ISINVENTORYVOUCHER` for standard voucher types, so the agent and backend stored a fabricated `false`.
5. **Connector runs were unattributed.**
   The agent never transmitted its identifier, so `TallySyncRun.agent` stayed `NULL`.
6. **Readiness messages were not machine-actionable.**
   The diagnostics contract lacked a stable `invoice_blocking` field and codes for the newly honest states.

## Changes

### Tally agent

- `src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs`
  - Stock export now uses a company-scoped `StockItem` collection:
    `Name`, `GUID`, `BASEUNITS`, `PARENT`, `GSTHSNCODE`, `OPENINGBALANCE`, `CLOSINGBALANCE`.
  - `ThrowIfTallyFailed` now rejects:
    - text-only `<RESPONSE>` (for example the 59-byte unknown-request response),
    - unexpected root elements,
    - empty `<ENVELOPE>`.
    Empty element-only `<RESPONSE></RESPONSE>` and legacy `<RESPONSE><COMPANY>` remain valid.
  - `ParseStockMasters`:
    - prefers the `NAME` attribute,
    - reads `GSTHSNCODE`,
    - normalizes `&#4;`, `Not Found`, and `Not Applicable` to empty,
    - parses opening/closing balances from values such as `"1000 pcs"`.
  - Obsolete `BuildExportRequest` removed.
- `src/StockFlowTallyAgent.Core/Models/StockMaster.cs`
  - Added `OpeningBalance` and `ClosingBalance`.
- `src/StockFlowTallyAgent.Core/Models/VoucherType.cs`
  - `IsInventoryVoucher` is now `bool?`; `null` means Tally omitted the field.
- `src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs`
  - Sync start sends `agent_identifier`, or `null` when the local setting is blank.
  - Voucher upload naturally serializes an omitted inventory flag as `null`.
- Tests: `tests/StockFlowTallyAgent.Tests/StockMasterImportTests.cs` and `Fixtures/*.xml`
  (company, stock items, empty collection, unknown request, voucher types).

### Backend

- `apps/tally/models.py`
  - `TallyVoucherType.is_inventory_voucher`: `BooleanField(null=True, blank=True, default=None)`.
- `apps/tally/migrations/0028_voucher_inventory_capability_nullable.py`
  - Schema change plus data migration `false -> None`; reverse migration restores `false`.
- `apps/tally/serializers.py`
  - `SyncStartSerializer.agent_identifier` (optional UUID, nullable).
  - `TallyVoucherTypeInputSerializer.is_inventory_voucher` accepts `null`.
- `apps/tally/views.py`
  - Agent auth: a provided identifier must match the authenticated agent.
  - API-key auth: a provided identifier must resolve to an active agent on the same connection; otherwise `400`.
  - Omission keeps the previous behavior (`agent = NULL`).
- `apps/tally/services.py`
  - Unknown inventory capability now preserves `None`; explicit `false` is still stored.
  - Readiness:
    - `None` -> `voucher_inventory_capability_unverified` (warning, non-blocking),
    - `false` -> existing `voucher_type_not_inventory` (error, blocking),
    - blank / `Default` numbering -> `voucher_numbering_unverified`,
    - other non-automatic numbering -> `voucher_numbering_invalid` (error, blocking).
  - New voucher types default `is_inventory_voucher` to `None`, not `false`.
- `apps/tally/diagnostics.py`
  - Stable diagnostic contract with `invoice_blocking`. Phase 4B.3 made it independently settable; readiness now gates on it directly.
- Tests: `apps/tally/tests.py` (`ImporterAttributionTests`, `ImporterDiagnosticsTests`).

## Diagnostics contract

| Code | Severity | Invoice blocking | Meaning |
|---|---|---|---|
| `stock_export_failed` | error | yes | Tally rejected the stock export or returned an unusable payload |
| `stock_item_hsn_missing` | error | yes | Mapped stock item has no HSN |
| `voucher_inventory_capability_unverified` | warning | no | Tally omitted `ISINVENTORYVOUCHER` |
| `voucher_numbering_unverified` | error | yes | Numbering blank or `Default` |
| `voucher_numbering_invalid` | error | yes | Numbering reported but not automatic |
| `connector_run_unattributed` | error | no | Run has no agent attribution |
| `invoice_stock_master_missing` | error | yes | Selected shared stock item is missing/incomplete |
| `sales_ledger_classification_invalid` | error | yes | Sales ledger is not under Sales/Income |
| `tax_ledgers_missing` | warning | no | No tax ledgers configured (allowed for exempt/nil) |

Readiness issue payloads now always include `code`, `message`, `severity`, `action`, `invoice_blocking`.

## Verification

| Check | Result |
|---|---|
| `dotnet test tally-agent\StockFlowTallyAgent.sln` | 154 passed, 0 failed |
| `manage.py test apps.tally` (`config.settings_local_test`) | 224 passed, 11 skipped, 0 failed |
| `manage.py makemigrations --check --dry-run` | No changes detected |
| `manage.py check` via test runner | No issues |
| `graphify update .` | 7882 nodes, 18490 edges |

Django tests ran in a one-off bind-mounted container with in-memory SQLite to avoid modifying the running `web` service or the local Postgres data. The new migration was verified for model consistency (`makemigrations --check`) but was not applied to the local Postgres database.

## Residual risks / not verified

- **No live sync or end-to-end run.** `backendtest.xlapparals.in` is unreachable from the laptop and live sync remains unapproved.
- **Agent identity mismatch exists in the current install:** the agent setting is
  `fdf9b07a-3fbc-4a82-839c-890210d0cd8b`, while the only backend `TallyAgent` row is
  `3b298685-dfc5-4fd3-b8a7-db10a278a405`. With the new attribution check, this agent will receive `400 agent_identifier` until it is re-registered or the identities are reconciled. This is intentional honesty, not an automatic association.
- **HSN on `Juniour Shirt` is genuinely absent in Tally** (`Not Found`), so it will import with an empty HSN and remain invoice-blocking until HSN is set in Tally or mapped to another item.
- **Unknown inventory capability is a warning, not a block.** Tally never emits the flag; blocking on it would permanently block invoices for standard voucher types. Invoice safety still depends on `voucher_mode=INVENTORY`, stock mapping, numbering, and the Tally write gate.
- `Sales` numbering is reported as `Default`; readiness still treats that as unverified/blocking.
- Postgres-specific migration execution was not run against a disposable Postgres instance.

## GO / NO-GO

- **GO** — deploy these importer changes to the test backend, run migration `0028`, and perform one explicitly approved test sync to confirm 5 stock items import with units, the real item's HSN, and an attributed run.
- **NO-GO** — production invoice writes until the approved sync confirms:
  1. stock masters import non-empty and are not silently zero,
  2. `Juniour Shirt` or a replacement mapped item has a valid HSN,
  3. voucher numbering readiness is resolved (`automatic`),
  4. the agent identifier mismatch is reconciled,
  5. migration `0028` has been applied to the target database with a backup.

## Next phase

Run the approved single test sync, capture the new stock/voucher payloads, then write Phase 4C as the live-validation and production-cutover plan.

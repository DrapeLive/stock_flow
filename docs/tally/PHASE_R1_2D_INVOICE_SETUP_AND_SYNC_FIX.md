# Phase R1.2D — Invoice Setup Save Fix, Junior Shirt HSN Audit, Sync Diagnostics

Date: 2026-11-10
Scope: local only (Compose PostgreSQL `connection id=2` + local TallyPrime export endpoint `http://127.0.0.1:9000`). No production access. All Tally write gates remain `false`.

## 1. Junior Shirt HSN — audit result: HSN is genuinely absent in Tally

Deep export was run against the live test company to rule out a parser bug.

- Script: `backend/scripts/r1_2d_junior_shirt_deep_export.ps1`
- Evidence: `backend/manual_verification/r1_2d_junior_shirt_deep_export.xml`
- Result: `GSTHSNCODE` appears 5 times (item level, `GSTDETAILS.LIST`, `STATEWISEDETAILS.LIST`, `ALLGSTDETAILS.LIST`) and every occurrence is `Not Found` for `Juniour Shirt` (GUID `...-000000f7`).

Conclusion: the missing HSN is a master-data gap in TallyPrime, not an import bug. Backend must not fabricate an HSN.

**Owner action:** in TallyPrime open the item `Juniour Shirt`, set its GST HSN/SAC under the item's GST details, then re-run the master import. The readiness code `invoice_stock_master_incomplete` will clear on the next import.

## 2. Voucher inventory capability — unverifiable from export

- Script: `backend/scripts/r1_2d_voucher_types_export.ps1`
- Evidence: `backend/manual_verification/r1_2d_voucher_types_export.xml`
- `ISINVENTORYVOUCHER` is not returned by the collection export at all (0 occurrences), so `TallyVoucherType.is_inventory_voucher` stays `NULL` for all 25 voucher types and readiness keeps reporting `voucher_inventory_capability_unverified`.

**Owner action:** confirm "Is this an Inventory Voucher?" for the Sales voucher type in TallyPrime. Until then invoice sync stays blocked by design.

## 3. Invoice Setup save behaviour (backend)

Previously a save was rejected with 400 when the selected stock master had no HSN or unit, and readiness warnings were reported unscoped (masters/ledgers from every connection).

Changes in `backend/apps/tally/views.py` (`AdminConnectionDetailView.patch`):
- Draft saving is always allowed. HSN/unit gaps no longer return 400.
- `invoice_stock_master_name` is persisted with the config.
- `unit` is only overwritten when the selected master actually has one.
- After save, readiness is recomputed and `accounting_config_state` becomes `VERIFIED` when ready, else `NEEDS_REVIEW`.
- Response now returns `saved`, `ready`, `blocking`, `warnings`, so the client can report the exact outcome.

`backend/apps/tally/services.py` (`accounting_config_readiness`):
- Deleted master → `invoice_stock_master_missing`.
- Existing master with gaps → new `invoice_stock_master_incomplete`, message names the item and the missing fields ("Saving is allowed, but invoices are blocked: ... has no HSN/SAC").
- Redundant unit check removed; readiness is scoped to the connection.
- New code registered in `backend/apps/tally/diagnostics.py` `DIAGNOSTIC_CODES`.

`AdminInvoiceTestImportView` now lists exactly which config fields are missing instead of a generic "configuration is incomplete".

## 4. Invoice Setup screen (Flutter)

`mobile/lib/features/tally/tally_accounting_screen.dart`:
- `_save()` allows partial drafts, validates only selected ids and selected tax rows, sends ids conditionally, and shows either "Configuration saved. Ready for invoice sync." or "Configuration saved. N item(s) still block invoices — see the checklist.", then reloads.
- Readiness split into **Blocking invoices** (`invoice_blocking == true`, falling back to `severity == 'error'` when the flag is absent) and **Master data summary (does not block saving)**, with a one-line summary.
- New "Test Tally connection" action using `testCompanyAuthorization`, reporting test-import / test-company / identity-match reasons.
- Fixed RenderFlex overflows: tax rows now two lines (GST type + ledger, rate + delete), voucher dropdown `isExpanded` with ellipsis.
- `mobile/lib/features/tally/tally_ui.dart`: `TallySectionTitle` trailing now scales down instead of overflowing.

## 5. Tests

- New: `backend/apps/tally/test_accounting_config_save.py` — draft save with HSN-less master (200, `NEEDS_REVIEW`, blocking `invoice_stock_master_incomplete`, persisted values), full valid save (`VERIFIED`, ready), partial draft persist + reload, invalid state code 400.
- Django: `apps.tally.test_accounting_config_save apps.tally.test_approval` → 52 passed.
- Full Django suite: 591 tests, 12 failures — all in `apps.orders` (order flow / stock-depletion notification). Verified pre-existing: `AdminDraftAcceptTests.test_accept_notifies_agent` still fails with 403 on unmodified code (stash check). Not related to tally.
- Flutter: `flutter analyze` clean (only pre-existing info/warnings); `flutter test` → 364 passed.
- Django tests must be run with `set DJANGO_SETTINGS_MODULE=config.settings_local_test&& python manage.py test ...` (default settings redirect to HTTPS and break API tests).

## 6. Still blocked (owner / data, not code)

1. Junior Shirt HSN must be set in TallyPrime, then re-import.
2. Voucher inventory capability must be confirmed in TallyPrime.
3. Saved sales ledger is `Trends` (a customer ledger, id 29); `Local Sale` (id 24, Sales Accounts) is the valid choice. The screen now flags this as a blocking issue.
4. No invoice has been written to Tally; all write gates remain disabled.

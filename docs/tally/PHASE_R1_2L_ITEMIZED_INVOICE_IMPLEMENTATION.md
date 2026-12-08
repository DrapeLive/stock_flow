# Phase R1.2L — Itemized Invoice Implementation

## Summary
Completed itemized Sales invoice sync pipeline from StockFlow to TallyPrime. StockFlow remains source of inventory/prices; Tally handles invoices only. No reverse sync. Negative Tally stock acceptable when explicitly permitted. Only Sales invoices synchronized.

## Changes

### Backend (Python/Django)

**services.py**
- `accounting_config_readiness()`: INVENTORY branch now checks `tally_stock_deduction_allowed` config flag
- New error code: `tally_stock_deduction_not_allowed` (`invoice_blocking=True`)
- `_outbound_invoice_snapshot()`: added `tally_stock_deduction_allowed` to snapshot payload (propagated to C# agent)

**views.py**
- PATCH `/api/tally/connections/{id}/accounting/` persists `tally_stock_deduction_allowed`
- Preserves backward compatibility with deprecated `stock_neutrality_verified` field
- Fixed indentation bug in accounting config PATCH handler

**test_accounting_config_save.py**
- Added 3 tests: `test_inventory_representation_blocks_without_stock_deduction_allowed`, `test_inventory_representation_passes_after_stock_deduction_allowed`, `test_inventory_endpoint_block_survives_patch_without_explicit_flag`

**test_approval.py**
- Migrated 3 inventory readiness tests to use new flag and error code

**test_auto_config.py**
- Updated fixture dicts to include `tally_stock_deduction_allowed: true`

**tests.py**
- Updated normalization test expectations

### C# Tally Agent

**OutboundInvoice.cs**
- Added `TallyStockDeductionAllowed` bool property (model-only; backend safety gate, not yet emitted to XML)

**TallyBackendClient.cs**
- `ParseOutboundInvoice()` now reads `tally_stock_deduction_allowed` from accounting config in snapshot

### Mobile (Flutter)

**tally_accounting_screen.dart**
- Added `_tallyStockDeductionAllowed` state variable
- Load/save via `updateAccountingConfig` API
- Checkbox renders only when `_invoiceRepresentation == 'INVENTORY'`
- Disabled when config not ready for inventory sync

### Test Results
- Python tally suite: **229 passed, 11 skipped** (2 pre-existing errors in `test_auto_config.py` fixed in R1.2M)
- C# test suite: **168 passed, 0 failed, 1 skipped**
- Flutter widget tests: **3 passed**
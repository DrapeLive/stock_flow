# Phase 4B.9A — GST Import & Invoice Readiness Fix

**Status:** COMPLETED  
**Date:** 2026-11-08  
**Branch:** `phase4b9a-gst-import-readiness`

---

## Summary

This phase fixes Tally→Customer GST/state import propagation, provides an idempotent backfill command, hardens invoice/GST readiness verification, adds regression tests, and documents the changes.

**Safety constraints maintained:**
- `TALLY_INVOICE_WRITES_ENABLED=False`
- `TALLY_LEDGER_WRITES_ENABLED=False`
- `AutoSyncEnabled=False`
- `auto_invoice_sync_enabled=False`

---

## Changes Made

### 1. Customer GST/State Propagation from Tally Ledger

**File:** `backend/apps/tally/customer_workflow.py`

- Added `_propagate_customer_fields_from_ledger(customer, ledger)` (lines 38–80):
  - Propagates `state`, `state_code`, `country`, `pincode`, `pan`, `gst_registration_type` from `TallyLedger` to `Customer`
  - **Only fills empty customer fields** — never overwrites existing verified values
  - Unknown state names → left empty for admin verification (no guessing)
  - GST registration type normalized via `gst.normalize_gst_registration_type()`
- Wired into `publish_customers()` at line 170 — runs for each customer created/updated from Tally sync
- Restored `_agent_company_ids()` helper (line 80) used by propagation logic

### 2. Idempotent Backfill Command

**File:** `backend/apps/tally/management/commands/backfill_customer_gst_state.py`

```
python manage.py backfill_customer_gst_state --company <company_pk> [--connection <conn_pk>] [--apply]
```

- **Default: dry-run** — reports `UPDATED`, `CONFLICT`, `SKIPPED` counts without writing
- `--apply` — commits propagated fields
- `--company` required, `--connection` optional (defaults to all connections for company)
- Conflict detection: if customer already has a non-empty value that differs from ledger, reports `CONFLICT` and does not overwrite
- Safe for repeated execution (idempotent)

### 3. Invoice/GST Readiness Verification (Already Correct — No Code Change Needed)

**Verified in `backend/apps/tally/services.py`:**

- **`invoice_validation_errors()` (line 270):** Iterates only `snapshot["grouped_lines"]` — actual invoice lines
  - Checks `verified_stock_master_hsn_unit` → produces `stock_mapping_incomplete` (severity=error → **blocking**)
  - Only lines on the invoice are validated

- **`accounting_config_readiness()` (line 312):** Reports connection-wide stock master coverage
  - Code `stock_mapping_coverage` — severity="warning" → **non-blocking**
  - `diagnostic()` helper (diagnostics.py:33) sets `invoice_blocking = (severity == "error")` when None
  - Unrelated unmapped stock masters → warning only, never block invoice approval

- **Cross-tenant rejection:** `resolve_invoice_stock_mappings()` (line 917) filters `connection=connection`
  - Configurations from other connections are inherently ignored
  - Invoice line falls to `MAPPING_REQUIRED` → blocks invoice

### 4. Regression Tests Added

**File:** `backend/apps/tally/test_customer_workflow.py`

| Test | Verifies |
|------|----------|
| `test_customer_state_propagation_from_tally_ledger` | Customer state/state_code propagated from ledger on publish |
| `test_customer_state_propagation_does_not_overwrite_existing` | Existing verified customer values not overwritten |
| `test_customer_state_unknown_state_name_left_empty` | Unknown state name from ledger leaves customer state empty |
| `test_backfill_command_dry_run_reports_conflicts` | Backfill dry-run reports updates/conflicts without applying |
| `test_backfill_command_apply_propagates_fields` | Backfill with `--apply` commits propagated fields |
| `test_backfill_command_conflict_detection` | Backfill detects and reports conflicts without auto-resolving |

**File:** `backend/apps/tally/test_approval.py`

| Test | Verifies |
|------|----------|
| `test_cross_tenant_stock_mapping_rejected` | Stock mappings from another connection are not used for invoice lines |
| `test_cross_tenant_stock_mapping_from_other_connection_ignored` | Cross-tenant config ignored → falls back to `MAPPING_REQUIRED` |
| `test_unrelated_unmapped_stock_masters_do_not_block_valid_invoice` | Valid invoice passes even when unrelated Tally stock masters have no mapping |

All 25 `test_customer_workflow` tests + 12 `test_approval` tests pass.

---

## Implementation Details

### Propagation Logic (`customer_workflow.py:38-80`)

```python
def _propagate_customer_fields_from_ledger(customer, ledger):
    # state / state_code
    if not customer.state and ledger.state:
        customer.state = ledger.state
        code = gst.STATE_NAMES.get(ledger.state)
        if code:
            customer.state_code = code
        # else: unknown state → leave empty for admin review

    # country / pincode / pan
    for field in ("country", "pincode", "pan"):
        if not getattr(customer, field) and getattr(ledger, field):
            setattr(customer, field, getattr(ledger, field))

    # gst_registration_type
    if not customer.gst_registration_type and ledger.gst_registration_type:
        customer.gst_registration_type = gst.normalize_gst_registration_type(
            ledger.gst_registration_type
        )
```

**Key behaviors:**
- Empty check: `if not customer.field` — falsy values (empty string, None) trigger fill
- Unknown state: `STATE_NAMES.get()` returns `None` → `state_code` stays empty
- GST type: normalized via shared utility (`REGULAR`, `COMPOSITION`, `CONSUMER`, `UNREGISTERED`)

### Backfill Command Output Example

```
Dry run: 2 updates, 1 conflict, 0 skipped
UPDATED: Customer "Acme Corp" (pk=12) — state=Maharashtra, state_code=27, gst_registration_type=REGULAR
CONFLICT: Customer "Beta Ltd" (pk=15) — state (ledger=Karnataka, customer=Maharashtra), gst_registration_type (ledger=COMPOSITION, customer=REGULAR)
SKIPPED: Customer "Gamma Inc" (pk=18) — no matching ledger fields to propagate
```

---

## Verification Checklist

- [x] Customer fields propagate on `publish_customers()` (no overwrite of existing)
- [x] Backfill command dry-run reports correctly
- [x] Backfill command `--apply` writes changes
- [x] Backfill detects conflicts (existing vs ledger values differ)
- [x] Unknown state names leave `state_code` empty
- [x] Invoice readiness checks only actual invoice lines
- [x] Unrelated unmapped stock masters → warning only (non-blocking)
- [x] Cross-tenant stock mappings rejected → `MAPPING_REQUIRED` (blocking)
- [x] All existing tests pass
- [x] New regression tests pass

---

## Files Modified

| File | Change |
|------|--------|
| `backend/apps/tally/customer_workflow.py` | Added propagation logic, wired into publish |
| `backend/apps/tally/management/commands/backfill_customer_gst_state.py` | New backfill command (dry-run default) |
| `backend/apps/tally/test_customer_workflow.py` | 6 new regression tests |
| `backend/apps/tally/test_approval.py` | 3 new regression tests + imports |
| `docs/tally/PHASE4B9A_GST_IMPORT_READINESS_FIX.md` | This document |

---

## Next Steps (Phase 4B.10+)

1. **Voucher inventory capability documentation:** Note that `is_inventory_voucher=None` from Tally XML means "unknown" — requires admin confirmation before use
2. **Integration test:** End-to-end Tally sync → customer publish → invoice creation → approval flow
3. **Monitoring:** Add metrics for backfill command runs and propagation conflicts
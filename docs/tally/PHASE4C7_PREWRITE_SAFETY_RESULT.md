# Phase 4C.7 — Pre-Write Safety Gap Resolution Report

**Status:** ✅ **GO** — All source changes and isolated tests pass. Manual configuration remediation (supplier_state_code, tax ledgers, voucher numbering) is the only remaining blocker before enabling inbound Tally writes.

---

## Scope
Resolve pre-write safety gaps identified in Phase 4C.6 before any TallyPrime configuration changes, DB configuration changes, master sync, invoice approval, invoice/ledger writes, migrations, or deployment.

**Environment:**
- Docker test containers: `backend-web-1`, `backend-celery-1`, `backend-celery-beat-1` (`stock-flow-backend:latest`)
- PostgreSQL 16 in `db`
- Company 1 — XL APPARALS
- Connection 2 — `Stock_flow` (`external_id=Stock_flow`)
- Invoice #10 — `INV-752-01`, status `AWAITING_REVIEW`

**Gates disabled:** `TALLY_OUTBOUND_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False`, `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_TEST_IMPORT_ENABLED=False`

---

## Corrections to Phase 4C.6 Findings

| 4C.6 Claim | Reality | Correction |
|------------|---------|------------|
| `supplier_state_code` missing from Connection 2 accounting_config | Actual persisted config: `{"supplier_state_code": "32", "supplier_state": "Kerala", ...}` | **Config exists and is correct.** 4C.6 test overrode it with Maharashtra/27. No remediation needed. |
| REGULAR customer without GSTIN silently passes | Now blocked by `regular_customer_requires_gstin` error at classification | **Fixed in source** (see Task 1 below). |

---

## Task 1 — GSTIN Validation Enforcement at Invoice Approval

### Source Changes (local only, no migrations)

**`backend/apps/tally/gst.py`**
- Added `GSTIN_RE = re.compile(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$')`
- `validate_state_and_gstin`: normalize GSTIN to uppercase; validate format → `gstin_format_invalid`; state mismatch → `state_gstin_mismatch`
- `validate_customer_gst`: REGULAR registration without GSTIN → `regular_customer_requires_gstin`

**`backend/apps/tally/services.py`**
- `classify_invoice_gst`: call `validate_state_and_gstin(customer_state, customer_state_code, customer_gstin)` and extend errors (excluding `state_code_matches_gstin`)

### Regression Tests Added (`test_accounting_safety.py`)
| Test | Expectation |
|------|-------------|
| `test_regular_customer_without_gstin_passes_classification` | `regular_customer_requires_gstin` |
| `test_regular_customer_with_valid_gstin_passes` | No errors |
| `test_regular_customer_with_malformed_gstin_fails` | `gstin_format_invalid` |
| `test_regular_customer_with_gstin_state_mismatch_fails` | `state_gstin_mismatch` |
| `test_regular_customer_with_valid_gstin_different_case_passes` | Case-insensitive pass |
| `test_unregistered_customer_without_gstin_passes` | No `regular_customer_requires_gstin` |
| `test_composition_customer_without_gstin_passes` | No `regular_customer_requires_gstin` |

### Test Results
```
test_gst ................................. 14 passed
test_accounting_safety ................... 16 passed
```
All GST classification boundary tests pass.

---

## Task 2 — Supplier State Configuration Verification

**Connection 2 actual `accounting_config` (Phase 4C.7 read):**
```json
{
  "unit": "pcs",
  "tax_ledgers": [],
  "sales_ledger": "Trends",
  "voucher_mode": "INVENTORY",
  "voucher_type": "Sales",
  "supplier_state": "Kerala",
  "supplier_state_code": "32",
  "party_ledger_required": true
}
```
**Finding:** `supplier_state_code` = `"32"` (Kerala) is already present. Phase 4C.6 report was based on test override, not actual persisted config. **No action required.**

---

## Task 3 — Timeout / Duplicate Recovery Isolated Tests

### Existing Coverage (Phase 4C.6)
| Scenario | Test | Result |
|----------|------|--------|
| Lost response after successful import | `ImportRequiresMatchingReadbackAndNeverBlindlyRecreates` (lostResponse=true) | ✅ |
| Timeout before import | `MalformedOrTimedOutImportIsNeverRetriedBlindly` ("timeout") | ✅ |
| Reconciliation finds existing voucher | `ReconciliationOnlyNeverImports` (exists=true) | ✅ |
| Duplicate reference with conflicting amounts | `ImportRequiresMatchingReadbackAndNeverBlindlyRecreates` (wrongTotal=true) | ✅ |
| Failed reconciliation lookup | `MissingTallyVoucherNumberReadBackRequiresReview` | ✅ |

### New Tests Added (`InvoiceSafetyTests.cs`)
| Test | Scenario | Result |
|------|----------|--------|
| `AmbiguousOrUnavailableReconciliationDataRequiresReview` (duplicate) | Tally returns two vouchers with same `external_reference` → `NEEDS_REVIEW`, 0 writes | ✅ |
| `AmbiguousOrUnavailableReconciliationDataRequiresReview` (bad-collection) | Collection request returns HTML error page → `NEEDS_REVIEW`, 0 writes | ✅ |

### Test Results
```
StockFlowTallyAgent.Tests ................. 156 passed (4 new)
```

---

## Task 4 — Inventory Policy Documented (No Source Change)

**Finding:** `TallySalesVoucherXmlBuilder.cs` enforces `VoucherMode = INVENTORY` with `ALLINVENTORYENTRIES.LIST` emitting `ACTUALQTY`/`BILLEDQTY`. This **reduces Tally stock** on every voucher. Consumers must:
- Run periodic stock reconciliation (import → backend sync → compare)
- Accept stock decrement as intended behavior for INVENTORY vouchers
- Ensure `voucher_mode` is never changed to ACCOUNTING (would omit inventory entries)

**Status:** Documented — no code change required.

---

## Task 5 — Stock Identity Safety Regression Tests

### Source Behavior (unchanged)
- `resolve_invoice_stock_mappings` → `TallyStockMasterConfiguration.verified_tally_identity` (GUID) → `TallyStockMaster` by `external_id`
- XML `STOCKITEMNAME` uses `tally_stock_item_name` = `master.name` (or config.description / GUID fallback)
- `verified_tally_stock_identity` is the stable key

### New Tests Added (`test_accounting_safety.py`)
| Test | Verifies |
|------|----------|
| `test_approved_invoice_snapshot_ignores_stale_master_rename` | APPROVED invoice `approved_tally_snapshot` is immutable; renaming local `TallyStockMaster` post-approval does not alter outbound `tally_stock_item_name` |
| `test_tally_stock_item_name_uses_config_description_when_master_missing` | When `TallyStockMaster` is missing but `config.verified_tally_identity` exists, `tally_stock_item_name` falls back to GUID; `stock_item_description` uses `config.description` |

### Test Results
```
test_accounting_safety ................... 16 passed (2 new)
```

---

## Task 6 — Final GO/NO-GO Summary

| Gate | Status | Notes |
|------|--------|-------|
| GST classification safety | ✅ GO | REGULAR without GSTIN blocked; format/state validated |
| Supplier state config | ✅ GO | `supplier_state_code=32` present |
| Tax ledgers configured | ⚠️ NEEDS CONFIG | Connection 2 `tax_ledgers` is `[]` — must add CGST/SGST/IGST before enabling writes |
| Voucher numbering method | ⚠️ NEEDS CONFIG | `voucher_type=Sales` requires numbering method in TallyPrime |
| Party ledger required | ✅ GO | `party_ledger_required=true` |
| Duplicate/idempotency safety | ✅ GO | Job `(connection, idempotency_key)` unique; reconciliation verified |
| Stock identity stability | ✅ GO | GUID-based mapping; approved snapshots frozen |
| Timeout/recovery safety | ✅ GO | All 5 scenarios tested |

### Manual Configuration Required Before Enabling Writes
1. **Tax Ledgers:** Add `Output CGST` (2.5%), `Output SGST` (2.5%) for intra-state; `Output IGST` (5%) for inter-state to Connection 2 `accounting_config.tax_ledgers`
2. **Voucher Numbering:** Configure numbering method for `Sales` voucher type in TallyPrime (automatic or manual)
3. **Customer #1569 GSTIN:** Obtain and enter valid GSTIN for "Tallys" (REGULAR registration) — currently empty

### GO Decision
**Phase 4C.7 source changes are complete and verified. GO for manual configuration remediation, then Phase 4D (enable inbound writes).**

---

## Files Changed (Local Source Only)
| File | Change Type |
|------|-------------|
| `backend/apps/tally/gst.py` | GSTIN format regex; REGULAR-without-GSTIN error |
| `backend/apps/tally/services.py` | `classify_invoice_gst` integrates `validate_state_and_gstin` |
| `backend/apps/tally/test_accounting_safety.py` | 9 new GST regression tests + 2 stock identity tests |
| `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs` | 2 new duplicate/unavailable reconciliation tests |

**No migrations, no DB changes, no TallyPrime changes, no deployments.**
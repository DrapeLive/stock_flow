# Phase R1.3F — Queued Invoice Verification

**Date:** 2026-11-12  
**Invoice:** INV-753-01 (ID 11) · Order 753  
**Connection:** Stock_flow (ID 2) · GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`  
**Status:** All safety gates PASS — awaiting user authorization for TEST_IMPORT

---

## 1. Invoice State

| Field | Value |
|-------|-------|
| Invoice ID | 11 |
| Invoice Number | INV-753-01 |
| Order ID | 753 |
| Review Status | **APPROVED** |
| Approved At | 2026-11-11T20:38:04Z |
| Dispatch Date | 2026-11-12 (Asia/Kolkata) |
| Total | ₹3,402.00 |
| Readiness | **READY** (blocking=[], warnings only) |

### Customer
- Name: Trends (ID 1567)
- GSTIN: 32AAAFX2362C1ZP
- State: Kerala (code 32)
- Ledger: Trends (ID 29)

### Line Items
| HSN | Item | Qty | Rate | Amount | Mapping | Tally Stock |
|-----|------|-----|------|--------|---------|-------------|
| 62052000 | 1736 (kids, slim fit) | 9 pcs | ₹360 | ₹3,240 | **VERIFIED** | Juniour Shirt (ID 5) |

### Tax Allocations
- CGST 2.5% → Output CGST (₹81.00)
- SGST 2.5% → Output SGST (₹81.00)
- Total GST: ₹162.00

---

## 2. Stock Mapping

| Field | Value |
|-------|-------|
| Config ID | 4 (slim fit) |
| Status | **VERIFIED** |
| Tally Stock Master ID | 5 |
| Tally Stock Name | Juniour Shirt |
| HSN/SAC | 62052000 |
| Unit | pcs |
| Verified Identity | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` |

---

## 3. Connection State

| Field | Value |
|-------|-------|
| Connection ID | 2 |
| Name | Stock_flow |
| Status | **CONNECTED** |
| Is Test Company | Yes |
| Verified Identifier | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` |
| Connector Allowlisted | Yes |
| Last Successful Sync | 2026-11-11T17:15:32Z |
| Accounting Config Valid | Yes |

### Configuration
- Voucher Type: Gst Sale (ID 25) — INVENTORY mode
- Sales Ledger: Local Sale (ID 24)
- Invoice Representation: **INVENTORY**
- Invoice Tax Mode: NORMAL_GST
- Party Ledger Required: Yes
- **Tally Stock Deduction Allowed: True** ✅ (updated from false at 2026-11-12T02:18 UTC)

---

## 4. Stock Deduction Authorization

| Field | Value |
|-------|-------|
| Auth ID | 1 |
| Connection ID | 2 |
| Is Authorized | **True** |
| Authorized By | xl_apparals (ADMIN) |
| Authorized At | 2026-11-11T17:22:48Z |
| Risk Acknowledged | True |
| Reason | "Approved by tenant admin for controlled test-import on test company Stock_flow." |

---

## 5. Sync Jobs

### Job 2 (STANDARD)
- Status: QUEUED
- Attempt Count: 0
- Created: 2026-11-12T02:08:08Z
- Snapshot deduction flag: **True** ✅ (refreshed)

### Job 3 (TEST_IMPORT)
- Status: QUEUED
- Test Import Confirmed: 2026-11-12T02:08:43Z
- Attempt Count: 0
- Snapshot deduction flag: **True** ✅ (refreshed)

---

## 6. Safety Gates

| Gate | Value | Status |
|------|-------|--------|
| TALLY_TEST_IMPORT_ENABLED | True | ✅ PASS |
| TALLY_OUTBOUND_WRITES_ENABLED | False | ✅ PASS (write-safe) |
| TALLY_INVOICE_WRITES_ENABLED | False | ✅ PASS (write-safe) |
| NO_GST_TEST authorized | False | ✅ PASS (not used — NORMAL_GST) |
| Tally company is test company | Yes | ✅ PASS |
| Connector allowlisted | Yes | ✅ PASS |
| Invoice ready (readiness API) | true, blocking=[] | ✅ PASS |
| Stock deduction authorized | Yes (auth id=1) | ✅ PASS |
| Snapshot deduction flag | True | ✅ PASS |

---

## 7. Known Warnings (Non-Blocking)

1. **stock_mapping_coverage**: 4 of 5 imported stock masters unverified
2. **stock_item_hsn_missing**: 4 masters missing HSN/SAC codes
3. **stock_item_unit_missing**: 3 masters missing base units
4. **stock_balance_unknown**: 4 masters have no reported closing balance
5. **rule_engine_disabled**: TALLY_RULE_ENGINE_ENABLED not set

These do NOT block the import but should be addressed in future phases.

---

## 8. Outstanding Unknowns

| Item | Status | Action Required |
|------|--------|-----------------|
| **Educational Mode License** | ⚠️ UNKNOWN | Must manually verify in TallyPrime: F1 (Highlights) → Your License → confirm NOT in Educational Mode, or that date 2026-11-12 is permissible |

> **Critical**: If Educational Mode is active, it restricts operations to the 1st, 2nd, or 31st of the month. Today is the 12th, which would block the import. Please check the TallyPrime License screen and confirm.

---

## 9. Actions Taken This Session

1. Updated connection accounting config: `tally_stock_deduction_allowed = true`
2. Refreshed invoice_snapshot for Jobs 2 and 3 with updated deduction flag
3. Re-validated both jobs (status: VALID)
4. Created new TEST_IMPORT job (Job 3) for invoice 11
5. Verified all safety gates pass

---

## 10. Next Steps

1. **User to verify Educational Mode** in TallyPrime (manual check required)
2. Upon confirmation, issue explicit authorization for one `TEST_IMPORT` via POST to `/api/tally/invoice-sync/11/test-import/` with `{confirmation: true}`
3. Monitor connector processing and reconcile voucher read-back

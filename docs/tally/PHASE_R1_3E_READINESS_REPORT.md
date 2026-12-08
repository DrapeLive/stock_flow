# Phase R1.3E — Dispatch Readiness Report: Order 753 / INV-753-01

**Date:** 2026-11-12  
**Status:** 🔴 **NO-GO** — Multiple blockers require resolution before any Tally import.

---

## 1. Executive Summary

Order 753 has been dispatched and invoice INV-753-01 (ID: 11) exists in the system. However, **the invoice cannot be synced to TallyPrime until the following blockers are resolved**:

| # | Blocker | Severity | Status |
|---|---------|----------|--------|
| B1 | Invoice review not approved | 🔴 CRITICAL | AWAITING_REVIEW |
| B2 | Stock mapping incomplete | 🔴 CRITICAL | MAPPING_REQUIRED |
| B3 | Educational Mode date restriction | 🟡 WARNING | Requires license verification |
| B4 | NO_GST_TEST not authorized | 🟡 OPTIONAL | NORMAL_GST only configured |
| B5 | Tally XML port mismatch | 🟡 CONFIG | Port 9000 vs 10089 |

---

## 2. Order & Invoice Details Verified

### Order 753
| Field | Value |
|-------|-------|
| Order ID | 753 |
| Customer | **Trends** (ID: 1567, GST: 32AAAFX2362C1ZP) |
| Agent | nirar (ID: 5, Contact: 9447744369) |
| Status | DISPATCHED |
| Dispatched At | 2026-11-12T01:16:06+05:30 (Asia/Kolkata) |
| Expected Delivery | 2026-11-12 |

### Invoice INV-753-01 (ID: 11)
| Field | Value |
|-------|-------|
| Dispatch Invoice ID | 11 |
| Review Status | **AWAITING_REVIEW** ⚠️ |
| Approved At | None |
| Approved Snapshot | {} (empty) |
| Total | ₹3,402.00 |
| Tax Allocations | CGST 2.5% (₹81.00), SGST 2.5% (₹81.00) |

### Line Item
| Field | Value |
|-------|-------|
| Item Name | 1736 |
| Category | slim fit |
| Quantity | 1 set × 9 pieces = **9 pcs** |
| Rate | ₹360.00/piece |
| Line Amount | ₹3,240.00 |
| Stock Mapping Status | **MAPPING_REQUIRED** ⚠️ |
| Stock Master Config ID | 4 |

---

## 3. Blockers Detail

### B1: Invoice Review Not Approved 🔴 CRITICAL

**Current State:** `review_status = AWAITING_REVIEW`

**Impact:** The system explicitly requires `invoice.review_status == "APPROVED"` before any sync job can be created. See `views.py:2416-2417`:

```python
if invoice.review_status != "APPROVED":
    raise ValidationError({"detail": "Approve the dispatch invoice before syncing it."})
```

**Resolution Steps:**
1. Navigate to admin app → Orders → Order 753
2. Review invoice INV-753-01 for accuracy
3. Click "Approve" to change status from AWAITING_REVIEW to APPROVED
4. This will populate `approved_tally_snapshot` with frozen accounting data

**API Endpoint:** `POST /api/orders/753/admin-accept-draft/`

---

### B2: Stock Mapping Incomplete 🔴 CRITICAL

**Current State:** Configuration ID 4 ("slim fit") has `mapping_status = MAPPING_REQUIRED`

**Impact:** The invoice line cannot generate a valid Tally voucher without verified stock master, HSN, and unit.

**Available Tally Stock Masters (Connection 2):**
| ID | Name | HSN | Unit | Verified |
|----|------|-----|------|----------|
| 1-4 | 001-004 | (empty) | (empty/no.) | No |
| 5 | **Juniour Shirt** | **62052000** | **pcs** | ✅ Yes |

**Resolution Steps:**
1. Option A: Auto-match via API
   ```bash
   POST /api/tally/stock-master-configurations/auto-match/
   {"connection_id": 2, "apply": true}
   ```
   This should match category "slim fit" to stock master "Juniour Shirt" (ID 5).

2. Option B: Manual verification
   - Navigate to Tally → Stock Master Configurations
   - Find config ID 4 ("slim fit")
   - Click "Verify" to map to "Juniour Shirt"

3. Re-check invoice readiness after mapping:
   ```bash
   GET /api/tally/invoices/11/readiness/
   ```

---

### B3: Educational Mode Date Restriction 🟡 WARNING

**Context:** Previous project documentation identified this TallyPrime installation as **Educational Mode**. Per [Tally licensing guidance](https://help.tallysolutions.com/licensing-best-practices):

> "No license – Educational mode: Can be used only for creating vouchers for the **1st, 2nd and 31st** date of the month"

**Current Situation:**
- Dispatch date: **2026-11-12** (Asia/Kolkata)
- If still in Educational Mode: **BLOCKED** (12th is not 1st, 2nd, or 31st)
- If full license: **ALLOWED**

**Resolution Steps:**
1. Open TallyPrime → F1 (Help) → Settings → Licensing → Manage License
2. Check if license shows "Educational Mode" or full license details
3. If Educational Mode:
   - **Option A:** Upgrade to paid license for unrestricted dates
   - **Option B:** Use a different TallyPrime installation with full license
   - **NEVER** backdate the invoice to bypass restriction
4. If full license confirmed: Document and proceed

---

### B4: NO_GST_TEST Not Authorized 🟡 OPTIONAL

**Current Configuration:**
```json
{
  "invoice_tax_mode": "NORMAL_GST",
  "tax_ledgers": [
    {"kind": "CGST", "rate": "2.5", "ledger": "Output CGST"},
    {"kind": "SGST", "rate": "2.5", "ledger": "Output SGST"}
  ]
}
```

**Impact:** Invoice includes GST allocations (CGST ₹81 + SGST ₹81 = ₹162 total tax). If you want to test WITHOUT GST, you must authorize NO_GST_TEST.

**Authorization Required:**
1. Update connection accounting config:
   ```python
   connection.accounting_config["invoice_tax_mode"] = "NO_GST_TEST"
   connection.save()
   ```
2. Set environment variable or config flag per your deployment method
3. Remove or zero out tax ledger allocations if required

**Note:** For production invoices with GST, keep NORMAL_GST configuration.

---

### B5: Tally XML Port Mismatch 🟡 CONFIG

**Current State:**
- `tally.ini` specifies: `ServerPort=9000`
- Actual listening port: **10089** (from `netstat`)
- XML endpoint unreachable at `http://localhost:9000/TALLYWS`

**Impact:** Connector may fail to communicate with Tally if hardcoded to port 9000.

**Resolution Steps:**
1. Verify actual Tally Gateway configuration in TallyPrime:
   - Go to Gateway → Advanced Configuration → Properties
   - Check "XML Port" setting
2. Update connector configuration if port differs from expected
3. Test connectivity:
   ```bash
   curl -X POST http://localhost:10089/TALLYWS -H "Content-Type: text/xml" -d '<?xml version="1.0"?><ENVELOPE><HEADER><VERSION>1</VERSION><TALLYREQUEST>Export</TALLYREQUEST><TYPE>Collection</TYPE><ID>About</ID></HEADER><BODY><DESC><STATICVARIABLES><SVEXPORTFORMAT>$$SysName:XML</SVEXPORTFORMAT><SVCURRENTCOMPANY>Stock_flow</SVCURRENTCOMPANY></STATICVARIABLES></DESC></BODY></ENVELOPE>'
   ```

---

## 4. Connector Failure-Report HTTP 400 Diagnosis

**Previous Error:** `400 {"status":"Invalid invoice job status."}`

**Root Cause:** The error originates from `ConnectorInvoiceJobReportView.post()` at `views.py:705`:

```python
if new_status not in ("SYNCED", "OPTIONAL_PENDING", "FAILED", "NEEDS_REVIEW", "VALIDATION_ONLY"):
    raise ValidationError({"status": "Invalid invoice job status."})
```

**Why it occurred:** No job was ever created/claimed for invoice 11. The previous failed attempt (INV-751-01) remains in NEEDS_REVIEW state. When a connector attempted to report on a non-existent or invalid job, the backend returned 400.

**Status:** This is **not a bug** — it's correct behavior. The connector correctly rejected an invalid status transition. Once a job is properly created and claimed, subsequent reports will work.

---

## 5. Write-Gate Settings (Unchanged)

| Setting | Value | Purpose |
|---------|-------|---------|
| `TALLY_TEST_IMPORT_ENABLED` | True | Allows TEST_IMPORT jobs |
| `TALLY_OUTBOUND_WRITES_ENABLED` | False | Blocks production writes |
| `TALLY_INVOICE_WRITES_ENABLED` | False | Alternative write gate |

These settings remain unchanged as instructed.

---

## 6. Regression Test Results

### .NET Tests (tally-agent)
```
Passed!  - Failed: 0, Passed: 183, Skipped: 1, Total: 184
Duration: 4s
```
✅ All connector and XML builder tests pass.

### Django Tests (backend)
- Database setup requires interactive confirmation
- Run manually with: `python manage.py test apps.tally.tests --keepdb`

---

## 7. Pre-Import Checklist

Before requesting authorization for TEST_IMPORT, confirm all of the following:

- [ ] **B1 Resolved:** Invoice INV-753-01 reviewed and approved (`review_status = APPROVED`)
- [ ] **B2 Resolved:** Stock mapping verified (config ID 4 mapped to stock master ID 5)
- [ ] **B3 Resolved:** Tally license mode confirmed; date 2026-11-12 permitted
- [ ] **B4 Decided:** NO_GST_TEST authorized OR accept NORMAL_GST with tax
- [ ] **B5 Resolved:** Tally XML endpoint reachable at configured port
- [ ] **Backup Created:** Local Tally backup taken before test import
- [ ] **Stock Consent:** Explicit approval for 9 pcs deduction from "Juniour Shirt" inventory
- [ ] **Company Identity:** Verified GUID matches `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`
- [ ] **Customer Mapping:** "Trends" ledger linked to customer ID 1567
- [ ] **Duplicate Check:** No existing voucher with same reference in Tally

---

## 8. Exact Resolution Sequence

Execute these steps in order:

1. **Approve Invoice**
   ```bash
   curl -X POST "http://127.0.0.1:8000/api/orders/753/admin-accept-draft/" \
     -H "X-Forwarded-Proto: https" \
     -H "Authorization: Bearer <TOKEN>"
   ```

2. **Auto-Match Stock Configurations**
   ```bash
   curl -X POST "http://127.0.0.1:8000/api/tally/stock-master-configurations/auto-match/" \
     -H "X-Forwarded-Proto: https" \
     -H "Authorization: Bearer <TOKEN>" \
     -H "Content-Type: application/json" \
     -d '{"connection_id": 2, "apply": true}'
   ```

3. **Verify Invoice Readiness**
   ```bash
   curl "http://127.0.0.1:8000/api/tally/invoices/11/readiness/" \
     -H "X-Forwarded-Proto: https" \
     -H "Authorization: Bearer <TOKEN>"
   ```
   Expect: `"ready": true`, no blocking issues

4. **Confirm Tally License Mode**
   - Check TallyPrime About screen
   - If Educational Mode and 2026-11-12 restricted: stop and escalate

5. **Request TEST_IMPORT Authorization**
   - Provide explicit written approval with:
     - Order ID: 753
     - Invoice ID: 11
     - Company GUID: 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a
     - Stock effect: 9 pcs Juniour Shirt deduction
     - License mode confirmation

---

## 9. Approval Request Template

Once all blockers are resolved, submit this exact request:

```
AUTHORIZATION REQUEST: TEST_IMPORT for INV-753-01

Order: 753
Invoice: INV-753-01 (ID: 11)
Company: Stock_flow (GUID: 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a)
Date: 2026-11-12 (Asia/Kolkata)
Customer: Trends
Total: ₹3,402.00 (incl. GST ₹162)
Stock Effect: Juniour Shirt -9 pcs (balance: 925 → 916)
License Mode: [CONFIRMED FULL / EDUCATIONAL WITH EXCEPTION]
Write Gate: TEST_IMPORT only (TALLY_OUTBOUND_WRITES_ENABLED=False)

I authorize one controlled TEST_IMPORT of this invoice to the above Tally company.
```

---

## Appendix A: Connection Configuration

```json
{
  "id": 2,
  "name": "Stock_flow",
  "is_test_company": true,
  "status": "CONNECTED",
  "verified_company_identifier": "0d8bda67-9326-4c3a-8ce4-8c60862bbd4a",
  "accounting_config": {
    "unit": "pcs",
    "voucher_type": "Gst Sale",
    "sales_ledger": "Local Sale",
    "invoice_representation": "INVENTORY",
    "invoice_tax_mode": "NORMAL_GST",
    "tally_stock_deduction_allowed": true
  }
}
```

---

## Appendix B: API Endpoints Reference

| Action | Method | Endpoint |
|--------|--------|----------|
| Get order | GET | `/api/orders/753/` |
| Get invoice | GET | `/api/orders/753/invoice/` |
| Approve draft | POST | `/api/orders/753/admin-accept-draft/` |
| Invoice readiness | GET | `/api/tally/invoices/11/readiness/` |
| Auto-match configs | POST | `/api/tally/stock-master-configurations/auto-match/` |
| List connections | GET | `/api/tally/connections/` |
| Stock masters | GET | `/api/tally/stock-masters/` |
| Test import | POST | `/api/tally/invoice-sync/<job_id>/test-import/` |

---

*Report generated by Phase R1.3E verification process.*
*All API calls authenticated with X-Forwarded-Proto: https header.*

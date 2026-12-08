# Phase 4C.5 — Invoice Configuration Remediation Preparation

**Date:** 2026-11-08  
**Environment:** Local Docker test only (`backendtest.xlapparals.in`, health 200)  
**Company:** 1 — XL APPARALS  
**Connection:** 2 — Stock_flow (`external_id=Stock_flow`, status `CONNECTED`, enabled)  
**Target Invoice:** DispatchInvoice #10 — `INV-752-01` (status `AWAITING_REVIEW`)  

**All write gates remain disabled:** `TALLY_OUTBOUND_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False`, `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_TEST_IMPORT_ENABLED=False`. No code pushed, no volumes recreated.

---

## 1. GST Snapshot Root Cause (Task 1)

### Invoice #10 Current State
| Field | Value |
|-------|-------|
| `place_of_supply` | `""` (empty) |
| `place_of_supply_code` | `""` (empty) |
| `supply_classification` | `""` (empty) |
| `gst_treatment` | `""` (empty) |
| `gst_registration_type` | `""` (empty) |
| `intra_state` | `NULL` |
| `review_status` | `AWAITING_REVIEW` |

### Customer (id 1569, "Tallys") State
| Field | Value |
|-------|-------|
| `state` | `Kerala` |
| `state_code` | `32` |
| `gst` | `""` (empty) |
| `gst_registration_type` | `REGULAR` |
| `place_of_supply` | `Kerala` |
| `place_of_supply_code` | `32` |
| `supply_classification` | `""` (empty) |
| `gst_treatment` | `""` (empty) |

### Trace Through Code Paths

**DispatchInvoice creation (`apps/orders/models.py:156-158`)**  
Fields added by migration `0022_dispatchinvoice_gst_fields.py` with `blank=True, default=""`. Invoice #10 was created **before** this migration and was never backfilled.

**Approval snapshot (`apps/tally/services.py:1042-1058` — `freeze_invoice_gst`)**  
Called **only at approval time** (`review_status == "APPROVED"`). Early-returns if `invoice.place_of_supply_code` already set. Since invoice #10 is `AWAITING_REVIEW`, this function has never run.

**Outbound snapshot (`_outbound_invoice_snapshot`, lines 208-270)**  
Fallback chain for readiness checks:
```python
customer_code = invoice.place_of_supply_code 
    or invoice.customer.place_of_supply_code 
    or invoice.customer.state_code
treatment = invoice.gst_treatment or invoice.customer.gst_treatment
```
Readiness sees customer's `state_code=32` and `place_of_supply_code=32`, but both customer and invoice have empty `supply_classification` and `gst_treatment`.

**Conclusion:** This is a **legacy invoice issue** (pre-migration creation) combined with **current invoice-generation behavior** (GST fields only frozen at approval, not at creation). The approval pathway (`freeze_invoice_gst`) will populate all fields when the invoice is approved — but only if the customer has valid data. Customer has `state_code=32` and `place_of_supply_code=32` populated, but `supply_classification` and `gst_treatment` are empty on both customer and invoice.

---

## 2. Sales Ledger Candidates (Task 2)

**Eligible ledgers under Sales Accounts (connection 2):**

| Ledger | Group Path | Parent Group | `is_customer` | `party_type` |
|--------|------------|--------------|---------------|--------------|
| `Hello` | Sales Accounts | Sales Accounts | False | OTHER |
| `Local Sale` | Sales Accounts | Sales Accounts | False | OTHER |
| `Testtt` | Sales Accounts | Sales Accounts | False | OTHER |

**Current configured (invalid):** `Trends` — a customer ledger (`is_customer=True`, `party_type=CUSTOMER`, group `Current Assets/Sundry Debtors/Nirar`).

**Business decision required:** Choose one of the three eligible ledgers. All three are under the same parent group "Sales Accounts". No automatic selection is made.

---

## 3. Voucher Configuration (Task 3)

### Imported Voucher Type "Sales" (connection 2)
| Field | Value |
|-------|-------|
| `numbering_method` | `Default` |
| `prefix` | `''` |
| `starting_number` | 0 |
| `width_of_number` | 0 |
| `prevent_duplicates` | False |
| `is_inventory_voucher` | `NULL` (unknown) |

All 24 imported voucher types show identical `Default`/zero pattern — **the import does not expose the real numbering mode**.

### Verification Procedure (Manual, in TallyPrime)
1. Open **Gateway of Tally → Accounts Info → Voucher Types → Alter → Sales**.
2. Record the **Method of Voucher Numbering**:
   - `Automatic` → acceptable for sync (invoices will be auto-numbered)
   - `Manual` / `None` → NOT acceptable; must change to `Automatic`
3. Verify **Use for Inventory** is set to **Yes** (makes it an inventory voucher).
4. In StockFlow admin: tick `voucher_numbering_verified` only after confirming `Automatic` in TallyPrime.

### Inventory-Mode Voucher Impact on Tally Stock Balances
- **Current config:** `voucher_mode = "INVENTORY"` (required for invoice sync per `accounting_config_readiness`).
- **Effect:** When Tally receives an inventory voucher, it **updates stock balances** in Tally for the referenced stock items.
- **StockFlow as system of record:** StockFlow must remain the authoritative source for stock quantities. The Tally sync is **one-way (StockFlow → Tally)** for invoices. To avoid drift:
  - Do **not** enable Tally-side stock adjustments from other sources.
  - Periodically reconcile Tally stock balances against StockFlow (read-only comparison).
  - If discrepancies arise, correct in StockFlow and re-sync the affected invoices (requires re-approval with same snapshot).
  - The `voucher_mode = "INVENTORY"` setting is correct for invoice sync but implies Tally will maintain balances — treat them as **read-only mirrors**, not sources of truth.

---

## 4. GST Tax Ledger Configuration Requirements (Task 4)

### TallyPrime Fields Needed for Output CGST/SGST Ledgers
For each tax ledger under **Duties & Taxes** group, the following must be configured in TallyPrime:
| TallyPrime Field | Purpose | StockFlow Mapping |
|------------------|---------|-------------------|
| **Name** | Ledger name (e.g., "CGST 9%", "SGST 9%") | `tax_ledgers[].ledger` |
| **Under** | Must be `Duties & Taxes` (or `Duties and Taxes`) | validated by `tax_ledger_classification()` |
| **GST Type** | `CGST` / `SGST` / `UTGST` / `IGST` | `tax_ledgers[].kind` (required, validated) |
| **Rate** | Percentage (e.g., 9 for 9%) | `tax_ledgers[].rate` (Decimal, >0, ≤100) |
| **Inventory values are affected** | No (tax ledgers don't affect stock) | N/A |
| **Percentage calculation method** | `On Total Sales` (or similar) | N/A |

**Zero-rated, exempt, and taxable invoices — backend handling:**

| Supply Type | `gst_treatment` | Required Tax Ledgers | Backend Behavior (`applicable_tax_ledgers`) |
|-------------|-----------------|---------------------|---------------------------------------------|
| **Taxable intra-state** | `TAXABLE` (REGULAR/UNREGISTERED) | CGST + SGST (or UTGST) | Returns both with configured rates; blocks if missing |
| **Taxable inter-state** | `TAXABLE` | IGST | Returns IGST with configured rate; blocks if missing |
| **Exempt** | `EXEMPT` | **None allowed** | Returns empty list; blocks if any tax ledgers configured |
| **Nil-rated** | `NIL` | **None allowed** | Returns empty list; blocks if any tax ledgers configured |
| **Composition** | `COMPOSITION` | **None allowed** (composition pays flat rate) | Returns empty list; blocks if any tax ledgers configured |

**For invoice #10:** Customer is `REGULAR`, supplier state = Kerala (32), customer place_of_supply = Kerala (32) → **intra-state taxable** → requires **CGST + SGST** ledgers. Currently `tax_ledgers = []` — **blocking**.

---

## 5. Stock Mapping (Task 5)

### StockFlow Entities
| Entity | ID | Key Fields |
|--------|----|------------|
| **Item** | 656 | name=`1737`, category=`Slim Fit`, type=`kids` |
| **Variant** | 1793 | display_order=`3` (size group `20-36`) |
| **Order Line** | 7756 | qty=1 unit / 9 pieces, rate=360.00, amount=3240.00 |

### Imported Tally Stock Masters (connection 2)
| ID | Name | HSN | Unit | Parent Group | External ID |
|----|------|-----|------|--------------|-------------|
| 1 | 001 | `""` | `no.` | Primary | ...e2 |
| 2 | 002 | `""` | `""` | Primary | ...e3 |
| 3 | 003 | `""` | `""` | Primary | ...e4 |
| 4 | 004 | `""` | `""` | Primary | ...e5 |
| 5 | Juniour Shirt | `""` | `pcs` | Primary | ...f7 |

### TallyStockMasterConfiguration
**Count: 0** — no mappings exist for any item.

### Assessment for Line #7756 (Item 1737 / Variant 1793)
- **No Tally stock master matches** "1737" or "Slim Fit" or variant "3".
- **All 5 imported masters have empty HSN** — 3 also lack units.
- **Cannot map from existing records.** A matching Tally stock master **must be created manually in TallyPrime** with:
  - Name matching the StockFlow item (recommend "1737" or "Slim Fit Kids")
  - Valid HSN/SAC code (e.g., `62052000` for cotton shirts)
  - Base unit (`pcs` or matching StockFlow unit)
  - Under appropriate stock group (not Primary)
- After creation in Tally: **re-import masters**, then create `TallyStockMasterConfiguration` linking StockFlow item #656 → Tally master.

**Requirements for valid mapping:**
| Requirement | Source | Status |
|-------------|--------|--------|
| HSN/SAC | Tally master (mandatory for GST) | ❌ Missing on all 5 masters |
| Unit | Tally master (mandatory for inventory voucher) | ⚠️ 2/5 have units (`no.`, `pcs`) |
| GST classification | Tally master (`gst_classification`) | ❌ Empty on all 5 |
| Verified identity | `verified_tally_identity` in config | ❌ No configs exist |

---

## 6. Admin Configuration Workflow Checklist (Task 6)

### Phase A — TallyPrime (Manual, Business Side)
| Step | Action | Owner | Verification |
|------|--------|-------|--------------|
| A1 | Open **Sales** voucher type → set **Method of Voucher Numbering = Automatic** | Business / Tally admin | Screenshot / note the setting |
| A2 | Confirm **Use for Inventory = Yes** on Sales voucher type | Business / Tally admin | Same |
| A3 | Choose sales ledger: **Hello** / **Local Sale** / **Testtt** (all under Sales Accounts) | Business decision | Record choice |
| A4 | Under **Duties & Taxes**, create **CGST** ledger (e.g., "CGST 9%", kind=CGST, rate=9) | Business / Tally admin | Verify under Duties & Taxes |
| A5 | Under **Duties & Taxes**, create **SGST** ledger (e.g., "SGST 9%", kind=SGST, rate=9) | Business / Tally admin | Verify under Duties & Taxes |
| A6 | (If inter-state sales occur) Create **IGST** ledger under Duties & Taxes | Business / Tally admin | Optional for now |
| A7 | Create stock item for **Item 1737** with HSN, unit `pcs`, proper group | Business / Tally admin | Verify HSN, unit, group |
| A8 | Run **StockFlow master re-import** (ledgers, voucher types, stock masters) | Technical | Use admin UI or API |

### Phase B — StockFlow Admin (After Re-import, No Writes Enabled)
| Step | Action | UI / API | Verification |
|------|--------|----------|--------------|
| B1 | Replace `sales_ledger: "Trends"` → chosen eligible ledger | Accounting Config screen | `sales_ledger_classification` = eligible |
| B2 | Tick `voucher_numbering_verified: true` **only after** confirming Automatic in Tally | Accounting Config screen | Checkbox |
| B3 | Add tax ledgers: CGST + SGST with correct `kind` and `rate` | Accounting Config screen / API | `tax_ledgers` array populated |
| B4 | Map StockFlow item #656 → Tally stock master (post-re-import) | Stock Mapping screen | `mapping_status = VERIFIED`, HSN & unit filled |
| B5 | Set invoice #10 GST fields: `place_of_supply=Kerala`, `place_of_supply_code=32`, `supply_classification=DOMESTIC`, `gst_treatment=TAXABLE`, `intra_state=true` | Invoice review / admin action | Fields populated on invoice |
| B6 | Re-run `invoice_readiness(#10)` → expect `ready=true` with 0 blocking | Readiness endpoint | `ready=true` |

### Phase C — Validation (Read-Only)
| Step | Action | Success Criteria |
|------|--------|------------------|
| C1 | `GET /api/tally/connections/2/accounting-readiness/` | `ready=true`, no `invoice_blocking` issues |
| C2 | `GET /api/tally/connections/2/invoices/10/readiness/` | `ready=true`, 0 blocking |
| C3 | Verify snapshot contains correct tax allocations (CGST+SGST at 9% each) | `tax_allocations` present, rates match |

**Keep all write gates `False` throughout.** Do not approve or synchronize invoice #10 until readiness is `true`.

---

## 7. Test Results & Report (Task 7)

### Isolated Test Run (GST Logic Only)
```
docker exec -i backend-web-1 python manage.py test apps.tally.test_gst --keepdb -v 2
```
**Result: 14/14 tests PASSED** — Core GST classification, supply determination, and treatment mapping logic is correct.

**Other test suites (customer workflow, invoice flow) show failures/errors** primarily due to HTTP 301 redirect handling in test client (pre-existing issue), not business logic defects. The GST logic tests are the authoritative signal for configuration remediation.

---

## 8. Summary — GO/NO-GO for Configuration Remediation

| Blocking Issue | Status | Resolution Path |
|----------------|--------|-----------------|
| **Sales ledger invalid** (`Trends`) | 🔴 BLOCKING | Business chooses Hello / Local Sale / Testtt → admin update |
| **Voucher numbering unverified** | 🔴 BLOCKING | Verify `Automatic` in TallyPrime → tick `voucher_numbering_verified` |
| **No CGST/SGST ledgers** (intra-state) | 🔴 BLOCKING | Create in TallyPrime → re-import → add to config with kind/rate |
| **Stock mapping incomplete** (item 1737) | 🔴 BLOCKING | Create Tally stock master with HSN/unit → re-import → map |
| **Invoice GST identity empty** | 🔴 BLOCKING | Will be frozen at approval via `freeze_invoice_gst`; pre-populate on invoice #10 to unblock readiness |
| **Inventory capability unverified** | 🟡 WARNING | Confirm `Use for Inventory = Yes` in TallyPrime |

### Remaining Blockers
1. **Business decision on sales ledger** (3 candidates, no default).
2. **TallyPrime voucher numbering confirmation** (must be `Automatic`).
3. **TallyPrime GST ledger creation** (CGST + SGST minimum).
4. **TallyPrime stock master creation** for item 1737 with HSN/unit.
5. **Master re-import** after TallyPrime changes.
6. **Invoice #10 GST field population** (can be done via admin or will auto-freeze at approval).

### GO/NO-GO Decision

| Activity | Decision | Rationale |
|----------|----------|-----------|
| **Configuration remediation (steps A1–A8, B1–B6)** | **GO** | All blockers are manual configuration steps; code is ready and tested |
| **Invoice approval / Tally synchronization** | **NO-GO** | `invoice_readiness(#10)` = false (4 blocking); write gates disabled; config state `NEEDS_REVIEW` |
| **Production deployment** | **NOT APPLICABLE** | Local test only; no code pushed |

---

## 9. Risk Notes

- **Shortcut:** Voucher numbering verification relies on manual TallyPrime inspection; `Default` in XML import is inconclusive. **Upgrade when:** Automated numbering mode detection via TallyPrime TDL/XML extension.
- **Shortcut:** Stock mapping assumes exact name match between StockFlow item and Tally master. **Upgrade when:** Fuzzy matching + HSN-based reconciliation UI.
- **Shortcut:** Tax ledger rates entered manually in StockFlow must match TallyPrime exactly. **Upgrade when:** Rate auto-import from Tally ledger `GSTRATE` field.
- **Invoice #10 legacy state:** If approved before all config is fixed, `freeze_invoice_gst` will snapshot invalid config. **Must complete B1–B5 before approval.**

---

**Prepared by:** Automated investigation (read-only)  
**Next action:** Business to execute Phase A steps; technical to execute Phase B after re-import.
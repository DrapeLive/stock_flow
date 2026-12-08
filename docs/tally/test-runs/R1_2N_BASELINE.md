# Phase R1.2N — Local Import Readiness Baseline

**Date**: 2026-11-11  
**Company**: Stock_flow  
**GUID**: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`  
**Data Directory**: `C:\Users\Public\TallyPrime\data\100000`  
**TallyPrime XML Endpoint**: `http://localhost:9000`  
**ODBC DSN**: `TallyODBC64_9000` (Tally ODBC Driver64, Server=(local), Port=9000)

---

## 1. Company Information

| Field | Value |
|-------|-------|
| Name | Stock_flow |
| Address | Koduvally |
| Phone | (empty) |
| Email | saadsha201@gmail.com |
| GSTIN | (empty) |
| State | Kerala |
| Country | India |
| GUID | 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a |

---

## 2. GST Registrations

| Registration | GSTIN | State | From Date | Type | Inactive |
|--------------|-------|-------|-----------|------|----------|
| Stock_flow | (empty) | Kerala | (empty) | (empty) | (empty) |

**Note**: No valid GSTIN configured — inter-state invoices may not validate.

---

## 3. Ledger Groups (from XML endpoint)

| Name | Parent | Path | Depth |
|------|--------|------|-------|
| (Groups not returned via XML endpoint - ODBC showed 0 groups) |

---

## 4. Ledgers (All 34 via ODBC)

### Sales Accounts (3 ledgers)
| Name | Parent | Opening Balance | Closing Balance |
|------|--------|-----------------|-----------------|
| Hello | Sales Accounts | 0 | (empty) |
| Local Sale | Sales Accounts | 0 | 35050 |
| Testtt | Sales Accounts | 0 | (empty) |

### Duties & Taxes (3 ledgers)
| Name | Parent | Opening Balance | Closing Balance |
|------|--------|-----------------|-----------------|
| Output CGST | Duties & Taxes | 0 | (empty) |
| Output IGST | Duties & Taxes | 0 | (empty) |
| Output SGST | Duties & Taxes | 0 | (empty) |

### Sundry Debtors (2 ledgers)
| Name | Parent | Opening Balance | Closing Balance | GSTIN | PAN |
|------|--------|-----------------|-----------------|-------|-----|
| Shalu | Sundry Debtors | 0 | (empty) | (empty) | (empty) |
| Tesst | Sundry Debtors | 0 | -10000 | (empty) | (empty) |

### Other Ledgers
- Cash (Cash-in-Hand): Closing 21900
- Profit & Loss A/c (Primary): Closing 35050
- Various test/demo ledgers under Capital Account, Sundry Creditors, and custom groups (Shuhaib, Nirar)

---

## 5. Stock Items (5 items)

| Name | Parent | HSN | Unit | Opening Qty | Closing Qty |
|------|--------|-----|------|-------------|-------------|
| 001 | Primary | (empty) | (empty) | (empty) | (empty) |
| 002 | Primary | (empty) | (empty) | (empty) | (empty) |
| 003 | Primary | (empty) | (empty) | (empty) | (empty) |
| 004 | Primary | (empty) | (empty) | (empty) | (empty) |
| Juniour Shirt | Primary | (empty) | (empty) | (empty) | (empty) |

**Note**: No HSN codes or units configured — must be populated before import.

---

## 6. Units of Measure (2 units)

| Name | Symbol | Formal Name | Simple | Base Units | Conversion |
|------|--------|-------------|--------|------------|------------|
| no. | no. | Nos | No | (empty) | 0 |
| pcs | pcs | (empty) | No | (empty) | 0 |

---

## 7. Voucher Types (25 types)

| Name | Numbering Method | Inventory Voucher |
|------|------------------|-------------------|
| Attendance | Default | No |
| Contra | Default | No |
| Credit Note | Default | No |
| Debit Note | Default | No |
| Delivery Note | Default | No |
| Gst Sale | None | No |
| Job Work In Order | Default | No |
| Job Work Out Order | Default | No |
| Journal | Default | No |
| Material In | Default | No |
| Material Out | Default | No |
| Memorandum | Default | No |
| Payment | Default | No |
| Payroll | Default | No |
| Physical Stock | Default | No |
| Purchase | Default | No |
| Purchase Order | Default | No |
| Receipt | Default | No |
| Receipt Note | Default | No |
| Rejections In | Default | No |
| Rejections Out | Default | No |
| Reversing Journal | Default | No |
| **Sales** | **Default** | **No** |
| Sales Order | Default | No |
| Stock Journal | Default | No |

**Key Finding**: Sales voucher type uses **Default** numbering (automatic). No manual voucher numbers should be sent.

---

## 8. Existing Sales Vouchers (3 vouchers)

| Date | Voucher Number | Type | Party | GUID | AlterID |
|------|----------------|------|-------|------|---------|
| 01-04-2026 | 3 | Sales | (empty) | 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-0000000b | (empty) |
| 01-04-2026 | 1 | Sales | (empty) | 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-0000000e | (empty) |
| 01-04-2026 | 2 | Sales | (empty) | 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-0000000f | (empty) |

**Note**: All existing sales vouchers have no party ledger assigned — potential data quality issue.

---

## 9. Company Features (from ODBC)

| Feature | Value |
|---------|-------|
| AllowNegativeStock | (empty/not set) |
| AllowZeroValuedEntries | (empty/not set) |
| MaintainMultipleGodowns | (empty/not set) |
| AllowExpensesInSales | (empty/not set) |
| MultiCurrency | (empty/not set) |
| AllowMultiCurrency | (empty/not set) |

**Note**: Features not explicitly returned — may be default values.

---

## 10. Negative Stock Status

- **Current negative stock items**: None found
- **Company setting**: Not explicitly configured
- **Implication**: `tally_stock_deduction_allowed` flag will control behavior per-invoice

---

## 11. XML Endpoint Verification

✅ **Connection**: `http://localhost:9000` responds  
✅ **Company Verification**: "Stock_flow" matches expected name, GUID verified  
✅ **Data Retrieval**: Vouchers, ledgers, stock items accessible via XML endpoint  
✅ **Test Tool**: `StockFlowTallyAgent.TestTool` successfully connects and retrieves 17 vouchers

---

## 12. ODBC Verification

✅ **DSN**: `TallyODBC64_9000` connects successfully  
✅ **Driver**: Tally ODBC Driver64  
✅ **Data Access**: Company info, ledgers, stock items, voucher types all queryable  
⚠️ **Groups Query**: Returns 0 rows (may need different query format)

---

## 13. Readiness Gaps for Import

| Gap | Severity | Action Required |
|-----|----------|-----------------|
| No GSTIN configured | High | Configure GSTIN in company master before inter-state invoices |
| No HSN codes on stock items | High | Assign HSN to "Juniour Shirt" and other items |
| No units on stock items | High | Assign unit (pcs/no.) to stock items |
| Sales Accounts ledgers lack GST classification | Medium | Verify ledger GST applicability for tax allocation |
| Existing sales vouchers have no party | Low | Data quality note — doesn't block new imports |
| Company features not explicitly set | Low | Verify `AllowNegativeStock` behavior matches `tally_stock_deduction_allowed` logic |

---

## 14. Test Invoice Plan

**Structure**: Junior Shirt × 55 @ ₹330 + Junior Shirt × 20 @ ₹350 = ₹25,150 subtotal  
**Lines**: Two separate inventory entries (different rates)  
**Sales Ledger**: Must be selected from Sales Accounts (e.g., "Local Sale")  
**Tax Ledgers**: Output CGST + Output SGST (intra-state Kerala)  
**Party Ledger**: Must be Sundry Debtor (e.g., "Shalu" or "Tesst")  
**Voucher Type**: "Sales" (Default numbering)  
**External Reference**: Unique per invoice (e.g., `SF-INV-20261111-001`)

---

## 15. Next Steps

1. ✅ Environment verified — TallyPrime running, company loaded, XML + ODBC working
2. ✅ Baseline captured — this document
3. → **Generate itemized invoice XML preview** (using `TallySalesVoucherXmlBuilder`)
4. → **Implement dry-run path** in `TallyInvoiceSyncService`
5. → **Complete Flutter widget tests** for `tally_stock_deduction_allowed` checkbox
6. → **Audit idempotency/readback** logic
7. → **Prepare import checklist** and GO/NO-GO recommendation
8. → Request explicit user authorization before any write
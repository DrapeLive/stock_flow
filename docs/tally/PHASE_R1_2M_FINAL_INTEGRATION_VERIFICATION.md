# Phase R1.2M — Final Tally Invoice Integration Verification

## Summary
Verified end-to-end pipeline for itemized Sales invoice sync. Fixed broken tests, completed data propagation for `tally_stock_deduction_allowed`, and validated all test suites.

## Verification Tasks Completed

### 1. Fixed Broken Module-Level Tests (test_auto_config.py)
**Issue**: Two functions at module level used `self` but were outside any class:
- `test_refresh_marks_stale_when_masters_disappear` (line 146)
- `test_refresh_keeps_state_when_masters_intact` (line 167)

**Fix**: Wrapped both into new `RefreshConfigStateTests(TallyTestBase)` class with proper `setUp()` — mirrors `AutoAccountingConfigTests` fixtures.

**Result**: All 13 tests in `test_auto_config.py` pass.

### 2. Completed TallyStockDeductionAllowed Data Pipeline
**Python (services.py:_outbound_invoice_snapshot)**:
```python
"tally_stock_deduction_allowed": bool(config.get("tally_stock_deduction_allowed")),
```

**C# (TallyBackendClient.cs:ParseOutboundInvoice)**:
```csharp
invoice.TallyStockDeductionAllowed = config.TryGetProperty("tally_stock_deduction_allowed", out var tsd)
    && tsd.GetBoolean();
```

**Validation**: All 168 C# tests pass; 229 Python tests pass.

### 3. Sales Ledger Dropdown Population Verified
**Flutter (tally_accounting_screen.dart)**:
- Calls `repos.tally.ledgers(connectionId: connectionId, pageSize: 500)`
- Filters eligible ledgers: `!is_customer` AND group path contains "SALES" or "INCOME" (via backend `sales_ledger_classification`)
- Displays as `DropdownMenu<int>` with ledger names
- Persists selection via `updateAccountingConfig` PATCH

**Backend (services.py:sales_ledger_classification)**:
```python
def sales_ledger_classification(ledger):
    if ledger.is_customer or ledger.party_type == "CUSTOMER" or ledger.customer_id:
        return "invalid"
    classification = f"{ledger.group_path} {ledger.parent_group.name if ledger.parent_group else ''}".upper()
    return "eligible" if any(word in classification for word in ("SALES", "INCOME")) else "invalid"
```

**Endpoint**: `GET /api/tally/ledgers/` returns all ledgers; UI filters client-side (also used by readiness endpoint for server-side validation).

### 4. XML Emission Structure Verified (TallySalesVoucherXmlBuilder.cs)

**Key structural guarantees**:
- **No manual voucher number** — omitted; Tally auto-numbers per configured voucher type
- **Two `ALLINVENTORYENTRIES.LIST`** — one per rate-wise line (Junior Shirt × 55 @ ₹330, Junior Shirt × 20 @ ₹350)
- **Per-line `GSTHSNNAME`** — from line's `hsn` field
- **Per-line `ACCOUNTINGALLOCATIONS.LIST`** → `LEDGERNAME` = line's `sales_ledger` or invoice-level `sales_ledger`
- **Tax ledger entries** — `LEDGERENTRIES.LIST` with `ISDEEMEDPOSITIVE="No"` for each tax allocation
- **Customer ledger** — `LEDGERENTRIES.LIST` with `ISDEEMEDPOSITIVE="Yes"`, `ISPARTYLEDGER="Yes"`, `BILLALLOCATIONS.LIST` → `NAME=external_reference`
- **Sales ledger credit** — `LEDGERENTRIES.LIST` with `ISDEEMEDPOSITIVE="Yes"` (consolidated line total)
- **Invoice-level GST details** — `GSTDETAILS.LIST` when `SupplyClassification` provided

**Not yet implemented** (intentional — safety gate only):
- `TallyStockDeductionAllowed` is **not emitted** to XML — backend gate only per design

### 5. Local Baseline Capture — Pending Authorization
**Read-only queries to execute against Tally company `Stock_flow` (GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`) before any write**:
- Existing Sales vouchers (last 30 days)
- Stock item quantities (Junior Shirt, all variants)
- Customer ledger balances
- GST configuration (state, GSTIN, registration type)
- Voucher type numbering method (Sales / GST Sale)
- Current voucher number series

**Requirement**: Explicit user authorization required before any `Import Data` XML is sent to `http://localhost:9000`.

## Test Suite Status

| Suite | Passed | Failed | Skipped |
|-------|--------|--------|---------|
| Python (apps/tally/) | 229 | 0 | 11 |
| C# (StockFlowTallyAgent.Tests) | 168 | 0 | 1 |
| Flutter (tally_accounting_screen_test.dart) | 3 | 0 | 0 |

## Open Items (Post-R1.2M)
- [ ] Add Flutter widget test for `tally_stock_deduction_allowed` checkbox save/reload behavior
- [ ] Capture local baseline from `Stock_flow` (requires user authorization)
- [ ] End-to-end sync dry-run against local Tally company (requires user authorization)
- [ ] Document XML sample for dual-rate invoice in deliverables
# Phase 4C.8 — Final Invoice Readiness and XML Dry Run

**Status:** ❌ **NO-GO** for Phase 4D.1.

**Invoice:** `DispatchInvoice #10` / `INV-752-01`
**Company:** 1 — XL APPARALS
**Connection:** 2 — `Stock_flow` (`external_id=Stock_flow`)
**Customer:** `#1569` — Tallys
**Date of audit:** 2026-11-09
**Mode:** Read-only. No invoice approval, no invoice freeze, no master sync, no DB writes, no migrations, no deployment, no TallyPrime voucher import, no write gates enabled.

**Gates observed (all disabled):**
- `TALLY_OUTBOUND_WRITES_ENABLED=False`
- `TALLY_LEDGER_WRITES_ENABLED=False`
- `TALLY_INVOICE_WRITES_ENABLED=False`
- `TALLY_TEST_IMPORT_ENABLED=False`

---

## 1. Executive Summary

The invoice cannot be approved or imported into TallyPrime yet. The XML dry run is **blocked** and would fail inside `TallySalesVoucherXmlBuilder.Build`.

Blocking findings, in order of severity:

1. **Sales ledger points at a customer ledger.** `accounting_config.sales_ledger = "Trends"`, but Tally ledger `Trends` is under `Current Assets / Sundry Debtors / Nirar` (party ledger), not under `Sales Accounts`. The Sales Accounts group holds only `Hello`, `Local Sale`, `Testtt`.
2. **No tax ledgers anywhere.** `accounting_config.tax_ledgers = []` and the imported Tally `Duties & Taxes` group is empty. An intra-state taxable invoice therefore fails classification with `intra_state_requires_cgsgsgst`.
3. **No stock mapping.** Zero `TallyStockMasterConfiguration` rows for Connection 2. Item `1737` resolves to `MAPPING_REQUIRED` with empty `verified_tally_stock_identity`, empty `tally_stock_item_name`, empty HSN and empty unit. All 5 imported stock masters are unverified and have no HSN.
4. **Stored invoice tax is zero.** `subtotal=3240.00`, `tax=0.00`, `total=3240.00`, while a 2.5% CGST + 2.5% SGST calculation on 3240.00 gives 81.00 + 81.00 = 162.00 and a total of 3402.00. The stored total does not match the taxable/intra-state classification.
5. **Tally party master has no GSTIN.** The imported `Tallys` ledger has `GSTIN: ""` in its raw JSON. Only the StockFlow `Customer.gst` field was set to `32AAAAA0000A1Z5`. This is a format-valid GSTIN, not an officially verified one.

---

## 2. Connection 2 Configuration (read from DB, not assumed)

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

| Field | Value | Verdict |
|-------|-------|---------|
| `voucher_type` | `Sales` | Exists in Tally voucher types |
| `voucher_mode` | `INVENTORY` | Correct for inventory invoice |
| `unit` | `pcs` | Exists in `TallyUnitOfMeasure` |
| `supplier_state` / code | Kerala / `32` | Correct |
| `party_ledger_required` | `true` | Correct |
| `sales_ledger` | `Trends` | **WRONG** — `Trends` is a Sundry Debtor, not a Sales Accounts ledger |
| `tax_ledgers` | `[]` | **WRONG** — no CGST/SGST/IGST configured |

**Connection state:** `status=CONNECTED`, `is_enabled=true`, `auto_invoice_sync_enabled=false`, `accounting_config_state=NEEDS_REVIEW`.
`last_successful_sync_at=2026-11-08 09:19:29 UTC`, `connector_last_seen_at=2026-11-08 09:56:23 UTC`.

---

## 3. Tally Master State (Connection 2)

### Sales Accounts group
| Ledger | Group path |
|--------|-----------|
| Hello | Sales Accounts |
| Local Sale | Sales Accounts |
| Testtt | Sales Accounts |

`Trends` is **not** in this group. It lives at `Current Assets/Sundry Debtors/Nirar`.

### Duties & Taxes group
Empty. No CGST, SGST, IGST or other duty-head ledgers were imported.

### Stock masters
| Master | Name | HSN | Unit |
|--------|------|-----|------|
| 1 | 001 | — | no. |
| 2 | 002 | — | — |
| 3 | 003 | — | — |
| 4 | 004 | — | — |
| 5 | Juniour Shirt | — | pcs |

No `TallyStockMasterConfiguration` rows exist for Connection 2, so none of these masters is verified/mapped to a StockFlow item.

### Units
`no.` and `pcs` are imported.

---

## 4. Customer and GST Verification

| Field | Value | Notes |
|-------|-------|-------|
| Customer | `#1569` Tallys | |
| `Customer.gst` | `32AAAAA0000A1Z5` | Format-valid Kerala GSTIN. **Not officially verified** — validation in code is format + state check only. |
| `gst_registration_type` | `REGULAR` | |
| `state` / `state_code` | Kerala / `32` | |
| `place_of_supply` / code | Kerala / `32` | Intra-state |
| `gst_treatment` | empty | |
| `supply_classification` | empty | |
| Linked `TallyLedger` | id 31 `Tallys`, `is_customer=true`, group `Current Assets/Sundry Debtors/Shuhaib` | Linked |
| Tally ledger `GSTIN` | `""` (empty in imported raw JSON) | Master-side GSTIN is missing |

**GSTIN validation:** format and state-code match pass. This is **not** an official GSTIN verification; it proves only that the string is well formed and the embedded state code is `32`.

---

## 5. Invoice Snapshot (read-only)

```
id=10  invoice_number=INV-752-01  review_status=AWAITING_REVIEW
subtotal=3240.00  discount=0.00  tax=0.00  total=3240.00
external_reference=stockflow-invoice-10
idempotency_key=dispatch-invoice:10
approved_tally_snapshot=None
gst_treatment=(empty)
```

### Grouped line
| Field | Value |
|-------|-------|
| Rate | `360.00` |
| Quantity pieces | `9` |
| Amount | `3240.00` |
| Tax | `0.00` |
| HSN | `""` (empty) |
| Unit | `""` (empty) |
| Stock item description | `""` (empty) |
| Verified Tally stock identity | `""` (empty) |
| Tally stock item name | `""` (empty) |
| Stock mapping status | `MAPPING_REQUIRED` |
| Stock master configuration id | `null` |

Underlying item `#656` is named `1737`; it has no HSN and no unit on the StockFlow `Item` record. The invoice line maps to `order_item_id=7756`.

### Classification result
| Field | Value |
|-------|-------|
| Classification | `DOMESTIC` |
| Treatment | `TAXABLE` |
| Intra-state | `True` |
| Errors | `['intra_state_requires_cgsgsgst']` |
| `tax_allocations` | `[]` |

### Tax impact of the missing ledgers
| Component | Rate | Amount |
|-----------|------|--------|
| Taxable value | — | 3240.00 |
| Output CGST | 2.5% | 81.00 |
| Output SGST | 2.5% | 81.00 |
| Expected total | — | 3402.00 |
| Stored total | — | 3240.00 |

The stored invoice total is 162.00 short of the taxable intra-state total. The invoice would need re-pricing/recalculation before approval.

---

## 6. Readiness Result

`invoice_readiness(...)` returned `configured=None` with no hard `errors`, but these warnings:

| Code | Message | Blocking |
|------|---------|----------|
| `voucher_inventory_capability_unverified` | Tally did not report whether `Sales` is an inventory voucher | No |
| `stock_mapping_coverage` | 5 of 5 imported stock masters have no verified mapping | No |
| `stock_item_hsn_missing` | 5 imported stock masters have no HSN/SAC | No |
| `stock_item_unit_missing` | 3 imported stock masters have no base unit | No |
| `stock_balance_unknown` | No closing balance for 4 stock masters | No |
| `tax_ledgers_missing` | No tax ledgers configured (allowed only for exempt/nil/non-GST) | No |

Separately, `classify_invoice_gst(...)` returns the hard error `intra_state_requires_cgsgsgst`. Approval would be blocked by the classification path.

**Discrepancy to note:** `invoice_readiness` does not surface the GST error as a hard error; the classification helper does. The approval flow must be confirmed to use the classification error, otherwise approval could proceed without tax ledgers.

---

## 7. XML Dry Run

The voucher XML is produced by `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs`. It is not constructed in Python, so this audit verified behavior by source inspection plus the existing `InvoiceSafetyTests` suite (156 passing).

### Result: BLOCKED — the builder throws before producing XML

With the current snapshot the builder fails these guards:

| Guard (source line) | Condition | Current state |
|---------------------|-----------|---------------|
| Line 21-22 | `invoice.Unit` not empty | `pcs` (passes) |
| Line 28-30 | `QuantityPieces > 0`, `Rate > 0`, `QuantityPieces*Rate == Amount`, `Hsn` not empty, `Unit` not empty per line | HSN empty and line unit empty → **throws** `Verified HSN/unit and positive, reconciled quantity/rate are required.` |
| Line 31-32 | Tax allocations have ledger and non-negative amount | `TaxAllocations=[]` (passes vacuously) |
| Line 33-35 | `lineTotal + taxes == Total` | 3240.00 + 0 == 3240.00 (passes) |
| Line 87-88 | `StockItemName` not empty | empty → **throws** `No stock item is mapped for rate 360.00.` |

The builder would first fail on HSN/unit. Even if HSN/unit were supplied, it would fail on the missing stock item name. There is no path to a valid voucher with the current data.

**Limitation:** the .NET builder was not executed against live data in this read-only audit; the failure is established from the builder's explicit guards and covered by existing tests (`TaxCannotBeOmittedAndDifferentRatesRemainSeparate`, `ItemInvoiceExplicitlyAllocatesInventoryAndFixtureTaxes`).

### Illustrative XML (not generated; shows what is required)

This is the shape the builder emits **only after** all blockers are fixed. Placeholders mark the missing inputs; it is not a live artifact.

```xml
<ENVELOPE>
  <HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>
  <BODY>
    <IMPORTDATA>
      <REQUESTDESC>
        <REPORTNAME>Vouchers</REPORTNAME>
        <STATICVARIABLES><SVCURRENTCOMPANY>Stock_flow</SVCURRENTCOMPANY></STATICVARIABLES>
      </REQUESTDESC>
      <REQUESTDATA>
        <TALLYMESSAGE>
          <VOUCHER VCHTYPE="Sales" ACTION="Create" OBJVIEW="Invoice Voucher View" REMOTEID="stockflow-invoice-10">
            <GUID>stockflow-invoice-10</GUID>
            <DATE>20261107</DATE>
            <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
            <REFERENCE>stockflow-invoice-10</REFERENCE>
            <PARTYLEDGERNAME>Tallys</PARTYLEDGERNAME>
            <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>
            <ISINVOICE>Yes</ISINVOICE>
            <OBJVIEW>Invoice Voucher View</OBJVIEW>
            <PARTYGSTIN>32AAAAA0000A1Z5</PARTYGSTIN>
            <PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY>
            <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Tallys</LEDGERNAME>
              <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
              <ISPARTYLEDGER>Yes</ISPARTYLEDGER>
              <AMOUNT>-3402.00</AMOUNT>
              <BILLALLOCATIONS.LIST>
                <NAME>INV-752-01</NAME><BILLTYPE>New Ref</BILLTYPE><AMOUNT>-3402.00</AMOUNT>
              </BILLALLOCATIONS.LIST>
            </LEDGERENTRIES.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>&lt;Output CGST&gt;</LEDGERNAME><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE><AMOUNT>81.00</AMOUNT>
            </LEDGERENTRIES.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>&lt;Output SGST&gt;</LEDGERNAME><ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE><AMOUNT>81.00</AMOUNT>
            </LEDGERENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>&lt;verified Tally stock item&gt;</STOCKITEMNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <ACTUALQTY>9 pcs</ACTUALQTY>
              <BILLEDQTY>9 pcs</BILLEDQTY>
              <RATE>360.00/pcs</RATE>
              <GSTHSNNAME>&lt;HSN&gt;</GSTHSNNAME>
              <AMOUNT>3240.00</AMOUNT>
              <ACCOUNTINGALLOCATIONS.LIST>
                <LEDGERNAME>&lt;Sales Accounts ledger, e.g. Local Sale&gt;</LEDGERNAME>
                <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
                <AMOUNT>3240.00</AMOUNT>
              </ACCOUNTINGALLOCATIONS.LIST>
            </ALLINVENTORYENTRIES.LIST>
          </VOUCHER>
        </TALLYMESSAGE>
      </REQUESTDATA>
    </IMPORTDATA>
  </BODY>
</ENVELOPE>
```

Note: the builder emits no `VOUCHERNUMBER`, so TallyPrime applies its own numbering for the `Sales` voucher type.

---

## 8. Duplicate / Idempotency Safety

| Check | Result |
|-------|--------|
| `TallyInvoiceSyncJob` with `idempotency_key=dispatch-invoice:10` | 0 |
| `TallyInvoiceSyncJob` with `invoice_number=INV-752-01` | 0 |
| `TallyVoucher` matching `stockflow-invoice-10` (external_id / reference_number / narration / voucher_number) | 0 |
| `TallyVoucher` matching `INV-752` | 0 |
| Any other `DispatchInvoice` with id 10 | 1 (the invoice itself) |

StockFlow shows no prior import. **This is not proof of absence in TallyPrime.** The agent's pre-write lookup (`FindVerifiedInvoiceAsync` by external reference) must run against TallyPrime before any write; a failed lookup is not proof that no voucher exists.

Existing Tally vouchers for Connection 2 are historical (2026-04-01) Payment/Receipt/Sales entries with no `stockflow-invoice-*` references.

---

## 9. Backup and Rollback Readiness

| Item | Status |
|------|--------|
| PostgreSQL `pg_dump` available in `db` container | Yes (`/usr/local/bin/pg_dump`) |
| Existing DB backup directory/artifact found | No (`/app/backups` does not exist) |
| TallyPrime company backup | Not verifiable read-only from this environment |
| App image / rollback point | Not established in this audit |

A manual DB dump is feasible before Phase 4D. A TallyPrime company backup must be confirmed manually on the Tally host before any write. Neither backup was taken in this read-only phase.

---

## 10. Test Baseline (unchanged by this phase)

```
apps.tally.test_gst + apps.tally.test_accounting_safety ... 30 passed
StockFlowTallyAgent.Tests ................................ 156 passed
```

---

## 11. GO/NO-GO

**NO-GO.**

Required fixes before Phase 4D.1:

1. **Sales ledger:** point `accounting_config.sales_ledger` at a real ledger under `Sales Accounts` (e.g. `Local Sale`), or create a dedicated sales ledger in TallyPrime and re-import.
2. **Tax ledgers:** create `Output CGST` (2.5%) and `Output SGST` (2.5%) under `Duties & Taxes` in TallyPrime, import them, and add them to `accounting_config.tax_ledgers`. Add `Output IGST` for inter-state.
3. **Tax recalculation:** re-price the invoice so tax and total reconcile (expected 81.00 + 81.00, total 3402.00) rather than the stored 0.00 / 3240.00.
4. **Stock mapping:** create/verify a `TallyStockMasterConfiguration` for item `1737` with a verified Tally stock identity, a valid HSN, and a unit (`pcs`). Populate HSN in Tally and re-import stock masters.
5. **Tally party GSTIN:** enter `32AAAAA0000A1Z5` on the `Tallys` ledger in TallyPrime (StockFlow-only value is not enough for master consistency). Treat the GSTIN as format-valid, not officially verified.
6. **Voucher numbering:** confirm the `Sales` voucher type has a numbering method configured in TallyPrime.
7. **Readiness gap:** confirm the approval path blocks on `intra_state_requires_cgsgsgst`; `invoice_readiness` itself does not raise it as a hard error.
8. **Backups:** take a PostgreSQL dump and a TallyPrime company backup before any write phase.

Once these are complete, re-run this dry run. Only then should Phase 4D.1 be considered.

---

## 12. Files and Data Sources

- `backend/apps/tally/services.py` — snapshot, readiness, GST classification, stock mapping resolution
- `backend/apps/tally/gst.py` — GSTIN/state validation
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs` — XML builder and guards
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — voucher lookup/readback
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs` — import/reconciliation
- `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs` — safety tests

**No production data, database, TallyPrime configuration, migrations, or deployment were modified in this phase.**

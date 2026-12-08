# Phase 2 — StockFlow → TallyPrime Sales Invoice Verification

**Status:** READ-ONLY investigation complete. No production code was modified. Verified by reading pipeline code and executing the actual Python grouping function and the production C# XML builder against the example invoice (18×₹350, 44×₹360, 52×₹370).

**Audit baseline:** backend 207 passed / 11 skipped; .NET agent 148 passed; total 355 pass / 11 skip / 366 collected.

---

## A. Scope

Example invoice: kids shirts only, three rate lines (18 pcs × ₹350, 44 pcs × ₹360, 52 pcs × ₹370), HSN 62052000, IGST 5%, IGST ledger "Output IGST", Tally assigns voucher number + IRN. All financial figures are computed by the production code paths (`apps/tally/invoicing.py`, `apps/tally/services.py`, `tally-agent/…/TallySalesVoucherXmlBuilder.cs`).

---

## B. Method (read-only)

- `group_invoice_items` executed standalone (pure Python, no Django): `sys.path.insert(0,'backend'); from apps.tally.invoicing import group_invoice_items`.
- `TallySalesVoucherXmlBuilder.Build` executed via throwaway `dotnet new console` referencing `StockFlowTallyAgent.Infrastructure` in `%TEMP%\xmlgen` (deleted after run).
- No Tally server contact, no migrations, no `TALLY_OUTBOUND_WRITES_ENABLED`, no `manage.py test` (broken by missing `daphne`; covered by `backend/conftest.py` pytest workaround).

---

## C. Task 1 — Pipeline walkthrough

| Stage | Code | Behavior |
|-------|------|----------|
| 1. Create / draft | `apps/orders` `DispatchInvoice` | Owner creates invoice with `item_snapshot`; review_status starts `AWAITING_REVIEW`. |
| 2. Readiness | `AdminInvoiceReadinessView` → `accounting_config_readiness` (services.py:311) | Validates voucher type imported + inventory + automatic numbering; sales ledger under Sales group; default/shared stock item complete (HSN+unit); default unit when INVENTORY mode; supplier GST state; tax ledgers (name/rate/imported); company identity verified. Blocks approval on any error. |
| 3. Approve | `POST /api/orders/invoices/{id}/` (tests/test_approval.py) | Freezes `approved_tally_snapshot` (immutable accounting config snapshot at approval). Later changes to connection config / customer / ledger do **not** affect the frozen payload (`test_approval_freezes_customer_mapping_tax_and_accounting`). |
| 4. Enqueue | `enqueue_dispatch_invoice` (services.py:104) | Builds immutable `_outbound_invoice_snapshot` (grouped lines + tax allocations), validates with `invoice_validation_errors` (services.py:274+). Creates `TallyInvoiceSyncJob` with `idempotency_key = "dispatch-invoice:{invoice.id}"` (`get_or_create`). Re-runs are no-ops; VALIDATION_ONLY jobs can be manually re-queued once with the same snapshot. |
| 5. Claim | `ConnectorInvoiceJobView` (views.py:534) | Agent claims oldest `QUEUED` job not yet past its lease, tenant-scoped by `tally_company_identifier`. `reconciliation_only` jobs go only to connectors declaring `supports_invoice_reconciliation`. Lease expiry blocks stale claims. |
| 6. Build XML | `TallySalesVoucherXmlBuilder.Build` | Validates voucher type / customer ledger / sales ledger / INVENTORY mode / unit / lines; requires positive qty×rate==amount per line, HSN+unit per line, explicit tax allocations, invoice total reconciliation; requires `ExternalReference`. Emits Tally import XML (`REMOTEID`/`GUID`/`REFERENCE` = `stockflow-invoice-{id}`). |
| 7. Import / read-back | `TallyInvoiceSyncService.ProcessNextAsync` → `XmlTallyDataSource` | Before writing, `FindVerifiedInvoiceAsync` searches Tally by `REFERENCE` (external reference). 0 matches → imports voucher via `ImportVoucherAsync` (requires `CREATED>=1`, `EXCEPTIONS==0`, `ERRORS==0`), then reads back. Exactly 1 match with mismatch → `InvalidOperationException`. Duplicate references require reconciliation. |
| 8. Report | `ConnectorInvoiceJobReportView` (views.py:583) | Only the claiming connector may report. `SYNCED` requires `reconciliation_status == "VERIFIED"`, a non-empty `tally_voucher_identifier`, and a non-empty Tally-assigned `tally_voucher_number`. Reports are idempotent (same status + identifiers → no-op, single `CONNECTOR_RESULT` action). |

---

## D. Task 2 — Default stock item

StockFlow can support exactly **one** generic Tally stock item used for all kids shirts:

- `connection.accounting_config["invoice_stock_master_id"]` points at a `TallyStockMaster`.
- `resolve_invoice_stock_mappings` (services.py:836): when `invoice_stock_master_id` is set, **every** line overrides `stock_mapping_status`/`tally_stock_item_name`/`verified_tally_stock_identity`/`hsn`/`unit` from that shared master; `tally_stock_item_name = shared.name`, `verified_tally_stock_identity = shared.external_id`, `hsn = shared.hsn`, `unit = shared.unit`, mapped status `VERIFIED` only when `shared.hsn` and `shared.unit` are non-empty, else `MAPPING_REQUIRED` (blocks XML build).
- Fallback (when no shared master): per-item `TallyStockMasterConfiguration` → category-level → default-level config; each config validates against `TallyStockMaster` for name.

**Verified in test:** `test_shared_master_sends_tally_name_separately_from_identity` — two designs at ₹100 merge into one line carrying `tally_stock_item_name == "Finished Shirts"` and `verified_tally_stock_identity == master.external_id`, `quantity_pieces == 10`.

---

## E. Task 3 — Example invoice price-wise grouping

Executed via `group_invoice_items`:

```python
rows = [
    {"item_name":"Design A","item_price":"350","quantity":18,"piece_count":1},
    {"item_name":"Design B","item_price":"360","quantity":44,"piece_count":1},
    {"item_name":"Design C","item_price":"370","quantity":52,"piece_count":1},
]
```

Output — **3 lines retained** (all rates distinct, so no merging occurs here; the merge logic is covered by `test_price_groups_merge_all_designs_and_sort_numerically`):

| rate | quantity_pieces | amount | stock_mapping_status |
|------|-----------------|--------|----------------------|
| 350 | 18 | 6300.00 | MAPPING_REQUIRED |
| 360 | 44 | 15840.00 | MAPPING_REQUIRED |
| 370 | 52 | 19240.00 | MAPPING_REQUIRED |

- `subtotal = 41380.00`
- Tax: local (Maharashtra→Maharashtra) → CGST 2.5% + SGST 2.5% (= 1034.50 each); interstate → IGST 5% = **2069.00** (`applicable_tax_ledgers` matches ledger names by kind: CGST/SGST/UTGST for intra-state, IGST for inter-state).
- `total = 43449.00` (verified: `lineTotal + tax == Total`, exact check inside `TallySalesVoucherXmlBuilder`).

Note: `stock_mapping_status` is `MAPPING_REQUIRED` in the raw example because no stock master is configured — approval + outbound write are **blocked** until `invoice_stock_master_id` (or item/category mapping with VERIFIED status, HSN + unit) is present. The XML builder throws `InvalidOperationException("No stock item is mapped…")` for any line with an empty `StockItemName`.

---

## F. Task 4 — Sample XML (generated by the production builder)

Full output from `new TallySalesVoucherXmlBuilder().Build(invoice, "XL Apparels")` for the example invoice (IGST ledger "Output IGST", stock item "Finished Shirts", HSN 62052000, unit pcs):

```xml
<ENVELOPE>
  <HEADER>
    <TALLYREQUEST>Import Data</TALLYREQUEST>
  </HEADER>
  <BODY>
    <IMPORTDATA>
      <REQUESTDESC>
        <REPORTNAME>Vouchers</REPORTNAME>
        <STATICVARIABLES>
          <SVCURRENTCOMPANY>XL Apparels</SVCURRENTCOMPANY>
        </STATICVARIABLES>
      </REQUESTDESC>
      <REQUESTDATA>
        <TALLYMESSAGE>
          <VOUCHER VCHTYPE="Sales" ACTION="Create" OBJVIEW="Invoice Voucher View" REMOTEID="stockflow-invoice-123">
            <GUID>stockflow-invoice-123</GUID>
            <DATE>20261107</DATE>
            <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
            <REFERENCE>stockflow-invoice-123</REFERENCE>
            <PARTYLEDGERNAME>Rahul Kids Wear</PARTYLEDGERNAME>
            <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>
            <ISINVOICE>Yes</ISINVOICE>
            <OBJVIEW>Invoice Voucher View</OBJVIEW>
            <PARTYGSTIN>27ABCDE1234F1Z5</PARTYGSTIN>
            <PLACEOFSUPPLY>27</PLACEOFSUPPLY>
            <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <GSTDETAILS.LIST>
              <GSTIN>27ABCDE1234F1Z5</GSTIN>
              <PLACEOFSUPPLY>27</PLACEOFSUPPLY>
              <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            </GSTDETAILS.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Rahul Kids Wear</LEDGERNAME>
              <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
              <ISPARTYLEDGER>Yes</ISPARTYLEDGER>
              <AMOUNT>-43449.00</AMOUNT>
              <BILLALLOCATIONS.LIST>
                <NAME>SF-000123</NAME>
                <BILLTYPE>New Ref</BILLTYPE>
                <AMOUNT>-43449.00</AMOUNT>
              </BILLALLOCATIONS.LIST>
            </LEDGERENTRIES.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Output IGST</LEDGERNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <AMOUNT>2069.00</AMOUNT>
            </LEDGERENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Finished Shirts</STOCKITEMNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <ACTUALQTY>18 pcs</ACTUALQTY>
              <BILLEDQTY>18 pcs</BILLEDQTY>
              <RATE>350.00/pcs</RATE>
              <GSTHSNNAME>62052000</GSTHSNNAME>
              <AMOUNT>6300.00</AMOUNT>
              <ACCOUNTINGALLOCATIONS.LIST>
                <LEDGERNAME>Sales A/c</LEDGERNAME>
                <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
                <AMOUNT>6300.00</AMOUNT>
              </ACCOUNTINGALLOCATIONS.LIST>
            </ALLINVENTORYENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Finished Shirts</STOCKITEMNAME>
              ... 44 pcs @ ₹360 = ₹15840.00 ...
            </ALLINVENTORYENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Finished Shirts</STOCKITEMNAME>
              ... 52 pcs @ ₹370 = ₹19240.00 ...
            </ALLINVENTORYENTRIES.LIST>
          </VOUCHER>
        </TALLYMESSAGE>
      </REQUESTDATA>
    </IMPORTDATA>
  </BODY>
</ENVELOPE>
```

The builder enforces `lineTotal + tax == invoice.Total` exactly (`services.py` invoice_validation_errors also asserts `invoice_total_reconciliation`), so out-of-sync snapshots fail before touching Tally.

---

## G. Task 5 — Invoice numbering

**StockFlow never assigns or sends a Tally invoice number.**

- `TallySalesVoucherXmlBuilder` writes **no `<VOUCHERNUMBER>` element** and only `REFERENCE`/`GUID`/`REMOTEID` = `stockflow-invoice-{invoice.id}` (stable external idempotency key). Tally's automatic numbering therefore assigns `VOUCHERNUMBER` on import.
- Readiness gate (`accounting_config_readiness`, services.py:349–369): voucher type must be imported, marked `is_inventory_voucher`, and `numbering_method` must contain "automatic" → else `voucher_numbering_unverified` blocks approval. Test: `test_approval_blocked_by_missing_numbering_method`.
- `FindVerifiedInvoiceAsync` read-back requires `voucher.Element("VOUCHERNUMBER")` non-empty; if missing the job is reported `NEEDS_REVIEW` ("automatic voucher numbering or manual reconciliation is required") with no `tally_voucher_number` stored.
- `ConnectorInvoiceJobReportView` (views.py:622–629) requires a non-empty Tally-assigned `tally_voucher_number` before a job can reach `SYNCED`.
- StockFlow's own `invoice_number` ("INV-A" / "SF-000123") survives only as the `BILLALLOCATIONS.NAME` bill reference and as `job.invoice_number` / `tally_voucher_number` field distinction is kept clean in the serializer (`test_invoice_number_shows_pending_before_verified`: `tally_mapping.tally_voucher_number` is `""` until synced, then e.g. `"VT-123"`).

**Verdict:** numbering is Tally's responsibility; StockFlow passes only a stable external reference and verifies Tally's assigned number on read-back before declaring SYNCED.

---

## H. Task 6 — E-invoicing / IRN

**No IRN / e-invoice handling exists anywhere in StockFlow.** Grep across `backend/apps` and `tally-agent/src` for `IRN`, `e-invoice`, `einvoice`, `InvoiceReferenceNumber` found **zero matches**.

- `OutboundInvoice` has no `irn` / `einvoice` / `ack_number` / `ack_date` fields; `TallyInvoiceSyncJob` has no IRN columns (`tally_voucher_identifier`, `tally_voucher_number`, `tally_voucher_date` only).
- The XML builder emits no e-invoice fields (`IRN`, `AckNo`, `AckDate`, `EInvoiceMode`).
- `FindVerifiedInvoiceAsync` parses only `MASTERID`/`GUID` (identifier), `VOUCHERNUMBER`, `DATE` — no IRN.

**Verdict:** IRN/e-invoice is entirely delegated to TallyPrime (company-level e-invoice enablement generates the IRN on Tally's side). StockFlow does not send, store, or reconcile IRN. If IRN read-back is ever required, that is new work in `XmlTallyDataSource.FindVerifiedInvoiceAsync` + `TallyInvoiceSyncService`/`TallyBackendClient`.

---

## I. Task 7 — Inventory behavior

- Voucher mode enforced `INVENTORY` everywhere (readiness gate services.py:371, builder line 19, readback line 192). Lines are emitted as `ALLINVENTORYENTRIES.LIST` with `ISDEEMEDPOSITIVE="No"` → **outward stock movement only**.
- The 3 example lines all point at one stock item ("Finished Shirts"). Tally will reduce that item's quantity by 114 pcs (18+44+52) at their respective rates.
- StockFlow does **not** create stock items in Tally, does not set `GODOWNNAME`/`BATCH`/`RATE`, does not send any receipt voucher, and only reads stock items (ODBC `SELECT … FROM StockItem`; XML master export). Therefore:
  - The stock item **must already exist** in Tally with opening stock/receipts, or the import may fail or go negative.
  - Negative stock is governed by Tally company features ("Allow negative stock" ON/OFF). When disallowed, Tally returns `EXCEPTIONS`/`ERRORS` > 0 → `ImportVoucherAsync` throws → job `NEEDS_REVIEW` (never silently `SYNCED`).

---

## J. Task 8 — Reconciliation & retry safety

| Safety point | Evidence |
|--------------|----------|
| Idempotent enqueue | `idempotency_key = "dispatch-invoice:{invoice.id}"`; `get_or_create`; repeat calls return the same job (`test_validation_only_requeues_same_snapshot_once`). |
| Stable Tally identity | `REMOTEID`/`GUID`/`REFERENCE` = `stockflow-invoice-{id}` (same for every attempt). `FindVerifiedInvoiceAsync` matches by `REFERENCE`. |
| Duplicate detection | >1 voucher with same external reference → `InvalidOperationException("Duplicate external invoice references require reconciliation.")`. |
| Before-write read-back | `ProcessNextAsync` calls `FindVerifiedInvoiceAsync` **before** `ImportVoucherAsync`; an already-imported voucher is read back and reported `SYNCED` instead of re-imported. |
| Lost-response safety | Same flow: re-claim → FindVerifiedInvoiceAsync finds existing voucher → read-back → SYNCED (no duplicate voucher). |
| Claim ownership | `ConnectorInvoiceJobReportView` rejects reports from a connector that doesn't hold the claim (`Only the connector holding this invoice claim may report it`). Duplicate identical reports are idempotent (single `CONNECTOR_RESULT` action, `test_claim_owner_and_duplicate_report_delivery`). |
| Claim lease | `claim_expires_at`; expired claims cannot be reported (`Invoice claim expired. Reconcile before reporting or retrying.`). |
| Reconciliation-only path | `reconciliation_only` jobs are filtered to connectors advertising `supports_invoice_reconciliation`; ordinary connectors never receive them (`test_unknown_outcome_can_only_queue_read_only_reconciliation`). Admin sets `reconcile_only` only on `NEEDS_REVIEW`/`FAILED` jobs; `SYNCED` jobs cannot be re-marked read-only. |
| Retry gates | `AdminInvoiceSyncRetryView`: `NEEDS_REVIEW`/`FAILED` → reconcile_only allowed; anything else blocked; only `FAILED` + `VALIDATION_FAILED` can be retried as a write. Jobs with unknown Tally outcome require admin reconciliation first. |
| Validation-only | `VALIDATION_ONLY` re-queues once with the identical immutable snapshot when server-side writes become enabled; no Tally contact occurred, so no duplicate risk. |

---

## K. Risks / notes (read-only finding, no fix applied)

1. **IRN not handled** (Task 6): new work required if IRN read-back/store is needed.
2. **Single default stock item** (Task 2): if `invoice_stock_master_id` is unset and no item/category config exists, every line is `MAPPING_REQUIRED` and the invoice cannot be approved or synced. One shared item = one Tally quantity bucket for all kids shirt designs (loss of design-level stock granularity in Tally).
3. **Negative stock** (Task 7): if Tally's negative-stock feature is OFF and "Finished Shirts" has no opening balance/receipts, the import fails with `NEEDS_REVIEW`. StockFlow sends no receipts to pre-populate stock.
4. **No `<VOUCHERNUMBER>` sent** (Task 5) is by design; numbering errors surface as `NEEDS_REVIEW` with empty `tally_voucher_number`, requiring manual Tally reconciliation before `SYNCED`.

---

## L. Regression baseline

- Backend pytest: `tests.py` 112, `test_invoice_flow.py` 19, `test_customer_workflow.py` 19, `test_gst.py` 14, `test_auto_config.py` 13, `test_approval.py` 9, `test_sync_audit.py` 16, `test_diagnose_consumer.py` 5 → **207 pass**; `test_finalize_postgres.py` 11 skipped (SQLite).
- .NET `dotnet test` in `tally-agent/`: **148 pass** (warnings CS1998/CS8602 on `OdbcTallyDataSource.cs` only).
- Total: **355 passed / 11 skipped / 366 collected**.

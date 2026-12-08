# Phase R1.2E — Muflih voucher sync (blocked pending export and accounting verification)

Date: 2026-11-10. **Not complete; no invoice was written.** Local `Stock_flow` only.

## Reference availability and XML comparison

Neither `Muflih_Gst_Sale_Voucher.xml` nor `Transactions(1).xml` was present in the workspace, parent project directory or Desktop search. The user subsequently provided a **partial voucher XML excerpt** with `CMPGSTIN`, Kerala place of supply, `NUMBERINGSTYLE=Auto Renumber`, two Juniour Shirt inventory entries with `GSTHSNNAME=62052000`, and one customer ledger entry. The excerpt has no `ACCOUNTINGALLOCATIONS.LIST`, tax ledger entries, batch/godown information or full export envelope. Thus the actual voucher's full ledger/tax allocations, stock effect and import behavior cannot be verified. The sanitized excerpt fixture `tally-agent/tests/StockFlowTallyAgent.Tests/Fixtures/muflih_gst_sale_excerpt.xml` replaces customer name and GSTIN with placeholders; it is **not** a complete real-export fixture. The builder test compares generated line data against that excerpt, not GST correctness or Tally acceptance.

Existing generated import voucher, before (illustrative fragment):

```xml
<VOUCHER VCHTYPE="Gst Sale" ACTION="Create" OBJVIEW="Invoice Voucher View" REMOTEID="stockflow-invoice-1">
  <GUID>stockflow-invoice-1</GUID><DATE>20261110</DATE>
  <REFERENCE>stockflow-invoice-1</REFERENCE><PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>
  <ISINVOICE>Yes</ISINVOICE>
</VOUCHER>
```

After (illustrative fragment; real builder emits an import envelope, party/tax ledgers and distinct inventory entries):

```xml
<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>
<BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>Vouchers</REPORTNAME>
<STATICVARIABLES><SVCURRENTCOMPANY>Stock_flow</SVCURRENTCOMPANY></STATICVARIABLES>
</REQUESTDESC><REQUESTDATA><TALLYMESSAGE>
<VOUCHER VCHTYPE="Gst Sale" ACTION="Create" OBJVIEW="Invoice Voucher View">
  <DATE>20261110</DATE><VOUCHERTYPENAME>Gst Sale</VOUCHERTYPENAME>
  <REFERENCE>stockflow-invoice-1</REFERENCE>
  <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>
  <VCHENTRYMODE>Item Invoice</VCHENTRYMODE><ISINVOICE>Yes</ISINVOICE><ISOPTIONAL>No</ISOPTIONAL>
  <!-- one ALLINVENTORYENTRIES.LIST per input line, with STOCKITEMNAME,
       GSTHSNNAME, ACTUALQTY, BILLEDQTY, RATE, AMOUNT,
       ACCOUNTINGALLOCATIONS.LIST; customer and approved tax LEDGERENTRIES.LIST -->
</VOUCHER></TALLYMESSAGE></REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>
```

The builder no longer sets `REMOTEID` or `GUID` to a StockFlow string. `REFERENCE` retains the stable `stockflow-invoice-{id}` correlation for pre-import lookup and readback; Tally assigns voucher identity and number. The builder now explicitly emits `VCHENTRYMODE=Item Invoice`, `ISOPTIONAL=No/Yes`, and retains input line order. It does not emit batch or godown allocations, nor `VOUCHERNUMBER`, `MASTERID`, `ALTERID` or `VCHKEY`. The excerpt-derived 55×330 and 20×350 test verifies **two** inventory entries, separate amounts and Local Sale allocations; 25150 is a test subtotal only. The exported `VOUCHERNUMBER=1` and `NUMBERINGSTYLE=Auto Renumber` are observations about that voucher, not values to copy into a new import. The excerpt's `CMPGSTIN` is not a substitute for the locally missing, verified supplier GST registration.

## Existing pipeline and current behaviour

| Component | Existing implementation / finding |
| --- | --- |
| Snapshot / approval | `backend/apps/tally/services.py` `_outbound_invoice_snapshot`, `invoice_validation_errors`, `invoice_readiness`; `approved_tally_snapshot` frozen with `items`, `grouped_lines`, tax allocation and external reference. |
| Mapping | `resolve_invoice_stock_mappings` resolves approved item/category/default `TallyStockMasterConfiguration`, with a shared invoice stock master option. `group_invoice_items` groups **same-rate** matching lines but retains `original_items` in the snapshot; distinct rates remain separate. Sending every original item as a distinct voucher line still needs a design/test against the supplied export. |
| GST | `gst_classification_errors`, configured `applicable_tax_ledgers` / tax rules and invoice-total checks. Do not infer that a missing tax ledger implies zero tax; supplier GSTIN currently missing. |
| Save / UI | `AdminConnectionDetailView.patch`, `mobile/lib/data/repositories.dart` `updateAccountingConfig`, `tally_accounting_screen.dart` `_save` persist drafts, reload and display backend errors/blockers; the prior R1.2D fix also addressed the dropdown and tax-row overflows. No additional UI change was warranted without the exported voucher or a verified representation. |
| Claim / report | `backend/apps/tally/views.py` invoice-sync connector endpoints; `TallyBackendClient.ClaimInvoiceJobAsync` / `ReportInvoiceJobAsync`; `TallyInvoiceSyncService.ProcessNextAsync` enforces intent/authorization and reports verified lifecycle state. |
| Import / readback | `XmlTallyDataSource.ImportVoucherAsync` checks Tally import counters; `FindVerifiedInvoiceAsync` verifies company, locates the stable `REFERENCE`, validates date, type, party, taxes and each line (stock name, unit, quantity, rate, amount, Sales ledger), and obtains Tally's `MASTERID`/`GUID` and `VOUCHERNUMBER`. A missing/ambiguous readback requires review; retries reconcile rather than blindly creating another voucher. |
| Optional | `ISOPTIONAL=Yes` in builder; `OPTIONAL_PENDING` after verified readback. Manual finalization reconciles the **same** identity; no fallback creation. Not live-tested. |
| HSN import | `XmlTallyDataSource.ReadHsn` already reads direct `GSTHSNNAME`, GST-details descendants and inherited stock-group HSN; `test_stock_master_hsn.py` covers missing data and preservation. The earlier **stock master** deep export had five `GSTHSNCODE=Not Found` entries for Juniour Shirt; the now-supplied voucher excerpt shows `GSTHSNNAME=62052000` on both entries. These are different sources and do not show where the stock master inherits its HSN. Do not backfill master HSN from a transaction without verifying the applicable master/group GST settings and provenance. |

## Local safety check / blockers

Read-only `GET http://127.0.0.1:9000` returned HTTP 200. The local Compose database connection 2 identifies `Stock_flow`, verified identifier `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. Its accounting readiness is **false**, with blocking codes:

1. `voucher_inventory_capability_unverified`: both Sales and Gst Sale have `is_inventory_voucher=NULL` in imported masters.
2. `voucher_numbering_unverified`: Gst Sale reports `None` and Sales `Default`; neither confirms Auto Renumber.
3. `sales_ledger_classification_invalid`: saved `Trends` is a customer ledger; `Local Sale` must be explicitly selected and verified.
4. `supplier_gstin_missing`: supplier registration cannot be assumed.

Imported `Juniour Shirt` has HSN empty and unit `pcs`. The missing HSN can additionally block invoice mapping/approval. No live XML-company GUID export, stock-balance baseline, inventory-behaviour proof, controlled import, readback, retry or optional finalization was performed. **Stock neutrality is unproven**; Item Invoice inventory entries may reduce Tally stock. Production gates and local test-write gates were not changed. The real local import response, voucher GUID/number and stock-balance comparison are **unavailable**, not successful results.

## Files changed and tests

- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs`: removed forged identity; explicit entry mode and optional state; preserve line order.
- `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs`: updated identity/order checks and added an excerpt-derived two-price mapped-item structural test.
- `tally-agent/tests/StockFlowTallyAgent.Tests/Fixtures/muflih_gst_sale_excerpt.xml`: sanitized, explicitly partial user-provided voucher excerpt.
- This report: `docs/tally/PHASE_R1_2E_MUFLIH_XML_SYNC_IMPLEMENTATION.md`.
- Builder/invoice tests: 23 passed. Django snapshot, mapping, GST, save tests: 96 passed with `DJANGO_SETTINGS_MODULE=config.settings_local_test`. Full .NET connector: 164 passed, 1 skipped. Flutter: 364 passed.

## Next verification prerequisites

Provide the **complete** Muflih XML export (including stock/tax allocations), inspect its full ledgers and tax details, reconcile why voucher HSN is present but stock-master HSN is absent, select approved mappings and supplier GST registration in the local company, and establish a stock-neutral representation. Then take stock baseline, authorize **one** controlled local test write with live-company GUID and allowlist checks, compare balances, read back voucher identity/number, retry idempotently and test Optional only after regular verification. Until these checks pass, keep invoice writes disabled and the phase incomplete.

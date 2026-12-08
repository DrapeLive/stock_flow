# Phase R1.2F — Juniour Shirt HSN extraction and local refresh

Date: 2026-11-10. Scope: live **local** Tally `Stock_flow` and local Compose connection 2 only. No Tally write or remote backend request was made.

## Proven cause and trace

1. The earlier deep stock-master export returned five `GSTHSNCODE=Not Found` occurrences. Since then Tally's master changed: a fresh, company-GUID-verified **stock-item collection** now returns `Juniour Shirt` with `GSTHSNCODE=62052000`, unit `pcs`, and a deeper export shows `HSNDETAILS.LIST/HSNCODE=62052000` effective 2026-04-01. The exported Sales voucher's `GSTHSNNAME=62052000` was consistent, but by itself did not establish the master source.
2. `XmlTallyDataSource.GetStockMastersVerifiedAsync` requests `GSTHSNCODE`, parses it in `ReadHsn` as `STOCK_ITEM`, and can fall back to GST details / inherited stock group HSN. `TallySyncService` passes stock masters to `TallyBackendClient.UploadStockMastersAsync`, which transmits `hsn` and `hsn_source` to `SyncStockMastersView` → `upsert_stock_masters`. The backend accepts a new nonempty HSN even when an earlier row had an empty HSN / `UNKNOWN` source (regression tested).
3. The local DB row was **stale**: before refresh it had HSN empty, source `UNKNOWN`, and a last-seen timestamp from an earlier completed sync; its stored raw XML did not contain `62052000`. The new live collection response does. The HSN was not being discarded by the current .NET parser or Django upsert: it had not been re-imported since Tally began exporting the configured master HSN.
4. The running desktop agent is configured for `https://backendtest.xlapparals.in`, not the local Compose backend. Triggering its Sync Now would contact that external backend, so it was **not** triggered or reconfigured. Instead `backend/manual_verification/r1_2f_refresh_local_stock_hsn.py` verified the live company name/GUID and exactly one matching stock-master GUID/unit, read the HSN dynamically from Tally, and called the **existing** Django `upsert_stock_masters` service for that one row in a local transaction. It did not invent an HSN, create a sync job, or change any other master.

## Extraction improvement

The .NET XML collection now explicitly requests `HSNDETAILS.LIST` for stock items and stock groups, in addition to the existing `GSTHSNCODE` and `GSTDETAILS.LIST`. This allows the existing nested-details parser to use a directly exported HSN when Tally omits the calculated code. It uses the connector's request-scoped collection export; no TallyPrime-installed/custom TDL is required. Direct `GSTHSNCODE` takes precedence; stock-group inheritance remains a fallback.

## Verified local result

```
Live Tally company: Stock_flow / 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a
Local DB, Juniour Shirt: ('', 'UNKNOWN') -> ('62052000', 'STOCK_ITEM')
Unit: pcs
```

`accounting_config_readiness` remains `ready=False`: `voucher_inventory_capability_unverified`, `voucher_numbering_unverified`, `sales_ledger_classification_invalid`, `supplier_gstin_missing`. The selected invoice stock master is not set. An existing local invoice's `invoice_readiness` is also false and adds `customer_ledger_missing`, `intra_state_cgst_sgst`, `stock_mapping_incomplete`; the stored category mappings remain unverified. The *imported master HSN* is now present, but that alone cannot approve mappings or invoice writes.

## Changes and verification

- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs`: request native HSN details for item and group collections.
- `tally-agent/tests/StockFlowTallyAgent.Tests/StockMasterImportTests.cs`: direct live-shaped `GSTHSNCODE` and top-level HSN-details fallback regression tests.
- `backend/apps/tally/test_stock_master_hsn.py`: previously empty master receives verified HSN/source on re-import.
- `backend/scripts/r1_2f_check_local_hsn.ps1`: read-only, GUID-verified live export diagnostics.
- `backend/manual_verification/r1_2f_refresh_local_stock_hsn.py`: guarded, one-item local verification refresh through the existing upsert service.

Tests: .NET stock-master tests 11/11; full .NET 166 passed, 1 skipped; Django relevant stock-master, invoice-flow, config-save and approval tests 92/92. The local Compose row and readiness were queried again after refresh. No invoice import, write gate change or production data modification was performed.

# Phase R1.2C — Junior Shirt HSN Sync Readiness

**Date:** 2026-11-09  
**Scope:** Local `Stock_flow` test company and local Compose backend only. No Tally Import request was sent; production VPS untouched.  
**Outcome:** Parser/import path fixed and Junior Shirt re-imported into the local backend. Tally itself has no HSN configured for this item, so no HSN value can be populated without an owner-supplied, correct value.

## Identity and source

- Local Tally XML endpoint: `http://127.0.0.1:9000`.
- Company: `Stock_flow`; GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`.
- Backend connection 2 stores that GUID and is the only GUID in the local test-company allowlist.
- Junior Shirt exact imported identity: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7`; Tally name spelling is **Juniour Shirt**.
- Read-only request used `SVCURRENTCOMPANY=Stock_flow`. The company's UI selection was not inferred from a generic endpoint response.

Raw XML evidence is saved in `backend/manual_verification/r1_2c_stockflow_junior_shirt_export.xml` and can be re-exported with `backend/scripts/r12b_readonly_local_tally_export.ps1`.

## Root cause

The stock-item XML contains a direct `<GSTHSNCODE>` field, but its value is Tally's `Not Found` sentinel. The same item has `<PARENT>Primary</PARENT>`. The company-scoped Stock Group export returned zero groups, so there is no exported parent group from which an HSN could be inherited.

The raw stock item has no HSN code in `GSTDETAILS.LIST` or `HSNDETAILS.LIST`. It does contain GST details: `TAXABILITY=Taxable`, `SRCOFGSTDETAILS=Specify Details Here`, CGST 2.50%, SGST/UTGST 2.50%, IGST 5%, and Cess marked Not Applicable. These actual rate details are preserved in the stored raw XML; they are **not** copied into StockFlow's tax rules or used to invent an HSN.

The prior .NET parser read the direct stock-item HSN fields only. That correctly produced an empty HSN for this item but could not distinguish the source or recover HSNs present only in nested GST details or an imported stock group.

## Fix delivered

- The .NET parser checks direct stock-item HSN fields, then HSN fields inside GST/HSN detail collections, then walks the imported stock-group parent chain. A direct item value takes precedence.
- The parser records `HsnSource` as `STOCK_ITEM`, `GST_DETAILS`, `STOCK_GROUP`, or `NONE`; it also carries the raw stock-item XML and GST classification.
- Verified stock-master extraction now fetches stock groups and stock items under the same verified company name/GUID before resolving inherited HSN.
- Backend schema migration `0035_stock_master_hsn_sources` adds `TallyStockMaster.hsn_source` and `TallyStockGroup.hsn`. Stock-master import persists the source and raw XML. An empty/Not Found Tally HSN does not overwrite a previously populated HSN or its provenance.
- Backend import remains scoped to the sync run's connection. Regression tests cover direct HSN, nested GST-detail HSN, stock-group inheritance, missing HSN, and company/connection isolation.

## Live local re-import result

The .NET read-only local test `LocalTallyStockHsnReadbackTests.JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails` was enabled and passed against `127.0.0.1:9000`. It verified the exact company GUID and exact stock-item GUID before accepting the fields below.

Before the local StockFlow re-import, a fresh Compose database archive was created and its archive listing verified: `backend/backups/stockflow_compose_r1_2c_pre_junior_shirt_reimport_20261109.dump` (613,430 bytes).

Junior Shirt was then re-imported as the single stock master using the shared Django `upsert_stock_masters` path against Compose connection 2:

| Field | Verified backend value |
|---|---|
| Imported identity | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` |
| Name | `Juniour Shirt` |
| HSN | Empty; Tally directly returned `Not Found` |
| HSN source | `NONE` |
| Unit | `pcs` |
| GST classification | `Taxable` |
| Raw GST details | Preserved in `TallyStockMaster.raw_xml`; includes CGST 2.50%, SGST/UTGST 2.50%, IGST 5%, and Cess Not Applicable |
| Opening/closing quantity | 1000 pcs / 1000 pcs |

The existing HSN was empty before the re-import and remains empty. No StockFlow stock configuration or GST/Cess rate setting was created or changed. No Tally master or voucher was changed.

## Verification

- `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --filter FullyQualifiedName~StockMasterImportTests` — 9 passed.
- Live, read-only Tally parser test with `STOCKFLOW_RUN_LOCAL_TALLY_READONLY=1` — 1 passed.
- `docker compose -f backend/docker-compose.yml run --rm web python manage.py test --settings=config.test_settings_sqlite apps.tally.test_stock_master_hsn` — 5 passed.
- Full Django Tally suite — 315 passed, 11 skipped.
- Full .NET suite — 162 passed, 1 skipped (the live-only test is gated unless explicitly enabled).
- Django `check`, migration check, and `showmigrations tally` passed; migration 0035 is applied to both authorized local databases.

## Invoice readiness

Junior Shirt is now accurately represented as **Taxable with no HSN reported**, not as a fabricated HSN. Invoice synchronization remains **NO-GO** until the accounting owner supplies or configures a valid source HSN, confirms supplier registration/state, selects the actual Sales and tax ledger IDs/rates, and verifies voucher capability/numbering. All test-import, Optional, outbound, and invoice write flags remain disabled. No regular or Optional invoice was imported.

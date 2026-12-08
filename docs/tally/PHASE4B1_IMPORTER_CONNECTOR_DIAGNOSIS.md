# Phase 4B.1 — Importer & Connector Diagnosis

**Status:** Diagnosis complete — **NO-GO** (blockers identified and root-caused)
**Date:** 2026-11-08
**Mode:** Read-only. No Tally masters/vouchers, backend records, environment variables, or production services were modified. No sync or invoice job was started.

---

## 1. Purpose and scope

This phase answers four questions left open by the Phase 4A backend configuration audit:

1. Why the stock master importer produced zero rows although the pipeline is implemented.
2. Whether voucher type metadata (inventory flag, numbering) in the backend reflects Tally or an importer artifact.
3. Which entity actually authored the last successful sync (connector identity/attribution).
4. Which readiness checks and admin issue codes should surface these conditions.

Out of scope: applying fixes, editing Tally data, re-running a sync, or changing configuration. Every Tally call below is a read-only `Export` request against `http://127.0.0.1:9000`.

---

## 2. Environment and evidence sources

| Item | Value |
|---|---|
| Tally endpoint | `http://127.0.0.1:9000` (live, `HEADER/STATUS=1`) |
| Test company | `Stock_flow` (resolved successfully; GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-...` family) |
| Agent settings (redacted) | `TallyXmlUrl=http://localhost:9000`, `Dsn=TallyODBC64_9000`, `CompanyName/TallyCompanyIdentifier=Stock_flow`, `BackendUrl=https://backendtest.xlapparals.in`, `AgentIdentifier=fdf9b07a-3fbc-4a82-839c-890210d0cd8b`, `AutoSyncEnabled=false`, `LastSyncAt=2026-11-07T10:25:06Z` |
| Agent DB | `%LOCALAPPDATA%\StockFlowTallyAgent\agent.db`, `sync_logs` id 144: `Sync 849a016a-d838-40f6-bf39-98ff8823bf16 completed`, `2026-11-07T10:25:06.691Z`, 31 records |
| Backend | Docker compose `db` service (PostgreSQL 16), live data |
| Backend run | `tally_tallysyncrun` id 103: `sync_id=849a016a-d838-40f6-bf39-98ff8823bf16`, `agent_id=NULL`, `COMPLETED`, 31 ledgers / 16 vouchers, 10:25:02–10:25:06Z |
| Probe requests/responses | `C:\Users\Lenovo\AppData\Local\Temp\opencode\p4b_*.xml` |
| Source references | `tally-agent/src/StockFlowTallyAgent.Infrastructure/...`, `backend/apps/tally/...` |

**Attribution proof:** the agent's own `sync_logs` entry and backend run 103 share the identical `sync_id`. The Windows connector authored run 103, even though the backend records no agent (see §6).

Backend master counts at diagnosis time:

| Table | Rows |
|---|---|
| `tally_tallystockmaster` | **0** |
| `tally_tallyvouchertype` | 24 |
| `tally_tallyunitofmeasure` | 2 (`no.`, `pcs`) |
| `tally_tallystockgroup` | 0 |
| `tally_tallyledger` | 31 |
| `tally_tallystockmasterconfiguration` | **0** |

Connection 2 (`Stock_flow`, `CONNECTED`): `verified_company_identifier` is **empty**, `accounting_config_state=NEEDS_REVIEW`, `accounting_config={unit: pcs, voucher_mode: INVENTORY, voucher_type: Sales, sales_ledger: Trends, supplier_state_code: 32, tax_ledgers: [], party_ledger_required: true}` (no `invoice_stock_master_id`).

---

## 3. Pipeline map (as implemented)

**Stock masters**
`TallySyncService.SyncCoreAsync` → `XmlTallyDataSource.GetStockMastersVerifiedAsync` (`XmlTallyDataSource.cs:71-82`) → `BuildExportRequest("List of Stock Items", company)` (`:393-422`) → `ParseStockMasters` (`:677-700`) → `TallyBackendClient.UploadStockMastersAsync` (`TallyBackendClient.cs:720-745`) → `POST /api/tally/sync/<uuid>/stock-masters/` (`urls.py:106`, `views.py:363-374`) → `TallyStockMasterBatchSerializer` (`serializers.py:515-516`) → `upsert_stock_masters` (`services.py:1183-1215`) → `TallyStockMaster` (`models.py:496-530`).

**Other masters**
`UploadMasterExtrasAsync` (`TallyBackendClient.cs:789-825`) → `POST .../master-extraction/` (`urls.py:107`, `views.py:377-395`) → `services.py:1218-1317` for stock groups, units, voucher types.

**Sync order (`TallySyncService.cs:201-267`):** start → groups → ledgers → stock masters → master extras → vouchers → finalize. Stock master upload only runs when `stockMasters.Count > 0` (`:231-240`); the fetch itself is **not** wrapped in try/catch (`:95-99`), unlike groups/units/voucher types (`:104-145`).

**Auth:** `TallyApiKeyAuthentication` (`authentication.py:42`, key+company → connection) vs. `TallyAgentAuthentication` (`:8`); `TallySyncRun.agent` is nullable/`SET_NULL` (`models.py:1026-1032`).

---

## 4. Finding A — Stock masters are never imported (root cause proven)

### 4.1 Reproduction

Replaying the agent's exact request:

| Request | HTTP | Bytes | Response |
|---|---|---|---|
| `REPORTNAME=List of Stock Items` (`p4b_stockitems_request.xml`) | 200 | 59 | `<RESPONSE>Unknown Request, cannot be processed</RESPONSE>` |
| Collection `TYPE=StockItem`, methods `Name,GUID,GSTHSNNAME,BASEUNITS,OPENINGBALANCE,CLOSINGBALANCE` (`p4b_stockitems_collection_response.xml`) | 200 | 4012 | 5 items |

The collection export returns: `001`, `002`, `003`, `004`, and `Juniour Shirt` (GUIDs `...-000000e2/e3/e4/e5/f7`; `Juniour Shirt` opening/closing `1000 pcs`).

### 4.2 Why it fails silently

1. Tally's 59-byte `<RESPONSE>` body is valid XML with no `HEADER/STATUS`, no `LINEERROR`, and no `STATUSLIST`, so `ThrowIfTallyFailed` (`XmlTallyDataSource.cs:572-592`) does not throw.
2. `ParseStockMasters` (`:677-700`) finds no `STOCKITEM` element and returns an empty list.
3. `TallySyncService` skips the upload loop when the list is empty (`:231-240`).
4. Sync finalizes `COMPLETED`; backend stores 0 stock masters.

The failure is therefore **silent**: an invalid report name is reported as a successful empty export. This is not a running-binary mismatch — units/voucher types imported during the same run prove the current build performed master extraction.

### 4.3 Secondary gaps confirmed

- **Parser field names:** `ParseStockMasters` reads `GSTHSNNAME|HSN|HSNSAC`; Tally's recognised field is **`GSTHSNCODE`**. A probe with `Name,GUID,BASEUNITS,PARENT,GSTHSNNAME,GSTHSNCODE,HSN,HSNSAC,GSTCLASSIFICATION` returned only `GUID,PARENT,BASEUNITS,GSTHSNCODE,LANGUAGENAME.LIST`. `Juniour Shirt` → `GSTHSNCODE = "Not Found"` (sentinel). All 5 items currently have **no HSN**.
- **Sentinel handling:** Tally emits `&#4;` (U+0004) as a blank sentinel (`&#4; Not Applicable`, `&#4; Primary`, `&#4; Not Found`). `StripInvalidXmlCharacters` (`:556-570`) removes only decimal refs `&#0;`–`&#31;`, which covers these today, but leaves the words `Not Applicable` / `Not Found`. HSN/unit logic must treat those as empty, not as data.
- **Name resolution:** `FirstValue` (`:852-865`) only scans descendant elements, not attributes. It happens to work because Tally nests `<NAME>` under `LANGUAGENAME.LIST`; do not rely on the `STOCKITEM NAME="..."` attribute.
- **No HSN means no usable mapping:** `TallyStockMasterConfiguration` input requires a 4/6/8-digit HSN and a unit (`serializers.py:495-498`). Fixing the export alone yields 5 stock masters but 0 valid invoice mappings, and readiness keeps `invoice_stock_master_missing` once an item is selected.

**Conclusion:** root cause is a single invalid Tally request (`List of Stock Items`), amplified by a failure detector that does not recognise `<RESPONSE>` errors. HSN absence is a separate Tally data-entry gap.

---

## 5. Finding B — Voucher type metadata is incomplete by construction

Replaying the agent's exact voucher type collection request returned **24** `VOUCHERTYPE` records. Returned fields are only: `GUID`, `NUMBERINGMETHOD`, `PREVENTDUPLICATES`, `WIDTHOFNUMBER`, `LANGUAGENAME.LIST`.

Not returned by Tally at all: `PREFIX`, `SUFFIX`, `STARTINGNUMBER`, `ISINVENTORYVOUCHER`.

Sample (`Sales`):

```xml
<VOUCHERTYPE NAME="Sales" RESERVEDNAME="Sales">
  <GUID>0d8bda67-...-0000002c</GUID>
  <NUMBERINGMETHOD>Default</NUMBERINGMETHOD>
  <PREVENTDUPLICATES>No</PREVENTDUPLICATES>
  <WIDTHOFNUMBER>0</WIDTHOFNUMBER>
  ...
</VOUCHERTYPE>
```

Backend rows for `Sales`, `Purchase`, `Credit Note` are all identical: `numbering_method=Default`, empty prefix/suffix, `starting_number=0`, `width_of_number=0`, `prevent_duplicates=false`, `is_inventory_voucher=false`.

Interpretation:

- `is_inventory_voucher=false` is an **importer artifact**, not a Tally fact. `ParseVoucherTypes` (`:962, :973`) sets it from a field Tally never emits, so it is always `False`.
- `numbering_method=Default` is **faithful** to Tally, but readiness requires the substring `automatic` (`services.py:364-369`). `Default` therefore fails `voucher_numbering_unverified` even with correct import.
- Missing prefix/suffix/starting number means any downstream numbering assumption cannot be validated from imported data.

**Conclusion:** backend "non-inventory / Default numbering" for `Sales` is partly artifact (inventory flag) and partly real (Tally numbering = Default). Readiness cannot go green without either deriving inventory capability from known base voucher types and interpreting `Default` against the company's numbering setting, or an admin changing Tally numbering to Automatic.

---

## 6. Finding C — Connector identity is unrecorded though authorship is provable

- The agent authenticates with the API key (`TallyConnectorApiKey`), not the agent-token flow. `TallyAgentAuthentication` (`authentication.py:8`) and `AgentRegistrationView` (`views.py:143-211`) are effectively unused by this build.
- `AgentIdentifier=fdf9b07a-...` is stored in agent settings but never transmitted on sync, and no matching `TallyAgent` row exists for connection 2. The only `TallyAgent` row (`3b298685-...`) belongs to connection 1 (`xlapparals`, `PENDING`).
- Consequently run 103 has `agent_id=NULL`; all three latest runs are unattributed.
- The agent's `AuthToken` is 4 characters (placeholder-ish); the real credential is the `api_key` row.
- Attribution is still provable from the agent DB: `sync_logs` id 144 and backend run 103 share `sync_id 849a016a-d838-40f6-bf39-98ff8823bf16`.
- `AutoSyncEnabled=false`: there is no timer-driven sync. The 15-second poll (`MainWindow.xaml.cs:53-98`) only claims queued requests, so "no new data" is expected when nobody queues a request. The `agent.log` socket failures ("Queued sync request polling failed") are backend reachability errors, not Tally errors.
- `verified_company_identifier` being empty on a `CONNECTED` connection means client-side Tally verification (`VerifyCompanyAsync`) never reaches the backend record, producing `company_identity_not_verified`.

**Conclusion:** the connector works but is anonymous to the backend. Any audit of "who changed Tally data" currently depends on the local agent DB.

---

## 7. Readiness validation and proposed admin issue codes

Current evaluation of connection 2 (from `accounting_config_readiness`, `services.py:311-449`):

| Code | Severity | Cause | Status |
|---|---|---|---|
| `company_identity_not_verified` | error | `verified_company_identifier` empty | present |
| `voucher_type_not_inventory` | error | importer artifact (§5) | present |
| `voucher_numbering_unverified` | error | Tally returns `Default` | present |
| `sales_ledger_classification_invalid` | error | `Trends` → `Current Assets/Sundry Debtors/Nirar` | present |
| `tax_ledgers_missing` | warning | `tax_ledgers=[]` | present |
| `invoice_stock_master_missing` | error | not emitted (no `invoice_stock_master_id`), but 0 masters/mappings | latent |

Proposed new codes to make the importer failures explicit instead of silently green:

| Code | Severity | Trigger |
|---|---|---|
| `tally_stock_export_unknown_request` | error | Tally answers a master export with `<RESPONSE>`/unknown-report text (detect non-enveloped response) |
| `tally_stock_export_empty` | error | 0 `STOCKITEM` parsed while Tally reports stock items exist |
| `tally_stock_item_hsn_missing` | warning | imported stock item has empty/`Not Found` HSN |
| `voucher_type_inventory_flag_unavailable` | warning | Tally did not return `ISINVENTORYVOUCHER`; flag left unset rather than defaulted false |
| `voucher_numbering_default_not_automatic` | error | imported numbering is `Default`, so invoice numbering cannot be guaranteed |
| `connector_run_unattributed` | warning | completed run has `agent_id=NULL` |
| `stock_master_mapping_required` | error | stock masters exist but no verified `TallyStockMasterConfiguration` |

Admin-facing behavior: show the raw Tally failure text for export-code issues, and distinguish "import failed" (codes above) from "Tally data is genuinely incomplete" (HSN, sales ledger classification, numbering method).

---

## 8. Remediation plan, risks, and exit criteria

Ordered, smallest-change-first. No change is applied in this phase.

1. **Fix the stock export request** (`XmlTallyDataSource.cs`): replace `BuildExportRequest("List of Stock Items")` with the proven collection request (`TYPE=StockItem`; methods `Name,GUID,BASEUNITS,PARENT,GSTHSNCODE`). Reuse `BuildCollectionRequest`; do not add a new abstraction.
2. **Harden failure detection** (`PostXmlAsync`/`ThrowIfTallyFailed`): treat a root `<RESPONSE>` element (or a missing `ENVELOPE`/`HEADER`) as an error. This converts today's silent empty import into a visible failure.
3. **Align the parser** (`ParseStockMasters`): read `GSTHSNCODE`; map Tally sentinels `Not Found`/`Not Applicable` to empty; keep the nested-`NAME` fallback. Add a small parse test using the captured fixture.
4. **Make stock import failures non-silent**: wrap the stock fetch like groups/units (`:104-145`) *and* emit `tally_stock_export_empty` when zero items parse — a guard against future silent regressions.
5. **Voucher metadata**: stop defaulting `is_inventory_voucher` to false when Tally omits the field; derive inventory capability from known base voucher types (or mark unknown). Map `Default` numbering only if the company setting is Automatic; otherwise surface `voucher_numbering_default_not_automatic`.
6. **Identity**: send `AgentIdentifier` on sync start and persist `agent_id` on the run; set `verified_company_identifier` from the agent's verified company. Emit `connector_run_unattributed` until done.
7. **Data prerequisites (outside read-only scope, admin action in Tally):** assign HSN codes (`GSTHSNCODE`) to the 5 stock items; change the Sales voucher type to automatic numbering (or accept the policy change); select a sales ledger under Sales/Income instead of `Trends`; populate tax ledgers if GST applies.
8. **Verification:** re-run the two read-only probes (stock item and voucher type exports) to confirm response fields; then, with explicit approval, run one controlled sync and assert: 5 stock masters, 24 voucher types with honest inventory flags, run attributed to the agent, and readiness recomputed to show only genuine Tally-data issues.

**Risks if unchanged:** invoice creation cannot reference stock; readiness stays NO-GO; audit cannot attribute syncs; and any future Tally export rename will again fail silently.

**Exit criteria for Phase 4B.1:** this document exists and captures reproducible evidence for all four questions. **Overall result remains NO-GO** until items 1–7 are implemented and verified.

---

## Appendix — reproduction commands (read-only)

```bat
curl.exe -s -X POST http://127.0.0.1:9000 -H "Content-Type: text/xml" ^
  --data-binary "@C:\Users\Lenovo\AppData\Local\Temp\opencode\p4b_stockitems_request.xml"
curl.exe -s -X POST http://127.0.0.1:9000 -H "Content-Type: text/xml" ^
  --data-binary "@C:\Users\Lenovo\AppData\Local\Temp\opencode\p4b_vouchertypes_request.xml"
curl.exe -s -X POST http://127.0.0.1:9000 -H "Content-Type: text/xml" ^
  --data-binary "@C:\Users\Lenovo\AppData\Local\Temp\opencode\tally_stockitems2.xml"
curl.exe -s -X POST http://127.0.0.1:9000 -H "Content-Type: text/xml" ^
  --data-binary "@C:\Users\Lenovo\AppData\Local\Temp\opencode\p4b_stockitem_hsn_probe_request.xml"
```

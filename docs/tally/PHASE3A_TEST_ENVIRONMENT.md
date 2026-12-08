# PHASE 3A — TallyPrime Test Environment and Configuration Verification

**Status:** Read-only inspection complete. NO production code, database, Tally data, or environment flag was modified. No invoice was imported.

**Bottom line (updated at end): NO-GO for a controlled live invoice import until the open prerequisites below are resolved.**

---

## Method and safety

- Read-only inspection only: process list, `netstat`, registry query, local agent SQLite read (`agent.db`), source-file reads.
- No Tally voucher creation, no DB writes, no flag changes, no secrets disclosed (committed secrets in `backend/.env` are acknowledged but never printed), no automatic master creation, no IRN assumption (IRN is Tally-side; StockFlow neither sends nor reads it — see Phase 2, section H).
- Two environment facts gate everything that follows:
  1. **TallyPrime is not running** on this machine (no `Tally.exe`/`TallyPrime.exe` process; nothing listening on TCP 9000). Postgres and Redis are not listening either, so the backend database is inaccessible.
  2. The effective configuration sources that *are* inspectable: the connector's local SQLite (`%LOCALAPPDATA%\StockFlowTallyAgent\agent.db`) and the committed `backend/.env` (loaded by Django via `python-decouple` `config()` when CWD is `backend/`).

---

## 1. Connector connectivity status

| Check | Status | Evidence |
|-------|--------|----------|
| Connector config source | VERIFIED | `%LOCALAPPDATA%\StockFlowTallyAgent\agent.db`, table `settings`, row `connection` (JSON `ConnectionSettings`). |
| Tally XML URL | VERIFIED (configured value) | `TallyXmlUrl = "http://localhost:9000"` (agent.db). DSN `TallyODBC64_9000` also present. |
| Tally company name | VERIFIED (configured value) | `CompanyName = "Stock_flow"`; `TallyCompanyIdentifier = "Stock_flow"` (agent.db). |
| Connector identity | VERIFIED (configured value) | `AgentIdentifier = fdf9b07a-3fbc-4a82-839c-890210d0cd8b`; `BackendUrl = https://backendtest.xlapparals.in`; `AutoSyncEnabled = false`. Last tested `2026-11-07T10:12:29Z`; last sync `2026-11-07T10:25:06Z`. |
| API key | NOT DISCLOSED | Stored DPAPI-encrypted in `agent.db` row `api_key`; value not inspected or printed. |
| TallyPrime process running | NOT VERIFIED | `tasklist` found no `Tally.exe` / `TallyPrime.exe`. |
| XML HTTP port 9000 listening | NOT VERIFIED | `netstat -ano` shows no listener on 9000. |
| Read-only XML request succeeds | NOT VERIFIED | Cannot reach `http://localhost:9000`. The connector's read-only company request is `XmlTallyDataSource.BuildCompanyRequest()` (see below); it has not been executed against live Tally. |
| Selected company open | NOT VERIFIED | Tally not reachable. |
| Company name + GUID match configured connection | NOT VERIFIED | Configured identifier `"Stock_flow"` is not a GUID, so `VerifyCompanyAsync` (XmlTallyDataSource.cs:287) would match by **NAME** against `CompanyName` ("Stock_flow"). Actual Tally response unverifiable until Tally runs. |
| Connector authenticated to correct StockFlow tenant | PARTIALLY VERIFIED | Agent is configured with `BackendUrl` + `AgentIdentifier` and shows recent test/sync timestamps. Backend-side confirmation (agent token, tenant mapping) requires the Postgres DB, which is not running — NOT VERIFIED effectively. |

**Read-only company request that would be sent to Tally** (`XmlTallyDataSource.BuildCompanyRequest()`, lines 362–391): exports `Company` with native methods `Name, GUID, Address, Phone, Email, GSTIN`. `VerifyCompanyAsync` then matches returned `<COMPANY>` by GUID (if the expected identifier parses as a GUID) or by `NAME` (case-insensitive, exact), throwing `CompanyMismatchException` on mismatch and `CompanyNotFoundException` when no `<COMPANY>` nodes are returned.

---

## 2. Test company identity

| Item | Status | Detail |
|------|--------|--------|
| Configured company name | VERIFIED (config only) | `CompanyName = TallyCompanyIdentifier = "Stock_flow"` (agent.db). |
| Is "Stock_flow" a dedicated test company (not production)? | NOT VERIFIED | Cannot be determined without Tally access and without the backend `TallyCompanyConnection.is_test_company` flag (Postgres not running). **Must be confirmed before any import.** |
| Company GUID | NOT VERIFIED | Would come from Tally `<COMPANY><GUID>`; not yet observed. |
| Company GSTIN | NOT VERIFIED | Read-only company export includes GSTIN; unobserved. |
| Company state / state code | NOT VERIFIED | Needed for intra-state vs inter-state tax ledger selection (`applicable_tax_ledgers`, invoicing.py:52). |
| Financial year | NOT VERIFIED | Not exposed by the surveyed XML APIs; confirm in Tally (F2/F3 company features). |
| Sales voucher type | NOT VERIFIED | Must exist in Tally, be marked inventory, and use automatic numbering (backend readiness gate, services.py:357–369). |
| Automatic voucher numbering | NOT VERIFIED | Voucher type `numbering_method` must contain "automatic" or approval is blocked (`voucher_numbering_unverified`). |
| Kids Shirt / generic stock item | NOT VERIFIED | Must exist in Tally with HSN + unit (the shared default item). |
| Unit of measurement | NOT VERIFIED | Must match the stock item/unit configured in StockFlow. |
| HSN and GST classification | NOT VERIFIED | Stock item HSN (e.g. 62052000) and GST classification must be present. |
| Customer ledger | NOT VERIFIED | Party ledger referenced by the invoice must exist in Tally. |
| Sales ledger | NOT VERIFIED | Must exist under a Sales/income group (readiness gate). |
| IGST / CGST / SGST ledgers | NOT VERIFIED | Tax ledgers must be imported with positive rates; selection depends on supplier vs customer state codes. |

---

## 3. Master data readiness

Backend-side readiness is enforced by `accounting_config_readiness` (services.py:311) and the test-import gate (`AdminInvoiceTestImportView`, views.py:2022). All are **NOT VERIFIED effectively** because the backend Postgres DB is not running; the code requirements are:

| Requirement | Code location | Status |
|-------------|---------------|--------|
| Tally company identity verified | `verified_company_identifier` in {external_id, name} | services.py:326–337 | NOT VERIFIED (DB) |
| Voucher type imported + inventory + automatic numbering | services.py:349–369 | NOT VERIFIED (DB + Tally) |
| Sales ledger imported + under Sales group | services.py:374–399 | NOT VERIFIED (DB + Tally) |
| Voucher mode INVENTORY + default unit | services.py:405–406 | NOT VERIFIED (DB) |
| Supplier GST state code valid | services.py:408–411 | NOT VERIFIED (DB) |
| Tax ledgers imported, named, positive rates | services.py:413–444 | NOT VERIFIED (DB + Tally) |
| Test-import gate: `is_test_company=True`, `verified_company_identifier` set, `test_connector_identifier` set, `accounting_config` complete, every invoice line `stock_mapping_status == "VERIFIED"` | views.py:2038–2069 | NOT VERIFIED (DB) |

---

## 4. Default stock-item configuration

**NOT VERIFIED.** Requires backend DB access (`TallyCompanyConnection.accounting_config["invoice_stock_master_id"]` → `TallyStockMaster`) plus Tally-side confirmation.

| Item | Status | Requirement |
|------|--------|-------------|
| `invoice_stock_master_id` configured | NOT VERIFIED | `accounting_config` JSON key; checked at services.py:402–404 (must reference a stock master with non-empty HSN + unit, else `invoice_stock_master_missing`). |
| Stock item name | NOT VERIFIED | `TallyStockMaster.name` (shared generic item, e.g. "Finished Shirts"). |
| External identity | NOT VERIFIED | `TallyStockMaster.external_id`; becomes `verified_tally_stock_identity` on invoice lines via `resolve_invoice_stock_mappings` (services.py:881–889). |
| Unit | NOT VERIFIED | `TallyStockMaster.unit`; XML builder requires non-empty unit per line (TallySalesVoucherXmlBuilder.cs:21–22, 29). |
| HSN | NOT VERIFIED | `TallyStockMaster.hsn`; builder requires non-empty HSN per line (line 29). |
| Verified mapping status | NOT VERIFIED | `TallyStockMasterConfiguration.mapping_status == "VERIFIED"`; test-import requires it on every line (views.py:2062–2066). |
| No per-product mappings | PLANNED | Per objective: do not introduce per-product mappings; continue using the single shared default stock item. |

If `invoice_stock_master_id` is unset, `resolve_invoice_stock_mappings` falls back to item → category → default `TallyStockMasterConfiguration` rows, and any line without a verified mapping is `MAPPING_REQUIRED`, which blocks both approval and XML build ("No stock item is mapped…", builder line 87–88).

---

## 5. Inventory risks

**NOT VERIFIED.** Requires read-only access to Tally which is unavailable in this environment.

| Risk | Detail |
|------|--------|
| Stock balance of generic Kids Shirt item | Would be read via Tally stock-item export (`BuildExportRequest("List of Stock Items", company)`); not executed. The example invoice moves **114 pcs outward** (18 + 44 + 52) from the shared stock item. |
| Negative stock | Tally company F11 feature ("Allow negative stock") is not readable through the surveyed XML APIs. If disallowed and the item has insufficient balance, Tally returns `EXCEPTIONS`/`ERRORS` > 0 and `ImportVoucherAsync` throws → job `NEEDS_REVIEW` (never silently `SYNCED`). |
| Stock receipts | StockFlow creates **no** stock receipts or opening balances; the item must already carry sufficient stock in Tally, or negative stock must be allowed. |
| Godown/batch | Invoice XML carries no `GODOWNNAME`/`BATCH`; Tally defaults apply. |

---

## 6. Outbound write-gate status

**VERIFIED from `backend/.env`** (loaded by `python-decouple` `config()` when CWD is `backend/`):

| Setting | Value in `backend/.env` | Default (`.env.example` / settings.py) |
|---------|------------------------|----------------------------------------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | **True** | False |
| `TALLY_INVOICE_WRITES_ENABLED` | **True** | False |
| `TALLY_LEDGER_WRITES_ENABLED` | **True** | False |
| `TALLY_TEST_IMPORT_ENABLED` | **True** | False |

Finding: all four write-authorization flags are **enabled** in this environment, i.e. production-style writes are **not disabled** here. Per the safety requirements I did not change any flag; this is reported as a configuration drift vs `.env.example` (which states "all default False for safety") and as a factor in the GO/NO-GO recommendation. Shell-level env overrides were not inspected (no server running).

**Test vs production identity separation** — design VERIFIED, effective values NOT VERIFIED (DB inaccessible):

| Mechanism | Location |
|-----------|----------|
| `TallyCompanyConnection.is_test_company` | models.py:43 |
| `verified_company_identifier` / `test_connector_identifier` | models.py:44–45 |
| Company mismatch → job `FAILED` before any write | `TallyInvoiceSyncService.ProcessNextAsync`, TallyInvoiceSyncService.cs:64–70 |
| `TEST_IMPORT` jobs require `TestImportEnabled && test_company.is_test_company` and `verified_identifier` non-empty | `ClaimInvoiceJobAsync`, TallyBackendClient.cs:183–188; `AdminInvoiceTestImportView`, views.py:2038–2053 |
| `SYNCED` report requires write gate (incl. `is_test_company` for test imports) | `ConnectorInvoiceJobReportView`, views.py:611–619 |
| `reconciliation_only` jobs routed only to connectors advertising `supports_invoice_reconciliation` | `ConnectorInvoiceJobView`, views.py:552; claim response `ReconciliationOnly`, TallyBackendClient.cs:180 |

---

## 7. Missing prerequisites (checklist)

1. TallyPrime installed and running locally with XML server on port 9000.
2. Tally company "Stock_flow" open and verified; name/GUID match agent config (`CompanyName = TallyCompanyIdentifier = "Stock_flow"`).
3. Confirm "Stock_flow" is a **dedicated test company**, not the production accounting company.
4. Backend `TallyCompanyConnection` row for "Stock_flow": `is_enabled=True`, `is_test_company=True`, `verified_company_identifier` set to `external_id` or `name`, `test_connector_identifier` set (connector allowlisted).
5. Backend `accounting_config`: `voucher_mode=INVENTORY`, `voucher_type`, `sales_ledger`, `unit`, `supplier_state_code`, tax ledgers incl. IGST 5% ("Output IGST").
6. `invoice_stock_master_id` pointing to an existing Tally stock item with HSN + unit; `TallyStockMasterConfiguration.mapping_status == "VERIFIED"`.
7. Tally masters: sales voucher type (inventory, automatic numbering), sales ledger under Sales group, customer ledger, IGST/CGST/SGST ledgers.
8. Sufficient opening stock of the shared item, or negative stock allowed in Tally.
9. Decision on `TALLY_*_WRITES_ENABLED` flags (currently all True in `.env`): intentional for test-company testing, or restrict to test-only paths.
10. Explicit sign-offs listed in section 9.

---

## 8. First live test procedure (proposed, not executed)

**Invoice:** 18 pcs × ₹350 + 44 pcs × ₹360 + 52 pcs × ₹370; taxable ₹41,380; IGST 5% = ₹2,069; total ₹43,449 (all figures verified against the production grouping code and XML builder in Phase 2).

**Prerequisites:** all items in section 7 satisfied; invoice `APPROVED` in StockFlow with verified stock mapping on every line.

**Procedure:**
1. Operator starts TallyPrime, opens company "Stock_flow", leaves XML server on port 9000.
2. (Read-only) Confirm `http://localhost:9000` answers `BuildCompanyRequest()` and returns `<COMPANY NAME="Stock_flow" ...>` (name/GUID match).
3. Admin confirms test company identity and `verified_company_identifier`, `test_connector_identifier` on the backend connection row.
4. Admin posts to `AdminInvoiceTestImportView` with `{"confirmation": true, "connection": <test connection id>}` for the approved invoice → enqueues `TallyInvoiceSyncJob` with `job_type="TEST_IMPORT"`, idempotency key `test-import:{invoice.id}`.
5. Connector claims the job (`supports_invoice_reconciliation=true`), builds XML (`TallySalesVoucherXmlBuilder`), validates against Tally read-before-write (`FindVerifiedInvoiceAsync` by `REFERENCE = stockflow-invoice-{id}`).
6. Connector imports via `ImportVoucherAsync`; requires Tally response `CREATED >= 1`, `EXCEPTIONS = 0`, `ERRORS = 0`; reads voucher back (`LASTVCHID` / `VOUCHERNUMBER`).
7. Connector reports `SYNCED` with `tally_voucher_identifier`, `tally_voucher_number` (must be non-empty), `tally_voucher_date`, `reconciliation_status="VERIFIED"`.
8. Backend stores job status `SYNCED`, `tally_voucher_number`, `verified_at`; invoice detail shows `tally_mapping.tally_voucher_number`.

**Expected Tally accounting entries** (from Phase 2-generated XML):
- Party ledger (customer): −₹43,449, bill allocation `New Ref` = StockFlow invoice number.
- Output IGST ledger: +₹2,069.
- Sales A/c allocations per line: ₹6,300 / ₹15,840 / ₹19,240 (3 inventory lines all on the shared stock item "Finished Shirts", HSN 62052000, unit pcs).
- No `<VOUCHERNUMBER>` in the XML → Tally auto-assigns the voucher number (readiness gate requires automatic numbering).

**Expected stock movement:** −114 pcs of the shared stock item in Tally; acceptance depends on current balance + negative-stock setting (section 5).

**Expected readback values:** voucher identifier (`MASTERID`/`GUID`), Tally-assigned voucher number (non-empty, else `NEEDS_REVIEW`), voucher date; every stock line must match item/quantity/rate/amount; sales allocation per line must match `Sales A/c`; tax allocations must match IGST 5% = ₹2,069.

**Expected StockFlow statuses:** `QUEUED` → `CLAIMED` → `SYNCED` on success; any mismatch → `NEEDS_REVIEW` with `error_code`/`error_message`, no voucher number stored until verified.

**Recovery if result uncertain:**
- Re-claim → `FindVerifiedInvoiceAsync` by `REFERENCE` finds an already-imported voucher → read-back → report `SYNCED` (no duplicate voucher).
- Duplicate references → `InvalidOperationException` → admin reconciliation required (`AdminInvoiceReconcileView`).
- `FAILED` + `VALIDATION_FAILED` → admin retry via `AdminInvoiceSyncRetryView`; `NEEDS_REVIEW` → reconcile-only first; unknown Tally outcome must never be retried as a write.

---

## 9. Explicit approval requirements

Before any controlled test-company import, the following must be confirmed in writing:

1. **Test-company confirmation:** "Stock_flow" is a dedicated Tally test company, not the production accounting company (verified via Tally UI + backend `is_test_company=True`).
2. **Identity match:** Tally company name/GUID matches `CompanyName`/`TallyCompanyIdentifier = "Stock_flow"`; `verified_company_identifier` set and consistent.
3. **Connector allowlist:** `test_connector_identifier` set for the test connection; connector agent registered against the correct backend tenant.
4. **Master data:** sales voucher type (inventory, automatic numbering), sales ledger, customer ledger, IGST/CGST/SGST ledgers, shared stock item with HSN + unit, `invoice_stock_master_id` + `mapping_status = VERIFIED` all present.
5. **Inventory:** sufficient stock of the shared item OR negative stock explicitly allowed and accepted as a test consequence.
6. **Write-gate decision:** acknowledge `TALLY_OUTBOUND_WRITES_ENABLED = TALLY_INVOICE_WRITES_ENABLED = TALLY_TEST_IMPORT_ENABLED = True` in this environment and that this is intentional for the test-company test.
7. **IRN expectation acknowledged:** StockFlow does not generate or read IRN; any IRN is produced solely by TallyPrime if e-invoicing is enabled there, and is not part of this test's acceptance criteria.

---

## GO / NO-GO recommendation

**NO-GO.**

A controlled test-company invoice import must not proceed in the current state because:
- TallyPrime is not running and port 9000 is not listening, so connectivity, company identity, and master data cannot be verified (sections 1–2).
- The backend database is not running, so `is_test_company`, `verified_company_identifier`, `test_connector_identifier`, `invoice_stock_master_id`, and accounting config cannot be confirmed (sections 3–4).
- All four `TALLY_*_WRITES_ENABLED` flags are `True` in the committed `.env`, while `.env.example` intends them `False`; write authorization is effectively on without a confirmed test-company boundary (section 6).
- Stock balance and negative-stock behavior are unverifiable, so import acceptance is unknown (section 5).

**Conditions to reach GO:**
1. TallyPrime running with company "Stock_flow" open; read-only company request returns name match.
2. "Stock_flow" confirmed as a dedicated test company (not production).
3. Backend connection row: `is_enabled`, `is_test_company`, `verified_company_identifier`, `test_connector_identifier` all set and correct.
4. All masters in section 7 items 4–7 present; `invoice_stock_master_id` + VERIFIED mapping.
5. Sufficient stock or negative stock allowed; risk accepted.
6. Explicit sign-offs per section 9 obtained.
7. (Recommended) Align `TALLY_*_WRITES_ENABLED` flags with the test boundary before running.

Once these are satisfied, proceed with the procedure in section 8 against the test company only — no production writes, no IRN assumption, read-back verification before declaring `SYNCED`.

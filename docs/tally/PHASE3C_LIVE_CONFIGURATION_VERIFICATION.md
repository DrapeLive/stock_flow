# PHASE 3C — Live Read-Only Configuration Verification

**Status:** Live read-only inspection complete against running TallyPrime and Docker backend. NO Tally masters/vouchers created, NO invoices approved/dispatched, NO config changed, NO secrets disclosed.

---

## 1. Environment Verification

| Component | Status | Detail |
|-----------|--------|--------|
| TallyPrime process | VERIFIED | `tally.exe` PID 32328 running (Console) |
| Tally XML HTTP server | VERIFIED | `http://127.0.0.1:9000` responding with STATUS=1 |
| Read-only company request | VERIFIED | `$$CurrentCompany` export returned `Stock_flow` |
| Docker backend (web) | VERIFIED (container) | `backend-web-1` Up, `127.0.0.1:8000->8000/tcp` |
| Docker Postgres | VERIFIED (healthy) | `backend-db-1` healthy, port 5432 |
| Docker Redis | VERIFIED (healthy) | `backend-redis-1` healthy, port 6379 |
| Backend API reachable | PARTIALLY | Public URL `https://backendtest.xlapparals.in/api/tally/connections/` returns HTTP 401 (auth required) — backend is up. Local `curl http://127.0.0.1:8000/...` returned no body; could not complete authenticated backend queries without credentials. |
| Connector (StockFlowTallyAgent.Desktop) | VERIFIED (process) | Running (PID 35824) |

**Environment note:** Public test backend `https://backendtest.xlapparals.in` is reachable and returns structured DRF responses (authentication required), consistent with a test/staging deployment. Cannot confirm "production vs shared" without backend access.

---

## 2. Company Identity

| Item | TallyPrime value (live XML) | Backend TallyCompanyConnection | Match? |
|------|----------------------------|-------------------------------|--------|
| Company name | `Stock_flow` | NOT VERIFIED (backend not authenticated) | — |
| Company GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | NOT VERIFIED | — |
| Company email | `saadsha201@gmail.com` | — | — |
| Company GSTIN | Not returned (empty in company export) | NOT VERIFIED | — |
| Test-company designation | User-confirmed: dedicated test company | NOT VERIFIED (DB not queried) | — |
| Connector `CompanyName` / `TallyCompanyIdentifier` | `Stock_flow` (agent.db, Phase 3A/B) | NOT VERIFIED | — |

**Company identity VERIFIED at Tally level:** TallyPrime returns `<COMPANY NAME="Stock_flow"><GUID>0d8bda67-9326-4c3a-8ce4-8c60862bbd4a</GUID></COMPANY>`. This matches the connector's configured `CompanyName = TallyCompanyIdentifier = "Stock_flow"` (agent.db).

**Not VERIFIED against backend:** `verified_company_identifier`, `is_test_company`, `test_connector_identifier`, and company/account ownership cannot be confirmed without authenticated backend access.

---

## 3. Existing Tally Masters

### 3.1 Stock Items (VERIFIED from live XML)

| Name | GUID | Unit | Opening Balance | Closing Balance | HSN |
|------|------|------|-----------------|-----------------|-----|
| `Juniour Shirt` | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` | pcs | 1000 pcs | 1000 pcs | **(none)** |
| `001` | `...-000000e2` | no. | (empty) | **-30.00 no.** | (none) |
| `002` | `...-000000e3` | Not Applicable | — | — | (none) |
| `003` | `...-000000e4` | Not Applicable | — | — | (none) |
| `004` | `...-000000e5` | Not Applicable | — | — | (none) |

- **Kids Shirt stock item:** `Juniour Shirt` exists with 1000 pcs opening and closing balance. Unit `pcs`. **No HSN code** — `GSTHSNNAME` was requested but not returned for any stock item.
- Item `001` shows a negative closing balance (-30.00), indicating Tally allows negative stock postings in this company (or at least does not prevent them).
- No stock item named exactly "Kids Shirt" — `Juniour Shirt` is the closest match.

### 3.2 Units (VERIFIED)

| Name | GUID | Mailing Name |
|------|------|--------------|
| `no.` | `...-000000eb` | Nos |
| `pcs` | `...-000000f6` | (none) |

Unit `pcs` exists.

### 3.3 Ledgers (VERIFIED — partial list, all ledgers returned)

**Sales Accounts group ledgers:**
- `Hello` — Parent: Sales Accounts
- `Local Sale` — Parent: Sales Accounts, closing 9900.00
- `Testtt` — Parent: Sales Accounts

**Customer-related (Sundry Debtors):**
- `Shalu` — Parent: Sundry Debtors
- `Tesst` — Parent: Sundry Debtors, closing -10000.00

**Supplier-related (Sundry Creditors):**
- `Saad` — Parent: Sundry Creditors

**Other:**
- `Cash` (Cash-in-Hand), `Family Weddings` (GSTIN `ABCDE1234F`, Kerala), `Trends` (GSTIN `32AAAFX2362C1ZP`, Kerala), `Profit & Loss A/c`, `Demo` x9, `Pant`, `Poda`, `Podaaa`, `Pooo`, `Psnt1`, `Tallys`, `Test`, `Test1`, `Test3`, `Testtt1`, `Muflih`, `Dd8`

**GST ledgers:** **NONE found.** No CGST, SGST, or IGST ledgers exist in this Tally company.

**Missing ledgers:** No clearly identifiable dedicated customer ledger, no dedicated sales ledger (multiple candidates under Sales Accounts), no GST tax ledgers.

---

## 4. GST Configuration

| Item | Status | Detail |
|------|--------|--------|
| Company GSTIN | MISSING | Not returned in company export |
| Company state | NOT VERIFIED | Not returned; `Trends` and `Family Weddings` ledgers show state `Kerala` |
| CGST ledger | MISSING | Not present in Tally ledger export |
| SGST ledger | MISSING | Not present in Tally ledger export |
| IGST ledger | MISSING | Not present in Tally ledger export |
| GST classification masters | CMPINFO: GSTCLASSIFICATION=0 | No GST classification masters in company |
| E-invoicing configuration | NOT VERIFIED | Not accessible via surveyed XML APIs; StockFlow does not send/read IRN (Phase 2 finding) |

**GST readiness:** Not ready for GST invoicing. No GST ledgers configured; company GSTIN not present. The `applicable_tax_ledgers` function (invoicing.py:52) selects ledgers by name kind (CGST/SGST/IGST/UTGST) — with no such ledgers, tax allocation would be empty, blocking the readiness gate which requires tax ledgers (warning if missing, error if rates invalid).

---

## 5. Sales Voucher Configuration

| Item | Tally value | Required by StockFlow | Status |
|------|-------------|----------------------|--------|
| Voucher type name | `Sales` | Must match `accounting_config.voucher_type` | Present |
| GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-0000002c` | — | Present |
| Numbering method | `Default` | Must contain "automatic" (readiness gate, services.py:364) | **MISMATCH** |
| Is inventory voucher | Not returned via NATIVEMETHOD | Must be true (readiness gate, services.py:358) | NOT VERIFIED |
| All voucher types numbering method | All 23 are `Default` | — | — |

**Critical:** The `Sales` voucher type uses NumberingMethod `"Default"`, not `"Automatic"`. The backend readiness gate (`accounting_config_readiness`, services.py:364–369) adds `voucher_numbering_unverified` error if `numbering_method` does not contain "automatic". This will **block invoice approval**.

---

## 6. Default Stock Item Mapping

| Item | Tally value | Status |
|------|-------------|--------|
| Candidate stock item | `Juniour Shirt` (1000 pcs, unit `pcs`) | VERIFIED in Tally |
| HSN on stock item | **(none)** | MISSING — XML builder requires HSN per line |
| Unit on stock item | `pcs` | VERIFIED |
| `invoice_stock_master_id` in backend accounting_config | NOT VERIFIED | Cannot query backend DB |
| `TallyStockMasterConfiguration.mapping_status` | NOT VERIFIED | Cannot query backend DB |
| Thousands of StockFlow variants → one Tally item | Architecturally supported | `resolve_invoice_stock_mappings` (services.py:836) overrides all lines with shared master when `invoice_stock_master_id` is set |

**Default stock item mapping:** Tally has `Juniour Shirt` with unit `pcs` but **no HSN**. Backend-side mapping (`invoice_stock_master_id`, verified configuration) cannot be verified without authenticated backend access. The code supports one shared item for all variants (rate-wise lines preserved via `group_invoice_items`).

---

## 7. Backend Connection and Job State

| Item | Status | Detail |
|------|--------|--------|
| Backend URL | `https://backendtest.xlapparals.in` | VERIFIED (agent.db + public URL reachable) |
| Backend API authenticated | NOT VERIFIED | `/api/tally/connections/` returns 401; no credentials available for read-only inspection |
| `TallyCompanyConnection` row | NOT VERIFIED | `is_enabled`, `is_test_company`, `verified_company_identifier`, `test_connector_identifier` unknown |
| `accounting_config` JSON | NOT VERIFIED | `voucher_type`, `sales_ledger`, `voucher_mode`, `unit`, `invoice_stock_master_id`, `tax_ledgers` unknown |
| `TallyInvoiceSyncJob` state | NOT VERIFIED | Existing jobs, statuses, reconciliation flags unknown |
| Connector `AgentIdentifier` | VERIFIED (agent.db) | `fdf9b07a-3fbc-4a82-839c-890210d0cd8b` |
| Connector last tested/synced | VERIFIED (agent.db) | 2026-11-07T10:12Z / 10:25Z |

**Backend state:** Cannot be verified without authentication. All backend-specific fields are NOT VERIFIED.

---

## 8. Invoice Import Readiness

| Readiness criterion | Code source | Tally state | Status |
|---------------------|-------------|-------------|--------|
| Stable external reference | `ExternalReference = stockflow-invoice-{id}` (builder) | N/A (generated by StockFlow) | VERIFIED (design) |
| Duplicate prevention | `FindVerifiedInvoiceAsync` matches by `REFERENCE` (XmlTallyDataSource.cs:184) | N/A | VERIFIED (design) |
| Tally-generated numbering | No `<VOUCHERNUMBER>` in XML (builder) | Voucher type numbering = "Default" | **MISMATCH** — readiness gate requires "automatic" |
| Sales ledger allocation | `ACCOUNTINGALLOCATIONS.LIST` → `Sales A/c` (builder) | `Hello`/`Local Sale`/`Testtt` under Sales Accounts | NOT VERIFIED (no configured sales ledger) |
| Customer ledger allocation | `PARTYLEDGERNAME` = customer ledger (builder) | `Shalu`/`Tesst` under Sundry Debtors | NOT VERIFIED (no dedicated customer ledger) |
| GST calculation | `applicable_tax_ledgers` (invoicing.py:52) | No CGST/SGST/IGST ledgers | MISSING |
| Inventory impact | `ALLINVENTORYENTRIES.LIST` outward (builder) | `Juniour Shirt` has 1000 pcs | Stock sufficient for 114 pcs test |
| Post-import readback | `FindVerifiedInvoiceAsync` validates all fields (XmlTallyDataSource.cs:177) | N/A | VERIFIED (design) |
| Failure handling | `ImportVoucherAsync` throws on CREATED<1 or EXCEPTIONS/ERRORS>0 | N/A | VERIFIED (design) |
| Negative stock | Item `001` shows -30.00 closing balance | Negative stock possible | Stock sufficient for test |

**Overall import readiness:** NOT READY. Blockers:
1. Sales voucher numbering method = "Default" (blocks approval)
2. No HSN on `Juniour Shirt` stock item (blocks XML build)
3. No CGST/SGST/IGST ledgers (blocks tax allocation / readiness)
4. Backend config unverified (cannot confirm `invoice_stock_master_id`, verified mapping, sales ledger, customer ledger)

---

## 9. Missing Configuration

| # | Missing item | Severity | Where |
|---|-------------|----------|-------|
| 1 | Sales voucher type numbering method must be "Automatic" (currently "Default") | BLOCKING | Tally voucher type `Sales` |
| 2 | HSN code on stock item `Juniour Shirt` | BLOCKING | Tally stock master |
| 3 | CGST ledger | BLOCKING | Tally ledger |
| 4 | SGST ledger | BLOCKING | Tally ledger |
| 5 | IGST ledger | BLOCKING | Tally ledger |
| 6 | Dedicated customer ledger | BLOCKING | Tally ledger (Sundry Debtors has `Shalu`/`Tesst` but none identified as customer) |
| 7 | Dedicated sales ledger | BLOCKING | Tally ledger (multiple under Sales Accounts, none identified) |
| 8 | Company GSTIN | MISSING | Tally company |
| 9 | Backend `accounting_config` (voucher_type, sales_ledger, unit, tax_ledgers, invoice_stock_master_id) | NOT VERIFIED | Django DB (cannot authenticate) |
| 10 | Backend `verified_company_identifier`, `is_test_company`, `test_connector_identifier` | NOT VERIFIED | Django DB (cannot authenticate) |

---

## 10. GO / NO-GO Recommendation

**NO-GO.**

### Evidence

| Criterion | Finding |
|-----------|---------|
| TallyPrime running & reachable | VERIFIED — port 9000, company `Stock_flow` accessible |
| Company identity matches connector config | VERIFIED — name `Stock_flow`, GUID `0d8bda67-...` |
| Test-company designation | User-confirmed (dedicated test company) |
| Stock item `Juniour Shirt` exists with 1000 pcs | VERIFIED — sufficient stock for test invoice (114 pcs) |
| Unit `pcs` exists | VERIFIED |
| **Sales voucher numbering = "Automatic"** | **MISMATCH** — is "Default"; blocks readiness gate |
| **HSN on stock item** | **MISSING** — no HSN on `Juniour Shirt` |
| **CGST/SGST/IGST ledgers** | **MISSING** — none exist |
| **Customer + sales ledger** | **NOT VERIFIED** — no dedicated ledgers identified |
| **Backend accounting_config** | **NOT VERIFIED** — cannot authenticate to backend |
| Write flags (all True in `.env`) | Previously confirmed True — drift vs `.env.example` defaults (False) |

### Conditions to reach GO

1. **Tally:** Change `Sales` voucher type numbering method to "Automatic" (or confirm an automatic-numbered sales voucher type exists and is configured in backend `accounting_config.voucher_type`).
2. **Tally:** Add HSN code (e.g. `62052000`) to stock item `Juniour Shirt`.
3. **Tally:** Create CGST, SGST, and IGST tax ledgers (or at minimum IGST if inter-state).
4. **Tally:** Identify/create a dedicated customer ledger and a dedicated sales ledger under Sales Accounts.
5. **Backend:** With authenticated access, verify `TallyCompanyConnection`: `is_enabled=True`, `is_test_company=True`, `verified_company_identifier` in {external_id, name}, `test_connector_identifier` set; `accounting_config` complete with `voucher_mode=INVENTORY`, `voucher_type`, `sales_ledger`, `unit=pcs`, `invoice_stock_master_id`, verified `TallyStockMasterConfiguration`.
6. **Backend:** Confirm `TALLY_*_WRITES_ENABLED` flags are intentional for this test environment (currently all True).
7. **Operator sign-off** on items 1–6 above.

### Do not proceed to invoice creation until all conditions are met.

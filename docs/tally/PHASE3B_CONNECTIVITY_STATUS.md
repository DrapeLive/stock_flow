# PHASE 3B — StockFlow–Tally Test Connectivity Status

**Status:** Read-only inspection complete. NO services were started, NO Tally configuration changed, NO database records modified, NO credentials rotated, NO invoices imported.

**Bottom line: NO-GO.** Required services (TallyPrime, backend database, backend web) are not operational in this environment. Operator action is required before any further verification can proceed.

---

## 1. Actual backend environment identity

| Item | Value | Status |
|------|-------|--------|
| Connector target backend URL | `https://backendtest.xlapparals.in` | VERIFIED (agent.db, row `connection`, field `BackendUrl`) |
| Environment nature (test vs production) | NOT VERIFIED | Domain name `backendtest` suggests a test/staging deployment, but this is **naming evidence only**. The URL was not reached (no network services running). Cannot confirm whether it is a dedicated test backend, a production backend, or a shared deployment. |
| Local docker-compose services | `db` (postgres:16), `redis` (7), `celery`, `celery-beat`, `web` (port 8000) | NOT RUNNING | `backend/docker-compose.yml` defines the stack; `netstat` shows nothing listening on 5432, 6379, or 8000. |
| Backend CWD `.env` `ALLOWED_HOSTS` | `backendtest.xlapparals.in,localhost,127.0.0.1` | VERIFIED (file read) |

Conclusion: the connector is configured against `backendtest.xlapparals.in`, but **the environment identity cannot be verified without network access**, and no local backend services are running.

---

## 2. Effective write flags

| Setting | `backend/.env` value | `settings.py` default | `.env.example` value | Runtime status |
|---------|---------------------|----------------------|---------------------|----------------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | **True** | False | False | NOT VERIFIED (no server running) |
| `TALLY_INVOICE_WRITES_ENABLED` | **True** | False | False | NOT VERIFIED |
| `TALLY_LEDGER_WRITES_ENABLED` | **True** | False | False | NOT VERIFIED |
| `TALLY_TEST_IMPORT_ENABLED` | **True** | False | False | NOT VERIFIED |

**Finding:** All four Tally write-authorization flags are set to **True** in the committed `backend/.env`, while both `settings.py` defaults and `.env.example` intend them **False**. Because no backend server is running, the *effective runtime* value cannot be confirmed — only the file value. This is a configuration drift that must be resolved and re-confirmed before any test import.

No secrets were printed. (The `backend/.env` also contains committed SMTP credentials and VAPID keys; these were not disclosed and are out of scope for this report.)

---

## 3. TallyPrime connectivity

| Check | Result | Status |
|-------|--------|--------|
| `Tally.exe` / `TallyPrime.exe` process | Not found (`tasklist`) | NOT VERIFIED — TallyPrime is not running |
| TCP port 9000 listener | Not found (`netstat -ano | findstr :9000`) | NOT VERIFIED |
| Configured XML URL | `http://localhost:9000` | VERIFIED (agent.db, `TallyXmlUrl`) |
| Configured DSN | `TallyODBC64_9000` | VERIFIED (agent.db, `Dsn`) |
| Read-only company identity request | Not executed | BLOCKED — TallyPrime not reachable |

**Operator action required:** Start TallyPrime manually, open the intended company, and ensure its XML HTTP server is listening on port 9000. Do **not** change Tally configuration automatically. Once available, execute the read-only company request (`XmlTallyDataSource.BuildCompanyRequest()` — exports `Company` with `Name, GUID, Address, Phone, Email, GSTIN`) and verify name/GUID against the configured `"Stock_flow"`.

---

## 4. Company identity verification

| Item | Configured value (agent.db) | Verified against Tally? | Verified against backend? |
|------|-----------------------------|-------------------------|---------------------------|
| Company name | `Stock_flow` | NOT VERIFIED (Tally not running) | NOT VERIFIED (Postgres not running) |
| Company GUID | — (identifier `"Stock_flow"` is not a GUID; `VerifyCompanyAsync` would match by NAME) | NOT VERIFIED | NOT VERIFIED |
| Is "Stock_flow" a dedicated test company? | — | NOT VERIFIED | NOT VERIFIED |
| `is_test_company` flag | — | N/A | NOT VERIFIED (DB inaccessible) |
| `verified_company_identifier` | — | N/A | NOT VERIFIED (DB inaccessible) |
| `test_connector_identifier` | — | N/A | NOT VERIFIED (DB inaccessible) |

**Finding:** The connector is configured with `CompanyName = TallyCompanyIdentifier = "Stock_flow"`, but neither Tally nor the backend database is accessible, so company identity and test-company status cannot be verified. Name alone is **not** proof of test-company status.

---

## 5. Connector authentication

| Item | Value | Status |
|------|-------|--------|
| `AgentIdentifier` | `fdf9b07a-3fbc-4a82-839c-890210d0cd8b` | VERIFIED (agent.db) |
| `BackendUrl` | `https://backendtest.xlapparals.in` | VERIFIED (agent.db) |
| `ApiKey` / `AuthToken` | DPAPI-encrypted in `agent.db` row `api_key` | NOT DISCLOSED / NOT VERIFIED (backend unreachable) |
| Last tested at | `2026-11-07T10:12:29Z` | VERIFIED (stored timestamp) |
| Last sync at | `2026-11-07T10:25:06Z` | VERIFIED (stored timestamp) |
| `AutoSyncEnabled` | false | VERIFIED (agent.db) |
| Company scoping / test connector allowlist | Cannot be confirmed | NOT VERIFIED (requires backend `TallyCompanyConnection` row + agent token validation against the running backend) |

**Finding:** The connector has a stored agent identifier and shows recent test/sync timestamps, but cannot authenticate to the intended backend tenant in this session because the backend is not running. Credentials were not rotated or modified.

---

## 6. Master data readiness

| Master | Required for | Verifiable now? | Status |
|--------|-------------|-----------------|--------|
| Sales voucher type (inventory + automatic numbering) | Approval gate (`services.py:349-369`) | No | NOT VERIFIED |
| Generic Kids Shirt stock item (name + HSN + unit) | Invoice lines (`resolve_invoice_stock_mappings`, `services.py:836`) | No | NOT VERIFIED |
| Customer ledger | Party ledger in XML | No | NOT VERIFIED |
| Sales ledger (under Sales group) | Accounting allocation | No | NOT VERIFIED |
| IGST / CGST / SGST ledgers | Tax allocations (`applicable_tax_ledgers`, `invoicing.py:52`) | No | NOT VERIFIED |
| Current stock balance of shared item | Negative-stock risk assessment | No | NOT VERIFIED |
| `invoice_stock_master_id` in backend `accounting_config` | Default stock-item selection | No | NOT VERIFIED (DB inaccessible) |

All master-data checks require either a running TallyPrime (port 9000) or a running backend database (Postgres 5432). Neither is available.

---

## 7. Default stock item configuration

**NOT VERIFIED.** The backend `TallyCompanyConnection.accounting_config` JSON key `invoice_stock_master_id` cannot be inspected (Postgres not running). No per-product mappings were introduced (consistent with the objective). This must be confirmed once the database is available: the shared stock item must exist in Tally with non-empty HSN and unit, and the backend config must reference it.

---

## 8. Remaining blockers (in order)

1. **TallyPrime not running** — port 9000 not listening. Operator must start TallyPrime manually and open the intended company.
2. **Backend services not running** — docker-compose stack (db/redis/web) not started; ports 5432/6379/8000 not listening. Backend identity, write flags at runtime, company connection row, and stock-item config cannot be confirmed.
3. **Write-flag drift** — `.env` sets all `TALLY_*_WRITES_ENABLED=True` vs `.env.example`/defaults False; must be reviewed and aligned before any test import.
4. **Company identity & test-company status** — unverified until both Tally and backend are reachable.
5. **Master data readiness** — unverified until Tally and backend are reachable.
6. **IRN assumption** — StockFlow neither sends nor reads IRN (Phase 2 finding); any IRN is Tally-side only and not part of acceptance criteria.

---

## 9. GO / NO-GO decision

**NO-GO.**

A controlled test-company invoice import must not proceed until:

1. TallyPrime is running locally with XML server on port 9000 and the intended company open (operator-started, not automatic).
2. The backend docker-compose stack is running (db, redis, web) so the `TallyCompanyConnection` row, `verified_company_identifier`, `test_connector_identifier`, `invoice_stock_master_id`, and effective `TALLY_*_WRITES_ENABLED` flags can be inspected.
3. The configured company `"Stock_flow"` is confirmed as a **dedicated test company** (not production), with name/GUID matching the agent config.
4. All masters (sales voucher type with automatic numbering, stock item with HSN+unit, customer/sales/GST ledgers) are present in Tally and referenced in backend config.
5. Write flags are reviewed: confirm whether all-True in `.env` is intentional for this test environment, or restrict to test-only paths.
6. Explicit operator sign-off on sections 1–5 above.

Once these are satisfied, proceed to Phase 3A-style read-only company verification, then (only then) the controlled live invoice test plan from Phase 2 — against the test company only, no production writes, read-back verification before declaring `SYNCED`, no IRN assumption.

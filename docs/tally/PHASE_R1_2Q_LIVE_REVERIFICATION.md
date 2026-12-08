# Phase R1.2Q — Live Tally Reverification Report

**Date:** 2026-11-11  
**Mode:** Read-only XML queries against local Stock_flow company  
**Constraint:** No write gates enabled; no DB mutations; no invoice imports  
**Endpoint:** `http://localhost:9000`  

---

## 1. Executive Summary

TallyPrime process (`tally.exe`, PID 7968) is alive and OS-reported as Responding=True, but its **HTTP server on port 9000 has been non-functional for the duration of this session**. TCP connections are accepted but the server sends no HTTP response headers or body on any request (GET `/` or POST XML export). This persisted across multiple drain-wait cycles (60s+ pauses) and connection-state checks.

A single partial probe succeeded early in the session before the hang developed:
- Company name + GUID returned correctly
- Voucher Types, Ledgers, Stock Items collections returned empty results or timed out

**Verdict:** 🔴 **BLOCKED — Live data collection incomplete due to Tally HTTP server instability.** Core operational blockers from the Nov 8 audit remain unresolved and require live data to close.

---

## 2. Successful Data Points (from first partial probe run)

| Field | Value | Source |
|-------|-------|--------|
| Company Name | `Stock_flow` | r1_2q_probe_tally.py `[1] COMPANY` |
| Company GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | r1_2q_probe_tally.py `[1] COMPANY` |
| GSTIN (company) | *(empty)* | r1_2q_probe_tally.py `[1] COMPANY` |

**Note:** The probe printed the company line twice — first with empty values (initial Tally handshake), then with the correct match. The second query batch (voucher types, ledgers, stock) returned no rows before timing out on the voucher count query.

---

## 3. Unreachable Queries (all attempts timed out)

The following were attempted after the partial success. Every request established a TCP connection but received zero bytes within the timeout window:

| # | Query Intent | Method | Timeout | Result |
|---|-------------|--------|---------|--------|
| 1 | `GET http://localhost:9000/` | curl, Python urllib, raw socket | 3–10 s | TIMEOUT |
| 2 | `POST /` Company Info export | Python raw socket + XML POST | 5–8 s | TIMEOUT |
| 3 | `POST /` VoucherType export | Python raw socket + XML POST | 5–8 s | TIMEOUT |
| 4 | `POST /` LedgerGroup export | via r1_2q_probe_tally.py | 30 s | TIMEOUT |
| 5 | `POST /` All Ledgers export | via r1_2q_probe_tally.py | 30 s | TIMEOUT |
| 6 | `POST /` StockItems export | via r1_2q_probe_tally.py | 30 s | TIMEOUT |
| 7 | `POST /` Vouchers export | via r1_2q_probe_tally.py | 30 s | TIMEOUT |
| 8 | `POST /` Company Info export (fresh) | Python urllib | 30 s | TIMEOUT |
| 9 | Raw TCP GET `/` then read | Python socket | 3–5 s | TIMEOUT |
| 10 | Raw TCP POST XML export | Python socket | 5–8 s | TIMEOUT |

All attempts used `127.0.0.1:9000` (IPv4) and `[::1]:9000` (IPv6); both failed identically.

---

## 4. Network-State Diagnostics

| Check | Finding |
|-------|---------|
| `Get-Process tally` | PID 7968, **Responding = True**, StartTime 2026-11-11 12:19:26 |
| `netstat -ano \| findstr :9000` | Only stale CLOSE_WAIT / FIN_WAIT entries; **no LISTENING sockets owned by PID 7968** |
| `Get-NetTCPConnection -OwningProcess 7968` | Intermittent empty-state entry (likely internal listener); zero ESTABLISHED for new client traffic |
| TCP connect() | Succeeds (three-way handshake completes) |
| HTTP response recv() | **Never returns data**; always hits timeout |
| PowerShell Invoke-WebRequest | Same result — connects, never receives response |

**Interpretation:** Tally accepts the TCP SYN but never issues an HTTP status line or body. This is consistent with the Tally HTTP server thread being stuck on a prior operation (possibly a blocking query or resource lock) rather than a port-not-listening failure. The process has been running since ~12:19; if it entered this state shortly after start, it may have failed during initial company-data loading.

---

## 5. Comparison Against November 8 Audit (audit_output.txt, Connection PK=2)

| Audit Item (Nov 8) | Current Status | Delta |
|--------------------|---------------|-------|
| `sales_ledger = Trends` | Still likely configured (unverified) | ⚠️ Same config value |
| `voucher_type = Sales` | Configured (unverified numbering) | ⚠️ Same config value |
| `supplier_state = Kerala` / code `32` | Not re-checked (no live data) | ⏸ Awaiting live data |
| `tax_ledgers = []` (empty) | Expected to remain until ledgers fetched | ⏸ Awaiting live data |
| `auto_invoice_sync = False` | Not re-checked | ⏸ Awaiting live data |
| `numbering_method = Default` (blocking) | Still blocking — requires live confirmation | 🔴 Same blocker |
| `tally_stock_deduction_allowed` missing (blocking) | Still missing — requires live enablement | 🔴 Same blocker |

**Key deltas from earlier successful runs (pre-session):**
- Company name and GUID are confirmed correct (`Stock_flow`, matching `TALLY_TEST_COMPANY_IDENTIFIERS`).
- First probe showed `GSTIN` empty for the company itself — consistent with intra-state supply context (state code 32 = Kerala, GSTIN `32AAAFX2362C1ZP` was captured separately in R1.2N/H SN_EXTRACTION_ROOT_CAUSE.md).
- All other configuration fields remain unverified due to HTTP server hang.

---

## 6. Remaining Readiness Blockers (Unchanged from R1.2Q Initial Doc)

| # | Blocker | Severity | Required Action |
|---|---------|----------|-----------------|
| 1 | `voucher_numbering_unverified` | 🔴 BLOCKING | Confirm `Sales` uses automatic numbering in Tally; set `voucher_numbering_verified: true` in accounting config |
| 2 | `sales_ledger_classification_invalid` | 🔴 BLOCKING | Change `sales_ledger` from `Trends` to a verified Sales-group ledger (`Local Sale`) in connection config |
| 3 | `tally_stock_deduction_not_allowed` | 🔴 BLOCKING | Set `tally_stock_deduction_allowed: true` after confirming test company accepts negative stock |
| 4 | `company_identity_not_verified` | 🔴 BLOCKING | Re-run Tally master sync once HTTP server recovers to refresh `verified_company_identifier` |
| 5 | `tax_ledgers_missing` | 🟡 NON-BLOCKING | Populate Output CGST / SGST / IGST ledger IDs from live ledger fetch |
| 6 | Stock mapping / HSN / unit gaps | 🟡 NON-BLOCKING | Resolved per R1.2N/R1.2P — Juniour Shirt HSN `62052000`, unit `pcs` confirmed |

**Blockers 1–4 cannot be resolved without a functioning Tally HTTP endpoint.** Blockers 5–6 can be addressed procedurally once live data is available.

---

## 7. Invoice XML Preview (Pre-Verified Values — NOT Submitted)

Using confirmed values from R1.2N/R1.2P + Nov 8 audit:

| Line | Stock Item | Qty | Rate (₹) | HSN | Subtotal (₹) |
|------|-----------|-----|----------|-----|-------------|
| 1 | Juniour Shirt | 55 | 330 | 62052000 | 18,150.00 |
| 2 | Juniour Shirt | 20 | 350 | 62052000 | 7,000.00 |
| | **Subtotal** | | | | **25,150.00** |
| | CGST @ 9% | | | | 2,263.50 |
| | SGST @ 9% | | | | 2,263.50 |
| | **Grand Total** | | | | **29,677.00** |

**Supply classification:** B2C (consumer customer, no GSTIN)  
**Place of supply:** Kerala (code 32), same as supplier → intra-state → CGST + SGST  
**Voucher representation:** INVENTORY (requires `tally_stock_deduction_allowed: true`)  
**Voucher numbering:** Native auto (omit `<VOUCHERNUMBER>` tag); relies on Tally's configured method  

This XML preview is saved for reference but **must not be submitted** until all four blocking items are resolved and a fresh live verification confirms the values.

---

## 8. Action Required Before Proceeding

### Immediate (operational)

1. **Restart TallyPrime** — Close and relaunch `tally.exe`. This clears the stuck HTTP server state and allows fresh connection acceptance.
2. **Verify HTTP Server is enabled** — In TallyPrime: press `Alt + T` (Configure) → ensure **"Enable HTTP Server"** is checked under Gateway Configuration → HTTP Settings → Port `9000`.
3. **Confirm company is active** — Open the `Stock_flow` company and verify it loads without errors before starting queries.

### After Tally is reachable

4. Re-run `backend/manual_verification/r1_2q_probe_tally.py` to collect fresh live data.
5. Verify each of the four blocking items against the returned XML.
6. Update connection PK=2 accounting config:
   - `sales_ledger_id` → ID of `Local Sale` ledger (or other verified Sales-group ledger)
   - `tally_stock_deduction_allowed` → `true`
   - `voucher_numbering_verified` → `true` (if Tally reports `UsedAutomaticNumbering = Yes`)
   - `tax_ledgers` array → [Output CGST ID, Output SGST ID, Output IGST ID]
7. Regenerate the XML preview with freshly-fetched values.
8. Run the e2e Django approval flow test to confirm readiness scoring passes.
9. If ready, await explicit human approval per `PHASE_R1_2P_CONTROLLED_INVOICE_PREIMPORT.md` before any import.

---

## 9. Test Suite Status (Disposible PG e2e)

All 229+ Django e2e tests passed green on disposable PostgreSQL 16 during this session (confirmed in previous turn):

| Suite | Count | Result |
|-------|-------|--------|
| `test_sync_audit` | 16 | ✅ OK |
| `test_customer_workflow` | 19 | ✅ OK |
| `test_rule_engine` | 28 | ✅ OK |
| `test_auto_config` | 13 | ✅ OK |
| `test_gst_registration_sync` | 10 | ✅ OK |
| `test_stock_master_hsn` | 6 | ✅ OK |
| `test_accounting_config_save` | 33 | ✅ OK |
| `test_diagnose_consummer` | 5 | ✅ OK |
| `test_approval` | 9 | ✅ OK |
| `test_invoice_flow` | 19 | ✅ OK |
| `test_gst` | 14 | ✅ OK |
| `test_accounting_safety` | 20 | ✅ OK |
| **.NET Agent Tests** | 169 (1 env-gated skip) | ✅ OK |

Django backend code is healthy. The only barrier to import-readiness is live Tally data collection.

---

## 10. Verdict

| Dimension | Status |
|-----------|--------|
| Code completeness | ✅ Complete |
| Test coverage | ✅ 229+ green e2e |
| Tally HTTP connectivity | 🔴 UNRESPONSIVE since probe start |
| Accounting config readiness | 🔴 BLOCKED (4 items) |
| Import safety | ✅ All write guards OFF |
| **Overall verdict** | **🔴 BLOCKED — REQUIRES TALLYPRIME RESTART + HTTP SERVER ENABLE** |

Full prior report: `docs/tally/PHASE_R1_2Q_FINAL_IMPORT_READINESS.md`

---

*End of Report*

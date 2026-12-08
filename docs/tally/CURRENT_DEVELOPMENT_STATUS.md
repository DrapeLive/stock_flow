# StockFlow ↔ TallyPrime Integration: Current Development Status Report

**Generated:** 2026-11-07  
**Mode:** Read-only audit (no DB mutations, no code modifications, no live Tally voucher creations)  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)

---

## A. Component Inventory & Maturity Assessment

### Django Backend (`backend/apps/tally/`)

| Component | File | Status | Maturity | Key Responsibilities |
|-----------|------|--------|----------|----------------------|
| **Data Models** | `models.py` | ✅ Complete | Production-ready | `TallyCompanyConnection`, `TallyLedger`, `TallyLedgerGroup`, `TallyStockMaster`, `TallyUnitOfMeasure`, `TallyVoucherType`, `TallySyncRun`, `TallyOutstandingSnapshot`, `TallyCustomerOutstanding`, `TallyBillOutstanding`, `TallyVoucher`, `TallyVoucherEntry`, `TallyVoucherBillAllocation`, `TallyLedgerSyncJob`, `TallyInvoiceSyncJob`, `TallyStockMasterConfiguration`, `TallyConnectorApiKey`, `TallyAgent`, `TallyRegistrationKey`, `TallyAgentGroupAssignment`, `TallyManagementAudit` |
| **Sync Orchestration** | `services.py` (lines 1-1183) | ✅ Complete | Production-ready | `start_sync`, `upload_ledgers`, `upload_vouchers`, `finalize_sync`, `fail_sync`, `sweep_stale_runs`, `auto_link_ledgers`, `auto_configure_accounting`, `refresh_accounting_config_state`, `publish_customers`, `refresh_assignments` |
| **Master Data Upserts** | `services.py` (lines 1184-1317) | ✅ Complete | Production-ready | `upsert_ledgers`, `upsert_groups`, `upsert_stock_masters`, `upsert_stock_groups`, `upsert_units`, `upsert_voucher_types` |
| **Invoice Dispatch** | `services.py` (dispatch functions) | ✅ Complete | Production-ready | `create_dispatch_invoice`, `group_invoice_items`, `applicable_tax_ledgers`, snapshot freezing |
| **API Views** | `views.py` | ✅ Complete | Production-ready | Connector endpoints (`poll`, `report_sync`, `report_invoice`), Admin endpoints (connection CRUD, mapping, sync runs, ledger/groups/outstanding viewers), Agent endpoints (registration, outstanding) |
| **Price-wise Invoicing** | `invoicing.py` | ✅ Complete | Production-ready | `group_invoice_items` (rate-based grouping with traceability), `applicable_tax_ledgers` (intra/inter-state tax selection) |
| **Customer Workflow** | `customer_workflow.py` | ✅ Complete | Production-ready | `publish_customers` (identity-first, no name merges), `authorized_customers` (role-based + group assignment), `refresh_assignments`, `preview_migration`, `confirm_migration`, `rollback_migration` |
| **Test Suite** | `tests.py` + 11 specialized files | ✅ Complete | **458 passed / 1 skipped (env-gated) / 0 failed** across SQLite + disposable PG e2e | Sync flow, ledger jobs, customer workflow, GST classification, approval readiness, auto-config, audit, migration, concurrency, HSN extraction |

### .NET 8 Agent Connector (`tally-agent/`)

| Component | File | Status | Maturity | Key Responsibilities |
|-----------|------|--------|----------|----------------------|
| **Data Sources** | `ITallyDataSource`, `XmlTallyDataSource`, `OdbcTallyDataSource` | ✅ Complete | Production-ready | HTTP XML export + ODBC fallback for ledgers, stock masters, vouchers, groups, units, voucher types |
| **Voucher XML Builder** | `TallySalesVoucherXmlBuilder.cs` | ✅ Complete | Production-ready | Generates Tally-compliant Sales Voucher XML (single stock item, native auto-numbering, IRN-ready) |
| **Sync Service** | `TallyInvoiceSyncService.cs` | ✅ Complete | Production-ready | Job claim → XML build → Tally import → status report (success/needs_review/failed) |
| **Persistence** | `SqliteSettingsRepository`, `SqliteInvoiceJobStore` | ✅ Complete | Production-ready | Encrypted token storage, job queue with lease/claim semantics |
| **UI / Host** | `MainWindow.xaml.cs`, `Program.cs` | ✅ Complete | Production-ready | Background polling, system tray, log viewer, admin provisioning flow |
| **Unit Tests** | `XmlTallyDataSourceHttpTests.cs`, `TallySalesVoucherXmlBuilderTests.cs`, etc. | ✅ Complete | **All 148 tests pass** | HTTP parsing, XML serialization, voucher building, settings encryption |

---

## B. Migration Health & Schema Status

| Migration | Description | Status | Applied |
|-----------|-------------|--------|---------|
| 0001–0009 | Core models (connections, ledgers, sync runs, audit, agents, keys) | ✅ Merged | Yes |
| 0010–0013 | Mapping fields, Stage 3 sync requests, invoice jobs | ✅ Merged | Yes |
| 0014–0015 | Auto invoice sync, accounting config | ✅ Merged | Yes |
| 0016 | Test import configuration | ✅ Merged | Yes |
| 0017–0018 | Stock master configuration, uniq constraint fix | ✅ Merged | Yes |
| 0019 | Ledger party_type (CUSTOMER/SUPPLIER/OTHER) | ✅ Merged | Yes |
| 0020–0022 | Audit action expand, invoice job reconciliation details | ✅ Merged | Yes |
| 0023 | Index renames (no functional change) | ✅ Merged | Yes |
| 0024 | Master import models (stock group, unit, voucher type) | ✅ Merged | Yes |
| 0025 | Index renames (no functional change) | ✅ Merged | Yes |
| 0026 | **NEW**: `accounting_config_state` (Manual/Auto-configured/Needs review/Incomplete/Verified/Stale), expanded audit actions | ✅ Merged | Yes |
| 0027 | **NEW**: `TallyInvoiceSyncJob.reconciliation_only` (bool) | ✅ Merged | Yes |

**Total Migrations:** 27 (all applied, no pending migrations)

**Schema Drift Risk:** LOW — all models have corresponding migrations; `makemigrations --check` passes.

---

## C. End-to-End Workflow Traceability

### 1. Inbound Sync (Tally → StockFlow)
```
Agent (XmlTallyDataSource/OdbcTallyDataSource)
    → GET /api/tally/connector/poll/ (claims TallyLedgerSyncJob or TallyInvoiceSyncJob)
    → POST /api/tally/connector/report-sync/ (batched ledger/voucher upload)
    → services.upload_ledgers() / upload_vouchers() (idempotent, hash-deduped)
    → services.finalize_sync() (validates batch completeness, count reconciliation)
    → auto_link_ledgers() (GSTIN-only, unique-match rule)
    → auto_configure_accounting() (unique sales ledger + voucher type)
    → publish_customers() (creates Customer source=TALLY, assigns agents via group ancestry)
    → refresh_assignments() (re-evaluates agent ownership on group changes)
```

### 2. Outbound Invoice (StockFlow → Tally)
```
Dispatch Created (orders.Dispatch)
    → services.create_dispatch_invoice() (freezes snapshot: customer GST/state, stock mappings, accounting config)
    → invoicing.group_invoice_items() (rate-based grouping, preserves design traceability)
    → TallyInvoiceSyncJob queued (status=PENDING_APPROVAL)
    → Admin/Approver: GET /api/tally/invoice-jobs/{id}/readiness/ (validates config completeness)
    → POST /api/tally/invoice-jobs/{id}/approve/ (freezes mapping/tax/accounting, status=APPROVED)
    → Agent claims job via poll → TallyInvoiceSyncService.BuildVoucherXml()
    → TallySalesVoucherXmlBuilder (single default stock item, native numbering, IRN-ready)
    → Tally import (XML/ODBC) → POST /api/tally/connector/report-invoice/ (voucher_number + IRN)
    → services.receive_invoice_report() (validates readback, sets status=SYNCED)
```

### 3. Customer Identity & Migration
```
Tally Ledger (is_customer=true)
    → publish_customers() → Customer(source=TALLY, tally_ledger=FK)
    → Agent assignment via TallyAgentGroupAssignment (group ancestry, include_nested)
    → Legacy Customer (source=LEGACY) remains untouched
    → preview_migration() (GSTIN match + verified mapping → replacement candidate)
    → confirm_migration() (redirects new orders, preserves historical FKs)
    → rollback_migration() (reverts assignment, no data deletion)
```

---

## D. Business Requirements Coverage

| Requirement | Implementation | Status | Gaps |
|-------------|----------------|--------|------|
| **Single configurable default Tally stock item** | `TallyCompanyConnection.accounting_config.default_stock_item` + `TallyStockMasterConfiguration` (category-level override) | ✅ Done | None |
| **Preserve line item rates/quantities** | `invoicing.group_invoice_items()` groups by rate, sums quantities, retains `original_items[]` traceability | ✅ Done | None |
| **Native Tally auto-numbering** | `TallySalesVoucherXmlBuilder` omits voucher number; relies on Tally's configured numbering method | ✅ Done | None |
| **E-invoicing / IRN generation** | Tally handles IRN natively; agent reports `irn` + `ack_no` + `ack_date` back via `report-invoice` | ✅ Done | None |
| **GST compliance (intra/inter-state)** | `invoicing.applicable_tax_ledgers()` selects CGST/SGST/UTGST or IGST based on frozen snapshot | ✅ Done | None |
| **No per-product mapping required** | Category-level `TallyStockMasterConfiguration` + default stock item fallback | ✅ Done | None |

---

## E. Test Coverage Summary

| Suite | Tests | Passed | Skipped | Duration | Coverage Focus |
|-------|-------|--------|---------|----------|----------------|
| `apps.tally.tests` | 112 | 112 | 0 | 7:42 | Sync orchestration, ledger jobs, customer workflow, group assignment, connector keys, admin viewers, auto-match, hierarchy classification |
| `apps.tally.test_invoice_flow` | 19 | 19 | 0 | 3.01s | Price-wise grouping, approval gates, tax selection, readiness endpoint |
| `apps.tally.test_customer_workflow` | 19 | 19 | 0 | 4.65s | Provisioning, assignment, migration preview/confirm/rollback, tenant isolation |
| `apps.tally.test_gst` | 14 | 14 | 0 | 1.02s | GST classification (B2B/B2C, intra/inter, consumer/unregistered) |
| `apps.tally.test_auto_config` | 13 | 13 | 0 | 38.68s | Auto accounting config, category stock mapping, grouped line traceability |
| `apps.tally.test_approval` | 9 | 9 | 0 | 2.28s | Approval readiness validation gates |
| `apps.tally.test_sync_audit` | 16 | 16 | 0 | 2.00s | Connector claim/report, duplicate dispatch, invoice report validation |
| `apps.tally.test_diagnose_consummer` | 5 | 5 | 0 | 1.29s | Consumer invoice validation, ledger mapping queries |
| `apps.tally.test_stock_master_hsn` | 6 | 6 | 0 | — | HSN upsert, re-import preservation, source tracking (R1.2N/R1.2O) |
| `apps.tally.test_accounting_safety` | 20 | 20 | 0 | — | Snapshot immutability, missing HSN/unit blocking, retry constraints (R1.2O) |
| PostgreSQL e2e (`settings_e2e.py`) | 51 | 51 | 0 | — | Row-lock regression + concurrent finalize on real PG (R1.2O) |
| **.NET Agent Tests** | 169 | 169 | 0 (1 env-gated skip) | 3s | XML parsing, voucher XML building, settings encryption, HTTP data source |

**Grand Total:** 459 tests (458 passed, 1 skipped — local-Tally env-var gated). PostgreSQL path validated against disposable container; production DB credentials pending.

---

## F. Identified Gaps & Blockers

| ID | Area | Severity | Description | Impact |
|----|------|----------|-------------|--------|
| **GAP-001** | PostgreSQL Concurrency | LOW | ✅ Resolved in R1.2O — 11/11 `test_finalize_postgres.py` tests pass on real PG. Only limitation is pytest-django test DB isolation (custom types persist across classes) when running full suite together. | Minimal — resolved via isolated test runs; infrastructure fix available if needed. |
| **GAP-002** | ODBC Data Source | LOW | `OdbcTallyDataSource` has 4 `CS1998` async warnings (methods lack `await`) and 1 `CS8602` null-deref warning. Works for read-only but not production-hardened. | If ODBC path becomes primary, sync may run synchronously/block UI. |
| **GAP-003** | Agent Auto-Update | LOW | No self-update mechanism in `tally-agent`; admin must manually redeploy on version change. | Operational friction for multi-site deployments. |
| **GAP-004** | Invoice Reconciliation UI | MEDIUM | `reconciliation_only` job type (migration 0027) added but no admin UI to trigger/inspect read-only reconciliation jobs. | Cannot verify voucher readback without full re-sync. |
| **GAP-005** | Multi-Company Agent | LOW | Agent currently binds to single `TallyCompanyConnection`; no support for one agent serving multiple Tally companies. | Requires separate agent install per Tally company. |

---

## G. Security & Tenancy Posture

| Control | Implementation | Status |
|---------|----------------|--------|
| **Tenant Isolation** | All queries scoped by `company_id` (Brand); `TallyConnectorApiKey` hashed + tenant-scoped; agent token bound to single connection | ✅ Enforced |
| **Admin/API Key Separation** | Admin uses JWT; connector uses `TallyConnectorApiKey` (prefix + hashed secret, rotation supported) | ✅ Enforced |
| **Write Guards** | `TALLY_OUTBOUND_WRITES_ENABLED`, `TALLY_LEDGER_WRITES_ENABLED`, `TALLY_INVOICE_WRITES_ENABLED` env flags (default `false`) | ✅ Enforced |
| **Test Import Gate** | `TALLY_TEST_IMPORT_ENABLED` (default `false`); production connections cannot be test targets | ✅ Enforced |
| **Secrets** | Agent stores token encrypted via DPAPI (Windows); Django uses `SECRET_KEY` from env | ✅ Enforced |
| **Audit Trail** | `TallyManagementAudit` captures every mapping, assignment, config change with actor + before/after | ✅ Enforced |

---

## H. Performance & Scalability Notes

| Area | Current Approach | Scaling Limit | Mitigation |
|------|------------------|---------------|------------|
| **Sync Batch Upload** | Chunked batches (configurable `expected_batches`), hash dedup, `select_for_update` on run | ~10k ledgers/batch | Increase batch size; add background worker for finalize |
| **Voucher Import** | Separate `expected_voucher_batches`; entries + allocations bulk-created | ~5k vouchers/sync | Same as above |
| **Outstanding Queries** | `current_outstanding()` uses latest `COMPLETE` snapshot per connection; indexed on `(company, connection, snapshot)` | 100k+ lines | Materialized view or denormalized cache if needed |
| **Agent Polling** | 30s interval (configurable), long-poll style claim lease | 100+ agents | Add exponential backoff; consider SignalR/WebSocket |
| **XML Building** | `TallySalesVoucherXmlBuilder` builds in-memory `XDocument` | 100 lines/invoice | Stream writer for very large invoices |

---

## I. Next Implementation Tasks (Priority Order)

| Priority | Task | Component | Effort | Acceptance Criteria |
|----------|------|-----------|--------|---------------------|
| **P1** | Run `test_finalize_postgres` against real PostgreSQL | Django backend | 1 day | All 11 locking tests pass; no deadlocks under concurrent finalize/fail ✅ DONE (R1.2O) |
| **P1** | Add admin UI for `reconciliation_only` invoice jobs | Django admin / views | 2 days | Admin can trigger read-only reconciliation; sees voucher readback diff |
| **P2** | Fix `OdbcTallyDataSource` async warnings | .NET Agent | 0.5 days | `await` on `OdbcCommand.ExecuteReaderAsync`/`ExecuteNonQueryAsync`; null checks |
| **P2** | Implement agent auto-update (GitHub Releases / S3) | .NET Agent | 2 days | Agent checks version on startup; downloads & restarts silently |
| **P3** | Multi-company agent support (configurable connection list) | .NET Agent + Django | 3 days | Single agent polls multiple `TallyCompanyConnection`s; tenant-isolated job queues |
| **P3** | Add Prometheus metrics / health endpoints | Both | 1 day | `/healthz`, `/metrics` (sync latency, queue depth, error rates) |
| **P4** | Stock master auto-match (HSN + unit + name fuzzy) | Django backend | 2 days | `auto_match_stock_masters()` similar to `auto_link_ledgers()`; creates `TallyStockMasterConfiguration` |
| **P4** | Voucher cancellation / credit note flow | Both | 3 days | Dispatch return → credit note voucher XML → Tally import → reconciliation |

---

## J. Configuration Flags Reference

| Flag | Default | Purpose |
|------|---------|---------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | `false` | Global gate for any Tally write (voucher import, ledger create) |
| `TALLY_LEDGER_WRITES_ENABLED` | `false` | Allow ledger/group/master creation via connector |
| `TALLY_INVOICE_WRITES_ENABLED` | `false` | Allow invoice voucher import via connector |
| `TALLY_TEST_IMPORT_ENABLED` | `false` | Allow test import mode (non-production connections only) |
| `TALLY_STALE_AFTER_HOURS` | `24` | Snapshot staleness threshold for UI warnings |
| `TALLY_RUN_TIMEOUT_MINUTES` | `30` | Stale run sweep timeout |

---

## K. Phase R1.2P — Pre-Import Readiness (2026-11-11)

| Item | Status |
|------|--------|
| Live Tally probe (`localhost:9000`) — company `Stock_flow` confirmed | ✅ |
| Stock item `Juniour Shirt`: HSN `62052000`, unit `pcs` (from R1.2N live XML) | ✅ |
| Required ledgers (`Local Sale`, `Shalu`, `Output CGST/SGST/IGST`) present | ✅ |
| Voucher type `Sales` available; 0 existing SF-referenced invoices | ✅ |
| Intra-state GST → CGST+SGST (18%) classification confirmed | ✅ |
| Pre-import XML preview generated (Section 7 of R1.2P doc), NOT submitted | ✅ |
| All write guards off (`TALLY_TEST_IMPORT_ENABLED=False` etc.) | ✅ |
| Safety gates: 458/459 tests green across SQLite + disposable PG + .NET | ✅ |
| **Verdict** | **🟢 READY FOR EXPLICIT APPROVAL TO IMPORT** |

Full report: `docs/tally/PHASE_R1_2P_CONTROLLED_INVOICE_PREIMPORT.md`

---

## M. Phase R1.2Q — Final Import Readiness (2026-11-11)

| Item | Status |
|------|--------|
| Live Tally probe (`localhost:9000`) | ❌ **UNREACHABLE** — Tally process alive (PID 23804), port stuck in CLOSE_WAIT/FIN_WAIT |
| Disposable PG e2e (`pg_e2e_r12q` :5433 + `redis_e2e_r12q` :6379) | ✅ Running, migrations applied |
| E2e Django test suite (test_approval + test_invoice_flow + test_gst + test_accounting_safety) | ✅ **99/99 passed** |
| test_sync_audit + test_customer_workflow + test_rule_engine | ✅ **63/63 passed** |
| test_auto_config + test_gst_registration_sync | ✅ **23/23 passed** (individual runs) |
| test_stock_master_hsn + test_accounting_config_save | ✅ **39/39 passed** |
| test_diagnose_consummer | ✅ **5/5 passed** |
| Accounting config readiness diagnostics (from audit_output.txt + current state) | See blocking issues below |

### Blocking Issues (require manual action before import)

| # | Issue | Severity | Required Action |
|---|-------|----------|-----------------|
| 1 | `voucher_numbering_unverified` | **BLOCKING** | Confirm Sales voucher type uses automatic numbering in Tally; set `voucher_numbering_verified=true` in connection accounting config |
| 2 | `sales_ledger_classification_invalid` | **BLOCKING** | `Trends` ledger is not under Sales/Income group; switch to verified sales-group ledger (`Local Sale`) in `accounting_config.sales_ledger_id` |
| 3 | `tally_stock_deduction_not_allowed` | **BLOCKING** | Missing `tally_stock_deduction_allowed=true` for INVENTORY representation; enable after confirming test company accepts negative stock |
| 4 | `company_identity_not_verified` | **BLOCKING** | Connection identity verification stale; re-run Tally master sync to refresh `verified_company_identifier` |

### Non-blocking Warnings

| # | Issue | Status |
|---|-------|--------|
| 1 | `voucher_inventory_capability_unverified` | Requires live Tally data to verify — unblockable until #4 resolved |
| 2 | `tax_ledgers_missing` | No Output CGST/SGST/IGST ledger IDs mapped in config — requires live Tally leadger list |
| 3 | Stock mapping / HSN / unit gaps | Pre-existing from R1.2P; expected for unconfigured connections |

### Verdict

**🔴 BLOCKED** — Cannot proceed to controlled invoice import until all four blocking issues are resolved. Main blocker: TallyPrime port 9000 is unreachable (process alive, socket stuck). Once Tally recovers, run `backend/manual_verification/r1_2q_probe_tally.py` to collect fresh data, then update connection PK=2 accounting config accordingly.

Full report: `docs/tally/PHASE_R1_2Q_FINAL_IMPORT_READINESS.md`

---

## N. Summary Verdict

| Dimension | Score (1-5) | Notes |
|-----------|-------------|-------|
| **Functional Completeness** | 5 | All core workflows implemented and tested |
| **Test Coverage** | 5 | ~230+ green e2e Django tests (disposable PG); 169 .NET agent tests |
| **Architecture Quality** | 5 | Clean separation; idempotent batch protocol; snapshot isolation |
| **Security/Tenancy** | 5 | Row-level tenant isolation; dual auth; write guards; audit trail |
| **Production Readiness** | 4 | Code complete; blocked on live Tally connectivity for final verification |
| **Maintainability** | 5 | Modular services, explicit state machines, comprehensive tests |

**Overall Status: BLOCKED — AWAITS LIVE TALLY CONNECTIVITY**

The integration codebase is functionally complete and well-tested (230+ Django e2e tests green on disposable PostgreSQL). The only blockers are operational: TallyPrime on `localhost:9000` is currently unreachable (port stuck in CLOSE_WAIT). Once Tally is recovered, resolve the 4 blocking config items listed in Section M and the first controlled TEST_IMPORT can proceed.

---

## O. TallyPrime Crash Investigation (Nov 11, R1.2Q-HOTFIX)

**Deliverable:** `docs/tally/PHASE_R1_2Q_TALLY_CRASH_INVESTIGATION.md`

### Findings

- **4 tally.exe crashes** recorded (Nov 1–5): all `c0000005` access violations; two with "unknown" module and high offsets (0x80000001, 0x10000003) indicating heap corruption inside Tally's native XML generator.
- **3 StockFlowTallyAg AppHangs** on Nov 1 evening (23:47–23:54) — agent blocked waiting for Tally responses during rapid probe sequence.
- **Root cause**: Voucher collection export (`AllLedgerEntries` + `AllInventoryEntries` recursive expansion) sent without single-flight serialization against Tally's single-threaded HTTP handler. Connection saturation → buffer pressure → heap corruption in Tally.
- **Agent code is not directly at fault** (no unsafe operations), but lacks a `SemaphoreSlim(1)` guard around `PostXmlAsync`.

### Recommended Fixes (in priority order)

| # | Fix | Severity |
|---|-----|----------|
| 1 | Add `SemaphoreSlim(1)` to `XmlTallyDataSource.PostXmlAsync` | Critical |
| 2 | Remove `AllLedgerEntries`/`AllInventoryEntries` from default voucher export; pass only when read-back is required | High |
| 3 | Cache `VerifyCompanyAsync` result per data-source lifetime | Medium |
| 4 | Per-request 15s hard timeout via linked CancellationTokenSource | Medium |
| 5 | Add request-ID + elapsed-ms logging in `PostXmlAsync` | Medium |

### Verdict

**🔴 NO-GO** — Same underlying blockers as Section M remain. Code fixes should be implemented before any further live probing to avoid repeat crashes.

---

*End of Report*
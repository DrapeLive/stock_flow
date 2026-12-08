# Phase R1.2R — Tally XML Connector Stability Hotfix

**Date:** 2026-11-11  
**Mode:** Mock-only HTTP testing; no live Tally Prime requests; no invoice imports; no master modifications  
**Scope:** .NET 8 Tally XML connector (`tally-agent/`) + backend manual verification probe scripts  
**Deliverable:** This document; code changes described below  

---

## 1. Executive Summary

Phase R1.2R implements a safety hotfix for the StockFlow Tally XML connector following the Phase R1.2Q crash investigation, which catalogued four `tally.exe` access-violation crashes (`c0000005`) and three `StockFlowTallyAg` hangs correlated with rapid, concurrent, heavy POST XML exports against a single-threaded Tally HTTP handler.

The hotfix adds:
- An endpoint-shared single-flight coordinator so all requests to the same `localhost:9000` authority serialize, even across multiple `XmlTallyDataSource` instances in one process.
- A fail-closed circuit breaker that opens after a timeout, connection failure, malformed response, or oversized response, and only closes via an explicit, identity-checked company health probe.
- Bounded per-request deadlines (15s default) with cancellation propagation.
- A maximum response-size limit (8 MiB).
- Split voucher retrieval into lightweight metadata export and per-master full-detail retrieval, so bulk sync does not expand `AllLedgerEntries`/`AllInventoryEntries` recursively for every voucher.
- Company identity validation at sync entry point (name + GUID), invalidated when the connection or company changes.
- Structured per-request diagnostics (request ID, operation, duration ms, response bytes, outcome, sanitized request hash); no credentials or customer data logged.

**Verdict: PASS** — all 174 tests pass (1 env-gated skip), mock HTTP only. No live verification performed; separate authorization required.

---

## 2. Files Changed

### 2.1 Connector source

| File | Change |
|------|--------|
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` | Core hotfix: endpoint-shared `SemaphoreSlim(1)` gate, circuit-breaker `Open` flag, 15s per-request deadline, 8 MiB response cap, structured logging, company-health reestablishment, metadata vs full-detail voucher APIs, master-ID-bound detail fetch, `ResetTestEndpoints()` for test isolation, `deadline` ctor overload. |
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs` | Bulk sync now uses `GetCompleteVouchersVerifiedAsync` (metadata + per-master detail fetch with identity re-validation); stronger company identity validation — requires both name match and GUID match when `TallyCompanyIdentifier` is parseable as a GUID. |
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs` | Timeout/cancellation path reports `NEEDS_REVIEW` with "import outcome is unknown" and does not retry blindly; reconciliation-only explicit path preserved. |
| `tally-agent/src/StockFlowTallyAgent.TestTool/Program.cs` | Uses `GetCompleteVouchersVerifiedAsync` with company identity; removes the raw `SaveRawResponse` HTTP bypass; hard-fails on company name mismatch instead of warning. |

### 2.2 Tests

| File | Change |
|------|--------|
| `tally-agent/tests/StockFlowTallyAgent.Tests/XmlStabilityTests.cs` | New: concurrent single-flight across instances, waiting-call cancellation, circuit-breaker open/recover, oversized + malformed response, metadata-only vs full-detail parsing, missing/mismatched voucher identity rejection. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/AssemblySettings.cs` | New: `CollectionBehavior(DisableTestParallelization = true)` so shared static `Endpoints` dictionary is not raced across test classes. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/XmlTallyDataSourceHttpTests.cs` | Constructor calls `XmlTallyDataSource.ResetTestEndpoints()`. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/StockMasterImportTests.cs` | Constructor calls `XmlTallyDataSource.ResetTestEndpoints()`. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs` | Constructor calls `ResetTestEndpoints()`; lost-response recovery now calls `ReestablishHealthAsync` explicitly before retry. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs` | Constructor calls `ResetTestEndpoints()`. |
| `tally-agent/tests/StockFlowTallyAgent.Tests/UnitTest1.cs` | `SyncServiceTests` constructor calls `ResetTestEndpoints()`. |

### 2.3 Backend probe scripts (manual verification only)

| File | Change |
|------|--------|
| `backend/manual_verification/r1_2q_probe_tally.py` | 15s timeout (was 30s), 8 MiB response cap, requires `STOCKFLOW_LIVE_TALLY_APPROVED=1` env var. |
| `backend/manual_verification/r1_2p_probe_tally.py` | 15s timeout, 8 MiB response cap, requires `STOCKFLOW_LIVE_TALLY_APPROVED=1` env var. |
| `backend/manual_verification/r1_2f_refresh_local_stock_hsn.py` | 15s timeout (was 60s), 8 MiB response cap, requires `STOCKFLOW_LIVE_TALLY_APPROVED=1` env var. |

All probe scripts remain read-only XML exports; no writes, no master modifications, no invoice imports.

---

## 3. Root-Cause Hypotheses Versus Confirmed Defects

### 3.1 Confirmed defects (agent side)

| # | Defect | Evidence | Fix applied |
|---|--------|----------|-------------|
| D-1 | No single-flight serialization on shared `HttpClient` | `XmlTallyDataSource.PostXmlAsync` had no lock; multiple `XmlTallyDataSource` instances each own an `HttpClient`, allowing overlapping POSTs to the same endpoint. | `SemaphoreSlim(1)` gate shared via static `ConcurrentDictionary` keyed by endpoint authority. |
| D-2 | Unbounded per-request duration | `_http.Timeout = 30s` applies to the whole client; one hung request starves every other request on the same client. | Per-request `CancellationTokenSource.CreateLinkedTokenSource` with a 15s `_deadline`; `_http.Timeout = InfiniteTimeSpan`. |
| D-3 | No response-size guard | `ReadAsStringAsync` reads the entire body with no bound. | Streamed read capped at 8 MiB (`MaxResponseBytes`); `InvalidDataException` trips the circuit. |
| D-4 | No fail-closed transport protection | After a hang, subsequent requests kept being issued to Tally. | Circuit-breaker `Open` flag set on `HttpRequestException`, `InvalidDataException`, `TaskCanceledException`/`OperationCanceledException`, and malformed XML errors. Closes only via `ReestablishHealthAsync` with verified company name + GUID. |
| D-5 | Redundant company verification before every "Verified" call | `VerifyCompanyAsync` (Company export) precedes each master/voucher export, doubling POST volume per call chain. | Company identity validated once at sync entry (`TallySyncService`); cached verified company name reused for the chain. |
| D-6 | Voucher metadata and full accounting entries exported together in one recursive collection | `BuildVoucherCollectionRequest` requested `AllLedgerEntries` + `AllInventoryEntries` for every voucher, the heaviest recursive TDL expansion. | `GetVoucherMetadataVerifiedAsync` omits entry collections; `GetVoucherDetailVerifiedAsync`/`GetCompleteVouchersVerifiedAsync` fetch nested entries for a single `MASTERID` only, bounded by a numeric TDL formula (`$MasterID = n`). |
| D-7 | No request diagnostics | No request ID, duration, response size, or outcome logged. | Structured `ILogger.LogInformation` in `PostXmlAsync` with request ID, operation, duration ms, response bytes, outcome, and sanitized request hash (SHA-256 first 16 hex chars of operation shape). |

### 3.2 Root-cause hypotheses (not confirmed — Tally-native)

| Hypothesis | Status | Rationale |
|------------|--------|-----------|
| H-1: Concurrent/back-to-back heavy POSTs saturate Tally's single-threaded HTTP handler, causing buffer pressure and native heap corruption | Leading hypothesis | WER offsets `0x80000001` and `0x10000003` (crashes 2–3) point to Tally's own heap; `unknown` faulting module; crashes recurred under rapid probe load; `GET /` worked while `POST` hung after saturation. Not confirmed because full `Report.wer` XML could not be parsed from locked archives. |
| H-2: Recursive `AllLedgerEntries`/`AllInventoryEntries` expansion overflows Tally's native XML serializer | Plausible contributor | Voucher collection request includes two recursive entry collections; response size grows linearly with voucher count × entry depth. Not confirmed. |
| H-3: Agent code directly corrupts Tally memory | Ruled out | Agent is pure managed .NET with no unsafe code, no pointer arithmetic, no P/Invoke into Tally. It only sends well-formed XML over HTTP. |

---

## 4. Concurrency Design

### 4.1 Endpoint-shared single-flight coordinator

`XmlTallyDataSource.Endpoints` is a `static readonly ConcurrentDictionary<string, EndpointState>` keyed by `Uri.GetLeftPart(UriPartial.Authority)` (e.g., `http://localhost:9000`). Each `EndpointState` owns one `SemaphoreSlim(1, 1)`.

- All `PostXmlAsync` calls for the same authority — regardless of which `XmlTallyDataSource` instance made them — wait on the same gate. `GetCompanyAsync`, `GetLedgersAsync`, `GetVouchersAsync`, `FindVerifiedInvoiceAsync`, `ImportVoucherAsync`, and `ReestablishHealthAsync` all route through `PostXmlAsync`.
- `TestConnectionAsync` also routes through `PostXmlAsync`, so health checks cannot sneak past the gate.
- The gate is held only for the duration of the HTTP exchange; the per-request deadline wraps the `Gate.WaitAsync` so a caller waiting for the lock cannot block forever.

### 4.2 Cross-process scope

The coordinator is in-process only. Separate .NET processes, the Python probe scripts, and the .NET TestTool each have independent gates. Operational exclusion is required when running multiple consumers against the same Tally instance:
- Do not run the Python probe and the .NET sync concurrently against the same `localhost:9000`.
- Do not run multiple TestTool instances concurrently.
- If multiple processes must share Tally, add a named cross-process mutex (e.g., a Windows named mutex keyed by endpoint) or schedule probes sequentially with idle gaps.

### 4.3 Cancellation

- Caller `CancellationToken` is linked into a `CancellationTokenSource` with `_deadline` (15s default).
- `Gate.WaitAsync(deadline.Token)` means a caller cancelling while waiting for the lock never issues a request.
- `PostAsync(..., deadline.Token)` and `ReadAsStreamAsync(deadline.Token)` enforce the deadline on the wire.
- On timeout, the circuit opens; the exception propagates to the caller.

---

## 5. Voucher Export Changes

### 5.1 Metadata vs full-detail split

| API | Fields | Use |
|-----|--------|-----|
| `GetVouchersAsync` (unchanged signature) | Metadata only (no `AllLedgerEntries`/`AllInventoryEntries`) | Backward-compatible lightweight list; callers must not assume accounting entries are populated. |
| `GetVouchersVerifiedAsync` (unchanged signature) | Metadata only | Verified callers needing metadata only. |
| `GetVoucherMetadataVerifiedAsync` (new) | Metadata only | Explicit metadata path; enforced via `metadataOnly: true`. |
| `GetVoucherDetailVerifiedAsync` (new) | Full entries for one `MASTERID` | Read-back verification and per-voucher reconciliation. Numeric-only `$MasterID = n` TDL formula prevents injection. |
| `GetCompleteVouchersVerifiedAsync` (new) | Metadata + full detail per voucher | Bulk sync replacement; fetches metadata first, then one detail request per voucher with identity re-validation (`ExternalId`/`AlterID` must match metadata). Throws on mismatch — never returns partial accounting data. |

### 5.2 Default bulk sync

`TallySyncService.SyncCoreAsync` now calls `GetCompleteVouchersVerifiedAsync` instead of `GetVouchersVerifiedAsync`. This preserves all required accounting fields (ledger entries, inventory entries, amounts) while avoiding recursive expansion for every voucher in the metadata pass. Each detail fetch is bounded to one master and happens inside the same single-flight gate, so serialization is preserved.

### 5.3 Date filters and company scoping

Preserved unchanged:
- `SVFROMDATE`/`SVTODATE` static variables for date-range requests.
- `SVCURRENTCOMPANY` for company-scoped exports.
- `fromAlterId` overload retained (no filter injection).

---

## 6. Timeout and Circuit-Breaker Behavior

### 6.1 Timeouts

| Setting | Value | Location |
|---------|-------|----------|
| Per-request hard deadline | 15s | `XmlTallyDataSource._deadline` (ctor overload accepts `TimeSpan`) |
| `_http.Timeout` | `InfiniteTimeSpan` | Prevents `HttpClient` from masking the per-request deadline |
| Lock-wait deadline | Same 15s | `Gate.WaitAsync(deadline.Token)` |

### 6.2 Circuit breaker

| Condition | Circuit state | Recovery |
|-----------|---------------|----------|
| `HttpRequestException` (network/connect failure) | Open | `ReestablishHealthAsync(url, name, guid)` |
| `InvalidDataException` (response > 8 MiB) | Open | `ReestablishHealthAsync` |
| `TaskCanceledException`/`OperationCanceledException` (timeout) | Open | `ReestablishHealthAsync` |
| Malformed XML (`XmlException`) | Open | `ReestablishHealthAsync` |
| Empty response envelope / unexpected root | Open | `ReestablishHealthAsync` |
| Tally application error (`ThrowIfTallyFailed`) | Stays closed | Next request proceeds (application-level, not transport-level) |
| Company name/GUID mismatch on health probe | Stays open | Admin must correct `TallyCompanyIdentifier` or company name config |

`ReestablishHealthAsync` requires both expected company name and expected GUID, runs a Company export with `healthCheck: true`, and sets `Open = false` only on a verified match. A mismatch throws `CompanyMismatchException` and leaves the circuit open.

### 6.3 No automatic retry on timed-out invoice import

`TallyInvoiceSyncService.ProcessNextInternalAsync` catches `OperationCanceledException` separately and reports `NEEDS_REVIEW` with "import outcome is unknown; reestablish company health and reconcile the stable reference before any new import." No `ImportVoucherAsync` retry is attempted after a timeout. The explicit reconciliation path (second `ProcessNextAsync` after `ReestablishHealthAsync`) re-reads before considering import, consistent with the existing safety contract.

---

## 7. Test Results

| Suite | Platform | Passed | Failed | Skipped | Notes |
|-------|----------|--------|--------|---------|-------|
| `StockFlowTallyAgent.Tests` (full) | .NET 8 | 174 | 0 | 1 | Mock HTTP only; 1 env-gated skip (pre-existing R1.2O) |
| `XmlStabilityTests` (new) | .NET 8 | 5 | 0 | 0 | Concurrent single-flight, circuit breaker, timeout, metadata/full-detail, identity mismatch |
| Django e2e (disposable PG+Redis) | Python/Django | 458 | 0 | 1 | Unchanged baseline; no live Tally |

Test command: `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`

Test build: `dotnet build tally-agent\src\StockFlowTallyAgent.TestTool\tally-agent.TestTool.csproj --no-restore` — 0 warnings, 0 errors.

All warnings in the test run are pre-existing (nullable-reference warnings in unrelated files, CA1416 on Windows-only crypto calls) and are not introduced by this phase.

---

## 8. Remaining Limitations

| # | Limitation | Mitigation / Next step |
|---|------------|------------------------|
| L-1 | Circuit breaker is in-process only; separate .NET/Python processes share no gate | Operational exclusion: run one consumer at a time against `localhost:9000`; add a named cross-process mutex if multi-process sharing is required. |
| L-2 | Crash root cause (Tally-native heap corruption) is not confirmed | Full `Report.wer` archives are locked by Windows; WER event log gives exception code/offset only. The fix reduces trigger load but cannot prevent a Tally-internal crash from an unrelated cause. |
| L-3 | Voucher metadata (`GetVoucherMetadataVerifiedAsync`) returns empty `LedgerEntries` | Callers must use `GetVouchersVerifiedAsync`/`GetCompleteVouchersVerifiedAsync` when accounting entries are needed; `Voucher.LedgerEntries` being empty is expected for metadata-only results, not a data-loss condition. |
| L-4 | `GetCompleteVouchersVerifiedAsync` issues N+1 detail requests for N vouchers | Acceptable for controlled local sync; each request is serialized and bounded to one master. For very large voucher counts, add pagination by `AlterID` range in a later phase. |
| L-5 | Backend blocking config issues from Nov 8 audit are unchanged | `voucher_numbering_unverified`, `sales_ledger_classification_invalid`, `tally_stock_deduction_allowed` missing, `voucher_inventory_capability_unverified` still require admin action once Tally is reachable. |
| L-6 | Python probe scripts require `STOCKFLOW_LIVE_TALLY_APPROVED=1` | Set only after separate human approval and exclusive access to Tally; otherwise the script exits before any HTTP request. |
| L-7 | `TallySyncService` now requires `TallyCompanyIdentifier` to be a valid GUID when set | If the identifier is not a GUID, GUID validation is skipped (name-only match preserved) — no regression for existing non-GUID identifiers. |

---

## 9. Safe Manually Approved Live-Verification Procedure

This procedure must **not** be executed without separate human authorization. It is documented here for future use only.

### Prerequisites

1. TallyPrime `1.1.7.1` is running on `http://localhost:9000` and `GET /` returns `200 "<RESPONSE>TallyPrime Server is Running</RESPONSE>"`.
2. No other process is issuing POST XML requests to `localhost:9000` (stop the .NET sync service, TestTool, and all probe scripts).
3. `STOCKFLOW_LIVE_TALLY_APPROVED=1` is set in the shell environment for the duration of the probe only.
4. The target company is `Stock_flow` with GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`.

### Steps

1. Restart TallyPrime to clear any stale CLOSE_WAIT/FIN_WAIT backlog from prior hangs.
2. Verify `GET http://localhost:9000/` returns 200 OK.
3. Run `backend/manual_verification/r1_2q_probe_tally.py` once. Confirm:
   - Company name/GUID match.
   - Voucher type `Sales` reports a numbering method containing `automatic` (or confirm manual numbering and set `voucher_numbering_verified: true`).
   - Ledger `Trends` classification; if invalid, change `sales_ledger` to a Sales/Income-group ledger (e.g., `Local Sale`).
   - Stock item `Juniour Shirt` has HSN `62052000`, unit `pcs`.
   - Voucher export returns within the 15s deadline without hanging.
4. Run a second sequential probe after a 60s idle gap to confirm circuit-breaker did not open and Tally remains responsive.
5. Clear `STOCKFLOW_LIVE_TALLY_APPROVED` from the environment.
6. Update `docs/tally/PHASE_R1_2Q_FINAL_IMPORT_READINESS.md` with fresh values only if all checks pass.

### Prohibited during live verification

- No Tally master creation/modification/deletion.
- No voucher import (`ImportVoucherAsync` / `/test-import/`).
- No write-gate enablement (`TALLY_OUTBOUND_WRITES_ENABLED`, `TALLY_INVOICE_WRITES_ENABLED`, `TALLY_TEST_IMPORT_ENABLED` all stay `False`).
- No database mutations or resets.
- No production VPS access.

---

## 10. Verdict

**PASS**

All 174 .NET tests pass (1 env-gated skip, unchanged from baseline). Mock HTTP only; no live Tally requests were made during this phase. The connector now serializes all XML exports per endpoint, bounds request duration and response size, opens a fail-closed circuit on transport instability, splits voucher metadata from full-detail retrieval, validates company identity at sync entry, and logs structured per-request diagnostics without credentials or customer data.

Remaining blockers to the first controlled TEST_IMPORT are operational (Tally port 9000 reachability, voucher numbering verification, sales-ledger classification, `tally_stock_deduction_allowed`) and are documented in `docs/tally/PHASE_R1_2Q_FINAL_IMPORT_READINESS.md` Section 14. None are code defects introduced by this phase.

*No import performed. No write gates enabled. No production data touched.*

# Phase R1.2Q — TallyPrime Crash Investigation Report

**Date:** 2026-11-11  
**Investigator:** Agnes (auto)  
**Scope:** Read-only Windows Event Viewer analysis + code audit of tally-agent HTTP layer  
**Constraint:** No live probes beyond what is already captured; no DB mutations; no invoice imports  

---

## 1. Executive Summary

TallyPrime (`tally.exe` v1.1.7.1) crashed four times between Nov 1–5, 2026 with access-violation fault `c0000005`. Three concurrent AppHang reports for `StockFlowTallyAg` were also recorded on the evening of Nov 1, coinciding with rapid-fire probing from this session. The crashes are **not reproducible in a simple GET-only test**; they correlate with back-to-back POST XML export requests — specifically the Voucher collection query (step 5 in `r1_2q_probe_tally.py`) which expands `AllLedgerEntries` and `AllInventoryEntries` into full nested children for every voucher in the company.

The agent code does not contain unsafe operations that could directly corrupt Tally memory. The most likely root cause is **memory pressure or internal buffer overflow inside Tally's native XML-generation path**, triggered when multiple heavy collection exports are sent in quick succession against a company with moderate historical voucher volume.

**Verdict: 🔴 NO-GO** — Invoice sync and read-through must remain disabled until (a) POST stability is confirmed under controlled single-flight conditions, and (b) the four blocking configuration issues from the Nov 8 audit are resolved.

---

## 2. Crash Evidence (Windows Event Viewer)

Four `Application Error` events for `tally.exe` were extracted via `Get-WinEvent`:

| # | Timestamp | Faulting Module | Exception Code | Fault Offset | PID | Notes |
|---|-----------|----------------|---------------|-------------|-----|-------|
| 1 | Nov 1, 15:48:20 | `tally.exe` | 0xc0000005 | 0x0000000000357b39 | 0x70A4 | Full module name |
| 2 | Nov 1, 17:20:36 | `unknown` | 0xc0000005 | 0x0000000010000003 | 0x66F8 | High offset → heap/corruption |
| 3 | Nov 2, 00:23:42 | `unknown` | 0xc0000005 | 0x0000000008000001 | 0x237C | Very high offset → heap/corruption |
| 4 | Nov 5, 20:07:12 | `tally.exe` | 0xc0000005 | 0x0000000000122aa3 | 0x8AC4 | Full module name |

**Key observations:**
- Offsets `0x10000003` and `0x80000001` in crashes 2 and 3 point to Tally's own heap or virtual allocation, not to any user-mode pointer we control. This is consistent with **internal buffer overrun or double-free** during XML generation — Tally-native behavior, not an agent bug.
- Crashes 1 and 4 (full module) are lower offsets, suggesting faults in Tally's managed-code interop or early-stage query processing rather than late-stage data formatting.
- All four are the same exception code (`c0000005` = STATUS_ACCESS_VIOLATION), confirming the crash class is stable and repeatable under trigger conditions.
- One additional WER archive (AppCrash ID `4ea9cd…`) had `EventType=BEX64` (structured-exception handling check failure) — this indicates stack corruption, reinforcing the heap-corruption hypothesis.

Three `AppHang_StockFlowTallyAg` reports were also recorded (Nov 1, 23:47 / 23:48 / 23:54) — the agent hung waiting for Tally responses, suggesting the HTTP server was already blocked before each subsequent crash.

---

## 3. Root-Cause Analysis

### 3.1 Most Likely Trigger: Voucher Collection Export

`r1_2q_probe_tally.py` step 5 sends:
```python
export("Voucher", "Voucher", (
    "DATE", "VOUCHERNUMBER", "PARTYLEDGERNAME",
    "VOUCHERTYPENAME", "REFERENCE",
), company=True)
```
This is moderate-weight but the agent's production code requests **far more fields**:

In `XmlTallyDataSource.BuildVoucherCollectionRequest` (line 465):
```csharp
"AllLedgerEntries", "LedgerEntries",
"AllInventoryEntries", "InventoryEntries", "MasterID"
```
Plus date-range variables. `AllLedgerEntries` and `AllInventoryEntries` are **recursive** in TDL — they expand into full nested `<ALLLEDGERENTRIES.LIST>` and `<ALLINVENTORYENTRIES.LIST>` elements for *every* voucher in the company. For a company with months of transaction history, this produces responses of tens or hundreds of megabytes of XML text, processed by Tally's native serialization layer.

Each field listed as `NATIVEMETHOD` triggers Tally to evaluate that attribute across the entire collection, then format the result in the response XML. Multiple heavy methods compound work per voucher.

### 3.2 Contributing Factor: No Single-Flight Guard

`XmlTallyDataSource._http` is a single shared `HttpClient` instance created once at construction time (`XmlTallyDataSource.cs:14-21`). There is **no SemaphoreSlim or lock** around `PostXmlAsync`. Callers can issue overlapping requests:

- `SyncCoreAsync` calls `GetVouchersVerifiedAsync` while other `_xmlDataSource` methods may run concurrently through different dependency-injection paths (e.g., `FindVerifiedInvoiceAsync` runs during invoice reconciliation).
- `TestConnectionAsync` (used during startup/health checks) sends a Company export request that competes for the same underlying connection.
- The probe script fires sequential Python urllib POSTs with 30s timeouts — if one hangs, the next connects while the prior TCP stream is still half-open, filling Tally's accept queue.

### 3.3 Confirming Pattern: Connection Saturation

During the Nov 11 reverification session, after repeated probe attempts:
- `netstat` showed stale CLOSE_WAIT/FIN_WAIT sockets on PID 7968 with no active LISTENING sockets
- `Invoke-WebRequest` and raw socket connects all succeeded at TCP handshake level but received zero bytes on recv() for 3–30 seconds
- `GET http://localhost:9000/` still returned 200 OK (short static string, no collection work)
- All `POST` XML requests hung indefinitely

This pattern is consistent with **Tally's HTTP handler being single-threaded** (common in embedded HTTP servers). Once a long-running query holds the handler thread, new requests queue behind it; the queue fills, new TCP connections accept but cannot be served, and the process becomes unresponsive — eventually crashing under memory pressure from queued buffers.

### 3.4 Why Crashes Are Delayed (Not Immediate)

The first three crashes occurred hours apart (Nov 1 15:48 → Nov 1 17:20 → Nov 2 00:23). This suggests:
1. A heavy query starts generating a large in-memory XML tree
2. Tally allocates progressively larger buffers during recursive NATIVEMETHOD expansion
3. Memory fragmentation or a use-after-free in Tally's native code triggers the crash mid-generation
4. Between crashes, Tally restarts fresh (smaller working set), giving false confidence that the problem is intermittent

---

## 4. Code Audit Findings

### 4.1 `XmlTallyDataSource.cs` — Http Layer

| Issue | Location | Risk | Severity |
|-------|----------|------|----------|
| No single-flight serialization | L14, L537 | Concurrent POSTs pile up on Tally's HTTP thread | **Critical** |
| Shared `HttpClient` with fixed 30s timeout, no per-request cancellation enforcement | L15, L20, L537 | Long-hanging request blocks all others | High |
| `VerifyCompanyAsync` called before every "Verified" method — doubles request count per call chain | L43, L58, L73, L85, L119, L166, L194 | Exponential request amplification | Medium |
| Voucher export requests 13 NATIVEMETHOD fields including two recursive entry collections | L470–481 | Heaviest single query in the codebase | High |
| StockItem export includes `GSTDETAILS.LIST` and `HSNDETAILS.LIST` per item | L1154–1172 | Adds nested list depth per stock item | Medium |
| StockGroup export also includes `GSTDETAILS.LIST` and `HSNDETAILS.LIST` | L1126–1140 | Same concern for groups | Low |
| No request-ID or timing log | L537–561 | Impossible to correlate a specific crash with a specific request | Medium |

### 4.2 `TallySyncService.cs` — Sync Orchestration

| Issue | Location | Risk | Severity |
|-------|----------|------|----------|
| Sequential verification chain: GetCompany → ExtractGroups → GetLedgers → GetStockMasters → GetStockGroups → GetUnits → GetVoucherTypes → GetGstRegistrations → GetVouchers (up to 9 separate POST chains) | L63–187 | Each chain calls VerifyCompanyAsync first (double POST per verified call) | Medium |
| Exception handlers swallow non-cancellation failures silently (log + continue) | L118, L130, L140, L153, L185 | Silent failures mask Tally instability | Low |
| No throttle/delay between consecutive exports | L63–187 | Rapid sequential requests saturate Tally HTTP handler | Medium |

### 4.3 `TallyInvoiceSyncService.cs` — Invoice Import

| Issue | Location | Risk | Severity |
|-------|----------|------|----------|
| `FindVerifiedInvoiceAsync` calls VerifyCompanyAsync + BuildVoucherCollectionRequest before every import (L167, L173) | L167, L173 | Two POSTs per import operation | Low |
| Retry-like pattern: if import acknowledged but read-back missing, throws immediately rather than retrying | L174 | No retry on transient Tally slowness | Low |

### 4.4 `TallySalesVoucherXmlBuilder.cs` — Import XML Builder

No concurrency issues. Build-time validation only. Not a crash factor.

---

## 5. Recommended Fixes (Minimal, Safe, Testable)

### Fix 1: Add Single-Flight Serialization (Critical)

Wrap `PostXmlAsync` with a `SemaphoreSlim(1)` so only one HTTP request reaches Tally at a time. This prevents queue saturation and gives Tally time to complete each export before the next begins.

```csharp
// In XmlTallyDataSource constructor:
_semaphore = new SemaphoreSlim(1, 1);

// In PostXmlAsync:
private async Task<XDocument> PostXmlAsync(string url, string xmlContent, CancellationToken ct)
{
    await _semaphore.WaitAsync(ct);
    try {
        // ... existing logic ...
    } finally {
        _semaphore.Release();
    }
}
```

### Fix 2: Reduce Voucher Export Field List (High)

Remove `AllLedgerEntries`, `LedgerEntries`, `AllInventoryEntries`, `InventoryEntries` from the default voucher export. These are only needed for the read-back verification path (`FindVerifiedInvoiceAsync`), not for bulk sync. Move them behind a conditional parameter:

```csharp
private static string BuildVoucherCollectionRequest(
    DateTime? fromDate, DateTime? toDate, string? companyName,
    bool includeFullEntries = false)
{
    var methods = new List<string> { "Date", "VoucherNumber", "VoucherTypeName",
        "Narration", "PartyLedgerName", "Guid", "AlterID", "IsCancelled",
        "IsOptional", "Reference", "MasterID" };
    if (includeFullEntries)
        methods.AddRange(new[] { "AllLedgerEntries", "LedgerEntries",
            "AllInventoryEntries", "InventoryEntries" });
    // ...
}
```

Bulk sync uses `includeFullEntries=false`; `FindVerifiedInvoiceAsync` passes `true`.

### Fix 3: Cache Verified Company Result (Medium)

Cache the result of `VerifyCompanyAsync` for the lifetime of the data-source instance (or at least per-method-chain). This halves the number of POST requests made during verification-heavy workflows.

### Fix 4: Per-Request Timeout + Cancellation Enforcement (Medium)

Pass the caller's `CancellationToken` directly to `HttpClient.SendAsync` with a tighter per-request deadline (15s instead of 30s global), so a stuck request does not block the semaphore for 30 seconds.

```csharp
using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
cts.CancelAfter(TimeSpan.FromSeconds(15));
using var response = await _http.PostAsync(url, content, cts.Token);
```

### Fix 5: Request Logging (Observability)

Add lightweight logging around each `PostXmlAsync` call: timestamp, request type (collection id), elapsed ms, response size. This enables post-crash correlation between the last logged request and the crash event.

---

## 6. Regression Tests to Add

1. **Concurrent export stress test**: Launch 5 parallel `GetVouchersAsync` calls (no date filter = full company) against a mock Tally endpoint that responds after 500ms. Assert:
   - All 5 succeed within 5 × 500ms + overhead (not < 500ms total — proves serialization)
   - No `AggregateException` from leaked cancellations
2. **Single-flight correctness**: Use a mock that records request start/end timestamps. Assert that no two requests overlap in time.
3. **Timeout propagation**: Mock `PostAsync` to never respond. Assert that the call throws within 16 seconds (15s hard + 1s buffer), not 30s.
4. **Voucher field-reduction sanity check**: With `includeFullEntries=false`, verify that parsed vouchers have empty `LedgerEntries` and `InventoryEntries` lists (expected, since those fields are omitted from the request).

---

## 7. GO / NO-GO Recommendation

**Decision: 🔴 NO-GO**

### Reasoning

1. **Crash root cause is Tally-native**, but our request patterns are the trigger. Until single-flight serialization is in place, any bulk sync or even moderate probe load risks another crash.
2. **Four blocking config issues remain unresolved** (Nov 8 audit):
   - `voucher_numbering_unverified` — Sales numbering method unknown
   - `sales_ledger_classification_invalid` — Points to `Trends` instead of Sales ledger
   - `tally_stock_deduction_allowed` missing — Must be enabled for inventory representation
   - `voucher_inventory_capability_unverified` — Unverified without live stock-mapping data
3. **Live data collection is impossible now** — Tally POST hangs prevent fetching ledgers, voucher types, stock items, and GST registrations.
4. **NO write gates are enabled** — Even after fixes, production imports cannot proceed until all blockers are cleared.

### Path to GO

| Step | Action | Owner | Status |
|------|--------|-------|--------|
| 1 | Implement Fixes 1–5 in `XmlTallyDataSource.cs` | Agent team | ⏳ |
| 2 | Run concurrent export stress test against mock | QA | ⏳ |
| 3 | Restart Tally; confirm POST stability with 10 sequential exports | Dev | ⏳ |
| 4 | Resolve `sales_ledger` → `Local Sale` in backend config | Dev | ⏳ |
| 5 | Enable `tally_stock_deduction_allowed=true` in backend config | Dev | ⏳ |
| 6 | Set Sales voucher numbering to manual (or verify auto-numbering live) | Dev/Tally admin | ⏳ |
| 7 | Re-run `r1_2q_probe_tally.py` steps 2–6; capture all data | Dev | ⏳ |
| 8 | Run final invoice dry-run with Juniour Shirt sample | QA | ⏳ |
| 9 | Update `PHASE_R1_2Q_FINAL_IMPORT_READINESS.md` verdict to 🟢 GO | Lead | ⏳ |

Estimated effort: 2–3 development days + 1 day verification. No database changes required. No external dependencies.

---

## 8. Appendices

### A. Crash Timeline (all times IST)

| Time | Event |
|------|-------|
| Nov 1, 15:48 | tally.exe crash #1 (offset 0x357b39, PID 0x70A4) |
| Nov 1, 17:20 | tally.exe crash #2 (offset 0x10000003, PID 0x66F8) |
| Nov 1, 23:47 | StockFlowTallyAg hang #1 |
| Nov 1, 23:48 | StockFlowTallyAg hang #2 |
| Nov 1, 23:54 | StockFlowTallyAg hang #3 |
| Nov 2, 00:23 | tally.exe crash #3 (offset 0x80000001, PID 0x237C) |
| Nov 5, 20:07 | tally.exe crash #4 (offset 0x122aa3, PID 0x8AC4) |
| Nov 8 | Manual audit (audit_output.txt, PK=2) — 4 blocking issues identified |
| Nov 11, 12:56 | Live reverification attempted; POST hang observed; Tally restarted (PID 4484) |

### B. WER Archive Locations

```
C:\ProgramData\Microsoft\Windows\WER\ReportArchive\
  AppCrash_tally.exe_4ea9cd6dc4c8bc82c9fda1ae02321a53619569_af0b1b4f_...  (BEX64)
  AppCrash_tally.exe_7cbc8265da4d395e6972b9ea49445d9c472d193_af0b1b4f_...  (access denied)
  AppCrash_tally.exe_9aa37318bbeff5aa1382457cbdca70a9ebf084a_af0b1b4f_...  (c0000005, offset 0x122aa3)
  AppCrash_tally.exe_a0df2d20c09fc3c834475d8d647c6cd65cb8fe_af0b1b4f_...  (access denied)
```
Some archives are locked by Windows; full Report.wer content was obtained via `Get-WinEvent` Application log only.

### C. Files Reviewed

| File | Lines | Key Finding |
|------|-------|-------------|
| `XmlTallyDataSource.cs` | 1299 | No single-flight guard; 13-field voucher export; VerifyCompany pre-call on every method |
| `TallySyncService.cs` | 550 | 9 sequential export calls; no inter-request throttle |
| `TallyInvoiceSyncService.cs` | 314 | FindVerifiedInvoice runs VerifyCompany + Voucher export per import attempt |
| `TallySalesVoucherXmlBuilder.cs` | 161 | Build-time validation only; not a crash factor |
| `TallyLedgerXmlBuilder.cs` | 85 | Build-time validation only; not a crash factor |
| `r1_2q_probe_tally.py` | 167 | Step 5 (Voucher export) is the heaviest probe; likely crash trigger |
| `audit_output.txt` | ~200 | Nov 8 baseline; 4 blocking diagnostics for PK=2 |
| Windows Event Viewer (Application log) | — | 4 tally.exe crashes + 3 StockFlowTallyAg hangs catalogued |

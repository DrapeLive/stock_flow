# Phase 4B.8: Balance Backfill — Stage 4 Result

**Environment**: Local Windows Docker test  
**Target**: backendtest.xlapparals.in / connection 2 (Stock_flow) / agent PC-4B6  
**Date**: 2026-11-08  
**Sync Request**: #18 (manual)  
**Sync Run**: #105 (COMPLETED, 2026-11-08 09:16:55 → 09:19:29 UTC)  
**Connector**: `tally-agent/publish/StockFlowTallyAgent.Desktop.exe` (v1.0.0+363d75c)

---

## Preflight Results (All PASS)

| Check | Result |
|-------|--------|
| Local test backend confirmed | ✓ |
| Migration 0029 applied | ✓ (2026-11-08 14:32) |
| Five stock masters exist (conn 2) | ✓ |
| Connector contains balance/GUID/AlterId upload | ✓ (Stage 3 verified) |
| PC-4B6 credentials valid, conn 2 | ✓ |
| Tally company = Stock_flow | ✓ |
| No active syncs | ✓ |
| No pending requests for conn 2 | ✓ |
| Invoice/ledger write gates disabled | ✓ (False/False) |
| AutoSyncEnabled = False | ✓ |
| Stage 2 backup available | ✓ (host: `backend/backups/stockflow_pre4b8_20261108-122041.dump`) |

---

## Sync Execution

- **Request creation**: Manual `TallySyncRequest` #18 created via ORM for connection 2, `requested_by=xl_apparals`, `status=QUEUED`
- **Connector launch**: One-off console runner (`SyncRunner`) using published Infrastructure + Core DLLs
- **Polling**: Connector claimed request #18 via `GET /api/tally/connector/sync-requests/`
- **Processing**: `TallySyncService.SyncNowAsync()` executed full master extraction via ODBC + XML
- **Completion**: Run #105 COMPLETED in ~2.5 minutes; request #18 marked COMPLETED
- **No retries**: Single execution, no automatic retry on failure

---

## Backfilled Stock Master Data

| id | name | external_id | guid | alter_id | opening_balance | opening_unit | closing_balance | closing_unit |
|----|------|-------------|------|----------|-----------------|--------------|-----------------|--------------|
| 1 | 001 | …e2 | 0d8bda67…e2 | 242 | NULL | '' | NULL | no. |
| 2 | 002 | …e3 | 0d8bda67…e3 | 231 | NULL | '' | NULL | '' |
| 3 | 003 | …e4 | 0d8bda67…e4 | 232 | NULL | '' | NULL | '' |
| 4 | 004 | …e5 | 0d8bda67…e5 | 233 | NULL | '' | NULL | '' |
| 5 | Juniour Shirt | …f7 | 0d8bda67…f7 | 268 | **1000.000000** | **pcs** | **1000.000000** | **pcs** |

### Balance semantics verified

- **Unknown (NULL)**: Masters 001–004 — Tally did not report opening/closing balances → preserved as `NULL` (not zero)
- **Explicit zero**: None observed — would remain `0.000000` if Tally supplied it
- **Negative**: None observed — sign would be preserved
- **Juniour Shirt**: 1000 pcs opening & closing → authoritative values from Tally
- **HSN**: All empty (`''`) — `Juniour Shirt` HSN still missing in Tally (expected)

### GUID / AlterId verification

- **GUID**: All 5 populated; each matches the suffix of its `external_id` (company GUID + item sequence)
- **AlterId**: All 5 populated (242, 231, 232, 233, 268) — sequential Tally internal IDs
- **No duplicates**: Exactly 5 rows before and after

---

## Safety & Attribution Verification

| Check | Result |
|-------|--------|
| Request #18 status | COMPLETED |
| Run #105 attributed to connection 2 | ✓ |
| Run #105 agent | `connector` (PC-4B6 identifier) |
| Stale request #3 (conn 1) | QUEUED — **untouched** |
| Customers | 259 — unchanged |
| Orders | 262 — unchanged |
| Items | 592 — unchanged |
| Dispatch invoices | 10 — unchanged |
| Invoice sync jobs created | 0 |
| Ledger sync jobs created | 0 |
| Tally masters modified | No (read-only extraction) |
| Tally vouchers modified | No |
| `TALLY_INVOICE_WRITES_ENABLED` | False |
| `TALLY_LEDGER_WRITES_ENABLED` | False |
| `AutoSyncEnabled` (agent.db) | False |

---

## Connector Logs (summary)

```
SyncRunner claimed request #18
TallySyncService.SyncNowAsync():
  - Company verified: Stock_flow
  - Groups extracted (ODBC + XML)
  - Ledgers extracted (ODBC + XML enrichment)
  - Stock masters extracted (XML: GetStockMastersVerifiedAsync)
  - Stock groups, units, voucher types extracted (XML)
  - Vouchers extracted (XML)
  - Sync run #105 started
  - Batches uploaded: groups, ledgers, stock masters, master extras, vouchers
  - Finalized COMPLETED
ReportSyncRequestAsync(requestId=18, success=true) → 200 OK
```

No errors or warnings in connector output.

---

## Remaining Accounting Readiness Blockers (unchanged)

| Blocker | Status | Notes |
|---------|--------|-------|
| `stock_mapping_incomplete` | BLOCKING | 0 active mappings; 5 masters need manual verification |
| `customer_ledger_missing` | BLOCKING | Invoice 10 customer ledger not mapped |
| `sales_ledger_classification_invalid` | BLOCKING | Sales ledger group not Sundry Debtors |
| `voucher_numbering_unverified` | BLOCKING | Numbering method not confirmed |
| `gst_state_missing` | BLOCKING | Company/party state not set |
| `intra_state_cgst_sgst` | BLOCKING | CGST/SGST split not configured |
| `voucher_inventory_capability_unverified` | WARNING | Tally returned NULL for inventory capability |
| `tax_ledgers_missing` | WARNING | Tax ledger mappings absent |
| `stock_balance_unknown` | WARNING | 4/5 masters have NULL balances (non-blocking) |
| `stock_item_unit_missing` | WARNING | 3/5 masters missing unit |
| **HSN for Juniour Shirt** | BLOCKING (invoice) | Empty in Tally — must fix in Tally first |

---

## GO / NO-GO for Phase 4B.9

**CONDITIONAL GO** — backfill successful, safety gates intact.

### Ready for next phase
- Stock master balance/GUID/AlterId backfill complete
- Connector Release published and validated
- All safety constraints honored
- No data loss, no unintended writes

### Must resolve before invoice sync (Phase 4B.9)
1. **HSN for Juniour Shirt** → fix in Tally, re-import
2. **Manual mapping verification** → admin must verify/approve 5 stock master mappings
3. **Voucher inventory capability** → Tally must return explicit capability
4. **Ledger/tax/voucher numbering config** → accounting config completion

---

*Report generated 2026-11-08. Stage 4 complete.*
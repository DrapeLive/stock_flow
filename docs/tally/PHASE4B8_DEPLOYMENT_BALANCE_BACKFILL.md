# Phase 4B.8: Deployment and Stock Balance Backfill

**Environment**: Local Windows Docker test  
**Target**: backendtest.xlapparals.in / connection 2 (Stock_flow) / agent PC-4B6  
**Date**: 2026-11-08

---

## Stage 1 — Preflight Checks (COMPLETED)

| Check | Result | Notes |
|-------|--------|-------|
| DB identity | PASS | PostgreSQL 16.15, db=postgres, user=postgres |
| Latest tally migration | PASS | 0028_voucher_inventory_capability_nullable applied |
| Model drift | PASS | `makemigrations --check`: no changes |
| Backend image | PASS | `b7c1925ce1ce` (pre-4B.7, 2026-11-07 23:13 UTC) |
| Connector version | PASS | `1.0.0+363d75c` built 2026-11-08 04:46 |
| Migration 0029 dependency | PASS | Depends on applied 0028, additive-only SQL |
| Stock masters | PASS | 5 rows, ext IDs `…-e2…e5, …-f7`, guid/alter_id empty |
| Mappings | PASS | 0 active mappings |
| Gates | PASS | `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False` |
| AutoSyncEnabled | PASS | False in agent.db |
| Active syncs | PASS | 0 runs, 0 invoice jobs, 0 ledger jobs; stale req #3 (conn 1) untouched |
| Invoice readiness | PASS | Invoice 10 `ready=False`; blocks: `voucher_numbering_unverified`, `sales_ledger_classification_invalid`, `customer_ledger_missing`, `gst_state_missing`, `intra_state_cgst_sgst`, `stock_mapping_incomplete` |

**Balance semantics decision**: NULL = unknown (Tally did not report) → preserves prior value; 0 = authoritative zero → overwrites. Unknown balance never clears a known value on re-import. Verified by `StockMasterBalanceMappingTests.test_unknown_balance_never_overwrites_known_value` (235/235 Django tests + 154 .NET tests green).

---

## Stage 2 — Backup & Plan (COMPLETED)

| Artifact | Location | Verified |
|----------|----------|----------|
| PostgreSQL backup (custom, 595 KB) | `backend/backups/stockflow_pre4b8_20261108-122041.dump` | `pg_restore --list`: 665 TOC entries |
| Backend rollback tag | `stock-flow-backend:rollback-20261108` → `b7c1925ce1ce` | ✓ |
| Connector settings backup | `backend/backups/agent_pre4b8_20261108-122041.db` | SHA256 `1FEEB7F0D4AF17AADCA343B70DD11C2C447759B618AE4D81100F7D2A4F44CFAD` |
| Deployment plan | Documented in task list | ✓ |

Pre-deployment counts captured: customers 259, orders 262, items 592, dispatch_invoices 10, sync_requests 17, sync_runs 104, invoice_jobs 0, ledger_jobs 0.

---

## Stage 3 — Deployment (COMPLETED)

### Backend build & migration
- Built updated image: **`9f5e2ea1d8a0891c6ae2e4db2600f58b0239207b7882248150ba13fcd5ca9f97`** (stock-flow-backend:latest)
- Applied migration `tally.0029_tallystockmaster_balances` — OK
- Recreated services: `web`, `celery`, `celery-beat` — all healthy

### Connector publish
- Published Release build to `tally-agent/publish/`
- `StockFlowTallyAgent.Desktop.exe` (152 KB) + `StockFlowTallyAgent.Core.dll` (42 KB)
- Core DLL contains: `OpeningBalance`, `ClosingBalance`, `OpeningBalanceUnit`, `ClosingBalanceUnit`, `Guid`, `AlterId` (and XML token `$AlterID`)
- Agent settings unchanged: `AutoSyncEnabled=False`, token valid

### Post-deployment verification

| Metric | Before | After | Status |
|--------|--------|-------|--------|
| Stock masters (conn 2) | 5 | 5 | ✓ |
| External IDs | 5 exact values | 5 exact values | ✓ |
| New fields present (DB) | N/A | opening_balance/unit, closing_balance/unit, guid, alter_id | ✓ |
| New field values | N/A | All NULL / '' (unchanged) | ✓ |
| Customers | 259 | 259 | ✓ |
| Orders | 262 | 262 | ✓ |
| Items | 592 | 592 | ✓ |
| Dispatch invoices | 10 | 10 | ✓ |
| Agent PC-4B6 | registered | registered | ✓ |
| Sync requests | 17 | 17 (req #3 still QUEUED) | ✓ |
| Sync runs | 104 | 104 | ✓ |
| Invoice jobs | 0 | 0 | ✓ |
| Ledger jobs | 0 | 0 | ✓ |
| Write gates | False / False | False / False | ✓ |

---

## Stage 4 — Balance Backfill (COMPLETED)

**Sync Request**: #18 (manual, connection 2, `requested_by=xl_apparals`)  
**Sync Run**: #105 (COMPLETED, 2026-11-08 09:16:55 → 09:19:29 UTC)  
**Connector**: One-off console runner using published `tally-agent/publish/` DLLs

### Backfilled Stock Master Data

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

### Safety & Attribution Verification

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

## Remaining Accounting Readiness Blockers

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

*Report generated 2026-11-08. Stages 1–4 complete.*
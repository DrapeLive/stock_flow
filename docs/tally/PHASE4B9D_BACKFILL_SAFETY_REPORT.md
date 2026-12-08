# Phase 4B.9D — GST Backfill Safety Corrections & Verification

**Timestamp:** 2026-11-08 19:15  
**Docker Project:** stock_flow / backend

---

## 1. Safety Fixes Applied (Source Code)

### 1.1 Customer #1567 — Place-of-Supply Blocked on Invalid State

**Problem:** Customer #1567 had `state='kerela'` (invalid, misspelled) and `state_code='32'` (valid). Both the propagation helper and backfill command derived `place_of_supply_code='32'` solely from `state_code`, producing inconsistent GST info (empty state name but valid code) while the state conflict remained unresolved.

**Fix (two locations):**

| File | Change |
|------|--------|
| `apps/tally/customer_workflow.py:77-82` | Place-of-supply now requires **internal consistency**: `STATE_NAMES.get(state) == state_code` (or empty state with valid code). If state is invalid (like "kerela"), neither `place_of_supply` nor `place_of_supply_code` is set. Also blocks when existing `state_code` conflicts with GSTIN prefix. |
| `apps/tally/management/commands/backfill_customer_gst_state.py:135-150` | Dry-run preview mirrors the fixed logic. Adds **GSTIN/state-code mismatch detection** on existing values and proposed ledger state, blocking POS proposals when any state-related conflict exists. |

### 1.2 Ledger-State vs GSTIN Conflict Detection

**Problem:** A ledger with `state='Kerala'` (code 32) could be applied to a customer whose GSTIN starts with `09` (Uttar Pradesh) — silently writing inconsistent data.

**Fix:**

| File | Change |
|------|--------|
| `customer_workflow.py:54-60` | `_propagate_customer_fields_from_ledger` now calls `gst.validate_state_and_gstin(state_name, state_code, customer.gst)`. If `state_gstin_mismatch` is present, the state/state_code fields are left empty (admin must verify). |
| `backfill_customer_gst_state.py:85-98` | Dry-run reports the mismatch as a **CONFLICT** and never proposes the change. |

---

## 2. Regression Tests Added (`test_customer_workflow.py`)

| Test | What It Verifies |
|------|------------------|
| `test_backfill_invalid_state_blocks_place_of_supply_code` | Customer 1567 repro: misspelled "kerela" with code 32 — dry-run shows CONFLICT but NO place_of_supply update; apply leaves both POS fields empty. |
| `test_backfill_existing_state_code_gstin_mismatch_is_conflict` | Existing customer `state_code='27'` with GSTIN prefix `09` — conflict reported, POS blocked. |
| `test_backfill_ledger_state_conflicting_with_gstin_not_applied` | Ledger `state='Kerala'` (32), customer GSTIN `09...` — conflict reported; `--apply` leaves state empty. |
| `test_propagate_state_conflicting_with_gstin_left_empty` | `_propagate_customer_fields_from_ledger` skips state propagation when it would contradict the customer's GSTIN; POS also left empty. |

**Test run (33 tests):**
```text
Ran 33 tests in 4.887s
OK
```

---

## 3. Deployment Verification — Image vs Source

| Artifact | Identity | 4B.9A/9B Changes Present? |
|----------|----------|----------------------------|
| Running `backend-web-1` | `sha256:2dcee46e41a8` (tagged `latest`, `pre-backfill-20261108`) | **NO** — no `backfill_customer_gst_state.py`, `customer_workflow.py` lacks fixes |
| Running `backend-celery-1` | Same image | **NO** |
| Running `backend-celery-beat-1` | Same image | **NO** |
| Source (`backend/apps/tally/`) | Working tree (HEAD = 363d75c + uncommitted) | **YES** — all fixes present |
| `docker compose run --rm` (with `-v backend:/app`) | Mounts host source | **YES** — uses live source |

**Conclusion:** The deployed containers **do not contain Phase 4B.9A/9B changes**. They were built before 4B.9A. The code exists only in the mounted source (used by `docker compose run` one-offs). **Deployment is PENDING** — a rebuild and `docker compose up -d --force-recreate web celery celery-beat` is required before production use.

---

## 4. Backup Verification

| Check | Result |
|-------|--------|
| PostgreSQL custom-format backup exists (container) | ✅ `/tmp/phase4b9d_backup.dump` (596,987 bytes) |
| Host copy exists | ✅ `backend/phase4b9d_backup.dump` |
| SHA-256 match | ✅ `69c2b01efdaf2fb6d7f6641d71bd174cbd6bcc46eb8d9a6ece8a5c1a52e71981` |
| `pg_restore --list` succeeds | ✅ 675 entries listed |
| Rollback image tag exists | ✅ `stock-flow-backend:pre-backfill-20261108` (2dcee46e41a8) |

**Note:** The previously documented backup (`backup_20261108_175252.dump`) was **never created** (the 4B.9C script only printed the command). This run created a verified backup.

---

## 5. Authorized Dry-Run Results (Fixed Code)

**Command:**
```powershell
docker compose run --rm --no-deps web python manage.py backfill_customer_gst_state --company 1 --connection 2 --verbose
```

### Proposed Updates: 19 customers (was 20)

| Customer | Fields to Update |
|----------|------------------|
| #1552, 1553, 1554, 1555, 1556, 1557, 1550, 1559, 1560, 1568, 1551, 1558, 1561, 1569, 1562, 1563, 1564, 1565, 1566 | state → Kerala, state_code → 32, gst_registration_type → REGULAR (+ pincode for 1559/1560) |

### Conflicts: 1 (Customer #1567)

| Customer | Conflict |
|----------|----------|
| #1567 (Trends) | state: Customer has 'kerela', ledger has 'Kerala' |

**Critical safety result:** Customer #1567 shows **`[OK] ... no changes needed`** — **no place_of_supply or place_of_supply_code is proposed** because the misspelled state blocks POS derivation. The conflict is reported but no inconsistent data is queued.

---

## 6. Database & Job Verification (Post Dry-Run)

| Metric | Before | After Dry-Run | Delta |
|--------|--------|---------------|-------|
| Total TALLY customers (company 1, conn 2) | 20 | 20 | 0 |
| Customer #1567 `place_of_supply` | '' | '' | 0 |
| Customer #1567 `place_of_supply_code` | '' | '' | 0 |
| TallySyncRun | 105 | 105 | 0 |
| TallyInvoiceSyncJob | 0 | 0 | 0 |
| TallyLedgerSyncJob | 0 | 0 | 0 |

**No database modifications. No sync/invoice/ledger jobs created.**

---

## 7. GO/NO-GO Recommendation

### GO Conditions ✅
- [x] Safety fixes implemented & tested (33 tests pass)
- [x] Invalid state ("kerela") no longer yields a place-of-supply code
- [x] GSTIN/state-code mismatches detected and reported as conflicts
- [x] Verified backup exists, hash matches, pg_restore works
- [x] Rollback image tagged
- [x] Dry-run produces safe output: 19 clean updates, 1 conflict (1567) with POS blocked
- [x] Database unchanged, no jobs created
- [x] All write gates OFF (`TALLY_OUTBOUND_WRITES_ENABLED=False`, etc.)

### BLOCKERS — Require Action Before Apply
- [ ] **Running containers lack the fixes** — must rebuild and redeploy:
  ```powershell
  cd C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\backend
  docker compose build
  docker compose up -d --force-recreate web celery celery-beat
  ```
- [ ] **Customer #1567 state spelling** — admin must correct `state='kerela'` → `state='Kerala'` before apply, or accept that this customer will keep incomplete GST info.

### Recommendation: **GO WITH DEPLOYMENT FIRST**

**Do not run `--apply` on current containers.** Rebuild and redeploy the app services (preserving DB volume), verify the new image is running, then run the dry-run again to confirm the fixes are live, then approve `--apply` after correcting customer #1567.

---

*Document generated by Phase 4B.9D verification automation*
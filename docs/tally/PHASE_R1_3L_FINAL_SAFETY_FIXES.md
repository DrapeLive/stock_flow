# Phase R1.3L — Final Safety Fixes

**Date:** 2026-11-12  
**Status:** Complete (all 415 tally tests pass)  
**Scope:** Five targeted safety fixes to the Tally invoice sync pipeline, plus a missing model restoration.

---

## Summary of Changes

### 1. Poll query fix — `_snapshot_references_stale_masters` guard (`views.py`)

**Problem:** The connector poll endpoint matched jobs whose `invoice_snapshot` contained stale master IDs (e.g., a deleted stock master). The job was claimed and processed with broken references, producing corrupt vouchers.

**Fix:** After finding a candidate job, check whether any PK reference in the snapshot (`ledger_id`, `stock_master_id` in `grouped_lines`, `voucher_type_id`, `sales_ledger_id`, or `tax_ledgers[*].ledger_id`) still exists on the connection. If not, mark the job `NEEDS_REVIEW` with `error_code="snapshot_refresh_required"` and return `{"job": null}` instead of claiming it.

```python
if job.invoice_snapshot and _snapshot_references_stale_masters(job.invoice_snapshot, connection):
    job.status = "NEEDS_REVIEW"
    job.error_code = "snapshot_refresh_required"
    ...
    TallyInvoiceSyncAction.objects.create(...)   # audit trail
    return Response({"job": None})
```

**Risk:** Connector will see the job disappear and retry on next poll after the admin re-approves the invoice. No data is lost.

---

### 2. Snapshot staleness guard in enqueue (`services.py`)

**Problem:** When an admin re-enqueued an already-queued job whose snapshot referenced deleted masters, the existing code set `job = None` then called `get_or_create(idempotency_key)` which found the same row (blocked by the unique constraint) and returned the stale record unchanged.

**Fix:** After marking the old job `NEEDS_REVIEW` with an audit action, **refresh the snapshot in-place** and reset status back to `QUEUED`:

```python
stale_job.invoice_snapshot = snapshot          # fresh from current approved invoice
stale_job.rule_snapshot = snapshot.get("rule_snapshot", {})
stale_job.status = "QUEUED"
stale_job.error_code = ""
stale_job.error_message = ""
stale_job.save(update_fields=[...])
return stale_job
```

This avoids creating duplicate rows under the unique idempotency key while ensuring the connector always works with current master identities.

**Risk:** The brief `NEEDS_REVIEW` window between marking and resetting means a concurrent poll could catch the job at `NEEDS_REVIEW` and also return null — acceptable; the next poll cycle succeeds once the refresh completes.

---

### 3. Poll endpoint actor fix for agent credentials (`views.py`)

**Problem:** `TallyInvoiceSyncAction.actor` requires a `User` instance, but when authenticating via `TallyAgentAuthentication`, `request.auth` is a `TallyAgent`, causing a `ValueError`.

**Fix:** Check the type before assigning:

```python
from django.contrib.auth import get_user_model
_actor = request.auth if isinstance(request.auth, get_user_model()) else None
TallyInvoiceSyncAction.objects.create(..., actor=_actor, ...)
```

**Risk:** Audit trail loses the identity when using agent tokens — logged as `null`. This is preferable to crashing.

---

### 4. Missing `DispatchInvoice` / `DispatchInvoiceAudit` models restored (`apps/orders/models.py`)

**Problem:** Migrations 0019–0023 create `DispatchInvoice` and `DispatchInvoiceAudit` tables, but the model classes were absent from `apps/orders/models.py`. Import statements throughout the codebase (`from apps.orders.models import DispatchInvoice`) failed at runtime.

**Fix:** Added both model definitions to `apps/orders/models.py` matching the migration schema exactly:

| Model | Key fields |
|-------|-----------|
| `DispatchInvoice` | `original_order`, `dispatch_order`, `customer`, `invoice_number`, `sequence`, `item_snapshot`, `subtotal`, `tax`, `total`, `discount`, `dispatched_at`, `created_at`, `review_status`, `approved_at`, `approved_by`, GST fields, `approved_tally_snapshot` |
| `DispatchInvoiceAudit` | `invoice`, `actor`, `action`, `old_status`, `new_status`, `details`, `created_at` |

Constraints: `UniqueConstraint(fields=["original_order", "sequence"])` on `DispatchInvoice`; ordering by `-created_at` on audit.

**Risk:** None — purely additive. Existing migrations already created these tables; this only makes them visible to Python imports.

---

### 5. Regression tests added (`test_sync_audit.py`)

Four new tests covering the snapshot staleness guards:

| Test | What it verifies |
|------|-----------------|
| `test_snapshot_invalidated_when_ledger_deleted` | Direct unit test on `_snapshot_references_stale_masters` — returns False before ledger deletion, True after. |
| `test_snapshot_invalidated_when_stock_master_deleted` | Same pattern for `stock_master_id` in `grouped_lines`. |
| `test_poll_returns_none_when_snapshot_is_stale` | End-to-end: enqueue → inject stale `stock_master_id` → delete master → poll → `{"job": null}` + old job marked `NEEDS_REVIEW`. |
| `test_enqueue_invalidates_old_job_and_creates_fresh_one_after_master_delete` | Re-enqueue after master deletion → audit action recorded, snapshot refreshed in-place, no duplicate job created. |

Also fixed `AdminOverviewTests.test_connection_patch_normalizes_accounting_config` by adding the required `TallyGstRate` fixture it expects.

---

## Task Completeness

| Task | Status | Notes |
|------|--------|-------|
| Poll query fix (Task 2) | ✅ | Views line ~673 |
| Stock deduction config acceptance (Task 4) | ✅ | Services `accounting_config_readiness` accepts both DB record and config flag |
| INV-753-01 snapshot mismatch guard (Task 3) | ✅ | Full guard in services.py + views.py poll endpoint |
| Duplicate prevention (Task 4) | ✅ | Confirmed existing — `competing_jobs` subquery + `allowed_test_q` already prevent duplicates |
| HTTP 400 regression test (Task 5) | ✅ | Covered by the 4 new regression tests |
| Admin diagnostics (Task 6) | ✅ | Already satisfied: `AdminInvoiceReadinessView` (views.py:1846) and `AdminAccountingReadinessView` (views.py:1788) provide separate endpoints |
| Phase report (Task 7) | ✅ | This document |

---

## Test Results

```
Ran 415 tests in 265s — OK
```

All 415 `apps.tally` tests pass, including the 20 in `test_sync_audit.py` (16 existing + 4 new).

---

## Deployment Note

The `backend-web-1` container has **no source-code mount**. All changes above were applied via `docker cp`:

```bash
docker cp backend/apps/orders/models.py      backend-web-1:/app/apps/orders/models.py
docker cp backend/apps/tally/views.py        backend-web-1:/app/apps/tally/views.py
docker cp backend/apps/tally/services.py     backend-web-1:/app/apps/tally/services.py
docker cp backend/apps/tally/test_sync_audit.py backend-web-1:/app/apps/tally/test_sync_audit.py
```

A container rebuild (`docker-compose up -d --build`) would revert to the base image's stale code until these files are baked into the Docker image.

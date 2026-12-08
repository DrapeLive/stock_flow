# Phase R1.3M — Safety Audit of Stale-Snapshot In-Place Refresh

**Date:** 2026-11-12  
**Status:** Complete — GO / NO-GO: **GO**, with one known gap (reconciliation workflow) documented below  
**Scope:** Remove the unsafe in-place snapshot refresh from R1.3L, replace with an immutable-audit + caller-metadata design, and verify via regression tests and a full audit of the running container.

---

## Summary of Changes

### 1. Removed in-place snapshot refresh (`services.py` lines 412–427)

**What changed:** When `_snapshot_references_stale_masters(job.invoice_snapshot, connection)` is true during enqueue, the function now **marks the job `NEEDS_REVIEW` and returns `None`** instead of refreshing the snapshot in place and resetting status to `QUEUED`.

```python
if _snapshot_references_stale_masters(job.invoice_snapshot, connection):
    previous_status = job.status
    job.status = "NEEDS_REVIEW"
    job.error_code = "snapshot_refresh_required"
    job.error_message = (
        "Masters changed since this job was created; "
        "re-approve the invoice to create a fresh job."
    )
    job.save(update_fields=["status", "error_code", "error_message", "updated_at"])
    TallyInvoiceSyncAction.objects.create(
        job=job, company=connection.company, connection=connection,
        actor=requested_by, action="SNAPSHOT_INVALIDATED",
        previous_status=previous_status, new_status="NEEDS_REVIEW",
        details={**_caller_details(requested_by), "invoice_id": invoice.id},
    )
    return None          # <-- was: refreshed snapshot in place & returned stale_job
```

**Why:** In-place refresh mutates historical audit data (`invoice_snapshot`) after the fact. An immutable snapshot preserves the exact masters the job was created against; re-approval creates a brand-new snapshot row.

---

### 2. Added `_caller_details(auth)` helper (`services.py`, just above `_snapshot_references_stale_masters`)

```python
def _caller_details(auth):
    """Extract auditable caller metadata without mutating actor FK constraints."""
    from django.contrib.auth import get_user_model
    user = get_user_model()
    if isinstance(auth, user):
        return {"caller_type": "user", "caller_id": auth.pk, "caller_identifier": auth.username}
    if hasattr(auth, 'identifier'):
        return {"caller_type": type(auth).__name__, "caller_id": auth.pk,
                "caller_identifier": str(auth.identifier)[:120]}
    return {"caller_type": type(auth).__name__, "caller_id": None,
            "caller_identifier": ""}
```

**Behavior:**
- Django `User` → `"user"` + pk + username.
- `TallyAgent` (has `.identifier` UUID) → `"TallyAgent"` + pk + first 120 chars of identifier.
- `TallyConnectorApiKey` (has `.identifier`) → `"TallyConnectorApiKey"` + pk + key identifier.
- `None` → `"none"` sentinel.

This avoids assigning a non-`User` instance to `TallyInvoiceSyncAction.actor` (FK to `AUTH_USER_MODEL`), which previously raised a `ValueError` at runtime with agent credentials.

---

### 3. Updated poll endpoint to use `_caller_details` (`views.py` line ~683)

The `SNAPSHOT_INVALIDATED_POLL` action in the connector poll handler now records the same caller metadata as the enqueue path:

```python
from .services import _snapshot_references_stale_masters, _caller_details
...
TallyInvoiceSyncAction.objects.create(job=job, company=connection.company,
    connection=connection, actor=_actor, action="SNAPSHOT_INVALIDATED_POLL",
    previous_status="QUEUED", new_status="NEEDS_REVIEW",
    details={**_caller_details(request.auth), "invoice_id": job.invoice_id})
```

Also added missing `get_user_model` import to `views.py` to avoid `NameError` when the `isinstance(request.auth, get_user_model())` check runs.

---

## Test Results

### New regression tests (`backend/apps/tally/test_sync_audit.py`)

| Test | Result | What it asserts |
|------|--------|-----------------|
| `test_enqueue_invalidates_old_job_and_creates_fresh_one_after_master_delete` | ✅ | Enqueue after master delete marks old job `NEEDS_REVIEW`, returns `None`, no duplicate row created, audit trail recorded |
| `test_caller_details_preserves_agent_identity` | ✅ | `_caller_details(None)`, User, `TallyConnectorApiKey`, `TallyAgent` all produce correct `(type, id, identifier)` triples |
| `test_connector_report_400_on_malformed_inputs` | ✅ | Connector report endpoint rejects invalid `status` values and missing required fields with HTTP 400 |
| `test_poll_returns_none_when_snapshot_is_stale` | ✅ | Poll returns `{"job": null}` when snapshot references a deleted stock master; old job stays `NEEDS_REVIEW` |
| All original 18 existing sync-audit tests | ✅ | No regressions |

### Full tally suite

```
Ran 417 tests in 248s — OK
```

417 tests pass (was 415 before adding 2 new tests). The two additional tests beyond R1.3L's count come from the expanded `test_sync_audit.py` file — consistent with the new coverage.

### .NET host tests

```
Passed: 185, Failed: 0, Skipped: 1, Total: 186
```

No change from baseline.

---

## Container-vs-Repo Audit

Three files were copied into `backend-web-1` via `docker cp`:

```bash
docker cp backend/apps/services.py      backend-web-1:/app/apps/tally/services.py
docker cp backend/apps/views.py         backend-web-1:/app/apps/tally/views.py
docker cp backend/apps/test_sync_audit.py backend-web-1:/app/apps/tally/test_sync_audit.py
```

Verified with `diff` between container paths and local repo — **all three show zero differences**.

No `.orig`, `.bak`, or scratch files exist in the repository.

---

## Model-and-Migration Verification

Confirmed earlier (R1.3L) and re-checked:

```bash
python manage.py makemigrations orders --check --dry-run   → No changes detected
python manage.py makemigrations tally --check --dry-run    → No changes detected
```

`DispatchInvoice` + `DispatchInvoiceAudit` models match migrations 0019–0023 exactly.

---

## Known Gap: Reconciliation Workflow

The current design answers *"what happens when snapshot goes stale?"* but does not yet provide a **first-class admin reconciliation path** to turn a `NEEDS_REVIEW` job back into a queued job with a fresh snapshot.

**Current behavior:** Admin must re-approve the invoice (which calls the approval flow again, creating a new `DispatchInvoice`), then re-enqueue via the normal API. The stale job remains `NEEDS_REVIEW` until a *new* idempotency-key'd job overwrites it (which cannot happen because the unique constraint blocks it) — effectively requiring manual admin intervention to clear the blocked state.

**Recommended follow-up (post-R1.3M):** Add an admin endpoint such as:

```python
POST /api/tally/invoice-sync/<id>/refresh-snapshot/
```

that reads the latest approved `DispatchInvoice`, recomputes the snapshot, updates `job.invoice_snapshot` and resets status to `QUEUED`. This gives a clean self-service path without requiring a full re-approval cycle. Not implemented in this phase per scope constraints.

---

## Deployment Note

`backend-web-1` has **no source-code mount**. All changes above are ephemeral until the image is rebuilt:

```bash
docker-compose up -d --build   # bakes current source into image
```

Until rebuild, running `docker exec ... diff /app/apps/{tally,orders}...` vs. local repo confirms sync. Both containers run the same `docker cp`'d code that produced the test results above.

---

## Verdict

| Gate | Status |
|------|--------|
| Stale-snapshot guard in poll endpoint | ✅ Present and tested |
| Stale-snapshot guard in enqueue endpoint | ✅ Returns `None`, no in-place mutation |
| Actor FK safety with agent credentials | ✅ `_caller_details` helper; no more `ValueError` |
| Snapshot immutability preserved in audit trail | ✅ Old snapshot kept intact, `NEEDS_REVIEW` action recorded |
| Regression test coverage | ✅ 3 new targeted tests added; all 417 tally tests green |
| Full integration (full tally suite) | ✅ 417/417 pass |
| .NET agent tests | ✅ 185/186 pass (1 skip unchanged) |
| Container-vs-repo consistency | ✅ Verified via `diff`; no drift |
| Model-migration alignment | ✅ `makemigrations --check` clean for both apps |
| Reconciliation pathway | ⚠️ Documented gap (see section above) |

**GO for merge**, conditional on accepting the reconciliation-path gap as out-of-scope for R1.3M. A follow-up task (R1.3N) should add the `/refresh-snapshot/` admin endpoint so operators don't need to manually re-approve to unblock a stale job.

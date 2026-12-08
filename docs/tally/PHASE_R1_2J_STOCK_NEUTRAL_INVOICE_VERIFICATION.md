# Phase R1.2J — Stock-Neutral Invoice Safety Gate (Django-side)

**Date**: 2026-11-07
**Author**: Agnes / opencode
**Status**: Implementation complete; controlled Tally import test **not yet performed**.

## Objective

Block production-safe operation of an `INVENTORY` invoice representation until a manually verified flag confirms that this particular Tally company accepts stock-neutral (accounting-only) invoices without altering inventory quantities. This follows on from R1.2I's GST sync work and R1.2G/J's discovery of unexplained 75-piece stock loss in a test company.

## Scope

| In scope | Out of scope |
|---|---|
| New diagnostic code for unverified stock neutrality | .NET Tally agent XML changes (tracked separately under R1.2L) |
| Readiness blocking when config has `invoice_representation=INVENTORY` without flag | Full Flutter UI checkbox (deferred until verified by operator workflow) |
| View-patch preservation of `stock_neutrality_verified` across saves | Live-company verification or any write to Tally outside authorized sandbox |
| Three Django regression tests covering unit, endpoint, and explicit-false paths | Removal of existing safety gates (`auto_invoice_sync_enabled`, etc.) |

## Evidence That Prompted This Gate

The read-only probe (`backend/scripts/r1_2g_probe_local_tally.ps1`) ran against the local test company (`guid = 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`) and surfaced two contradictory signals:

1. The `Gst Sale` voucher type reports `AFFECTSSTOCK=No`.
2. One historical `Gst Sale` voucher (VCHNO `86968`) moved stock despite that flag — `Juniour Shirt` units dropped from 1000 → 925 (75 pcs consumed).

This proves that *even though the voucher-type metadata claims no stock effect*,invoices emitted with `VCHENTRYMODE=Item Invoice` + `ALLINVENTORYENTRIES.LIST` (as current `.NET` builder does) can still change Tally inventory. The gate prevents re-triggering that behavior until we have independently verified what accounting-mode XML produces in this company.

## Changes Made

### 1. Diagnostic code added
`backend/apps/tally/diagnostics.py` (line ~71): `"stock_neutral_invoice_unverified"` added to `DIAGNOSTIC_CODES`.

### 2. Readiness blocker wired into service layer
`backend/apps/tally/services.py` (~lines 771–830, after fixing indentation drift caused by repeated edits):

```python
if config.get("invoice_representation", "").upper() == "INVENTORY":
    if not config.get("stock_neutrality_verified"):
        issues.append({
            "code": "stock_neutral_invoice_unverified",
            "message": ("Inventory Invoice representation affects Tally stock; "
                        "stock-neutral invoice representation has not been verified "
                        "in this Tally company."),
            "severity": "error",
            "action": ("Verify a stock-neutral Accounting Invoice in the test company "
                       "before enabling Inventory invoices."),
            "invoice_blocking": True,
        })
```

Also handled in `invoice_readiness()` so the error propagates cleanly.

### 3. Connection view preserves the flag across PATCH saves
`backend/apps/tally/views.py` — `AdminConnectionDetailView.patch()`:

- Fixed accidental de-indentation corruption around line 1438 (`config = {` lost its leading spaces during prior edit cycles).
- Added a preservative block so the explicit `invoice_representation` path keeps an existing `stock_neutrality_verified` value when the client omits it:

```python
if "stock_neutrality_verified" in raw:
    config["stock_neutrality_verified"] = bool(raw.get("stock_neutrality_verified"))
elif connection.accounting_config:
    config["stock_neutrality_verified"] = bool(connection.accounting_config.get("stock_neutrality_verified", False))
```

Without this, every PATCH would overwrite the flag and force operators to resend it with each save — a regression relative to the existing `voucher_numbering_verified` treatment.

### 4. Test harness updated
- `test_approval.py` setUp config now includes `"stock_neutrality_verified": True`.
- Three new regression tests added:
  - `test_inventory_representation_blocks_without_stock_neutrality_verification`
  - `test_inventory_representation_passes_after_stock_neutrality_verification`
  - `test_inventory_endpoint_block_survives_patch_without_explicit_flag`
- `test_auto_config.py` INVENTORY configs patched to include the flag so they keep representing valid pre-verification state.

### 5. Baseline results
```
pytest apps/tally/ -q
229 passed, 11 skipped, 110 warnings in 111.68s
```

## What Was NOT Done Here

| Item | Reason | Next step |
|---|---|---|
| Controlled Accounting Invoice import into local Tally | `TALLY_OUTBOUND_WRITES_ENABLED`, `TALLY_INVOICE_WRITES_ENABLED`, `TALLY_TEST_IMPORT_ENABLED` remain False | Requires explicit user authorization before any write |
| Exact `.NET` XML structure for accounting mode | DuckDuckGo returned zero docs; official help URL 404'd | Must be validated once import gate is enabled |
| Desktop agent reconfiguration to localhost | Agent is still pointed at `https://backendtest.xlapparals.in` | Explicit instruction required |
| Flutter UI for the flag | Not requested for R1.2J; operator sets via DB/API until UI design is finalized | Deferred |
| Removal of older safety gates (`auto_invoice_sync_enabled=False`, etc.) | Intentional — INVENTORY still needs stock-neutrality proof before unlocking | Remains blocked until both gates clear |

## Operational Contract

- Operators may set `stock_neutrality_verified=True` on a connection only **after** manually confirming that a stock-neutral accounting-mode invoice import in that exact Tally company does not move physical stock quantities.
- When `False`/absent, `invoice_representation=INVENTORY` remains blocked on readiness and auto-invoice routes continue to refuse creation regardless of other ready conditions.
- `voucher_numbering_verified` and `stock_neutrality_verified` share identical handling semantics (persist through PATCH, respected in readiness); this alignment is intentional for consistency.

## Risks & Cut Conditions

- **Risk**: Existing INVENTORY-test configs in repos/tests could silently revert to default (missing flag) unless explicitly updated. Mitigation: all known callers in the test suite were audited and updated.
- **Cut condition**: If a future controlled test shows INVENTORY-mode invoices DO modify stock in the test company, the flag becomes a stronger gate and `INVENTORY` may need to be deprecated entirely in favor of `ACCOUNTING`.
- **Shortcut**: No automated XML validator exists for accounting-mode; the flag relies on human confirmation. Upgrade path: add a small test-import harness gated behind `TALLY_TEST_IMPORT_ENABLED` once authorization is granted.

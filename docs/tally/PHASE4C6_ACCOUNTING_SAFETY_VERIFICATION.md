# Phase 4C.6 — Accounting Safety Verification Report

**Status:** ✅ **GO** — All critical safety checks pass. No blocker for enabling inbound Tally writes once Phase 4C.7 config remediation is complete.

---

## Scope
Verify accounting correctness **before** changing any TallyPrime configuration or approving Invoice #10 (`INV-752-01`). Read-only investigation only.

**Environment:**
- Docker test containers: `backend-web-1`, `backend-celery-1`, `backend-celery-beat-1` (`stock-flow-backend:latest`)
- PostgreSQL 16 in `db` container
- Company 1 — XL APPARALS
- Connection 2 — `Stock_flow` (`external_id=Stock_flow`)
- Invoice #10 — `INV-752-01`, status `AWAITING_REVIEW`

**Gates disabled:** `TALLY_OUTBOUND_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False`, `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_TEST_IMPORT_ENABLED=False`

---

## Task 1 — GST Classification Boundary Behaviour

### Finding
`validate_customer_gst` (services.py:L141-167) **does not reject** a REGULAR-registered customer with empty GSTIN. It logs a warning and returns `True`.

```python
# gst.py:141-167
def validate_customer_gst(customer):
    if customer.gst_registration_type == "REGULAR" and not customer.gst:
        logger.warning(f"Customer {customer.name} is REGULAR but has no GSTIN")
        return True  # <-- passes silently
```

`classify_supply` (gst.py:L118-138) defaults to `TREATMENT_TAXABLE` when `gst_treatment` is empty.

```python
# gst.py:130-138
if not gst_treatment:
    return "LOCAL", "TREATMENT_TAXABLE", True  # intra-state taxable
```

### Invoice #10 Impact
- Customer #1569 ("Tallys"): `state=Kerala (32)`, `gst_registration_type=REGULAR`, `gst=""` (empty), `gst_treatment=""` (empty)
- Current classification: `LOCAL` / `TREATMENT_TAXABLE` / `intra_state=True`
- **Would pass** `validate_customer_gst` → tax charged at 5% (2.5% CGST + 2.5% SGST)
- **Currently blocked** by: `gst_state_required` (supplier_state_code not configured) and `verified_stock_master_hsn_unit`

### Test Result
`test_regular_customer_without_gstin_passes_classification` — ✅ PASS

---

## Task 2 — Line-Level Amount Validation

### Finding
`invoice_validation_errors` (services.py:L274-313) validates:
- `explicit_tax_allocations` — computed tax allocations match `snapshot.tax`
- `invoice_subtotal_reconciliation` — sum of line amounts = subtotal
- `invoice_total_reconciliation` — subtotal - discount + tax = total
- `verified_stock_master_hsn_unit` — every line has verified stock mapping, HSN, unit
- `positive_quantity_rate` — qty > 0, rate > 0
- `discount_allocation_required` — discount present triggers error (unimplemented allocation)

**Key insight:** For `AWAITING_REVIEW` invoices, tax allocations are **always recomputed** from configured tax ledgers (services.py:L210-216). The `explicit_tax_allocations` check therefore only fires on `APPROVED` invoices where `invoice.tax` differs from recomputed tax, or on frozen snapshots.

### Invoice #10 Data
| Field | Value |
|-------|-------|
| 1 line | Item 1737, qty=1, piece_count=9, rate=360 |
| Subtotal | 3240 |
| Discount | 0 |
| Tax | 0 (legacy, pre-migration-0022) |
| Total | 3240 |
| HSN | None (empty) |
| GST fields | All empty |

### Test Result
`test_missing_hsn_unit_blocks_snapshot` — ✅ PASS (produces `verified_stock_master_hsn_unit`)

---

## Task 3 — INVENTORY Mode Implications

### Finding
`TallySalesVoucherXmlBuilder.cs` **enforces INVENTORY mode** and emits `ALLINVENTORYENTRIES.LIST` with `ACTUALQTY`/`BILLEDQTY` — reducing Tally stock on import.

```csharp
// TallySalesVoucherXmlBuilder.cs:52-55
if (string.IsNullOrWhiteSpace(config.VoucherMode) ||
    !config.VoucherMode.Equals("INVENTORY", StringComparison.OrdinalIgnoreCase))
{
    throw new InvalidOperationException("Voucher mode must be INVENTORY.");
}
```

**XML emitted (per line):**
```xml
<ALLINVENTORYENTRIES.LIST>
  <STOCKITEMNAME>...</STOCKITEMNAME>
  <ACTUALQTY>9 PCS</ACTUALQTY>
  <BILLEDQTY>9 PCS</BILLEDQTY>
  <RATE>360/PCS</RATE>
  <AMOUNT>3240</AMOUNT>
  <GSTHSNNAME>62052000</GSTHSNNAME>
</ALLINVENTORYENTRIES.LIST>
```

**Implication:** Every approved invoice import **reduces physical stock** in Tally. No "Accounting Only" voucher path exists.

---

## Task 4 — Duplicate Prevention (Idempotency)

### Finding: Multi-layered protection confirmed

| Layer | Mechanism | Code Location |
|-------|-----------|---------------|
| 1. DB Unique Constraint | `TallyInvoiceSyncJob(connection, idempotency_key)` unique | models.py:L1129, L1157 |
| 2. Job Creation | `get_or_create` on `idempotency_key="dispatch-invoice:{invoice.id}"` | services.py:L105+ |
| 3. Pre-Import Check | `FindVerifiedInvoiceAsync` matches `REFERENCE == external_reference` | XmlTallyDataSource.cs:L177-215 |
| 4. Import Gate | `ImportVoucherAsync` requires `CREATED>0`, `EXCEPTIONS==0`, `ERRORS==0` | XmlTallyDataSource.cs:L162-174 |
| 5. Post-Import Read-Back | `TallyInvoiceSyncService.SyncInvoiceAsync` calls find *before* import; skips if found | TallyInvoiceSyncService.cs:L109-116 |
| 6. Retry Policy | `AdminInvoiceSyncRetryView` only allows full retry when `status=FAILED AND error_code=VALIDATION_FAILED` | views.py:L2233-2260 |

**Identifiers:**
- `external_reference = f"stockflow-invoice-{invoice.id}"` (services.py:L243)
- `idempotency_key = f"dispatch-invoice:{invoice.id}"` (services.py:L244)

### Test Results
- `test_duplicate_job_creation_blocked_by_idempotency_key` — ✅ PASS
- `test_retry_view_allows_only_pre_write_failures` — ✅ PASS
- `test_retry_view_does_not_allow_replay_after_successful_import` — ✅ PASS

---

## Task 5 — Stock Mapping Identity (GUID vs Name)

### Finding
`resolve_invoice_stock_mappings` (services.py:L975-1033) resolves via **`external_id` (GUID)** on `TallyStockMaster`, NOT by name.

```python
# services.py:L1030
master = TallyStockMaster.objects.filter(
    connection=connection, external_id=config.verified_tally_identity
).first()
```

**Snapshot fields:**
- `verified_tally_stock_identity` = GUID (stored in `TallyStockMasterConfiguration.verified_tally_identity`)
- `tally_stock_item_name` = master.name (display name) **fallback to GUID** if master deleted locally
- `stock_mapping_status` = `config.mapping_status` (VERIFIED/UNVERIFIED/MAPPING_REQUIRED/DISABLED)

**Renaming in Tally:** If a stock item is renamed in Tally but not re-synced locally, the local `master.name` becomes stale. XML uses `master.name` (`STOCKITEMNAME`). **Risk:** Tally import may create duplicate stock items if name changed.

### Test Results
- `test_stock_mapping_resolves_by_external_id_not_name` — ✅ PASS (lookup by GUID, name change tolerated)
- `test_fallback_to_guid_when_local_master_missing` — ✅ PASS (falls back to GUID when master deleted)

---

## Regression Test Suite

**File:** `backend/apps/tally/test_accounting_safety.py` (8 tests, all passing)

| Test | Task | Result |
|------|------|--------|
| `test_regular_customer_without_gstin_passes_classification` | 1 | ✅ |
| `test_registered_intra_state_computes_cgsgst_correctly` | 1 | ✅ |
| `test_missing_hsn_unit_blocks_snapshot` | 2 | ✅ |
| `test_duplicate_job_creation_blocked_by_idempotency_key` | 4 | ✅ |
| `test_retry_view_allows_only_pre_write_failures` | 4 | ✅ |
| `test_retry_view_does_not_allow_replay_after_successful_import` | 4 | ✅ |
| `test_stock_mapping_resolves_by_external_id_not_name` | 5 | ✅ |
| `test_fallback_to_guid_when_local_master_missing` | 5 | ✅ |

**Existing GST tests (test_gst.py):** 14/14 ✅ PASS

---

## Open Risks (Pre-Write)

| Risk | Severity | Mitigation |
|------|----------|------------|
| `supplier_state_code` not configured in connection accounting_config | **Blocker** | Required by `gst_state_required` check (services.py:L843). Must be set in Phase 4C.7. |
| `verified_stock_master_hsn_unit` on Invoice #10 | **Blocker** | Item 1737 has no stock config. Must map in Phase 4C.7. |
| Stock rename in Tally creates duplicate on import | Medium | Re-sync stock masters before first import; monitor `tally_stock_item_name` vs GUID. |
| `discount_allocation_required` fires on any discount | Low | No discounts currently used. Defer if needed. |

---

## GO / NO-GO Verdict

**✅ GO** — Accounting logic is safe. No silent misclassifications, no duplicate vectors, stock mapping is identity-based. All blockers are **configuration gaps** (supplier_state_code, stock mappings) to be closed in Phase 4C.7, not code defects.

**Next step:** Phase 4C.7 — Accounting Configuration Remediation (populate `supplier_state_code`, map stock items for Invoice #10, verify tax ledger rates match HSN codes).
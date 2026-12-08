# PHASE 4A — Backend Configuration Audit (Read-Only ORM Inspection)

**Status:** Complete. Read-only Django ORM inspection against the running Docker backend (`backend-web-1` → `backend-db-1`, PostgreSQL 16). No database records modified, no Tally masters/vouchers created or changed, no production configuration changed, no secrets disclosed (password hashes omitted).

**Inspected at:** 2026-11-07 ~16:00 UTC (container clock).

---

## 1. Method and Continuity

This audit continues the prior inspection; Phase 1 was **not** re-run.

| Step | Script | Result file | Outcome |
|------|--------|-------------|---------|
| Prior full inspection | `tally_inspect.py` | `tally_audit.txt` (314 lines) | COMPLETE |
| Follow-up ORM checks | `tally_inspect2.py` | `tally_audit2.txt` (1 line) | FAILED — stopped after printing `TallyConnectorApiKey` field names |
| Resumed remaining checks | `tally_inspect3.py` | `tally_audit3.txt` (63 lines) | COMPLETE |

- Execution route reused from the prior session: script copied into the web container and executed via
  `docker compose exec -T -e PYTHONPATH=/app web python /tmp/tally_inspect3.py`.
- All statements were `all()`, `filter()`, and `count()` reads. The only observed writes in the timeframe (`TallyConnectorApiKey.last_used_at = 16:00:11Z`) come from the connector authenticating, not from this inspection.
- Environment: Django 5.2.14 / Python 3.12; `backend-web-1` Up, `backend-db-1` healthy, `backend-redis-1` healthy.

---

## 2. Connection Inventory (`TallyCompanyConnection`)

| Field | Conn id=1 | Conn id=2 |
|-------|-----------|-----------|
| Brand | XL APPARALS (id=1) | XL APPARALS (id=1) |
| `external_id` | `xlapparals` | `Stock_flow` |
| `name` | *(empty)* | `Stock_flow` |
| `status` | **PENDING** | **CONNECTED** |
| `is_enabled` | True | True |
| `is_test_company` | False | False |
| `auto_invoice_sync_enabled` | False | False |
| `verified_company_identifier` | *(empty)* | *(empty)* |
| `test_connector_identifier` | *(empty)* | *(empty)* |
| `accounting_config_state` | **INCOMPLETE** | **NEEDS_REVIEW** |
| `last_sync_at` | — | 2026-11-07 10:25:02Z |
| `connector_last_seen_at` | — | 2026-11-07 15:27:10Z |
| `last_successful_sync_at` | — | 2026-11-07 10:25:06Z |
| `last_error` | *(empty)* | *(empty)* |

Two connections exist for the same brand. Conn 1 (`xlapparals`) is a legacy/incomplete target; conn 2 (`Stock_flow`) is the active one but requires review.

---

## 3. Stored Accounting Configuration (`accounting_config` JSON)

**Conn id=1 (`xlapparals`)**
```json
{
  "tax_ledgers": [],
  "voucher_mode": "INVENTORY",
  "party_ledger_required": true
}
```

**Conn id=2 (`Stock_flow`)**
```json
{
  "unit": "pcs",
  "tax_ledgers": [],
  "sales_ledger": "Trends",
  "voucher_mode": "INVENTORY",
  "voucher_type": "Sales",
  "supplier_state": "Kerala",
  "supplier_state_code": "32",
  "party_ledger_required": true
}
```

Observations:
- No `invoice_stock_master_id` is set on either connection.
- `tax_ledgers` is empty on both.
- Conn 2 selects `Trends` as sales ledger — but `Trends` is imported as a **customer** ledger under `Current Assets/Sundry Debtors/Nirar` (GSTIN `32AAAFX2362C1ZP`), not a Sales Accounts ledger.
- No `voucher_mode` other than `INVENTORY` is configured.

---

## 4. Readiness Gate Results (`accounting_config_readiness`)

**Conn id=1 `xlapparals` — ready = False**

| Severity | Code | Finding |
|----------|------|---------|
| error | `company_identity_not_verified` | Tally company identity has not been verified. |
| error | `voucher_type_missing` | Voucher type is required. |
| error | `sales_ledger_missing` | Sales ledger is required. |
| error | `default_unit_missing` | Default inventory unit is required. |
| error | `supplier_state_code_missing` | Supplier GST state code is required. |
| warning | `tax_ledgers_missing` | No tax ledgers configured (allowed only for exempt/nil/non-GST). |

**Conn id=2 `Stock_flow` — ready = False**

| Severity | Code | Finding |
|----------|------|---------|
| error | `company_identity_not_verified` | Tally company identity has not been verified. |
| error | `voucher_type_not_inventory` | `Sales` is not marked as an inventory voucher in Tally. |
| error | `voucher_numbering_unverified` | `Sales` must use automatic invoice numbering. |
| error | `sales_ledger_classification_invalid` | Sales ledger `Trends` is not under a Sales/income ledger group. |
| warning | `tax_ledgers_missing` | No tax ledgers configured (allowed only for exempt/nil/non-GST). |

Both connections fail the readiness gate. Conn 2 is closer to usable but blocked on four errors.

---

## 5. Connector Agents and API Keys

### 5.1 `TallyAgent` (connector registrations)

| Field | Value |
|-------|-------|
| Rows | **1** |
| `identifier` | `3b298685-dfc5-4fd3-b8a7-db10a278a405` |
| `connection` | id=1 (`xlapparals`) |
| `token_prefix` | *(empty)* |
| `registered_at` / `last_seen_at` | `None` / `None` |
| `is_active` | True |
| `revoked_at` | `None` |

- The connector identifier observed in Phase 3C (`fdf9b07a-3fbc-4a82-839c-890210d0cd8b`) is **not present** in this database.
- The single agent row is half-provisioned: active but never issued a token or seen.
- Conn 2 (`Stock_flow`) has **no** agent row.

### 5.2 `TallyConnectorApiKey` (read-only; hashes omitted)

| id | name | company | key_prefix | expires_at | last_used_at | revoked_at | active |
|----|------|---------|-----------|------------|--------------|------------|--------|
| 3 | `xltest` | XL APPARALS | `7b0613935553` | None | 2026-11-07 16:00:11Z | None | **True** |
| 2 | `xltest` | XL APPARALS | `f506d56c0d20` | 2026-10-26 01:11:43Z | 2026-10-25 10:00:14Z | None | False (expired) |
| 1 | `xltest` | XL APPARALS | `3a8c1fb32e3f` | 2026-10-25 19:07:57Z | 2026-10-25 01:11:22Z | 2026-10-25 01:11:43Z | False (revoked) |

- Exactly one active key (id=3), no expiry, last used by the connector at 16:00:11Z.
- All keys belong to brand XL APPARALS; none is scoped to conn 2.

---

## 6. Imported Tally Masters (conn 2)

| Model | Rows | Notes |
|-------|------|-------|
| `TallyVoucherType` | 24 | All `numbering_method = "Default"`; all `is_inventory_voucher = False` (including `Sales`, id=22) |
| `TallyLedger` | 31 | 20 flagged `is_customer=True`; all 20 linked to `Customer` rows (0 unlinked, 0 dangling) |
| `TallyLedgerGroup` | 43 | Root and nested duplicates observed (e.g. `Capital Account` ids 6/15, `Sundry Debtors` 3/40, `Sales Accounts` 10/35) |
| `TallyUnitOfMeasure` | 2 | `no.`, `pcs` |
| `TallyStockMaster` | **0** | No stock items imported |
| `TallyStockMasterConfiguration` | **0** | No item→master mappings configured |

Relevant ledger detail:
- Sales Accounts group: `Hello`, `Local Sale`, `Testtt` (all `is_customer=False`).
- `Trends` (configured sales ledger): `is_customer=True`, group path `Current Assets/Sundry Debtors/Nirar`, GSTIN `32AAAFX2362C1ZP`, closing `-1000.00`.
- Supplier: `Saad` under `Current Liabilities/Sundry Creditors`.
- No CGST/SGST/IGST ledger rows exist.

**Caveat:** every imported voucher type has `is_inventory_voucher=False`, which suggests the import/parsing layer may not populate that flag. The readiness error is real against stored data, but the root cause should be confirmed in the importer before changing Tally masters.

---

## 7. Sync State

### 7.1 `TallySyncRun`

| id | status | source snapshot | ledgers (recv/total) | vouchers (recv/total) | batches (recv/exp) |
|----|--------|-----------------|----------------------|-----------------------|--------------------|
| 103 | COMPLETED | 2026-11-07 10:25:00Z | 31/31 | 16/16 | 1/1 |
| 102 | SUPERSEDED | 2026-11-07 10:13:37Z | 1/1 | — | 1/1 |
| 101 | SUPERSEDED | 2026-11-05 11:40:56Z | 1/1 | — | 1/1 |
| 100 | SUPERSEDED | 2026-11-05 11:39:52Z | 1/1 | — | 1/1 |
| 99 | SUPERSEDED | 2026-11-04 14:00:16Z | 1/1 | — | 1/1 |

Run 103 detail: connection `Stock_flow`, agent `None`, `errors = []`, completed 10:25:06Z. Voucher batch: id=30, index=0, records=16, payload hash `862f45faa3f5…`, received 10:25:05Z. Snapshot accounting is internally consistent.

### 7.2 Sync jobs

- `TallyInvoiceSyncJob`: **no rows** (none pending, none failed, no reconciliation-only jobs).
- `TallyLedgerSyncJob`: **no rows**.
- Nothing has been submitted to Tally through the invoice sync pipeline.

---

## 8. Invoice State (`DispatchInvoice`)

- Total invoices: **10**, all `review_status = AWAITING_REVIEW`, all with no `approved_tally_snapshot`.

| Invoice | Subtotal | Tax | Total |
|---------|----------|-----|-------|
| INV-604-01 | 48,330.00 | 0.00 | 48,330.00 |
| INV-740-01 | 40,950.00 | 0.00 | 40,950.00 |
| INV-741-01 | 1,440.00 | 0.00 | 1,440.00 |
| INV-742-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-744-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-747-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-748-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-749-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-751-01 | 3,240.00 | 0.00 | 3,240.00 |
| INV-752-01 | 3,240.00 | 0.00 | 3,240.00 |

All invoices are tax-free (0.00 tax), consistent with the missing tax ledgers.

---

## 9. Findings

### Blocking

| # | Finding | Evidence |
|---|---------|----------|
| 1 | Company identity not verified on the active connection | `verified_company_identifier` empty; readiness `company_identity_not_verified` |
| 2 | Stored `Sales` voucher type fails inventory/numbering checks | `TallyVoucherType` id=22: `is_inventory_voucher=False`, `numbering_method="Default"` |
| 3 | Configured sales ledger `Trends` is a customer (Sundry Debtor) ledger | `TallyLedger` id=29, `is_customer=True`, group `Current Assets/Sundry Debtors/Nirar` |
| 4 | No stock masters imported / no item mappings configured | `TallyStockMaster` = 0, `TallyStockMasterConfiguration` = 0 |
| 5 | No tax ledgers configured | `accounting_config.tax_ledgers = []` on both connections; no tax ledger rows |

### Non-blocking / observations

- Conn 1 `xlapparals` is incomplete (PENDING) and unused; the only agent row points at it but was never registered.
- The connector identifier from Phase 3C is absent from this DB; the connector unit observed live is not registered here (likely targets a different backend/DB).
- Duplicate ledger-group paths exist (root + nested copies).
- One active API key with no expiry (`id=3`); rotate/scope per environment if required by policy.
- Imported voucher types are uniformly `is_inventory_voucher=False`, so verify importer behavior before altering Tally configuration.

---

## 10. GO / NO-GO Recommendation

**NO-GO** for Tally invoice synchronization on this backend configuration.

Reasons: identity unverified, sales voucher mapping fails inventory/numbering gates, sales ledger is misclassified, no stock masters/mappings, and no tax ledgers.

### Conditions to reach GO

1. Verify the Tally company identity on conn 2 (`verified_company_identifier`).
2. Import or correct an inventory-capable `Sales` voucher type with automatic numbering (or fix the importer that stores `is_inventory_voucher`/`numbering_method`).
3. Set `sales_ledger` to a ledger under Sales Accounts (e.g. `Local Sale`), not `Trends`.
4. Import Tally stock masters and configure `TallyStockMasterConfiguration` (including `invoice_stock_master_id` if using a shared item).
5. Add CGST/SGST/IGST ledgers or explicitly confirm non-GST/exempt supplies.
6. Register the connector/agent against conn 2 and confirm a scoped API key.
7. Re-run this read-only ORM audit and the readiness gate; both must pass before any invoice approval.

**Do not approve or sync invoices until all conditions above are met.**

---

## 11. Evidence

| Artifact | Location | Contents |
|----------|----------|----------|
| Prior full inspection | `/tmp/tally_audit.txt` (container) / temp workspace | Connections, agents, masters, jobs, invoices, readiness |
| Prior follow-up attempt | `/tmp/tally_audit2.txt` (container) | Incomplete (field list only) |
| Resumed ORM checks | `tally_audit3.txt` (temp workspace) | API keys, agent lookup, ledger link counts, run 103 batches |
| Scripts | `tally_inspect.py`, `tally_inspect2.py`, `tally_inspect3.py` | Read-only Django ORM inspection |

No writes were issued by any inspection script. No Tally masters or vouchers were created or modified.

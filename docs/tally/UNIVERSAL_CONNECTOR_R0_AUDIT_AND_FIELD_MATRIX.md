# Universal TallyPrime Connector — R0 Audit and Field Matrix

Status: R0 complete, read-only  
Date: 2026-11-09  
Scope: StockFlow Universal TallyPrime Connector specification  
Write actions: none. No Tally master changes, no master sync, no invoice import, no DB writes, no migrations, no gate changes.

## 1. Executive summary

StockFlow has a working single-voucher-type invoice sync path with strong GST and stock-mapping readiness checks, but it is not yet a universal connector.

The main blockers are:

1. Optional Sales vouchers are absent end-to-end: backend model, outbound payload, XML builder, status model, read-back, finalization detection, and UI.
2. Voucher and ledger selection is a single connection-level configuration. There is no rule/profile layer for B2B vs B2C, intra-state vs inter-state, customer class, item class, or priority/conflict resolution.
3. The live connection is not invoice-ready: `sales_ledger` points to a customer ledger (`Trends`), no tax ledgers are configured, voucher numbering is inconclusive, all stock mappings are unverified, and imported stock masters lack HSN and sometimes unit.
4. The agent read-back is too thin to prove optional/pending/finalized state or safe idempotency.
5. There is no automatic pending-to-finalized reconciliation workflow.

Already sound and worth preserving:

- GST classification errors are included in invoice validation at `backend/apps/tally/services.py:321`.
- Approval calls `invoice_readiness` and rejects blocking issues at `backend/apps/orders/views.py:1862`.
- Outbound server gates are all `False` at runtime.
- One stale connection (`id=1`, `xlapparals`) exists but is `PENDING`; it is still `is_enabled=True`.
- No invoice sync jobs currently exist.

## 2. Verified runtime baseline

Read-only evidence collected with Django shell queries and source reads.

### 2.1 Connections

| ID | Name | External ID | Company ID | Status | Enabled | Test company | Auto invoice sync |
|---:|---|---|---:|---|---|---|---|
| 1 | xlapparals | `1` | 1 | PENDING | True | False | False |
| 2 | Stock_flow | `Stock_flow` | 1 | CONNECTED | True | False | False |

Both connections belong to company `1`. Connection 1 is enabled while pending; fallback connection selection in `enqueue_dispatch_invoice` orders by `id` and does not filter on `status`, so status-aware selection is required.

### 2.2 Runtime safety gates

| Setting | Runtime value |
|---|---|
| `TALLY_OUTBOUND_WRITES_ENABLED` | False |
| `TALLY_INVOICE_WRITES_ENABLED` | False |
| `TALLY_TEST_IMPORT_ENABLED` | False |
| `TALLY_LEDGER_WRITES_ENABLED` | False |

### 2.3 Connection 2 accounting configuration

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

State: `NEEDS_REVIEW`.

### 2.4 Imported data

| Data | Count | Notes |
|---|---:|---|
| Ledgers | 31 | `Trends` is under `Current Assets/Sundry Debtors/Nirar`, party type `CUSTOMER`. `Local Sale` is under `Sales Accounts`. |
| Voucher types | 24 | `Sales` reports numbering method `Default`; inventory capability is `None`/unreported. |
| Stock masters | 5 | All 5 have no HSN; 3 have no base unit; no verified stock mappings. |
| Stock configurations | 0 | No verified stock mapping exists. |
| Invoice sync jobs | 0 | No queued, claimed, or historical jobs. |

### 2.5 Invoice 10 readiness sample

Read-only `invoice_readiness` result: `ready=False`.

Blocking items:

| Code | Severity | Meaning |
|---|---|---|
| `voucher_numbering_unverified` | warning, invoice-blocking | Voucher type `Sales` reports `Default`, so automatic numbering is not proven. |
| `sales_ledger_classification_invalid` | error | `Trends` is a customer ledger, not a Sales/income ledger. |
| `intra_state_cgst_sgst` | error | Intra-state supply needs CGST/SGST ledgers; none are configured. |
| `stock_mapping_incomplete` | error | Invoice lines lack verified stock master, HSN, or unit. |

Additional warnings include inventory-capability unverified, zero stock mapping coverage, missing HSN/unit, and missing tax ledgers.

## 3. Field matrix

Status key: Verified = implemented and observed; Partial = implemented with a material gap; Missing = not implemented; Data gap = code path exists but live Tally data is insufficient.

| Requirement | Backend | .NET / Tally XML | Flutter / UI | Status | Gap / action |
|---|---|---|---|---|---|
| Tally company identity | `TallyCompanyConnection.external_id`, `name`, `verified_company_identifier` | `CompanyInfo`, `SVCURRENTCOMPANY`, `TallyCompanyIdentifier` | Connection dropdown | Verified | Enforce GUID/company identity per profile before writes. |
| Company GUID / stable identity | `verified_company_identifier` | `CompanyInfo.Guid` | Not exposed | Partial | Require verified identity for every profile and job. |
| Customer / party ledger | `TallyLedger.customer_id`, `customer.tally_ledger_id`, job `ledger` | `OutboundInvoice.LedgerName`, `PARTYLEDGERNAME` | Customer mapping screen | Verified | Keep confirmed mapping requirement. |
| Customer GSTIN | `TallyLedger.gstin`, customer GST | `CustomerGstin`, `PARTYGSTIN` | Customer mapping | Verified | Validate registration type and GSTIN state. |
| Place of supply / supply state | Derived by GST service from customer/company state | `PlaceOfSupply`, `GSTDETAILS.LIST` | Supplier state in accounting config | Partial | Make customer state/place of supply explicit per rule and surface conflicts. |
| Sales ledger | `accounting_config.sales_ledger` | `SalesLedger`, `LEDGERENTRIES.LIST` | Accounting screen | Partial | Single global ledger only; live value is invalid (`Trends`). |
| Voucher type | `accounting_config.voucher_type` | `VoucherType`, `VCHTYPE`, `VOUCHERTYPENAME` | Accounting screen | Partial | Single global voucher type; no per-class/rule selection. |
| Voucher mode | `accounting_config.voucher_mode` | `VoucherMode`, builder requires `INVENTORY` | Accounting screen | Verified | Inventory-only path; non-inventory mode is blocked. |
| Optional Sales voucher | None | No `ISOPTIONAL`; no pending/final fields | None | Missing | P0: model, payload, XML, read-back, status, UI all absent. |
| Voucher numbering | `TallyVoucherType.numbering_method`, `voucher_numbering_verified` | No numbering read-back | Manual confirmation | Partial | `Default` is inconclusive; read-back or explicit confirmation required. |
| Voucher inventory capability | `TallyVoucherType.is_inventory_voucher` | `ISINVENTORY` not read back reliably | Not exposed | Partial | Runtime value is `None`; use explicit tri-state capability. |
| Invoice identity | `DispatchInvoice.invoice_number`, job `invoice_number` | `InvoiceNumber`, `ExternalReference`, `GUID`, `REFERENCE` | Invoice sync screen | Verified | Define idempotency key for optional and regular vouchers. |
| Invoice date | Frozen snapshot | `DATE`, `VoucherDate` | Invoice sync screen | Verified | Keep frozen date; do not re-read mutable source. |
| Stock item | `TallyStockMasterConfiguration.verified_tally_identity` | `StockItemName`, `STOCKITEMNAME` | Stock configuration screen | Verified path, data gap | 0 verified mappings; all lines block. |
| Unit of measure | `accounting_config.unit`, stock `unit`, line `unit` | `ACTUALQTY`, `BILLEDQTY`, `RATE` unit suffix | Stock/accounting screens | Partial | 3 of 5 stock masters lack unit; invoice lines cannot sync. |
| HSN/SAC | Stock `hsn`, line `hsn` | `GSTHSNNAME` | Stock master display | Partial | All 5 imported stock masters lack HSN. |
| GST classification | Snapshot classification from GST service | `SupplyClassification`, `GSTDETAILS.LIST` | Readiness details | Verified | Hard errors reach validation/approval; preserve. |
| Tax ledgers | `accounting_config.tax_ledgers` | `OutboundTaxAllocation.Ledger`, `LEDGERENTRIES.LIST` | Accounting screen tax rows | Partial | Live list is empty; intra-state invoice blocks. |
| Tax rate / amount | Snapshot `tax_allocations` | `TaxAllocations` | Readiness details | Verified | Must reconcile to invoice total. |
| Discounts and line adjustments | Snapshot flags | Not supported | Not exposed | Partial | Non-zero discount/tax on line is blocked; no allocation workflow. |
| Rounding / currency | Decimal amounts; currency not explicit in outbound | XML amounts formatted `0.00` | Not exposed | Partial | Assumes INR; document and validate if multi-currency is ever required. |
| Pending / finalized state | Not modeled | No read-back state | No tabs or filters | Missing | P0: required for optional Sales vouchers. |
| Reconciliation | Manual test-import reconciliation | Limited `TallyVoucherReadBack`: identifier, number, date | Reconcile dialog | Partial | No automatic optional finalization or read-back of voucher flags. |
| Mapping priority / conflicts | None | N/A | None | Missing | P0: no rule priority, overlap detection, or conflict diagnostic. |
| Config audit / verification | `accounting_config_state`, management audit | N/A | Accounting screen | Partial | No per-rule verification history or effective-date audit. |
| Outbound write gates | Four settings, all false at runtime | N/A | Disabled banner | Verified | Keep off until R1 test-company sign-off. |
| Auto sync trigger | `auto_invoice_sync_enabled` checked after approval | N/A | Not exposed per rule | Partial | Only approval-time trigger; no scheduled sweep; both connections disabled. |

## 4. Verified code-level findings

### 4.1 Backend

- `TallyCompanyConnection` uniqueness is `(company, external_id)` at `backend/apps/tally/models.py:55`. Multiple connections per brand are allowed.
- `accounting_config` is a free-form JSON field with a single `voucher_type` and `sales_ledger` at `backend/apps/tally/models.py:39`.
- `TallyInvoiceSyncJob` statuses are `MAPPING_REQUIRED`, `READY`, `QUEUED`, `CLAIMED`, `PROCESSING`, `VALIDATION_ONLY`, `SYNCED`, `FAILED`, `NEEDS_REVIEW` at `backend/apps/tally/models.py:1104`. There is no pending/finalized optional state.
- `TallyStockMasterConfiguration` supports item/category mapping, HSN, unit, verified stock identity, and mapping status at `backend/apps/tally/models.py:539`.
- `invoice_validation_errors` blocks missing config, non-inventory mode, missing customer ledger, empty lines, stock conflicts, line reconciliation, discounts, tax allocation mismatch, stock/HSN/unit gaps, and GST classification errors at `backend/apps/tally/services.py:283`.
- `gst_classification_errors` returns the hard-error set from `classify_invoice_gst` at `backend/apps/tally/services.py:894`.
- `voucher_numbering_issue` treats missing/`Default` numbering as unverified and requires explicit confirmation at `backend/apps/tally/services.py:346`.
- `sales_ledger_classification` rejects customer/Sundry Debtors ledgers and requires Sales or income ancestry at `backend/apps/tally/services.py:325`.
- `enqueue_dispatch_invoice` validates the frozen snapshot and appends sales-ledger and numbering errors at `backend/apps/tally/services.py:142`.
- Approval freezes stock mappings and GST, then rejects any readiness blocker at `backend/apps/orders/views.py:1860`.
- Auto sync is only enqueued after approval when `auto_invoice_sync_enabled` is true at `backend/apps/orders/views.py:1888`; there is no Celery auto-queue task for invoices.

### 4.2 .NET agent

- `OutboundInvoice` has no optional-voucher flag and no pending/final state at `tally-agent/src/StockFlowTallyAgent.Core/Models/OutboundInvoice.cs`.
- `TallySalesVoucherXmlBuilder` requires `INVENTORY` mode, requires HSN/unit, reconciles line and tax totals, and emits a regular invoice voucher at `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs:19`.
- The builder emits no `ISOPTIONAL` element or equivalent at `TallySalesVoucherXmlBuilder.cs:58`.
- `TallyVoucherReadBack` contains only voucher identifier, number, and date; it cannot prove optional/pending/finalized state.
- XML import handling accepts `CREATED`, `EXCEPTIONS`, and `ERRORS` only; no optional voucher outcome state.
- No optional-voucher UI or status filter exists in `mobile/lib/features/tally/tally_invoice_sync_screen.dart`.

## 5. Gap register

### P0 — must be resolved before any universal-connector write

| ID | Gap | Evidence | Required outcome |
|---|---|---|---|
| P0-01 | Optional Sales voucher absent end-to-end | No model, payload, XML, read-back, status, or UI support | Full optional lifecycle with explicit pending/finalized states and safe reconciliation. |
| P0-02 | No rule/profile layer for voucher and ledger selection | Single `voucher_type` and `sales_ledger` in `accounting_config` | Priority-based rules for customer class, GST registration, supply type, and item class, with conflict detection. |
| P0-03 | Live config is unsafe | `sales_ledger=Trends` (customer), empty tax ledgers, numbering `Default` | Block writes until all readiness blockers clear; do not auto-guess replacements. |
| P0-04 | No pending/finalized reconciliation | Manual test-import only; thin read-back | Detect pending optional vouchers, finalize or reconcile explicitly, never mark `SYNCED` prematurely. |
| P0-05 | Idempotency undefined for optional/final states | `REMOTEID=ExternalReference` only | Define stable request key and duplicate handling across retries and finalization. |

### P1 — required for the universal connector, can follow P0 design

| ID | Gap | Evidence | Required outcome |
|---|---|---|---|
| P1-01 | Voucher inventory capability is unreported | `is_inventory_voucher=None`; warning only | Explicit verified tri-state and blocking rule for inventory invoices. |
| P1-02 | Connection fallback ignores status | `enqueue_dispatch_invoice` orders by `id`, filters only `is_enabled` | Select only `CONNECTED`/verified connections; surface ambiguity. |
| P1-03 | No mapping conflict / priority UX | No rule model or conflict diagnostics | Show overlaps, precedence, and effective configuration before write. |
| P1-04 | Live master data incomplete | 0 stock configurations; 5 without HSN; 3 without unit | Guided mapping and master-data remediation; no silent defaults. |
| P1-05 | Tax ledger selection is a flat list | `tax_ledgers=[]`; no rate/class mapping | Rule-based tax ledger mapping with coverage checks per tax rate and supply type. |
| P1-06 | Read-back is too thin | Identifier/number/date only | Read voucher flags, alter ID, GUID, reference, and finalization state. |
| P1-07 | No automatic optional finalization sweep | No task or endpoint | Controlled reconciliation job, feature-flagged and audited. |

### P2 — hardening and usability

| ID | Gap | Required outcome |
|---|---|---|
| P2-01 | No rule priority or effective-date UI | Read-only rule preview, conflict warnings, audit trail. |
| P2-02 | No bulk mapping import | Optional CSV/JSON mapping import with validation, no auto-commit. |
| P2-03 | Currency/rounding rules implicit | Document INR-only behavior and rounding policy. |
| P2-04 | Connection status not surfaced in selection | Show pending/connected/failed state and block unsafe selection. |

## 6. Hypotheses and blocked questions

These cannot be proven in R0 without the installed TallyPrime build and an isolated test company.

1. `ISOPTIONAL` is the correct XML element and accepted value for the target TallyPrime build.
2. Optional Sales vouchers are visible in a distinct pending/optional register and require an explicit finalization step.
3. Import success and read-back expose enough state to distinguish `pending optional` from `finalized`.
4. Numbering method `Default` can be resolved by read-back or only by explicit operator confirmation.
5. `REMOTEID`/`GUID` behavior for optional vouchers is idempotent across retries.
6. Inventory capability can be read from the voucher type or must remain an explicit operator assertion.
7. Multi-connection selection is intended to be per brand, per GSTIN, or per Tally company; the current `(company, external_id)` constraint permits multiple connections per brand.

## 7. R1 entry criteria

Do not enable writes until all of the following are true:

- A test Tally company and connector allowlist are confirmed.
- The optional voucher XML and read-back behavior is proven on the installed build.
- A mapping-profile/rule design is approved, including conflict and priority behavior.
- Live configuration is corrected by an operator, not by guessing or automatic replacement.
- All four write gates remain false until the R1 test plan passes.
- Invoice 10 or an equivalent fixture passes readiness without warnings that are marked invoice-blocking.

## 8. R0 conclusion

R0 passes as a read-only audit. The existing single-path sync controls are worth keeping. The universal connector requires an additive design for optional vouchers and mapping rules; it cannot be achieved safely by extending the current single `voucher_type`/`sales_ledger` configuration in place.

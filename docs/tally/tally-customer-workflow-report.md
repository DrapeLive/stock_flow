# StockFlow Universal TallyPrime Connector — Corrected R1 Development Specification

**Version:** 2.0 (design revision)  
**Date:** 2026-11-09  
**Status:** Development-ready for non-writing implementation; Tally write-dependent capabilities remain gated pending proof and authorization  
**Source:** `UNIVERSAL_CONNECTOR_R1_IMPLEMENTATION_PLAN(2).md` (uploaded, 347 lines)  
**Dependency:** `docs/tally/UNIVERSAL_CONNECTOR_R0_AUDIT_AND_FIELD_MATRIX.md` (referenced by source but not supplied with this revision)  
**Target:** Django/PostgreSQL/Celery backend, Flutter admin, .NET 8 Windows WPF connector, TallyPrime standard XML; **no custom TDL**.

> **Evidence boundary.** This document corrects and expands the uploaded proposed plan. It is an engineering specification, not proof that a feature exists in the repository or is supported by the installed TallyPrime version. All XML semantics, Tally master metadata, finalization behavior, and accounting presentation labeled **VERIFY** require evidence before any write path is enabled. File paths are candidates taken from the uploaded plan; inspect actual repository paths before editing.

## 1. Objective and non-negotiable rules

Build a multi-tenant, connection-scoped Sales invoice connector that can (a) synchronize Tally masters for explicit operator configuration; (b) resolve and freeze invoice accounting choices; (c) generate a validated, inspectable Sales voucher payload; (d) optionally import as a Tally Optional voucher, distinctly tracked from finalized regular vouchers; (e) reconcile by verified Tally read-back; and (f) support manual import and separately authorized automatic import.

1. **StockFlow owns inventory, item identity, and selling price.** Tally must not become the stock authority or silently deduct stock. Whether a particular XML voucher mode achieves that must be proven, not assumed.
2. **Tally is used for Sales invoices only** in this scope. Do not expand to purchases, payments, receipts, e-invoicing, or IRN generation.
3. **No company-specific defaults.** Never hardcode or auto-select Tally company, voucher type, Sales ledger, party ledger, GST ledgers/rates, stock master, HSN, unit, numbering mode, or invoice mode. Every mapping belongs to an explicitly selected Tally company connection.
4. **Party ledger != Sales ledger.** A customer ledger such as `Trends` is never a valid substitute for a ledger classified as Sales Accounts.
5. **Fail closed.** Missing, stale, invalid, ambiguous, or unverified mappings prevent approval/import; never substitute another ledger or convert Optional to regular silently.
6. **Approved snapshot is immutable.** Resolve configuration once at approval and freeze identifiers, accounting treatment, amounts, tax breakdown, voucher mode, and expected Tally state. The agent must not re-resolve mutable mapping rules.
7. **Read-back is required.** An HTTP/XML import acknowledgement alone is not proof of voucher existence or status.
8. **Optional is not final.** `OPTIONAL_PENDING` must not be counted as a finalized Sales voucher, including reports or downstream accounting statuses.
9. **No blind retry.** Unknown outcomes must reconcile first to avoid duplicate vouchers.
10. **All outbound write gates remain off** by default; no production migration, master sync, Tally write, approval, deployment, or automatic import without separate explicit authorization.

## 2. Corrections to the uploaded R1 plan

| Original assumption / gap | Corrected requirement | Release gate |
|---|---|---|
| `voucher_mode` must be `INVENTORY` | Model mode as `UNVERIFIED`, `ACCOUNTING`, or `INVENTORY`; enable only a mode whose line presentation, GST, and stock effects are proven on the target Tally build. Never infer stock-neutrality from `AFFECTSSTOCK=No` alone. | R1.0 |
| One `sales_ledger` per invoice rule | Support explicit Sales ledger allocations by line/tax class when required, and validate totals across mixed-rate invoices. A single ledger may be used only when the tested accounting behavior supports it. | R1.2/R1.3 |
| `OPTIONAL_PREFERRED` lacks fallback semantics | If Optional is requested but unsupported, **block** and request operator reapproval; never import as regular automatically. `OPTIONAL_PREFERRED` means preference at configuration time, not runtime fallback. | R1.2 |
| Optional finalization modeled as straightforward API | Finalization is a separate, privileged capability, initially unavailable. Require exact proven Tally XML/operation, stable voucher identity, precondition read-back, postcondition read-back, and audit. | R1.0/R1.5 |
| `ISOPTIONAL` emission assumed sufficient | Verify accepted import XML, response, optional flag persistence, numbering, read-back, and reversal/alteration behavior in isolated test company. | R1.0 |
| Legacy path fallback when rule flag off | Legacy path may remain functional only under **the same** mandatory GST, ledger, tenant, idempotency, and write-gate checks. Flag-off must not be a security/accounting bypass. | R1.2 |
| Generic `priority` precedence | Define `priority` as ascending (smaller number wins); same-priority multiple matches block; shadowed/overlapping rules flagged in UI. No implicit specificity tie-break. | R1.2 |
| Tax-ledger uniqueness by `(kind, rate)` | Verify Tally tax ledger classification and jurisdiction, allow distinct context-specific mappings where necessary, and enforce uniqueness for a fully specified scope. PostgreSQL partial constraints must handle nullable parent rule safely. | R1.1 |
| Single sync status for multiple concerns | Separate transport/import state from accounting voucher state, or strictly document their transition matrix and preserve backward compatibility. | R1.1 |
| Numbering policy modeled as automatic only | Import voucher type numbering metadata where available, verify actual Tally numbering behavior; never invent invoice number. Distinguish internal StockFlow reference from Tally voucher number. | R1.0 |

## 3. Scope and architecture

### 3.1 Existing components to inspect

- Django: `backend/apps/tally/models.py`, `services.py`, `gst.py`, `diagnostics.py`, `views.py`, `serializers.py`, `migrations/`, tests, settings, Celery jobs.
- .NET: `OutboundInvoice.cs`, `TallyVoucherReadBack.cs`, `TallySalesVoucherXmlBuilder.cs`, `TallyInvoiceSyncService.cs`, `XmlTallyDataSource.cs`, `TallyBackendClient.cs`, WPF UI, SQLite queue/settings, tests.
- Flutter: `mobile/lib/features/tally/tally_accounting_screen.dart`, `tally_invoice_sync_screen.dart`, `tally_imported_masters_screen.dart`, `mobile/lib/data/repositories.dart`, tests.
- Imported Tally master models and current `TallyCompanyConnection.accounting_config`.

**No new parallel synchronization subsystem.** Extend existing approval/claim/report and agent flows, preserving prior migrations, job identity, audit history, and backwards compatibility.

### 3.2 Boundary and data ownership

| Concern | Authority | Sync direction |
|---|---|---|
| StockFlow item, order, dispatch, quantity, price | StockFlow | Snapshot to connector |
| Customer mapping decision | StockFlow admin | Uses imported Tally party master |
| Company identity, voucher types, ledgers, stock masters, units | Tally | Read-only import into backend |
| GST classification / place of supply | Validated invoice data and explicit policy | Frozen into approved snapshot |
| Voucher number, GUID, MASTERID, ALTERID, Optional state | Tally | Verified read-back to backend |
| Import policy, approvals, rule priority | StockFlow admin | Backend to connector |

## 4. R1.0 capability matrix: required proof before write enablement

**Read-only development is permitted; active Tally write probes require separate approval for an isolated test company.** Collect TallyPrime version, company identity/GUID, current voucher types, numbering setup, GST registration, and imported-master freshness. Use official Tally documentation where available; distinguish docs from locally reproduced evidence.

| Capability | Evidence to capture | Blocking if absent? |
|---|---|---|
| Sales voucher type identity | Name, parent/base type, stable identifier if exposed, numbering policy | Yes |
| Sales ledger classification | Imported group/parent chain and effective Sales Accounts classification | Yes |
| Accounting Invoice | Qty/rate/amount print/display, GST/HSN, ledger allocations, stock impact | Yes if chosen |
| Inventory Invoice | Qty/rate/amount, GST/HSN, stock effect with stock-affecting controls | Yes if chosen |
| Optional voucher import | Exact accepted XML including `ISOPTIONAL`, response, persistence | Yes for Optional |
| Optional read-back | `ISOPTIONAL`, voucher identity, company, party, date, total, voucher type | Yes for Optional |
| Finalization | Exact supported transition and post-read-back, numbering changes, idempotency | Yes for app-driven finalization |
| Tally numbering | Actual behavior for selected voucher type in target build | Yes |
| Master import | Which fields standard XML exposes without TDL | Yes for required mappings |
| Mixed GST rates | Ledger allocations and tax balancing on a multi-rate sample | Yes if supported in production |

**Accounting Invoice vs Inventory Invoice decision:** Build two dry-run fixtures with the same StockFlow invoice, e.g. garment description, 10 pcs × ₹330, plus representative GST. Compare generated XML and documented Tally effects. Do not assume Accounting Invoice can show stock-style quantity/rate on printed invoices; if not, design an explicit, tested line-description/rate presentation or block that mode. Do not assume Inventory Invoice is stock-neutral. Capture exact observed behavior only after an authorized isolated test.

**Optional state transition:** Treat XML `ISOPTIONAL` as a candidate field, not a verified contract until tested. If Tally cannot expose reliable Optional read-back, Optional import remains disabled. If Tally-side manual finalization occurs, read-only reconciliation must detect it without issuing an ALTER request.

## 5. Master data synchronization contract (read-only)

Sync company-specific masters with source identity, retrieval timestamp, and freshness/error indicators. Keep raw evidence for debugging but do not treat missing XML fields as verified false.

| Master | Minimum fields needed |
|---|---|
| Company | Name, GUID where available, GSTIN, state/registration details, current-company verification |
| Voucher types | Name, parent/base type, effective Sales classification, numbering settings if exposed, active/alteration identity if available |
| Ledger groups | Name, parent hierarchy, effective group classification |
| Sales ledgers | Name, stable identity where available, parent group, GST/tax metadata where exposed |
| Party ledgers | Name, group, GSTIN, registration type, state, bill-wise settings and identifiers where exposed |
| Tax ledgers | Name, Duties & Taxes group, CGST/SGST/IGST/CESS classification and rates where exposed |
| Stock items | Name, GUID if available, base unit, HSN, GST treatment/rates, stock-affecting behavior when observable |
| Stock groups/categories | Names and hierarchy, **not** assumed to substitute for stock item in invoice XML |
| Units | Symbol, formal name, precision, compound-unit conversion where relevant |
| Existing vouchers | Reference/GUID/MASTERID/ALTERID, type, date, party, amount, Optional state when accessible |

**Freshness policy:** Any imported master changed or missing since configuration verification should invalidate dependent rule verification and require revalidation. Prefer GUID/stable IDs; where Tally only provides names, treat rename/mismatch as a blocking identity change, not a silent remap. Never choose the first company or first Sales ledger.

## 6. Configuration and data model

### 6.1 `TallyMappingRule` (new, connection scoped)

- `id`, `connection_id`, `name`, `priority` (ascending; integer), `is_active`, `conditions` (validated versioned JSON), `voucher_type_master_id` (FK to imported master where supported), `voucher_mode` (`UNVERIFIED|ACCOUNTING|INVENTORY`), `optional_policy` (`REGULAR_ONLY|OPTIONAL_PREFERRED|OPTIONAL_REQUIRED`), `numbering_verification_status`, `verified_at`, `verified_by`, `verification_master_sync_version`, `created_at`, `updated_at`.
- Rule conditions support explicit customer registration class, B2B/B2C, intra/inter/other place-of-supply classification, customer group, garment category/class, and optional GST treatment. Only allow documented operators; reject unknown keys and invalid values.
- **Do not assume a single Sales ledger is sufficient.** Maintain a primary mapping for simple invoices only if validated; add a separate scoped line-allocation mapping (below) for multiple ledger/tax classes.
- Rules must reference masters belonging to the same connection. Cross-tenant/cross-connection references are rejected server-side, including direct ID tampering.

### 6.2 `TallySalesLedgerAllocationRule` (new, or equivalent normalized subtable)

- `connection_id`, `mapping_rule_id`, `item_category_id` or versioned category predicate, `gst_treatment`, `gst_rate`, `sales_ledger_master_id`, `priority`, `is_active`.
- Resolve one ledger per line/allocation group when required. If no matching mapping, overlapping top-priority mappings, stale Sales ledger classification, or invalid ledger group: block.
- A single-tenant simple rule may map all eligible lines to one verified Sales ledger; mixed-rate invoice tests determine whether more specific allocations are required.

### 6.3 `TallyTaxLedgerRule` (new)

- `connection_id`, optional `mapping_rule_id`, `tax_kind` (`CGST|SGST|UTGST|IGST|CESS`), `rate` as exact decimal, `tax_context`/jurisdiction if needed, imported `ledger_master_id`, `is_active`, verification metadata.
- Validate imported Duties & Taxes classification, tax kind, effective rate where available, and connection ownership. Do not infer a tax rate from a ledger's display name.
- Database uniqueness must handle nullable rule IDs and active rows explicitly (e.g. separate partial unique constraints or `NULLS NOT DISTINCT` only if supported by deployed PostgreSQL/Django version).

### 6.4 Optional voucher and read-back fields

Extend existing `TallyInvoiceSyncJob` additively with: `optional_policy_snapshot`, `expected_tally_state`, `tally_is_optional` (nullable), `tally_guid`, `tally_master_id`, `tally_alter_id`, `tally_voucher_number`, `tally_reference`, `last_readback_at`, `readback_payload_hash`, `finalized_at`, `capability_verification_id` (if evidence table is used), `last_reconciliation_error`.

Recommended state separation:

- **Transport/import status:** `QUEUED`, `CLAIMED`, `SUBMITTED`, `RECONCILING`, `REJECTED`, `UNKNOWN`, `RETRYABLE`, etc., mapped carefully to existing enum values.
- **Accounting voucher state:** `NOT_FOUND`, `OPTIONAL_PENDING`, `REGULAR_VERIFIED`, `OPTIONAL_FINALIZED`, `MISMATCH`, `UNVERIFIED`.

If a second state field is not feasible, implement a documented single-state transition table without reusing `SYNCED` for Optional vouchers. Existing job statuses must remain readable.

### 6.5 Approval snapshot and immutable identity

The snapshot must include schema version, connection/company identity, imported-master sync version, voucher type identity, chosen mode, Optional policy, expected state, frozen party ledger identity, Sales ledger allocations by line/tax class, tax ledger allocations, GST treatment and place-of-supply evidence, stock master/unit/HSN strategy if applicable, exact quantity/rate/discount/tax/rounding/total values, invoice date, source invoice ID, immutable idempotency reference, and approval identity/time.

Do not overwrite approved snapshots when rules or masters change. New approval required if accounting content changes. Consider explicit snapshot version and cryptographic hash to detect mismatches; hash is not a substitute for authorization.

### 6.6 Migrations

- Additive, nullable/defaulted schema; no destructive renames/drops.
- Preserve `accounting_config` unchanged as rollback reference.
- **Do not auto-enable legacy rules.** If a disabled migration placeholder is useful, create only after proving source data quality; never invent a valid Sales ledger for `Trends`.
- Default `TALLY_RULE_ENGINE_ENABLED=False`, `TALLY_OPTIONAL_VOUCHER_ENABLED=False`, and all outbound gates false.
- Generate migrations but **do not apply to live or test databases** in the initial coding task; test only on an explicitly created disposable database/copy with user authorization for the target environment.
- Migration must be repeatable in CI, including rollback or forward-only contingency if data is written later.

## 7. Rule resolver and GST contract

### 7.1 Deterministic resolution

1. Require explicit verified connection; reject zero or multiple candidates rather than fallback by ID.
2. Validate invoice completeness and imported-master freshness.
3. Determine legal GST supply classification from supplier registration and place of supply, **not customer GSTIN prefix alone**; preserve special cases (SEZ/export, bill-to/ship-to, UTGST, exempt/nil) as explicit classifications requiring verified rules.
4. Filter active mapping rules for the connection; choose smallest numeric priority; block same-priority ties. Detect shadowed rules in diagnostics.
5. Resolve voucher type, mode, Optional policy, numbering evidence, party ledger, Sales ledger allocations per line, tax ledgers per tax kind/rate, and stock mapping if applicable.
6. Validate each line's quantity, unit, price, discount, taxable amount, HSN/GST basis, GST breakdown, rounding and total. Require balanced ledger totals; do not infer rates.
7. Emit stable diagnostic codes; block approval/enqueue on hard errors.
8. Freeze resolved snapshot; the .NET agent consumes it unchanged.

### 7.2 Required diagnostics

Keep uploaded-plan codes: `mapping_rule_missing`, `mapping_rule_ambiguous`, `mapping_rule_incomplete`, `sales_ledger_invalid`, `tax_ledger_missing`, `optional_policy_invalid`, `optional_capability_unverified`, `optional_readback_unverified`, `optional_finalization_unverified`, `voucher_numbering_unverified`, `voucher_inventory_capability_unverified`.

Add: `connection_ambiguous`, `connection_unverified`, `master_data_stale`, `voucher_mode_unverified`, `stock_effect_unverified`, `sales_allocation_missing`, `sales_allocation_ambiguous`, `tax_ledger_invalid`, `gst_place_of_supply_unverified`, `invoice_totals_unbalanced`, `readback_identity_mismatch`, `readback_amount_mismatch`, `import_outcome_unknown`, `optional_fallback_requires_reapproval`, `tenant_boundary_violation`.

Diagnostics include code, severity, field/line, human explanation, remediation, evidence version, and block stage. Hard errors must block readiness, approval, enqueue, retry, claim/import and any direct write entry point. Flags may disable new features but **must not disable shared mandatory checks**.

## 8. Invoice XML and .NET connector contract

### 8.1 Payload DTO

`OutboundInvoice` must carry **only approved frozen accounting data**, not mutable mapping rules. Include company identity, voucher type, mode, Optional intent, source reference, party, line allocations, tax allocations, amount, date, numbering mode/evidence, and snapshot hash.

### 8.2 XML generation

- Support a proven `ACCOUNTING` or `INVENTORY` template only after mode-specific capability verification.
- `ISOPTIONAL` must be emitted only when explicitly requested and verified; do not treat the presence of a field alone as proof of correct Tally behavior.
- Do not generate an app-assigned voucher number when selected Tally voucher type is verified to auto-number; preserve internal reference separately.
- Do not use a stock category as a substitute for a stock item; any shared-stock-master mapping is explicit and verified.
- Preserve user-required display of garment description, quantity, rate, and amount; if Accounting Invoice cannot meet it in the target build, mark that mode unavailable or require a documented alternate presentation accepted by the operator.
- Validate XML before sending: company, voucher type, party, allocations, tax, balanced totals, expected Optional state, and duplicate reference.

### 8.3 Import, response, and read-back

1. Before any write, query Tally by frozen reference and verified company identity; if matching voucher exists, reconcile instead of writing.
2. On an authorized write, capture request hash, response and transport outcome; HTTP success does not equal accounting success.
3. Query read-back by stable reference/identity. Verify company, type, date, party, amounts, optional flag and identifiers, and line/tax values where available.
4. If read-back matches Optional: `OPTIONAL_PENDING`; if regular: `REGULAR_VERIFIED`/legacy `SYNCED` as applicable.
5. On timeout/unknown response: `UNKNOWN`/`RECONCILING`; **no automatic re-import until existence is resolved**.
6. On mismatch: block completion and raise actionable diagnostics; do not automatically alter or delete voucher.
7. Manual Tally finalization: polling/read-only reconciliation detects state change, records identity/number changes, and marks `OPTIONAL_FINALIZED` only when verified.
8. App-driven finalization: unavailable until isolated test proves supported action; require explicit privilege, confirmation, precondition and postcondition read-back, audit, and no blind retry.

**Identity caveat:** GUID/MASTERID/ALTERID availability and stability are Tally-version-dependent; never assume all are present. Maintain connection-scoped internal reference plus a documented matching strategy and block if identity cannot be proven.

## 9. Backend APIs and security

Inspect existing endpoints before adding routes. Suggested resource contracts (names illustrative):

| Operation | Method / illustrative route | Authorization | Side effect |
|---|---|---|---|
| Imported voucher types / Sales / tax ledgers | GET `/api/tally/connections/{id}/masters/` | Tenant admin | None |
| List/create/update rules | GET/POST/PATCH `/api/tally/connections/{id}/rules/` | Tenant admin with configuration permission | Config only |
| Validate rules / overlaps | POST `/api/tally/connections/{id}/rules/validate/` | Tenant admin | No Tally write |
| Preview invoice resolution | POST `/api/tally/invoices/{id}/resolution-preview/` | Authorized admin | None |
| Invoice readiness | GET `/api/tally/invoices/{id}/readiness/` | Authorized admin | None |
| Pending import queue | GET `/api/tally/invoice-jobs/?state=...` | Tenant admin | None |
| Manual enqueue | POST `/api/tally/invoices/{id}/enqueue/` | Authorized operator | Backend job only; Tally write still gated |
| Agent claim/report | Existing endpoints, extended | Authenticated scoped agent | State transitions |
| Read-only reconciliation | POST `/api/tally/invoice-jobs/{id}/reconcile/` | Authorized operator/agent | Tally read only |
| Finalization request | POST `/api/tally/invoice-jobs/{id}/finalize/` | Elevated privilege; separately enabled | **Disabled pending proof** |

Security requirements: server-side tenant/connection authorization, role permissions, CSRF/auth handling per current stack, audit of all config and state changes, scoped agent credentials, rate limiting, no secrets in logs, idempotent commands, optimistic concurrency/version checks for rule edits, strict DTO schema validation, and safe cancellation/expiry for stale claims.

## 10. Flutter UX specification

**Accounting Configuration**: explicit connection selector; sync health/freshness banner; tabs or sections for Voucher Types, Sales Ledger Rules, Tax Ledger Rules, Party Mapping, Stock/Invoice Mode, and Optional Voucher Policy. Dropdowns show imported master name, group/type, verification and last-sync info. Ineligible masters are visible with a reason but cannot be selected. No preselected first entry. Show unresolved issues before Save/Verify. Show rule ordering, overlap warnings, test-resolution preview, and who last verified configuration.

**Invoice Sync**: queue tabs `Needs Configuration`, `Ready`, `Pending Import`, `Optional in Tally`, `Finalized`, `Failed`, `Needs Reconciliation`. Display frozen company, voucher type, expected mode, party, amount, GST split, source reference, Tally voucher number (if verified), read-back timestamp and status. Manual import is a distinct permissioned action; auto-import controls are per connection, default off. Never show Optional as completed. Finalize button hidden/disabled until capability verified and separately authorized.

**Readiness UX**: diagnostic code translated into actionable field-level guidance; never claim a Tally master is absent when import is stale/unverified. Provide safe refresh/recheck controls only with proper authorization and explicit confirmation; do not automatically run a master sync when a screen loads.

## 11. Manual/automatic import policy

- Manual import: operator reviews an approved snapshot and requests enqueue; the existing write gates still determine whether connector may import.
- Auto-import: separate per-connection `enabled` and trigger policy, default **off**, explicit authorization and audit, never silently inherited by another company. Trigger only after existing dispatch/approval business conditions and full readiness checks.
- If Optional is requested and capability unverified: remain blocked, not regular.
- Retry policy: bounded backoff for known safe failures; unknown outcomes reconcile before retry; no duplicate claims or writes.
- Never finalize Optional vouchers automatically in R1.

## 12. Test matrix and acceptance criteria

### 12.1 Unit/integration tests (no Tally writes)

- Cross-tenant and cross-connection master IDs rejected.
- Invalid customer/Sundry Debtors ledger rejected as Sales ledger.
- No rule, equal-priority overlap, shadowed rule, stale master, invalid tax ledger, unverified voucher type, missing unit/HSN, and invalid mode block.
- Intra-state CGST+SGST/UTGST and inter-state IGST classification; B2B/B2C; exempt/nil; special supplies explicitly blocked until supported.
- Mixed GST rates: correct line allocations, tax ledgers, exact decimal totals and rounding; no accidental double tax.
- `OPTIONAL_PREFERRED` unsupported -> block/reapproval, never regular fallback.
- Optional state not counted as `SYNCED`; finalized only on verified read-back.
- Duplicate claims, concurrent agents, unknown transport outcome, retry and read-back mismatch do not create duplicate vouchers.
- Snapshot immutability after rule/master changes.
- Feature flags off: existing regular path regression tests pass and hard GST/security/write checks remain enforced.
- Migration tests on disposable DB, rollback strategy and backfill integrity; no automatic enabling of bad legacy config.
- .NET XML fixture/golden tests for regular and optional intent; actual Optional XML marked **unverified** until tested.
- Flutter widget tests for disabled controls, ambiguous rules, tenant filtering, status wording and pending queue.

### 12.2 Isolated Tally test-company matrix (**requires separate authorization**)

- Regular invoice with 10 pcs × ₹330 and verified GST, expected print/display and no unwanted stock effect.
- Optional voucher import and read-back, not shown as finalized.
- Tally-side manual finalization followed by read-only reconciliation.
- Optional numbering changes and stable-reference matching.
- Mixed-rate and intra/inter-state GST examples.
- Simulated response loss and safe reconciliation; duplicate retry prevention.
- Invalid ledger/voucher type, missing HSN/unit and mismatched totals fail closed.

### 12.3 Exit criteria

R1 non-writing implementation is acceptable when: configuration models/APIs/resolver/UI compile and pass tests; all new behavior is disabled by default; snapshots are frozen; diagnostics are blocking; optional statuses are distinct; existing tests pass; no production/Tally writes have occurred. **R1 end-to-end import readiness** additionally requires authorized isolated-company proof, verified XML/read-back, no stock side effects, and explicit sign-off.

## 13. Phase-by-phase implementation

| Phase | Deliverable | Permitted now? | Exit condition |
|---|---|---|---|
| **R1.0A** | Read-only repository + official documentation capability assessment, dry-run fixtures | Yes | Evidence report; unresolved items marked VERIFY |
| **R1.0B** | Isolated test-company import/alter probes | **No, separate authorization** | Reproducible XML, response, read-back, stock and numbering evidence |
| **R1.1** | Additive models, serializers, migrations generated, flags off | Code only | Tests and migration plan, no live apply |
| **R1.2** | Pure deterministic resolver, GST/ledger diagnostics, snapshot freeze | Code only | Comprehensive tests and flag-off regression |
| **R1.3** | .NET DTOs, XML dry-run and read-back parser, no live write enablement | Code only | Golden tests; uncertain features gated |
| **R1.4** | Flutter rule editor, preview, queues, read-back evidence | Code only | Widget tests and permissions |
| **R1.5** | Authorized isolated-company end-to-end test | **No, separate authorization** | Reconciliation and idempotency proof |
| **R1.6** | Controlled rollout | **No, separate authorization** | Operations sign-off, manual monitoring |

**Dependency:** R1.1–R1.4 may be implemented against mock/fixture contracts before R1.0B; they must not claim unsupported capabilities or enable Tally writes.

## 14. Operational observability and rollback

- Log connection ID, source invoice ID, job ID, snapshot version/hash, agent ID, Tally reference, request hash, response category, read-back evidence and status transitions; redact credentials and sensitive customer data.
- Alert on `UNKNOWN`, `READBACK_MISMATCH`, duplicate references, stale master sync, unverified Optional state, disabled write gate, and backlog growth.
- Dashboard separates queued, imported Optional, regular verified, finalized, rejected and unknown.
- Disable rule engine/Optional feature flags to stop new-path processing without corrupting historical jobs. Keep old snapshots and schema readable; do not delete verified Tally vouchers as rollback.
- Any already-imported Optional voucher requires reconciliation/manual accounting review, not automatic deletion.

## 15. Unresolved decisions and owner sign-off

1. **Invoice mode:** ACCOUNTING vs INVENTORY requires target-version evidence for printed quantity/rate and stock effect.
2. **Stock item strategy:** Whether shared stock item or accounting-only presentation meets invoice requirements, with GST/HSN implications.
3. **Voucher numbering:** Verify imported voucher type configuration and actual behavior.
4. **Optional capability:** Import, read-back and finalization behavior in installed TallyPrime; no automatic finalization in R1.
5. **Master identifiers:** Stable identity and rename handling without custom TDL.
6. **Tax allocation:** Tally configuration and XML requirements for mixed rates, CGST/SGST/UTGST/IGST, rounding.
7. **Connection selection:** Explicit one-company-per-approved-snapshot, even if a tenant supports multiple connections.
8. **Approval authority:** Operator roles for configuration, manual import and future finalization.

**Authorization boundary:** This document approves no Tally writes, migrations on any existing DB, master sync, auto-import enablement, or deployment. Obtain explicit permission for each environment and action.

## 16. Development deliverables checklist

- [ ] `docs/tally/R1_0A_CAPABILITY_ASSESSMENT.md` with evidence, unknowns, exact test-company proof requests.
- [ ] `docs/tally/R1_DATA_MODEL_AND_API_CONTRACT.md` with migrations, endpoint shapes, auth, states.
- [ ] `docs/tally/R1_INVOICE_MODE_AND_XML_MATRIX.md` with dry-run XML fixtures and target-version verification flags.
- [ ] `docs/tally/R1_MAPPING_RULE_TEST_MATRIX.md` with GST and multi-rate cases.
- [ ] Additive Django models and generated migration (not applied to existing DB).
- [ ] Resolver, diagnostics, snapshot freeze, unit/integration tests.
- [ ] .NET DTO/read-back parser and fixture-based XML tests, optional gated.
- [ ] Flutter configuration/queue screens and widget tests.
- [ ] Release notes, feature flag matrix, rollback plan and explicit R1.0B authorization checklist.

---

### Source traceability

The uploaded plan provided: rule and tax models (original §4.1); Optional statuses and read-back (§4.2); resolver/diagnostics (§4.3–4.4); backend, .NET and Flutter file targets (§5–7); phased rollout and tests (§8–10); safety and authorization (§11–13). This revision preserves those requirements and adds invoice-mode neutrality, mixed-rate Sales allocations, explicit unknown-outcome recovery, state separation, stronger tenant/security checks, and stricter authorization boundaries. No claim is made that the source plan already implemented these changes.

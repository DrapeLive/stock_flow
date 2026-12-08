# Phase R1.0 — TallyPrime Sales Invoice Capability Verification

Status: verification complete for source and public documentation; live optional-voucher proof blocked  
Date: 2026-11-09  
Depends on: `docs/tally/UNIVERSAL_CONNECTOR_R0_AUDIT_AND_FIELD_MATRIX.md`  
Write actions: none. No Tally voucher was created, altered, imported, finalized, or deleted. No DB writes, migrations, master sync, accounting-config change, or write-gate change were made.

## 1. Executive summary

The existing regular Sales **Item Invoice** path is implemented and strongly guarded. It requires inventory mode, verified stock mappings with HSN and unit, explicit tax-ledger allocations, reconciled totals, frozen GST classification, and a verified read-back before `SYNCED`.

It does not support the universal-connector capabilities that R1 assumes:

1. **Optional Sales vouchers are absent end-to-end.** There is no optional flag, XML emission, read-back field, status, finalization operation, or UI.
2. **Accounting Invoice mode is absent.** The builder rejects every mode except `INVENTORY`.
3. **Mixed GST rates are unsafe.** Tax is configured once per connection and applied to the whole taxable subtotal. There is no per-line GST rate, and no detection of a mixed-rate basket. Approval can therefore recompute and post an incorrect tax amount without blocking.
4. **Optional capability cannot be proven without writes.** The public behaviour is documented, but the exact XML tag, read-back fields, numbering behaviour, and finalization action must be tested on the installed TallyPrime build and an isolated company.
5. **Dynamic selection is absent.** There is one global voucher type and sales ledger, no parent/base voucher type, no optional default, no effective dates, and no deterministic sales-ledger rule.
6. **GST enforcement has stale-snapshot gaps.** New jobs are validated, but existing-job reuse, validation-only requeue, retry, claim, and agent import do not revalidate against current policy.

Recommendation: **NO-GO for the R1 universal connector as currently planned.** A conditional GO is possible for a regular-only Item Invoice path after live configuration is corrected and a controlled test import is separately approved. Optional and Accounting Invoice remain unverified and must stay disabled.

## 2. Method and evidence

Read-only source inspection covered:

- backend readiness, GST, snapshot, enqueue, approval, claim, and report paths;
- agent XML builder, sync service, master collection, and voucher read-back;
- backend and agent tests for invoice safety, GST, approval, and sync;
- R0 runtime baseline and live master-data status;
- official TallyHelp documentation for optional vouchers, voucher types, and sales XML.

No live Tally XML import was attempted in R1.0. No test company was modified.

Public documentation establishes Tally behaviour, not the accepted XML on the installed build. The exact optional XML and read-back contract remain unverified until the test in Section 9 is approved and executed.

## 3. Verified current baseline

| Area | Verified state |
|---|---|
| Voucher form | Regular Sales Item Invoice only |
| Voucher mode | Required to be `INVENTORY` |
| Inventory entries | `ALLINVENTORYENTRIES.LIST`, one per price-wise line |
| Accounting entries | `LEDGERENTRIES.LIST`: party debit, then tax ledger credits |
| Invoice identity | `REMOTEID` and `GUID` set to `stockflow-invoice-<id>` |
| External reference | `REFERENCE=stockflow-invoice-<id>` |
| Voucher number | Not emitted; Tally must assign it and read-back must return it |
| Read-back proof | Identifier, number, date, party, total, tax allocations, inventory lines |
| Optional read-back | Not requested and not parsed |
| Finalization | No optional-voucher finalization endpoint or method |
| GST hard errors | Included in invoice validation and therefore approval/enqueue |
| Mixed item price rates | Supported; lines grouped by price |
| Mixed GST rates | Not represented; invoice-level tax ledgers only |
| Accounting Invoice | Unsupported by builder |
| Live write gates | All four `False` |

The live connection is still not invoice-ready: invalid sales ledger `Trends`, no tax ledgers, unverified `Default` numbering, zero verified stock mappings, missing HSN on all stock masters, and missing units on three.

## 4. Capability matrix

Status key: **Verified** = code and tests establish behaviour; **Partial** = implemented with a material limit; **Unsupported** = rejected or impossible; **Unverified** = behaviour depends on the target Tally build; **Missing** = no implementation.

| Capability | Status | Evidence / limit |
|---|---|---|
| Regular Sales Item Invoice | Verified | Builder and safety tests; inventory lines required |
| Inventory voucher mode | Verified | Builder rejects non-`INVENTORY` mode |
| Accounting Invoice without inventory | Unsupported | Builder and validation require inventory mode |
| Optional Sales voucher XML | Missing / Unverified | No `ISOPTIONAL` emission; public sample exists but target build untested |
| Optional voucher type default | Missing | Voucher-type import has no optional-default field |
| Optional pending state | Missing | No job status; `SYNCED` is the only success state |
| Optional finalization | Missing / Unverified | No operation, endpoint, or read-back proof |
| Optional register read-back | Missing | Read-back requests no optional field and cannot distinguish registers |
| Optional voucher numbering | Unverified | `Default` numbering is already inconclusive; optional interaction unknown |
| Duplicate prevention | Partial | Stable `REMOTEID`/`GUID`/reference; optional retry/finalization idempotency unproven |
| Automatic numbering proof | Partial | `Default` requires explicit operator confirmation |
| Voucher inventory capability | Partial | Imported tri-state; `None` is currently only a warning |
| Voucher parent/base type | Missing | Not imported; compatibility with optional/accounting modes unknown |
| Price-wise line grouping | Verified | Groups by item price; preserves stock identity and HSN/unit |
| Mixed item prices | Verified | Multiple price lines emitted separately |
| Mixed GST rates per invoice | Unsupported | No per-line GST rate; tax is applied to the whole taxable subtotal |
| CESS | Unsupported | Tax kinds limited to CGST, SGST, UTGST, IGST |
| Exempt / nil | Partial | Tax ledgers can be empty, but end-to-end posting behaviour is untested |
| Discount allocation | Unsupported | Non-zero invoice discount blocks; line discount blocks |
| B2B GST fields | Verified | GSTIN, place of supply, registration type, GST details |
| B2C / unregistered | Partial | Classification exists; live data and posting behaviour untested |
| Multi-currency | Unsupported | Amounts and XML assume INR |
| Read-back field coverage | Partial | Strong totals/lines; weak state, GST, HSN, and numbering coverage |

## 5. XML field matrix

| XML field | Current write | Current read-back | Status | Required R1 action |
|---|---|---|---|---|
| `VOUCHER@VCHTYPE` | Voucher type | Type name checked | Verified for regular | Preserve |
| `VOUCHER@ACTION` | `Create` | N/A | Verified | Preserve |
| `VOUCHER@OBJVIEW` | `Invoice Voucher View` | Not parsed | Verified | Preserve |
| `VOUCHER@REMOTEID` | External reference | Not parsed | Partial | Prove idempotency including optional/finalized retries |
| `GUID` | External reference | Used as identity fallback | Partial | Confirm Tally preserves GUID through finalization |
| `ISOPTIONAL` | Not emitted | Not requested | Missing | Emit only for approved optional policy; prove target build |
| `ISINVOICE` | `Yes` | Not requested | Partial | Read back and compare |
| `PERSISTEDVIEW` | `Invoice Voucher View` | Not parsed | Partial | Support Accounting Invoice view only after proof |
| `OBJVIEW` element | `Invoice Voucher View` | Not parsed | Partial | Same as above |
| `VOUCHERTYPENAME` | Voucher type | Type mismatch throws | Verified | Add parent/base type evidence |
| `VOUCHERNUMBER` | Omitted | Required before `SYNCED` | Partial | Prove optional numbering and read-back |
| `DATE` | Invoice date | Date mismatch throws | Verified | Preserve |
| `REFERENCE` | External reference | Match is mandatory | Verified | Prove uniqueness across optional/finalized pairs |
| `PARTYLEDGERNAME` | Customer ledger | Must match | Verified | Preserve |
| `PARTYGSTIN` | Customer GSTIN | Not verified on read-back | Partial | Read back and compare |
| `PLACEOFSUPPLY` | Frozen place of supply | Not verified on read-back | Partial | Read back and compare |
| `GSTREGISTRATIONTYPE` | Frozen type | Not verified on read-back | Partial | Read back and compare |
| `GSTDETAILS.LIST` | GSTIN, place, registration | Not verified on read-back | Partial | Read back and compare |
| `LEDGERENTRIES.LIST` party | One debit | Count, party total checked | Verified | Preserve |
| `LEDGERENTRIES.LIST` tax | One per configured tax ledger | Count and amounts checked | Verified for regular | Extend to per-line tax allocation |
| `ALLINVENTORYENTRIES.LIST` | One per price line | Count and line fields checked | Verified | Preserve |
| `STOCKITEMNAME` | Verified stock identity | Must match | Verified | Preserve |
| `BILLEDQTY`, `ACTUALQTY` | Pieces + unit | Quantity and unit checked | Verified | Preserve |
| `RATE` | Rate/unit | Rate checked | Verified | Preserve |
| `AMOUNT` | Line amount | Amount checked | Verified | Preserve |
| `GSTHSNNAME` | Line HSN | Not verified on read-back | Partial | Read back HSN |
| `ACCOUNTINGALLOCATIONS.LIST` | Sales ledger per line | Ledger and amount checked | Verified | Preserve |
| `ISCANCELLED` | N/A | Cancelled vouchers rejected | Verified | Preserve |
| `MASTERID` | N/A | Required identity fallback | Partial | Add `ALTERID` and stable state evidence |
| `ALTERID` | N/A | Requested but not stored | Partial | Store to detect later alteration/finalization |
| `ISINVENTORYVOUCHER` | N/A | Voucher-type import only | Partial | Make blocking for inventory invoices |
| Optional-default flag | N/A | Not imported | Missing | Add to voucher-type evidence if available |
| Parent/base voucher type | N/A | Not imported | Missing | Add before claiming universal compatibility |

## 5.1 Item Invoice vs Accounting Invoice

Official Tally documentation states that a Sales transaction can be recorded "As voucher" or "As invoice", and that both modes support entry with or without inventory. An invoice without inventory is an Accounting Invoice; an Item Invoice carries stock lines.

Current behaviour:

- Every invoice is an **Item Invoice**.
- Non-inventory voucher mode is rejected in snapshot validation and again in the XML builder.
- Every line must have a verified stock identity, HSN, unit, positive quantity, and reconciled amount.
- Read-back expects an inventory entry for every line.
- The live company has no verified stock mapping, so Accounting Invoice might appear attractive as a temporary workaround. **It must not be used as a fallback**, because it changes inventory and GST posting behaviour and is not implemented.

Assessment:

| Question | Result |
|---|---|
| Does StockFlow support Accounting Invoice? | No |
| Can Accounting Invoice be used without stock mappings? | Yes in Tally in principle, but not in StockFlow |
| Is the same Sales voucher type usable for both modes? | Unverified on the installed build |
| Does Accounting Invoice preserve inventory movement? | No inventory lines; posting impact needs test |
| Is an Accounting Invoice suitable for garment sales? | Only for explicit non-stock/service cases, not as a silent fallback |

Detailed comparison:

| Criterion | Item Invoice (current) | Accounting Invoice (proposed) | Verdict |
|---|---|---|---|
| Quantity visibility | `ACTUALQTY` and `BILLEDQTY` per stock line | No reliable stock quantity unless inventory entries are added | Item Invoice required for stock sales |
| Rate visibility | `RATE` and `AMOUNT` per stock line | Accounting amount only; per-piece rate is not guaranteed | Item Invoice gives rate-wise evidence |
| Stock effect | Moves stock through `ALLINVENTORYENTRIES.LIST` | No stock movement; only accounting postings | Different business effects; never interchangeable silently |
| GST calculation | Tax ledgers plus per-line GST details where supplied | Tax ledgers at voucher level; line-level tax needs explicit accounting lines | Current StockFlow still computes tax at invoice level, so neither mode is mixed-rate safe |
| HSN handling | `GSTHSNNAME` per inventory line | HSN may be absent or only ledger/voucher-level | Item Invoice preserves line HSN |
| Shared stock master | One verified stock identity can serve many price lines; conflicting identity at the same price blocks | Stock identity is not required, so no inventory reconciliation | Shared masters work only while mapping conflict checks pass |
| Read-back | Inventory line count, stock item, quantity, rate, amount, sales allocation | Would require an accounting-only read-back contract | Current read-back cannot validate Accounting Invoice |
| Current code support | Verified | Unsupported | No fallback allowed |

R1 should keep Item Invoice as the required default. Accounting Invoice should be a separately tested mode behind an explicit rule, not an automatic fallback.

## 5.2 Dynamic voucher type and Sales ledger selection fields

The current connector has one global `voucher_type` and one global `sales_ledger` inside `accounting_config`. That is not enough for deterministic selection.

### 5.2.1 Voucher type metadata

Present in `TallyVoucherType` (`backend/apps/tally/models.py:460`) and the import payload:

- connection and company isolation;
- exact Tally name;
- `external_id` / GUID / raw XML;
- `numbering_method`, prefix, suffix, starting number, width, duplicate prevention;
- nullable `is_inventory_voucher`.

Missing or insufficient for dynamic selection:

- parent/base voucher type, so “Sales” cannot be distinguished structurally from a custom voucher type;
- optional-default capability;
- active/disabled state;
- allowed voucher mode (Item Invoice, Accounting Invoice, As Voucher);
- effective dates;
- verification state and last verified timestamp/source;
- optional/finalization capability;
- any override for `Default` numbering.

Required selection fields:

| Field | Purpose | Current source |
|---|---|---|
| `connection_id` | Tenant and company isolation | Present |
| `external_id` / `guid` | Stable identity, not name-only matching | Present |
| `name` | Exact Tally voucher type name | Present |
| `parent_voucher_type` / base type | Prove it is a Sales-family voucher | Missing |
| `is_inventory_voucher` | Block non-inventory voucher types for Item Invoice | Present, nullable |
| `numbering_method` and numbering details | Prove automatic numbering | Present, but `Default` is inconclusive |
| `optional_default` | Know whether Tally creates optional by default | Missing |
| `is_active` / effective dates | Prevent selecting stale or disabled types | Missing |
| `supported_modes` | Prevent using a type that cannot accept the selected mode | Missing |
| `verified_at` / source | Audit why the type is trusted | Missing |
| `raw_xml` | Re-check unknown fields without another master sync | Present in agent, not stored on backend model |

### 5.2.2 Sales ledger metadata

Present in `TallyLedger` (`backend/apps/tally/models.py:272`):

- connection and company isolation;
- exact name, `external_id`, GUID, raw XML;
- `parent_group`, `group_path`, and group ancestry;
- customer/party flags and customer linkage;
- GSTIN, state, GST registration type;
- mapping status.

Missing or insufficient for dynamic selection:

- explicit “sales ledger” classification independent of name heuristics;
- active/effective dates;
- tax-treatment scope (taxable, exempt, nil, non-GST);
- supply scope (intra-state, inter-state, both);
- item/category scope;
- priority and conflict resolution;
- verified-by/verified-at audit;
- rule linkage.

Required selection fields:

| Field | Purpose | Current source |
|---|---|---|
| `connection_id` / `company_id` | Tenant isolation | Present |
| `external_id` / `guid` | Stable identity | Present |
| `name` | Exact Tally ledger name | Present |
| `group_path` | Must be under Sales Accounts or Income | Present |
| `is_customer` / `party_type` | Reject customer/Sundry Debtors ledgers | Present |
| `classification` | `ELIGIBLE_SALES` / `INVALID` / `UNVERIFIED` | Derived at runtime |
| `active` / effective dates | Prevent stale selection | Missing |
| `tax_treatment_scope` | Taxable, exempt, nil, non-GST | Missing |
| `supply_scope` | Intra, inter, or both | Missing |
| `item_category_scope` | Optional item/category routing | Missing |
| `priority` | Deterministic rule ordering | Missing |
| `verified_at` / `verified_by` | Operator verification audit | Missing |

Selection must use exact imported identity and explicit rules. It must never fuzzy-match names, fall back to the first ledger, or replace an invalid ledger such as `Trends` automatically.

## 5.3 Deterministic GST and Sales ledger resolution

There are two separate decisions:

1. **Sales ledger** — the revenue/income ledger credited through each inventory line’s accounting allocation.
2. **Tax ledgers** — the GST liability ledgers credited through voucher-level tax allocations.

The current code has one global sales ledger and one flat tax-ledger list. It resolves intra/inter state only, not tax treatment or line-level rate.

### 5.3.1 Inputs

Resolution must use frozen or explicitly supplied values, never guesses:

- supplier state and state code;
- customer place of supply and code;
- customer GST registration type and GST treatment;
- supply classification (domestic, export, SEZ);
- invoice line HSN and GST rate;
- item/category, if a rule scopes by it;
- connection and company;
- active rule priority and effective dates;
- optional policy.

### 5.3.2 Resolution algorithm

1. Reject non-domestic supply until export/SEZ rules exist.
2. Normalize treatment. `EXEMPT` and `NIL` require zero tax and no tax ledgers. `NON_GST` currently has no representation and must block.
3. Determine intra-state by comparing two-digit supplier code with two-digit place-of-supply code.
4. For taxable intra-state: require exactly one active CGST ledger and one active SGST or UTGST ledger for each required rate. Reject IGST.
5. For taxable inter-state: require exactly one active IGST ledger for each required rate. Reject CGST/SGST/UTGST.
6. For mixed rates: group invoice lines by GST rate, resolve a complete ledger set for every rate, and allocate tax per rate group.
7. For every selected tax ledger: verify it is imported, under Duties & Taxes, non-customer, unambiguous, and belongs to the same connection/company.
8. Resolve the sales ledger independently by explicit rule. If no rule matches, or two rules tie, block. Never default.
9. Freeze the selected rule, sales ledger, tax ledgers, rates, optional policy, and resolution evidence into `approved_tally_snapshot`.
10. Reconcile: line amounts + tax allocations = invoice total. Any missing rate or ledger blocks.

### 5.3.3 Required resolution outcomes

| Supply case | Sales ledger | Tax ledgers | Current behaviour |
|---|---|---|---|
| Taxable intra-state | Eligible Sales/Income ledger from rule | CGST + SGST/UTGST pair for each rate | Selects configured CGST/SGST kinds, but applies all rates to whole subtotal |
| Taxable inter-state | Eligible Sales/Income ledger from rule | IGST for each rate | Selects configured IGST kinds, but applies all rates to whole subtotal |
| Exempt | Explicit exempt sales ledger or eligible ledger | None; tax must be zero | `applicable_tax_ledgers` returns empty for EXEMPT/NIL |
| Nil-rated | Explicit nil sales ledger or eligible ledger | None; tax must be zero | Same as exempt |
| Non-GST | Explicit non-GST sales ledger | None | Unsupported; currently treated as taxable |
| Unregistered customer | Rule-selected sales ledger | Normal taxable treatment applies | Tax ledgers still required; no special B2C ledger routing |
| Mixed GST rates | Rule-selected sales ledger | Complete ledger set per line rate | Unsupported; no per-line rate or allocation |
| Missing/ambiguous rule | Block | Block | No rule layer exists |

### 5.3.4 Required diagnostics

- `sales_ledger_rule_missing`
- `sales_ledger_rule_ambiguous`
- `sales_ledger_invalid`
- `sales_ledger_unverified`
- `tax_ledger_missing`
- `tax_ledger_duplicate`
- `tax_ledger_invalid_group`
- `tax_rate_missing_for_line`
- `mixed_gst_rate_unsupported` (until implemented)
- `non_gst_supply_unsupported`
- `exempt_supply_has_tax`
- `optional_policy_invalid`
- `optional_capability_unverified`

## 6. Optional Sales voucher assessment

### 6.1 Documented Tally behaviour

Official TallyHelp states:

- An optional voucher is **not a separate voucher type**. It is an existing voucher marked Optional.
- An optional voucher **does not get posted**. It remains in the optional voucher register and can be viewed in the Day Book.
- A voucher type can be configured to be Optional by default.
- An optional Sales invoice can be printed as a proforma invoice.
- Converting the optional voucher to Regular and saving posts it to the books.

Sources:

- https://help.tallysolutions.com/article/Tally.ERP9/Voucher_Entry/Optional_Non-Accounting_Vouchers/Optional_Vouchers.htm
- https://help.tallysolutions.com/voucher-types-tally/
- https://help.tallysolutions.com/article/Tally.ERP9/Reports/MIS_Reports/Display_Optional_Vouchers.htm

### 6.2 XML status

Public Tally XML material is inconsistent:

- Tally's official Sales XML sample document describes voucher modes and invoice structure but does not establish `ISOPTIONAL` as the supported import field.
- Third-party samples show `<ISOPTIONAL>Yes</ISOPTIONAL>` / `No` on imported vouchers. That is useful evidence, not proof for the installed build.

Therefore `ISOPTIONAL` is the leading candidate, but its accepted values, interaction with `ACTION=Create`, numbering, and read-back are **unverified**.

### 6.3 Current implementation gap

| Layer | Current state |
|---|---|
| `OutboundInvoice` | No optional policy or expected state |
| Snapshot | No optional policy or expected state |
| Builder | Emits no `ISOPTIONAL` |
| Sync outcome | No `OPTIONAL_PENDING`; success is only `SYNCED` |
| Read-back | Identifier, number, date; no `ISOPTIONAL` |
| Backend job | No optional flag, finalization timestamp, or read-back state |
| API | No finalization endpoint |
| Flutter | No optional policy, pending tab, or finalize action |

### 6.4 Required policy

`OPTIONAL_PREFERRED` must never silently produce a regular voucher. Before any import, the frozen snapshot must contain an explicit expected state:

- `REGULAR` — regular voucher requested;
- `OPTIONAL_PENDING` — optional voucher requested and expected not to post.

If the operator changes the mode, that is a new explicit approval, not an automatic fallback. An optional import must never be reported as `SYNCED`.

## 7. GST and mixed-rate handling

### 7.1 What works

- Supplier and customer state codes are validated.
- Intra-state requires CGST and SGST/UTGST; inter-state requires IGST.
- GSTIN format, registration type, and state consistency are checked.
- Exempt and nil treatments can have no tax ledgers.
- GST hard errors are included in `invoice_validation_errors`.
- Tax allocations must sum to the invoice tax, and the party/tax entries must reconcile.
- Read-back verifies the party total and each tax ledger amount.

### 7.2 Critical limitation: mixed GST rates

The data model has no per-line GST rate:

- `group_invoice_items` groups by item price, not by GST rate.
- Line-level `tax` and `discount` are rejected as `unsupported_line_adjustments`.
- `_outbound_invoice_snapshot` selects one configured set of tax ledgers and computes each amount as:

  `(invoice.subtotal - invoice.discount) × configured rate / 100`

- Approval writes that computed tax back to the invoice and freezes it.

Consequences:

1. A basket containing, for example, 5% and 12% goods cannot be represented correctly.
2. The current path does **not** detect that the basket is mixed-rate. It can apply the configured rate set to the entire subtotal.
3. If the operator configures only the 5% ledgers, the 12% lines are under-taxed. If only 12% is configured, the 5% lines are over-taxed.
4. The existing test named `TaxCannotBeOmittedAndDifferentRatesRemainSeparate` only proves that omitting tax allocations fails. It does not test multiple GST rates.
5. CESS is not modelled at all.

This is a higher-severity finding than optional-voucher absence because it can produce an incorrect posted tax invoice without a diagnostic.

### 7.3 Required R1 change

Add one of these, in order of preference:

1. A GST rate on each invoice line, with per-rate tax allocation and reconciliation to line amounts.
2. Explicit line-level tax amounts and tax ledgers, validated per line.

At minimum, R1 must **detect mixed GST rates and block** before approval until per-line allocation exists. A configured rate must never be applied to the whole subtotal when lines carry different GST rates.

### 7.4 GST validation enforcement audit

| Stage | Entry point | Revalidates GST? | Can GST hard errors proceed? | Control gap |
|---|---|---|---|---|
| Readiness | `invoice_readiness` (`services.py:734`) | Yes, calls `invoice_validation_errors` | No; blocking issues are returned | Purely advisory; no state change |
| Approval | `orders/views.py` approval path | Yes, through readiness | No; approval is refused | Frozen snapshot can become stale only if policy changes |
| Enqueue (new job) | `enqueue_dispatch_invoice` (`services.py:105`) | Yes, recomputes from snapshot | No; job becomes `MAPPING_REQUIRED` | None for new jobs |
| Enqueue (existing job) | Same function, existing-job branch | No; returns the existing job | Existing `QUEUED` job is reused even if current validation would fail | Requeue path can bypass a newly added rule |
| Validation-only requeue | Same function, `source=MANUAL` | No; it clears the error and queues | Yes, if gates are enabled and the job previously passed validation | No revalidation before `QUEUED` |
| Test import | `AdminInvoiceTestImportView` (`views.py:2129`) | Through enqueue only | No, unless the existing-job path is used | No independent readiness call |
| Manual/auto sync | `AdminInvoiceSyncJobView`, auto-sync | Through enqueue only | Same existing-job caveat | No revalidation on reuse |
| Claim | `ConnectorInvoiceJobView` (`views.py:584`) | No | A `QUEUED` job is assumed valid | No policy-version check at handoff |
| Connector report | `ConnectorInvoiceJobReportView` (`views.py:633`) | No | It trusts the frozen job snapshot | No GST recheck after work |
| Agent import | `TallyInvoiceSyncService` | No | It trusts the backend snapshot | No defense-in-depth check |
| Retry | `AdminInvoiceSyncRetryView` (`views.py:2233`) | No | It queues `FAILED/VALIDATION_FAILED` without rechecking | No revalidation before retry |
| Validate endpoint | `AdminInvoiceSyncValidateView` (`views.py:2263`) | Yes, diagnostic only | It does not mutate the job | Safe, but not enforcement |

Conclusion: no normal-path bypass was found for a **new** job. The gaps are stale-snapshot paths: existing-job reuse, validation-only requeue, retry, claim, and agent import. Add one shared `assert_invoice_sendable(job)` that revalidates the frozen snapshot with the current policy version and is called at enqueue, retry, claim, report, and immediately before the agent builds XML. If the policy version changed, block and require explicit re-approval rather than silently using the old result.

## 8. R1 plan changes required

The existing R1 plan is directionally sound but needs these changes before implementation.

### P0 — must change

1. **Mixed-rate tax safety.** Add per-line GST rate and per-rate tax allocation, or block mixed-rate invoices. Add tests for 5%, 12%, 18%, and 28% combinations, intra-state and inter-state.
2. **Optional proof gate.** Do not implement optional finalization until R1.0 proves the exact XML, read-back, numbering, and regularisation behaviour. Keep `TALLY_OPTIONAL_VOUCHER_ENABLED=False`.
3. **Optional policy approval.** Freezing `OPTIONAL_PREFERRED` must record the explicit expected state. A regular fallback requires a new operator approval.
4. **Read-back expansion.** Add `ISOPTIONAL`, `ISINVOICE`, `PERSISTEDVIEW`, `ALTERID`, `MASTERID`, voucher number/date, reference, party, totals, tax allocations, GSTIN, place of supply, GST registration type, and HSN. Missing fields remain unverified, not assumed.
5. **Voucher-type capability.** Import parent/base voucher type and optional-default state where available. Make inventory capability blocking for inventory lines, not a warning.
6. **Accounting Invoice mode.** Keep it out of R1.0 and R1.1. Add it only as a separately tested mode with explicit rule selection; never use it as a stock-mapping fallback.

### P1 — should change

1. Add `optional_capability_unverified`, `optional_readback_unverified`, `optional_finalization_unverified`, and `mixed_gst_rate_unsupported` diagnostics.
2. Add test cases for optional pending, optional finalization success/failure, duplicate optional retry, and read-back mismatch.
3. Add a read-only “resolve and preview” path showing the frozen optional policy and tax allocation before approval.
4. Store `ALTERID` and a read-back payload hash to detect later alteration.
5. Document that all tax amounts are INR and that CESS, multi-currency, and non-domestic supply are out of scope.

### P2 — keep as planned

- Rule priority and conflict UX.
- Status-aware connection selection.
- Pending/finalized filters.
- Audit history for rule and optional-state changes.

### 8A. Unsupported assumptions in the current R1 plan

The R1 plan must not be implemented on top of these assumptions:

1. Optional vouchers can be treated as a separate voucher type. They are a state of an existing voucher type; optional default may be a voucher-type setting.
2. `<ISOPTIONAL>` is proven for the installed build. It is only seen in third-party samples.
3. An optional voucher can be reported as `SYNCED`. It remains pending and non-posting until regularised.
4. A regular fallback is safe when optional import is unsupported. It changes the accounting effect and requires a new explicit approval.
5. One global voucher type and one global sales ledger are enough. Dynamic selection needs explicit rules and conflict detection.
6. A flat tax-ledger list is enough. Mixed-rate sales need per-rate ledger sets and per-line allocation.
7. The configured GST rate can be applied to the whole invoice subtotal. This is unsafe whenever line rates differ.
8. Customer GST treatment is the same as supply tax treatment. Exempt, nil, non-GST, unregistered, and composition need separate resolution.
9. `Default` numbering is automatic. It is inconclusive and currently blocks readiness.
10. Item Invoice and Accounting Invoice are interchangeable. They have different stock, quantity, HSN, and read-back behaviour.
11. Shared stock masters behave identically in both invoice modes. That is unverified.
12. Read-back proves the posted voucher. It currently proves identifier, number, date, totals, party, tax amounts, and inventory lines only.
13. Finalisation can be automated. No finalisation semantics or API have been proven.
14. Export/SEZ and non-domestic supply are supported. They are not modelled.
15. CESS is supported. It is not modelled.
16. A voucher type marked inventory-capable is sufficient. It does not prove Item Invoice or optional compatibility.
17. Ledger tax-calculation settings are known. They are not imported, so Tally may calculate differently from StockFlow.
18. `F11` optional-voucher configuration is known. It is not recorded in the current baseline.

### 8B. Recommended implementation sequence

| Order | Work | Exit condition |
|---:|---|---|
| 0 | Finish or explicitly defer the blocked Tally test in Section 9 | Optional is either proven or formally out of R1 |
| 1 | Stop unsafe mixed-rate posting | Mixed-rate invoices block; tests cover intra/inter and 5/12/18/28% |
| 2 | Add rule metadata and resolver | Deterministic sales ledger and tax ledger resolution with no fallback |
| 3 | Add per-line GST rate and per-rate allocation | Tax reconciles line-by-line to invoice total |
| 4 | Expand read-back and freeze evidence | Identifier, number, date, `ALTERID`, optional state, GST details, HSN |
| 5 | Add optional state model and policy | `REGULAR` and `OPTIONAL_PENDING`; no silent fallback |
| 6 | Add agent optional build/read-back only after proof | Optional state round-trips; finalisation proven or unavailable |
| 7 | Add UI for rules, optional policy, and pending state | Operator can preview and explicitly approve |
| 8 | Run isolated test-company end-to-end | Regular and optional outcomes match Tally |
| 9 | Enable production writes behind gates | Only after all prior exits pass |

Steps 1–3 are prerequisites for any production invoice write. Step 6 is blocked by Section 9.

## 9. Blocked test and proposed procedure

**Status: not executed. Requires explicit approval because it creates and modifies vouchers in TallyPrime.**

Use an isolated test company only. Do not use `Stock_flow` or any production company. Keep all StockFlow write gates false. The test must be performed by an operator with a company backup and a documented cleanup step.

Proposed matrix:

| Step | Action | Evidence to record |
|---:|---|---|
| 1 | Record installed TallyPrime build, F11 optional-voucher setting, voucher type, numbering method, and “Make Optional by default” state | Build, company GUID, voucher type, numbering |
| 2 | Export an existing regular Sales voucher as XML | Full XML, `ISINVOICE`, `PERSISTEDVIEW`, `GUID`, `MASTERID`, `ALTERID`, number |
| 3 | Create one optional Sales voucher in the test company with a unique reference | Optional register entry, Day Book view, posting status |
| 4 | Export the optional voucher as XML | Presence and value of `ISOPTIONAL`; number, GUID, reference, date |
| 5 | Import one voucher with `ISOPTIONAL=Yes` using a unique reference | `CREATED`, `EXCEPTIONS`, `ERRORS`, number, register visibility |
| 6 | Import one voucher with `ISOPTIONAL=No` using a different unique reference | Control case; confirm regular posting |
| 7 | Re-import the same optional reference/GUID | No duplicate; observe update/create behaviour |
| 8 | Read back through a collection request that includes optional and state fields | `ISOPTIONAL`, number, date, `MASTERID`, `ALTERID`, reference, totals |
| 9 | Convert the optional voucher to Regular and save | Read-back state change, number, posting, GST/sales register inclusion |
| 10 | Test a failed/unknown import and retry | No duplicate, no false completion |
| 11 | Remove test vouchers and restore the test company | Cleanup evidence |

Exit criteria:

- The accepted optional XML is documented exactly.
- The optional voucher is proven not to post until regularised.
- Read-back can distinguish optional/pending from regular/finalized.
- Numbering and duplicate behaviour are proven for both states.
- Finalization is either proven with exact steps, or marked unavailable and R1 is re-scoped to regular-only.

If any step requires creating a voucher, deleting a voucher, or altering the test company, stop and obtain explicit approval first. R1.0 does not authorize those actions.

## 10. GO / NO-GO

### NO-GO

- Optional Sales vouchers: unverified XML and read-back; no state model or finalization.
- Accounting Invoice: unsupported.
- Mixed GST rates: unsafe; tax is applied at invoice level with no mixed-rate detection.
- CESS, discounts, and multi-currency: unsupported.
- Universal rule engine: not implemented.

### CONDITIONAL GO

A regular-only Item Invoice path may proceed to a controlled test after:

1. The sales ledger is changed from `Trends` to an imported Sales/income ledger.
2. CGST/SGST and IGST tax ledgers are configured with explicit rates.
3. Voucher numbering is confirmed as automatic, not inferred from `Default`.
4. Stock mappings are verified with HSN and unit.
5. Mixed GST-rate invoices are blocked.
6. The isolated test company and allowlist are approved.
7. A controlled test import is separately authorized.

Optional and Accounting Invoice remain disabled until Section 9 passes.

## 11. Evidence index

Primary code:

- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/TallyVoucherReadBack.cs`
- `backend/apps/tally/services.py`
- `backend/apps/tally/invoicing.py`
- `backend/apps/tally/gst.py`
- `backend/apps/orders/views.py`
- `backend/apps/tally/views.py`
- `backend/apps/tally/models.py`
- `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs`
- `backend/apps/tally/test_accounting_safety.py`
- `backend/apps/tally/test_approval.py`
- `backend/apps/tally/test_invoice_flow.py`
- `backend/apps/tally/test_sync_audit.py`

Prior evidence:

- `docs/tally/UNIVERSAL_CONNECTOR_R0_AUDIT_AND_FIELD_MATRIX.md`
- `docs/tally/UNIVERSAL_CONNECTOR_R1_IMPLEMENTATION_PLAN.md`

Public references:

- TallyHelp, Optional Vouchers: https://help.tallysolutions.com/article/Tally.ERP9/Voucher_Entry/Optional_Non-Accounting_Vouchers/Optional_Vouchers.htm
- TallyHelp, Voucher Types: https://help.tallysolutions.com/voucher-types-tally/
- TallyHelp, Optional Vouchers Register: https://help.tallysolutions.com/article/Tally.ERP9/Reports/MIS_Reports/Display_Optional_Vouchers.htm
- TallyHelp, Sample XML: https://help.tallysolutions.com/sample-xml/

# Universal TallyPrime Connector — R1 Implementation Plan

Status: proposed, no code or schema changes made  
Date: 2026-11-09  
Depends on: `docs/tally/UNIVERSAL_CONNECTOR_R0_AUDIT_AND_FIELD_MATRIX.md`

## 1. Goal

Extend the existing single-voucher-type invoice sync into a universal connector that can:

- select voucher type, sales ledger, tax ledgers, and optional-voucher policy by deterministic rules;
- support regular and optional Sales vouchers without marking optional vouchers as complete;
- prove voucher state by read-back;
- reject ambiguous, incomplete, or unverified configurations instead of guessing;
- preserve the current GST, stock, numbering, and write-gate safety controls.

## 2. Non-goals for R1

- No automatic guessing of missing Tally masters.
- No automatic replacement of an invalid sales ledger such as `Trends`.
- No silent default Tally company, voucher type, tax rate, HSN, unit, or item.
- No optional finalization unless the installed TallyPrime build proves the operation.
- No production gate enablement as part of the code change.
- No broad refactor of unrelated Tally ledger, stock, or outstanding flows.

## 3. Design principles

1. **Resolve once, freeze once.** Resolve the mapping rule before approval and freeze the result into the approved snapshot. The agent must not re-resolve mutable rules.
2. **No rule means block.** Missing, overlapping, or partially verified rules produce actionable diagnostics.
3. **Optional is a state, not a success.** `OPTIONAL_PENDING` is not `SYNCED`.
4. **Read-back proves state.** A write is not complete until the voucher is read back and matched.
5. **Additive rollout.** New schema and behavior stay behind flags; existing regular-voucher behavior remains the fallback until the new path is verified.
6. **Operator data stays operator-owned.** The connector recommends and blocks; it does not invent replacements for invalid Tally data.

## 4. Target architecture

### 4.1 Mapping rule model

Add one rule table and one tax-ledger table. Do not add a separate profile hierarchy.

`TallyMappingRule`

| Field | Purpose |
|---|---|
| `connection` | Tally company connection. |
| `name` | Operator-readable rule name. |
| `priority` | Deterministic ordering; lower or higher is fixed by one documented convention. |
| `is_active` | Enable/disable without deleting history. |
| `conditions` | JSON: GST registration types, B2B/B2C, intra/inter state, customer group/class, item category/class. |
| `voucher_type` | Target Tally voucher type. |
| `voucher_mode` | Must be `INVENTORY` for current invoice lines. |
| `sales_ledger` | FK to an imported Sales/income ledger. |
| `optional_policy` | `REGULAR_ONLY`, `OPTIONAL_PREFERRED`, or `OPTIONAL_REQUIRED`. |
| `numbering_policy` | `VERIFIED_AUTOMATIC` or explicit operator confirmation state. |
| `verified_at`, `verified_by` | Verification audit. |

`TallyTaxLedgerRule`

| Field | Purpose |
|---|---|
| `connection` | Tally company connection. |
| `mapping_rule` | Optional parent rule; null means shared. |
| `tax_kind` | `CGST`, `SGST`, `IGST`, `CESS`, etc. |
| `rate` | Tax rate as a decimal. |
| `ledger` | FK to an imported Duties & Taxes ledger. |
| `is_active` | Enable/disable. |

Add a unique constraint to prevent duplicate active tax rows for the same connection/rule/kind/rate.

Rule resolution must be deterministic. Inactive rules are ignored. If more than one active rule matches with equal priority, resolution blocks with `mapping_rule_ambiguous`. If no rule matches, resolution blocks with `mapping_rule_missing`.

### 4.2 Optional voucher lifecycle

Extend `TallyInvoiceSyncJob` with additive fields:

| Field | Purpose |
|---|---|
| `optional_policy_snapshot` | Frozen policy used for the request. |
| `expected_tally_state` | `REGULAR` or `OPTIONAL_PENDING`. |
| `tally_is_optional` | Read-back state; null until read. |
| `tally_master_id` | Tally master identifier, if returned. |
| `tally_alter_id` | Tally alter identifier, if returned. |
| `tally_reference` | Reference used for read-back and idempotency. |
| `finalized_at` | Set only after finalization is read back and verified. |
| `last_readback_at` | Last successful state read. |
| `readback_payload_hash` | Tamper-evident summary of the read-back evidence. |

Proposed status additions:

- `OPTIONAL_PENDING` — Tally accepted the voucher as optional; not complete.
- `OPTIONAL_FINALIZED` — read-back proves the optional voucher is finalized.
- `FINALIZATION_FAILED` — finalization was attempted and failed.
- `READBACK_MISMATCH` — Tally state does not match the frozen request.

`SYNCED` remains regular-voucher success only. Existing jobs keep their current statuses.

### 4.3 Resolver contract

Add a single resolver, for example `resolve_mapping_rule(invoice, connection, ledger)` in `backend/apps/tally/services.py`.

It returns:

- selected rule;
- selected sales ledger;
- selected tax ledgers by rate/kind;
- optional policy;
- numbering evidence;
- blocking and warning diagnostics.

The resolver must be pure with respect to configuration: it reads current config but does not write. Approval freezes the result.

### 4.4 Required diagnostics

Add stable codes to `backend/apps/tally/diagnostics.py`:

| Code | Blocking | Meaning |
|---|---|---|
| `mapping_rule_missing` | Yes | No active rule matches the invoice. |
| `mapping_rule_ambiguous` | Yes | Multiple rules match at the same precedence. |
| `mapping_rule_incomplete` | Yes | Matched rule lacks a required ledger or policy. |
| `sales_ledger_invalid` | Yes | Selected ledger is a customer/Sundry Debtors or non-Sales ledger. |
| `tax_ledger_missing` | Yes | A required tax kind/rate has no ledger. |
| `optional_policy_invalid` | Yes | Policy cannot be satisfied by the verified voucher type. |
| `optional_capability_unverified` | Yes for optional requests | Tally did not prove optional voucher support. |
| `optional_readback_unverified` | Yes | Optional state could not be read back. |
| `optional_finalization_unverified` | Yes | Finalization cannot be proven. |
| `voucher_numbering_unverified` | Yes | Existing behavior; keep. |
| `voucher_inventory_capability_unverified` | Yes for inventory invoices | Upgrade from warning to blocking when inventory lines exist. |

## 5. Backend changes

### 5.1 Models and migrations

Files: `backend/apps/tally/models.py`, next `backend/apps/tally/migrations/` file.

- Add `TallyMappingRule` and `TallyTaxLedgerRule`.
- Add optional-voucher/read-back fields to `TallyInvoiceSyncJob`.
- Add indexes on `(connection, is_active, priority)` and `(connection, status, -created_at)`.
- Add audit action values for rule creation, rule verification, optional finalization, and read-back mismatch.

Migration rules:

- Additive only; no column drops or renames.
- Nullable or defaulted new fields.
- Data migration creates a disabled legacy rule from each non-empty `accounting_config`. It must not invent a valid sales ledger. If `sales_ledger` is invalid, the migrated rule remains disabled and blocks.
- Do not mutate or delete existing `accounting_config`; keep it as a rollback source.
- Add `TALLY_RULE_ENGINE_ENABLED=False` and `TALLY_OPTIONAL_VOUCHER_ENABLED=False` defaults.
- All gates remain false.

### 5.2 Readiness and enqueue

Files: `backend/apps/tally/services.py`, `backend/apps/tally/gst.py`, `backend/apps/tally/diagnostics.py`.

- Resolve and validate the rule before freezing.
- Freeze selected voucher type, sales ledger, tax ledgers, optional policy, numbering evidence, and rule identifier into `approved_tally_snapshot`.
- Keep `invoice_validation_errors` authoritative for line/tax/stock/GST reconciliation.
- Keep GST hard errors in `gst_classification_errors`.
- Block missing/ambiguous rules; never fall back to the first enabled connection by `id`.
- Select connections by `is_enabled=True` and status `CONNECTED` or explicitly verified; fail on ambiguity.
- Preserve `enqueue_dispatch_invoice` idempotency key behavior and extend it for optional requests.

### 5.3 Connector endpoints

Files: `backend/apps/tally/views.py`, `backend/apps/tally/serializers.py`.

- Claim response carries frozen optional policy and expected state.
- Report endpoint accepts read-back state: optional flag, voucher number, date, master/alter IDs, reference.
- A regular voucher may transition to `SYNCED` only after read-back.
- An optional voucher transitions to `OPTIONAL_PENDING`, not `SYNCED`.
- Add a finalization endpoint or command that is separately authorized, audited, and feature-flagged.
- Expose pending/finalized counts and read-back evidence in job details.

## 6. .NET agent changes

Files:

- `tally-agent/src/StockFlowTallyAgent.Core/Models/OutboundInvoice.cs`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/TallyVoucherReadBack.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs`

Changes:

1. Add optional policy and expected state to the outbound payload.
2. Emit `ISOPTIONAL` only for optional requests. Do not emit it for regular vouchers.
3. Keep regular-voucher XML unchanged when optional policy is `REGULAR_ONLY`.
4. Extend read-back to include:
   - `ISOPTIONAL`;
   - voucher type and number;
   - date;
   - `GUID`, `MASTERID`, `ALTERID`, `REFERENCE`;
   - party ledger;
   - total and line/tax totals where available.
5. Distinguish import outcomes: regular created, optional pending, rejected, unknown.
6. Report the raw state summary to the backend; keep parsing tolerant of missing fields and report them as unverified.
7. Implement finalization only after the Tally test company proves the exact XML/action. Until then, finalization stays unavailable and `optional_finalization_unverified` blocks completion.
8. Add idempotency tests for duplicate claims/retries of regular and optional requests.

Do not add speculative Tally fields that the target build has not accepted.

## 7. Flutter changes

Files: `mobile/lib/features/tally/tally_accounting_screen.dart`, `mobile/lib/features/tally/tally_invoice_sync_screen.dart`, `mobile/lib/features/tally/tally_imported_masters_screen.dart`, `mobile/lib/data/repositories.dart`.

Changes:

1. Replace the single voucher/sales-ledger form with an ordered rule list:
   - conditions;
   - priority;
   - voucher type;
   - sales ledger;
   - optional policy;
   - tax ledger rows;
   - verification state.
2. Show overlap/conflict warnings before save. Never auto-pick a winner.
3. Show connection status and block selection of `PENDING` or unverified connections.
4. Add a read-only “Test resolution” preview for an invoice ID. It must not write.
5. Add invoice-sync filters for `OPTIONAL_PENDING`, `OPTIONAL_FINALIZED`, `READBACK_MISMATCH`, and `FINALIZATION_FAILED`.
6. Show optional policy, expected state, and read-back evidence in job details.
7. Make “finalize” a separate confirmation action with an explicit warning; hide it when unavailable.
8. Keep the existing “outbound writes disabled” banner and honest readiness messages.

## 8. Migration and rollout plan

### Phase R1.0 — Capability proof (blocked until test company approved)

- Confirm the installed TallyPrime build and connector allowlist.
- Probe optional Sales voucher XML in an isolated test company.
- Prove pending/finalized visibility and read-back fields.
- Record exact accepted XML and outcomes.
- No production writes.

Exit: optional semantics documented, or optional support marked unavailable and the plan re-scoped to regular-only.

### Phase R1.1 — Additive schema

- Add models, fields, indexes, migration, and data migration.
- Default feature flags false.
- No behavior change when flags are false.

Exit: migration applies cleanly on a copy; rollback verified.

### Phase R1.2 — Resolver and diagnostics

- Implement deterministic rule resolution, tax mapping, optional policy validation, and diagnostics.
- Wire readiness and enqueue behind `TALLY_RULE_ENGINE_ENABLED`.
- Add unit and integration tests for conflict, missing rule, invalid ledger, missing tax, and GST blocking.

Exit: all new diagnostics have tests; legacy regular path unchanged with flag off.

### Phase R1.3 — Agent optional/read-back

- Add payload fields, conditional `ISOPTIONAL`, read-back fields, and outcome mapping.
- Add finalization only if R1.0 proves it.
- Add duplicate/retry tests.

Exit: regular path still passes; optional path reports pending correctly; no false `SYNCED`.

### Phase R1.4 — Flutter rule and status UI

- Add rule editor, conflict preview, connection gating, pending/finalized filters, and read-back details.
- Add widget/unit tests for blocking states.

Exit: operator can configure and verify a rule without guessing; ambiguous rules are visibly blocked.

### Phase R1.5 — Test-company end-to-end

Run the full matrix in Section 9 with gates enabled only for the isolated test company.

Exit: written evidence, no duplicate vouchers, optional vouchers never marked complete early, all safety checks pass.

### Phase R1.6 — Production readiness

- Enable flags only after explicit approval.
- Keep write gates false until a separate production authorization.
- Monitor first jobs manually.

## 9. Test matrix

| Case | Expected result |
|---|---|
| Regular B2B intra-state | Rule selected; CGST/SGST mapped; voucher syncs and read-back matches. |
| Regular B2C intra-state | Rule selected; GST treatment correct; no guessed customer GSTIN. |
| Regular inter-state | IGST ledger selected; place of supply correct. |
| Exempt/nil supply | Tax ledgers optional only under the explicit exempt policy. |
| No matching rule | `mapping_rule_missing`; enqueue blocked. |
| Two equal-priority matching rules | `mapping_rule_ambiguous`; enqueue blocked. |
| Sales ledger is customer ledger | `sales_ledger_invalid`; enqueue blocked. |
| Missing tax ledger for required kind/rate | `tax_ledger_missing`; enqueue blocked. |
| Voucher numbering `Default` | `voucher_numbering_unverified`; enqueue blocked unless explicitly verified. |
| Inventory capability unverified | `voucher_inventory_capability_unverified`; enqueue blocked for inventory lines. |
| Optional preferred | Voucher created as optional; job becomes `OPTIONAL_PENDING`; read-back proves optional. |
| Optional required but unsupported | `optional_capability_unverified`; no write. |
| Optional pending read-back | No `SYNCED`; pending tab shows the job. |
| Finalization succeeds | Read-back proves finalized; `OPTIONAL_FINALIZED`; audit recorded. |
| Finalization fails | `FINALIZATION_FAILED`; no destructive retry; operator review. |
| Duplicate retry | No duplicate voucher; idempotency key and read-back reconcile. |
| Read-back mismatch | `READBACK_MISMATCH`; no completion. |
| Stock mapping missing HSN/unit | Existing stock diagnostics block. |
| GST classification hard error | `invoice_validation_errors` includes it; approval/enqueue blocked. |
| Write gates false | No outbound write; UI/agent report disabled honestly. |

## 10. Acceptance criteria

- No missing mapping silently falls back to a default company, voucher, ledger, tax rate, HSN, unit, or item.
- Ambiguous rules never enqueue.
- Optional vouchers are never reported as `SYNCED` or complete.
- Finalization is proven by read-back and audited.
- GST classification errors remain blocking at readiness, approval, enqueue, retry, and agent import.
- Existing regular-voucher jobs continue to work with the rule engine disabled.
- All write gates remain false by default and require explicit authorization.
- Migration is additive and reversible without destroying existing configuration.

## 11. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Optional voucher XML/read-back differs on the installed Tally build | Prove in R1.0 test company before implementation; keep finalization unavailable until proven. |
| Finalization duplicates or alters the wrong voucher | Stable reference, read-back match, single-purpose endpoint, audit, no blind retry. |
| Multiple connections per brand select the wrong company | Status-aware selection, explicit connection on rule/job, ambiguity block. |
| Data migration invents an invalid rule | Migrate as disabled; never substitute `Trends` or any guessed ledger. |
| Rule engine changes regular-voucher behavior | Feature flag default false; regression tests; legacy config remains. |
| Operator confusion between pending and complete | Distinct statuses, filters, and billing/operational warnings. |

## 12. Open decisions

Recommended defaults are listed first.

1. Optional auto-finalization: default **off**; require explicit operator action until proven safe.
2. Rule scope: default **per connection**, not global per brand.
3. Multiple Tally companies per brand: allow, but require an explicit connection on the approved snapshot; no fallback by `id`.
4. Tax ledger mapping: default **explicit by tax kind and rate**; no inferred rate-to-ledger mapping.
5. Optional numbering: require proven automatic numbering or explicit verified operator confirmation.
6. Optional voucher completion: require read-back proof; if the build cannot prove state, optional mode stays disabled.

## 13. Authorization request

R1 requires approval for:

1. Read-only capability probing against the isolated test company.
2. Additive schema migration and code changes with all write gates false.
3. Test-company write tests only after the optional XML and read-back behavior is proven.

No production write, master sync, or gate enablement is included in this plan without a separate explicit authorization.

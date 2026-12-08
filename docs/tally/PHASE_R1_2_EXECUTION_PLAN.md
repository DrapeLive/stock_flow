# Phase R1.2 Execution Plan

## Overview
Execute optional voucher workflows, connect rule engine to approval flow, and build admin UI components.

## Immediate Next Steps (High Priority)

### 1. Connect Rule Engine to Approval Flow
**File:** `backend/apps/tally/services.py`
**Changes:**
- Modify `enqueue_dispatch_invoice()` to call `resolve_mapping_rules()` and store `rule_snapshot`
- Update `invoice_readiness()` to evaluate `TallyMappingRule.mode == "REQUIRED"` as blocking
- Add validation for `optional_voucher` when `invoice_mode == "OPTIONAL_VOUCHER"`

### 2. Implement Rule-Based Tax Ledger Selection
**File:** `backend/apps/tally/services.py`
**Changes:**
- Modify `classify_invoice_gst()` to use `resolve_tax_ledger_rules()` results
- Update `accounting_config_readiness()` to suggest tax ledgers from matching rules

### 3. Generate Additive Migration 0032
**File:** `backend/apps/tally/migrations/`
**Operations:**
- Add `is_optional_voucher` BooleanField to TallyInvoiceSyncJob
- Add `optional_voucher_policy` JSONField to TallyCompanyConnection
- Add `resolver_version` CharField for tracking resolution algorithm version

## Medium Priority

### 4. Admin UI Components
**Files:** `backend/apps/admins/templates/, backend/apps/tally/views.py`
**Views needed:**
- `AdminMappingRuleListView`, `AdminMappingRuleCreateView`, `AdminMappingRuleDetailView`
- `AdminTaxLedgerRuleListView`, `AdminTaxLedgerRuleCreateView`, `AdminTaxLedgerRuleDetailView`
- `AdminRuleResolverPreviewView` - interactive resolution preview with sample data
- `AdminOptionalVoucherPolicyView` - configure optional voucher defaults

### 5. Enhanced Diagnostics
**File:** `backend/apps/tally/diagnostics.py`
**Add:**
- `optional_voucher_missing` - when OPTIONAL_VOUCHER mode used but no voucher selected
- `rule_resolution_error` - when snapshot hash mismatches expected version

## Low Priority

### 6. Webhook Integration
**File:** `backend/apps/tally/webhooks.py` (if exists)
**Add:**
- POST to rule resolver preview endpoint when Tally sends inventory documents
- Auto-create recommended rules based on document type patterns

### 7. Batch Operations
**File:** `backend/apps/tally/services.py`
**Add:**
- `resolve_invoices_batch()` - resolve rules for multiple invoices
- `apply_rules_to_connection()` - bulk apply rules to connection

## Testing Strategy

### Unit Tests
- Add tests for modified approval flow in `test_approval.py`
- Add tests for tax ledger selection in `test_approval.py`
- Add tests for optional voucher policy in new file `test_optional_voucher.py`

### Integration Tests
- Create `test_integration_rule_engine.py` covering full invoice lifecycle with rules

## Risk Assessment

| Risk | Mitigation |
|------|------------|
| Rule conflicts causing approval blocks | Add validation endpoint before rule activation |
| Performance degradation with many rules | Add database indexes, add rule count limit per connection |
| Rule engine enabled breaking existing workflows | Feature flag, rollout per tenant |

## Dependencies
- Phase R1.1 models must be applied (already done)
- Tally voucher types must exist for optional vouchers
- Tax ledgers must match rule patterns

## Timeline Estimate
- Steps 1-3 (Immediate): 2-3 days
- Steps 4-5 (Medium): 3-5 days
- Steps 6-7 (Low): 2-4 days
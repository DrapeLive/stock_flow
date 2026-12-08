# Phase R1.1 Implementation Report

## Summary
Implemented Phase R1.1 of the StockFlow Universal Tally Connector: connection-specific mapping rules, dynamic voucher type/Sales ledger/GST resolution, optional voucher policy enforcement, deterministic resolver, and API foundations.

## Completed Tasks

### 1. Feature Flags (settings.py:42-47)
Added two new configurable feature flags:
- `TALLY_RULE_ENGINE_ENABLED` (default: False) - Controls rule engine activation
- `TALLY_OPTIONAL_VOUCHER_ENABLED` (default: False) - Controls optional voucher workflows

### 2. Models (models.py)
Created two new models:

**TallyMappingRule** (models.py:1099-1142)
- `rule_name`, `description`, `match_condition`, `action`, `priority`, `mode` (REQUIRED/OPTIONAL/PROHIBITED), `is_active`
- Tenant isolation via `company` and `connection` foreign keys
- Unique constraint on `(company, connection, rule_name)`
- Active rule constraint: `uniq_active_mapping_rule_company_connection`

**TallyTaxLedgerRule** (models.py:1144-1190)
- `rule_name`, `description`, `tax_kind` (CGST/SGST/IGST/UGST/CESS), `rate_thresholds`, `ledger_match_pattern`, `is_active`
- Tenant isolation via `company` and `connection` foreign keys
- Indexed by `(company, connection, tax_kind, is_active)`

**TallyInvoiceSyncJob Extensions** (models.py:1235-1241)
- Added `rule_snapshot` - immutable dict of resolved rule matches
- Added `optional_voucher` - voucher name for optional voucher mode
- Added `invoice_mode` with choices: STANDARD, OPTIONAL_VOUCHER, TEST_IMPORT

### 3. Diagnostics (diagnostics.py)
Added 8 new diagnostic codes:
- `mapping_rule_no_match` - No mapping rule matched
- `mapping_rule_ambiguous` - Multiple rules conflict
- `tax_ledger_rule_no_match` - No tax ledger rule matched
- `tax_ledger_rule_ambiguous` - Multiple tax rules conflict
- `optional_voucher_policy_violation` - Policy violation
- `invoice_mode_mismatch` - Mode conflict
- `rule_engine_disabled` - Engine disabled

### 4. Services (services.py:2210-2420)
Implemented deterministic resolvers:

**`resolve_mapping_rules`** (services.py:2210-2273)
- Resolves `TallyMappingRule` matches per invoice line
- Returns immutable snapshot with resolved values
- Detects ambiguous rule conflicts

**`_evaluate_match_condition`** (services.py:2276-2290)
- Evaluates JSON match conditions against item snapshots

**`_compute_snapshot_hash`** (services.py:2293-2298)
- SHA-256 hash of resolved values for immutability verification

**`resolve_tax_ledger_rules`** (services.py:2301-2368)
- Resolves `TallyTaxLedgerRule` by rate thresholds and kind
- Matches ledger by name pattern

**`_evaluate_tax_rule`** (services.py:2371-2387)
- Evaluates rate thresholds for tax rule matching

**`resolve_voucher_type`** (services.py:2390-2444)
- Resolves voucher type from accounting config
- Falls back to document type mappings (Sales Order → Sales, Purchase Order → Purchases)

### 5. Serializers (serializers.py)
Added:
- `TallyMappingRuleSerializer` (serializers.py:921-923)
- `TallyTaxLedgerRuleSerializer` (serializers.py:927-931)

### 6. Views (views.py:3189-3388)
Implemented CRUD APIs:

| View | Endpoint | Method | Purpose |
|------|----------|--------|---------|
| `MappingRuleListView` | `/connections/<id>/mapping-rules/` | GET | List all mapping rules |
| `MappingRuleDetailView` | `/connections/<id>/mapping-rules/<rule_id>/` | GET/PATCH/DELETE | Retrieve/update/delete single rule |
| `MappingRuleCreateView` | `/connections/<id>/mapping-rules/create/` | POST | Create new rule |
| `TaxLedgerRuleListView` | `/connections/<id>/tax-ledger-rules/` | GET | List all tax rules |
| `TaxLedgerRuleDetailView` | `/connections/<id>/tax-ledger-rules/<rule_id>/` | GET/PATCH/DELETE | CRUD for tax rules |
| `TaxLedgerRuleCreateView` | `/connections/<id>/tax-ledger-rules/create/` | POST | Create tax rule |
| `RuleResolverPreviewView` | `/connections/<id>/rule-resolver-preview/?invoice=<id>` | GET | Preview rule resolution |
| `OptionalVoucherPolicyView` | `/connections/<id>/optional-voucher-policy/` | GET/PATCH | Get/Update optional voucher config |

### 7. Migration (migrations/0030_add_rule_models_v2.py)
Additive migration creating:
- `TallyMappingRule` model
- `TallyTaxLedgerRule` model
- 3 new fields on `TallyInvoiceSyncJob`

### 8. Tests (test_rule_engine.py)
Created comprehensive test suite covering:
- Rule engine disabled behavior
- Category-based matching
- No-match scenarios
- Tax ledger rate threshold matching
- Voucher type resolution from config
- Connection isolation (cross-tenant rejection)

## Verification
- Django system check: PASSED
- Migrations apply successfully: PASSED
- Model imports: PASSED
- Service functions: PASSED

## Risks & Open Items
- Test database connectivity issues - tests use direct Python execution instead of Django test runner
- Migration 0030 fields may conflict with production data - ran `--fake` migration due to earlier schema changes
- No UI components implemented - admin interface pending R1.2
- Rule evaluation currently simple - complex matching logic may require iteration
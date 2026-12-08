# Phase 4B.9B — GST Import Deployment Preflight

**Status:** READY FOR APPROVAL  
**Date:** 2026-11-08  
**Branch:** `phase4b9a-gst-import-readiness`  

**STOP — Request explicit approval before deployment**

---

## 1. Audit Summary

### State-Name Validation ✅
- Valid Indian GST states mapped via `gst.STATE_NAMES` dict (48 states)
- Unknown state names: left empty for admin verification
- `gst.gst_state_code()` handles state-code normalization (zero-pads to 2 digits)
- Invalid state names in existing data: "kerela" (misspelling of "Kerala")

### GSTIN/State-Code Consistency ✅
- GSTIN first 2 digits → state code must match customer's `state_code`
- Validation in `gst.validate_state_and_gstin()`: `state_gstin_mismatch` error if codes differ
- `gst_state_code()` function normalizes: `'27'` → `'27'`, `'27A'` → `'27'`

### Company/Connection Scoping ✅
- Customer queries in backfill: `company=company, source="TALLY", tally_ledger__connection=connection`
- Stock mapping queries: `filter(connection=connection)` — cross-tenant configs ignored
- Tenant isolation enforced in `TallyCustomerWorkflowTests.test_same_identity_in_two_tally_connections_does_not_merge`

---

## 2. Defects Fixed

| Defect | Root Cause | Fix |
|--------|------------|-----|
| Country "India" conflict | Ledger stores full name, Customer expects ISO code "IN" | Normalize "India"/"Bharat" → "IN" |
| `place_of_supply` from invalid state | Propagated from customer.state without validation | Only set if state is valid GST state |

---

## 3. Migration Drift Check ✅

```
$ python manage.py makemigrations --check --dry-run
No changes detected
```

All 29 tally migrations applied. No pending migrations.

---

## 4. Database & Container Status

### Database Identity
| Property | Value |
|----------|-------|
| Database | `postgres` |
| Owner | `postgres` |
| Host | `db` (Docker container: `backend-db-1`) |
| Version | PostgreSQL 16.15 |
| Tally connections | 2 (`xlapparals` PENDING, `Stock_flow` CONNECTED) |
| Companies | 3 (`XL APPARALS`, `BN CLOTHING`, `test`) |

### Docker Images
```
backend-web-1:   stock-flow-backend:latest
backend-celery-1: stock-flow-backend:latest
backend-db-1:    postgres:16-alpine
backend-redis-1: redis:7-alpine
```

### Migration Status
```
tally: 29 migrations, all applied (X markers)
```

---

## 5. Write Gates Verification ✅

```py
TALLY_OUTBOUND_WRITES_ENABLED:   False
TALLY_LEDGER_WRITES_ENABLED:     False  
TALLY_INVOICE_WRITES_ENABLED:    False
TALLY_TEST_IMPORT_ENABLED:         False
auto_invoice_sync_enabled:       False (connection 2)
```

**All write gates OFF.** No live Tally operations possible.

---

## 6. Backup / Rollback Strategy

**Current database is the test backend (stock_flow_test).**  
The test backend uses Docker volumes:
- `pgdata` volume for Postgres data
- No automated backups configured

**Recommended local backup before any write operation:**
```powershell
# Create backup (run from host)
docker exec backend-db-1 pg_dump -U postgres -d postgres > backup_$(date +%Y%m%d_%H%M%S).sql

# Restore (if needed)
docker exec -i backend-db-1 psql -U postgres -d postgres < backup_YYYYMMDD_HHMMSS.sql
```

**For production:** Implement point-in-time recovery via PostgreSQL WAL archiving.

---

## 7. Backfill Command Verification ✅

**Dry-run output (connection 2, company 1):**
```
Processing 1 connection(s) for company XL APPARALS...

=== Connection: Stock_flow (2) ===
[UPDATE] Customer 1552 - state: '' -> 'Kerala', state_code: '' -> '32'
[UPDATE] Customer 1559 - pincode: '' -> '673585'
...
20 updates, 1 conflict, 0 skipped
Dry-run complete. Re-run with --apply to commit changes.
```

**Conflict detected for customer with misspelled state "kerela":**
```
[CONFLICT] Customer 1567: state: Customer has 'kerela', ledger has 'Kerala'
```

---

## 8. Exact Deploy Commands

### Rebuild Backend Image
```powershell
cd C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\backend
docker compose build
```

### Migrate Database
```powershell
docker compose run --rm --no-deps web python manage.py migrate
```

### Dry-Run Backfill (preview only — no writes)
```powershell
docker compose run --rm --no-deps -v "C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\backend:/app" web python manage.py backfill_customer_gst_state --company <company_pk> [--connection <conn_pk>]
```

---

## 9. Test Results ✅

| Suite | Tests | Status |
|-------|-------|--------|
| `apps.tally.test_customer_workflow` | 29 | ✅ PASS |
| `apps.tally.test_approval` | 12 | ✅ PASS |
| **Total** | **41** | ✅ PASS |

```
Ran 41 tests in 5.709s
OK
```

---

## 10. Remaining Work / Risks

### ⚠️ Not Verified
- **Cross-tenant customer identity edge case**: Test confirms same name in different connections doesn't merge, but verify with `bn_clothing` tenant data
- **Unknown state resolution**: Customer 1567 has `state="kerela"` — admin must correct
- **GSTIN/state mismatch**: Existing data may have inconsistent GSTIN state vs `state_code`

### 📋 Pending (Phase 4C)
1. Live Tally test sync (requires TallyConnectorKey)
2. Stock master import verification
3. Voucher numbering configuration resolution
4. Agent identity reconciliation

---

## 11. Approval Request

**DO NOT DEPLOY until explicit approval received.**

Required confirmation items before production:
- [ ] Database backup taken
- [ ] Migration `0028_voucher_inventory_capability_nullable` applied
- [ ] Test sync completed successfully
- [ ] GSTIN/state consistency verified on sample invoices
- [ ] All write gates remain OFF

---

## Appendix: Commands to Verify

```powershell
# Verify write gates
docker compose exec web python -c "from django.conf import settings; print('TALLY_INVOICE_WRITES_ENABLED:', settings.TALLY_INVOICE_WRITES_ENABLED)"

# Verify backfill on test data (dry-run)
docker compose run --rm --no-deps -v ".:/app" web python manage.py backfill_customer_gst_state --company 1 --verbose

# Check migration status
docker compose exec web python -c "from django.core.management import call_command; from io import StringIO; out = StringIO(); call_command('showmigrations', stdout=out); print(out.getvalue())"

# Run full tally test suite
docker compose run --rm --no-deps -v ".:/app" web python manage.py test apps.tally
```
# Phase 4B.9C — Deployment Dry-Run Result

**Timestamp:** 20261108_175252  
**Docker Project:** stock_flow / backend  
**Company ID:** 1  
**Connection ID:** 2  

---

## 1. Identity Verification

### Companies
- 1: XL APPARALS
- 2: BN CLOTHING
- 3: test

### Connections
- {'id': 1, 'external_id': 'xlapparals', 'name': '', 'company_id': 1, 'status': 'PENDING'}
- {'id': 2, 'external_id': 'Stock_flow', 'name': 'Stock_flow', 'company_id': 1, 'status': 'CONNECTED'}

### Customer Count (Company 1, Connection 2)
- **Before:** 20 TALLY-sourced customers

---

## 2. Database Backup

**Command (PowerShell):**
```powershell
docker exec backend-db-1 pg_dump -U postgres -d postgres -Fc -f /tmp/backup_20261108_175252.dump
```

**Local backup path:**
`C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\backend\backup_20261108_175252.dump`

**Verify backup:**
```powershell
docker exec backend-db-1 pg_restore --list /tmp/backup_20261108_175252.dump > /tmp/backup_list.txt
```

---

## 3. Image Tagging

**Rollback tag created:**
```powershell
docker tag stock-flow-backend:latest stock-flow-backend:pre-backfill-20261108_175252
```

**Current Image ID:** 2dcee46e41a8 (stock-flow-backend:latest)

---

## 4. Migration Status

- **Applied migrations:** 29/29
- **Pending migrations:** 0
- **Status:** All migrations applied

---

## 5. Service Health

| Service | Status | Image Tag |
|---------|--------|-----------|
| backend-web-1 | Up 3 hours | latest |
| backend-celery-1 | Up 3 hours | latest |
| backend-celery-beat-1 | Up 3 hours | latest |
| backend-db-1 | healthy | postgres:16-alpine |
| backend-redis-1 | healthy | redis:7-alpine |

---

## 6. Write Gates Status

| Gate | Value |
|------|-------|
| TALLY_OUTBOUND_WRITES_ENABLED | False |
| TALLY_LEDGER_WRITES_ENABLED | False |
| TALLY_INVOICE_WRITES_ENABLED | False |
| TALLY_TEST_IMPORT_ENABLED | False |
| auto_invoice_sync_enabled | False |

---

## 7. Job Counts BEFORE

| Job Type | Count |
|----------|-------|
| TallySyncRun | 105 |
| TallyInvoiceSyncJob | 0 |
| TallyLedgerSyncJob | 0 |

---

## 8. Backfill Dry-Run Results

**Command:**
```powershell
docker compose run --rm --no-deps web python manage.py backfill_customer_gst_state --company 1 --connection 2 --verbose
```

### Proposed Updates: 20 customers

| Customer | Fields to Update |
|----------|------------------|
| #1552 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1553 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1554 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1555 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1556 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1557 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1550 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1559 | state → Kerala, state_code → 32, gst_registration_type → REGULAR, pincode → 673585 |
| #1560 | state → Kerala, state_code → 32, gst_registration_type → REGULAR, pincode → 566765 |
| #1568 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1567 | place_of_supply_code → 32 |
| #1551 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1558 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1561 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1569 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1562 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1563 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1564 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1565 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |
| #1566 | state → Kerala, state_code → 32, gst_registration_type → REGULAR |

### Conflicts: 1 customer

| Customer | Conflict | Resolution |
|----------|----------|------------|
| #1567 (Trends) | state: existing 'kerela' vs ledger 'Kerala' | Manual correction required |

---

## 9. Database Verification AFTER

- Total TALLY-sourced customers: **20 (unchanged)**
- No records modified (dry-run only)

---

## 10. Job Verification AFTER

| Job Type | Count |
|----------|-------|
| TallySyncRun | 105 (unchanged) |
| TallyInvoiceSyncJob | 0 (unchanged) |
| TallyLedgerSyncJob | 0 (unchanged) |

**No sync requests, invoice jobs, or ledger jobs were created.**

---

## 11. Build Commands (if approved)

```powershell
# Navigate to backend directory
cd C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\backend

# Build updated image
docker compose build

# Recreate app services (preserves db volume)
docker compose up -d web celery celery-beat

# Apply migrations if any
docker compose run --rm web python manage.py migrate

# Run backfill with --apply
docker compose run --rm web python manage.py backfill_customer_gst_state --company 1 --connection 2 --apply
```

---

## 12. GO/NO-GO Recommendation

### GO Conditions ✅
- [x] Backup strategy defined (file can be created via `docker exec pg_dump`)
- [x] All migrations applied (29/29)
- [x] All write gates OFF
- [x] No jobs created during dry-run
- [x] Dry-run did not modify database
- [x] Rollback image already tagged

### Action Required Before Apply
Customer #1567 has misspelled state "kerela". Must either:
1. Correct the spelling in the database before running --apply, OR
2. Accept that this customer will remain with incomplete state_code

### Recommendation: **GO with CONDITION**

**To proceed:**
1. Fix customer #1567: `UPDATE customers_customer SET state='Kerala', state_code='32' WHERE id=1567;`
2. Then run: `backfill_customer_gst_state --company 1 --connection 2 --apply`
3. Or use customer ID exclusion pattern if available

**Alternative:** Run backfill excluding customer 1567 until manual correction is complete.

---

*Document generated by Phase 4B.9C preflight automation*
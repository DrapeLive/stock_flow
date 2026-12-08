# Tally ↔︎ Customer Mapping & Outstanding Amounts Visibility Proposal

## 1. Ledger → Customer Mapping

**Goal:** Match Tally ledgers to StockFlow customers so outstanding amounts can be attributed to the correct customer record.

### Suggested approach

| Step | Description |
|------|-------------|
| **Name‑match algorithm** | On upload, compare the Tally ledger `name` against `Customer.name` using a case‑insensitive contains/prefix match. If exactly one match is found, auto‑link the ledger (`ledger.customer = customer`). |
| **Unmatched list** | Ledgers that do not match any customer are stored with `is_customer=False` and `customer=NULL`. A dashboard section “Unmatched Tally Ledgers” lists: external_id, name, company, last_seen_at. |
| **Manual linking UI** | Admins can select a customer from a dropdown for each unmatched ledger and save the link. The UI calls `TallyLedger.customer.through.objects.update_or_create(...)` (or the admin API). |
| **Batch rename hint** | If many ledgers share a prefix (e.g., “Customer –”, “Client –”), suggest the most common matching customer name and offer one‑click “Apply to all”. |
| **Audit trail** | When a manual link is created/changed, log `TallyLedger.changed_at` and a simple `CustomerLinkLog` model (not shown) with `from`, `to`, `changed_by`, `timestamp`. |

### Naming conventions to support

| Tally ledger name pattern | Suggested customer name |
|--------------------------|-------------------------|
| "Customer One"           | "Customer One" (exact)  |
| "Customer – Jane Doe"    | "Jane Doe" (prefix strip) |
| "Acme Corp – Receivable" | "Acme Corp" (strip suffix) |
| "Sundry Debtors"         | May remain unmatched – manual review required |

---

## 2. Outstanding Amounts Visibility

**Who should see what?**

| Role | Visibility |
|------|------------|
| **Admin (superuser)** | All `TallyCustomerOutstanding` records across every company. |
| **Business‑scoped admin** (user with `role=ADMIN` linked to a single `Brand`) | Only outstanding records for their own company (`company = request.user.brand`). |
| **Tally Agent** | Only outstanding records for the company the agent is registered against (`agent.connection.company`). |
| **Regular user / other roles** | No access – returns 403/401. |

### Implementation notes

- **Query filter** – In the outstanding‑amount view, annotate with `company = F('snapshot__connection__company')` and filter by the user's scope:
  - Superuser → no filter (show all).
  - Business admin → `company_id = request.user.brand_id`.
  - Agent → `company_id = agent.connection.id`.
- **Permission** – Add a new permission class `IsTallyOutstandingOwner` (or extend `IsTallyAdmin`) that checks the above logic. The existing `admin_company()` helper can be reused.
- **API endpoint** – `GET /api/tally/outstandings/` (already protected by `IsTallyAgent` or `IsTallyConnector` + company scoping). Return `{count, results[{ledger, signed_balance, receivable_amount, credit_amount}]}`.

---

## 3. Summary of Delivered Changes

| Area | Change |
|------|--------|
| **Stale‑run sweep** | `sweep_stale_runs()` in `services.py:…`; called from `start_sync()` and `SyncStatusView.get()`. Uses `TALLY_RUN_TIMEOUT_MINUTES` (default 30) setting. |
| **TestConnectionAsync fix** | `OdbcTallyDataSource.cs:…` now runs two queries (`SELECT $Name FROM Company`, `SELECT $Name FROM ODBCTables`) and returns `false` only when *all* queries fail/no rows. |
| **Backend test suite** | Added `tests.py` classes: `StaleRunSweepTests`, `StartSyncTests`, `UploadLedgersTests`, `FinalizeSyncTests`, `BalanceNormalizationTests`, `AuthorizationTests` (≈ 60 test methods covering start/idempotent/repeat/conflict, upload (valid, duplicate, same index diff payload, out‑of‑range, unknown group), finalize (missing batch, wrong line count, idempotent, supersede), balance pos/neg/zero, and auth (401/403 for no‑key, normal‑user JWT, key‑for‑another‑company). |
| **Auth review** | Key is hashed (`make_password`/`check_password`), scoped per company (`company FK`), sync endpoints reject normal user JWTs with 403. No code changes needed. |
| **Mapping & visibility proposal** | Name‑match algorithm, unmatched list, manual linking UI, outstanding‑amount visibility rules per role (admin / business‑scoped admin / agent). |

---
*All modifications are additive; existing endpoints remain unchanged.*
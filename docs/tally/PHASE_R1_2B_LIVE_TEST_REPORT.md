# Phase R1.2B — Local TallyPrime Verification Report

**Date:** 2026-11-09  
**Status:** Identity/allowlist verified; invoice tests stopped before Import because accounting and capability evidence is insufficient.  
**Scope:** Local workstation, local Compose database, local TallyPrime XML endpoint only. No production VPS or real-company write access was used.

## 1. Test environment and identity

### XML endpoint

- Endpoint tested: `http://127.0.0.1:9000`
- Request method: HTTP POST with Tally `TALLYREQUEST=Export`, `TYPE=Collection`; no Import request was sent.
- Read-only export response: HTTP 200.
- The company collection returned two named companies:
  - **Stock_flow** — GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`
  - Test — GUID `a4bc3e90-0425-43b8-99a4-00d8ff1e58c1`
- Master exports explicitly set `SVCURRENTCOMPANY=Stock_flow`. Their ledger GUIDs share the verified `Stock_flow` company-GUID prefix. The collection does not indicate which company is currently selected in the Tally UI; no operation relied on that selection.

### Backend connection and write controls

- Docker Compose database `backend-db-1`, local PostgreSQL 16.15:
  - Connection `id=2`, name/external ID `Stock_flow`.
  - `verified_company_identifier` now records the exact GUID above, via the local test-company authorization API after matching the exported name to the connection name.
  - `is_test_company=True`; stored connector is the existing active local agent (identifier suffix `1ad6fa2e`). The API wrote a `TEST_COMPANY_CONFIGURED` audit entry.
- Local `backend/.env` allowlist: exactly `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. The other Tally company and the other backend connection are not allowlisted.
- The local Compose web service was rebuilt/recreated so the allowlist is loaded at runtime. Runtime check: Stock_flow passes `test_company_allowlisted`; the other connection does not.
- Runtime write flags remain **false**: `TALLY_TEST_IMPORT_ENABLED`, `TALLY_OPTIONAL_VOUCHER_ENABLED`, `TALLY_OUTBOUND_WRITES_ENABLED`, and `TALLY_INVOICE_WRITES_ENABLED`. Consequently `test_connection_authorized()` is false and no invoice can be claimed for writing.
- The separate local Windows PostgreSQL 17.9 database was not changed in R1.2B. Production defaults in `backend/.env.example` remain disabled.

## 2. Read-only accounting-master findings

The repeatable evidence command is `powershell -NoProfile -ExecutionPolicy Bypass -File scripts\r12b_readonly_local_tally_export.ps1` from `backend/`. It performs Export requests only.

| Master type | Exported records | Relevant observations |
|---|---:|---|
| Company | 2 named | Stock_flow identity verified; state, country, GSTIN, registration type, and GST-applicable fields were blank in the export. This does not establish that the company is legally unregistered. |
| Ledgers | 34 | Sales candidates: Hello (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000ed`), Local Sale (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000ea`), Testtt (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000ec`), each under Sales Accounts. Tax ledgers: Output CGST (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f8`), Output SGST (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f9`), Output IGST (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000fa`), each under Duties & Taxes. Customer examples Shalu (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000ee`) and Tesst (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000ce`) are under Sundry Debtors. |
| Stock items | 5 | All 5 HSN/SAC values returned `Not Found`. Units: `001` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000e2`) → `no.` with closing quantity `-30 no.`; `002` (`…-000000e3`), `003` (`…-000000e4`), `004` (`…-000000e5`) → `Not Applicable`; `Juniour Shirt` (`…-000000f7`) → `pcs`, 1000 pcs opening and closing. No item is currently eligible for the required verified HSN mapping. |
| Units | 2 | `no.` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000eb`) and `pcs` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f6`). |
| Voucher types | 25 | Standard `Sales` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-0000002c`) reports numbering `Default`; inventory capability was not returned. Custom `Gst Sale` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000fb`) reports numbering `None`; inventory capability was not returned. |

Backend connection 2 currently has `accounting_config.sales_ledger="Trends"`, but the imported Trends ledger is a **Sundry Debtors/customer ledger**, not a Sales ledger. Its config also says supplier state Kerala/code 32, has no supplier GSTIN, has no tax-ledger entries, and has no explicit stock configuration rows. Do not use that configuration for an invoice.

The tax ledgers above are visible in Tally's read-only export but are not currently present in the backend connection's imported `TallyLedger` rows. Their IDs/rates must be imported and explicitly selected before configuring tax rules. No sales or tax ledger has been guessed or selected.

## 3. Invoice representation and capability result

- The connector's XML builder explicitly sets `SVCURRENTCOMPANY` to the requested company name. The invoice snapshot now carries the verified GUID separately, and connector readback checks the GUID rather than relying only on a display name.
- Current Tally exports did not report `ISINVENTORYVOUCHER` for the Sales or custom Gst Sale voucher types. `Sales` numbering `Default` is inconclusive; custom `Gst Sale` numbering `None` is not a verified automatic numbering configuration.
- No evidence currently establishes that Inventory Invoice preserves approved values without unintended stock effects, or that Accounting Invoice preserves item description/quantity/rate in this installed TallyPrime version.
- A company-scoped voucher collection request returned HTTP 200 but no voucher nodes. The earlier unscoped 17-voucher count (1 Optional, 15 non-Optional, 1 unreported Optional) is not accepted as a Stock_flow duplicate baseline. Capture a successful company-scoped readback baseline before any future import.

## 4. Regular and Optional invoice result

| Test | Result | Evidence |
|---|---|---|
| Regular invoice Import | **Not run** | Supplier registration/state, valid stock HSN, selected sales/tax master IDs, voucher capability, and a target-company voucher baseline are unresolved. |
| Duplicate/idempotent live retry | **Not run** | No live test invoice or voucher identity exists. |
| Optional invoice Import/readback | **Not run** | Test-import and Optional flags are false; inventory capability and stock eligibility are unresolved. |
| Optional stock neutrality | **Not measured** | No before/after voucher write occurred. |
| Optional finalization/reconciliation | **Not run** | No Optional voucher was created; no voucher identifier exists. |

No voucher GUID/master ID, invoice number, or test invoice total was produced. No Tally Import request was sent. No invoice, ledger, stock item, unit, voucher type, or GST setting was created or changed in Tally.

## 5. Code changes and regression checks

- Added a confirmed company-name/GUID identity-recording path to the local test-company authorization API; it audits the observed identity and requires the exported name to match the backend connection.
- Local test-company allowlisting now matches the exact verified GUID. Agent re-registration preserves this GUID for an already-authorized test connection.
- Invoice snapshots carry `tally_company_guid`; the .NET connector verifies the same GUID on readback.
- Regression results after these changes:
  - `python manage.py test --settings=config.test_settings_sqlite apps.tally --verbosity 0` — **310 passed, 11 skipped**.
  - `dotnet test tally-agent/StockFlowTallyAgent.sln` — **158 passed**.
  - `python manage.py check` — passed.
  - `python manage.py makemigrations tally --check --dry-run` — no model changes detected.

## 6. Exact blockers and next prerequisites

1. The company export does not establish supplier GST registration, state, or GSTIN. The accounting owner must confirm the true status and state; do not enter a fabricated GSTIN. If the company is genuinely unregistered, approve a supported non-GST case explicitly.
2. All five stock HSN values are `Not Found`. Obtain valid source HSN/SAC values and ensure they are present in Tally before selecting an imported stock master. Also resolve the invalid/missing base units; do not use stock item `001` with its reported negative closing quantity.
3. Re-import the three Duties & Taxes ledgers into StockFlow and confirm exact output-ledger IDs, applicable GST/Cess rates, and place-of-supply rules with the accounting owner.
4. Replace the current customer-ledger sales mapping with an explicitly chosen imported Sales Accounts ledger. Three Sales Accounts candidates exist; an owner must select the intended one.
5. In TallyPrime, verify whether the intended Sales voucher is inventory-capable and determine its numbering mode. `Default` and missing capability are not enough. Confirm the supported Accounting/Inventory representation and expected stock impact.
6. Obtain a successful Stock_flow-scoped voucher export and record existing voucher identities before enabling any import.

Until these inputs are established, R1.2B is **NO-GO for regular or Optional voucher creation**. The local identity allowlist is in place, but all Tally write switches remain off.

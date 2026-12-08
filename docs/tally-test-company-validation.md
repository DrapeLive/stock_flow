# TallyPrime Controlled Test-Company Validation Procedure

Scope: outbound writes (customer ledger create/update, sales voucher) before
`TALLY_OUTBOUND_WRITES_ENABLED` is ever set to `True` in production.

All steps run against an isolated **test company** copy. Real TallyPrime writes
require explicit authorization from the project owner. Flags stay `False`
(`backend/config/settings.py`) until this procedure passes end to end.

## 0. Prerequisites

1. A dedicated TallyPrime test company (restored copy, never production data).
2. Connector on a Windows machine pointing at that company's XML port
   (`http://localhost:9000` or as configured).
3. Backup / discardable company state — every import below is irreversible
   inside the test company.

## 1. Configure the test connection (backend)

1. Create/enable the `TallyCompanyConnection` for the test company.
2. Mark it `is_test_company`, set the verified company identity so it matches
   `external_id` or `name`, and set `test_connector_identifier` to the exact
   connector identifier (allowlist — other connectors can never claim
   TEST_IMPORT jobs). Every write envelope carries `SVCURRENTCOMPANY`;
   §6 must prove a mismatch aborts the import before anything is written.
3. Set `TALLY_TEST_IMPORT_ENABLED=True` **only** on the dev/staging backend.
   `TALLY_OUTBOUND_WRITES_ENABLED` must remain `False` throughout.

## 2. Gate checks (must fail before the gate is opened)

| # | Action | Expected |
|---|--------|----------|
| 2.1 | Queue ledger sync, approve, let connector poll | job ends `VALIDATION_ONLY`; no Tally write |
| 2.2 | POST TEST_IMPORT without `confirmation: true` / with flag `False` | 400 |
| 2.3 | Connector reports `SYNCED` while writes disabled | 400 (backend gate) |

## 3. Ledger masters — XML contract validation (TEST_IMPORT)

Queue a TEST_IMPORT ledger job from Admin → Ledger Sync and verify in TallyPrime:

1. **Create**: ledger appears under the configured group (default
   *Sundry Debtors*) with exact name, GSTIN and address.
   - Tags under review: `ADDRESS.LIST TYPE="Other"`,
     `GSTDETAILS.LIST > PRIMARYGSTTYPE`, `REMADVICE`/`PLACEOFSTATE` absent —
     confirm TallyPrime 5.x imports without silent field loss
     (open the master in Tally and compare).
    - **GST registration type**: XML now sends `GSTREGISTRATIONTYPE` inside
      `GSTDETAILS.LIST` (mapped from `Customer.gst_registration_type`).
      Confirm the imported master shows the correct GST Registration Type and
      that GSTIN lands in the right field. Wrong tag name ⇒ Tally silently
      drops it — compare the master screen, not just the import status.
    - **State**: XML now sends `STATE` and `COUNTRYOFRESIDENCE`. Confirm
      TallyPrime imports them into the ledger's State/Country fields. If the
      tags are wrong, correct them in `TallyLedgerXmlBuilder.cs` before
      proceeding.
2. **Duplicate prevention**: re-run the same job → pre-read finds the ledger,
   job `SYNCED` without a second master being created.
3. **Update**: change customer name/contact, queue again (UPDATE job) →
   `METHOD="Overwrite"` updates the existing master in place, no rename
   duplicate, identifier unchanged, and GST/address fields you did NOT change
   are not blanked by the overwrite.
4. **Duplicate-name conflict**: create a same-named ledger manually, queue a
   CREATE → job must surface `duplicate_ledger_name` and stop at
   `VALIDATION_REQUIRED`.
5. Kill the connector between import and read-back (simulated lost response) →
   job lands `NEEDS_REVIEW`; use Admin reconcile "Matched" → `SYNCED_VERIFIED`
   and the ledger row links to the customer.

## 4. Sales voucher — XML contract validation (TEST_IMPORT)

Queue a TEST_IMPORT invoice job for a dispatched, approved invoice and verify:

1. Voucher created in the test company with correct date, party ledger,
   `PARTYGSTIN`, reference `stockflow-invoice-<id>`, and the invoice number
   assigned by TallyPrime. StockFlow must not send its internal `INV-...`
   number as Tally `VOUCHERNUMBER`.
2. **Multiple selling rates**: use an order with at least three lines at
   *different rates* (and different discount values) → every
   `ALLINVENTORYENTRIES.LIST` shows the right stock item, qty in the
   configured unit, rate `NN.NN/unit`, HSN (`GSTHSNNAME`) — same-rate lines
   must be merged, different-rate lines must NOT be. Check the imported
   voucher's *Quantities* and *Statutory* screens; GST classification must
   resolve from the stock item/HSF master (agent XML sends no per-line
   taxability).
3. **CGST/SGST (intra-state)**: `LEDGERENTRIES.LIST` for Output CGST/SGST
   amounts match the snapshot; voucher total equals party ledger debit;
   GSTR-1 preview classifies the supply as intra-state with the correct
   place of supply (XML now sends `PLACEOFSUPPLY` top-level and inside
   `GSTDETAILS.LIST` — confirm it appears once in Tally, not duplicated).
   Include one Unregistered/Consumer B2C party with no GSTIN and confirm the
   invoice still imports with CGST/SGST when place of supply is intra-state.
 4. **IGST (inter-state)**: point the test connection's `accounting_config`
    `tax_ledgers` at `Output IGST` (single entry, full rate), set
    `supplier_state_code` to the supplier's state code, sync an invoice
    for a party in another state → single IGST ledger entry, amounts match,
    GSTR-1 shows inter-state and place-of-supply matches
    `DispatchInvoice.place_of_supply_code`. Confirm Tally does not demand any
    additional state field the agent never sends.
5. **Read-back**: connector must refuse `SYNCED` unless it finds exactly one
   voucher with matching reference/party/total/tax/lines and a non-empty
   Tally-assigned `VOUCHERNUMBER`. Report the number/date to StockFlow for
   display. Verify duplicate external references land `NEEDS_REVIEW`
   ("Duplicate external invoice references require reconciliation") instead of
   guessing.
6. **Duplicate voucher prevention**: after a successful TEST_IMPORT, re-report
   the same job (404 at backend), trigger a second manual sync of the same
   invoice (job must be idempotent / not re-import), and re-send the same
   XML manually to Tally — count vouchers with that reference in Tally;
   must remain exactly 1.
7. **Partial dispatch**: dispatch a second tranche of the same order → new
   invoice `INV-<root>-02` becomes a separate voucher with its own external
   reference; reconcile each invoice in Sync Logs; neither write replays the
   other (idempotency keys differ).
8. **Timeout**: restart TallyPrime while an import is in flight → connector
   reports `NEEDS_REVIEW` with the timeout message; after Tally returns,
   reconcile manually (never blind retry — retry endpoint rejects
   `NEEDS_REVIEW`).

## 5. Lease & unknown-outcome drills

1. Stop the connector right after a claim; wait out the 15-minute lease.
   Invoice job → `NEEDS_REVIEW/OUTCOME_UNKNOWN`; ledger job →
   `UNKNOWN_OUTCOME/OUTCOME_UNKNOWN`. Read back in Tally, then reconcile
   through Admin.
2. POST the same connector report twice → second returns 404.

## 6. Statutory XML audit — known gaps and live-verification list

Generated-XML facts (verified against code and local fixture tests —
`tally-agent/tests/.../LedgerSafetyTests.cs` and `InvoiceSafetyTests.cs`; no
real TallyPrime capture exists in the repo):

**Sent:**
- Ledger: name, group, address, `GSTIN`, `STATE`, `COUNTRYOFRESIDENCE`, `PAN`,
  `GSTDETAILS.LIST > GSTREGISTRATIONTYPE` (mapped from
  `Customer.gst_registration_type`; falls back to blank if unset).
- Voucher: `PARTYGSTIN`, `PLACEOFSUPPLY` (top-level and inside
  `GSTDETAILS.LIST` when supply classification is frozen on the invoice),
  `GSTREGISTRATIONTYPE`, `GSTHSNNAME` per line, `PERSISTEDVIEW`, and tax
  ledger allocations from `accounting_config.tax_ledgers` (CGST/SGST or IGST).

**Fields now sent — still require live TallyPrime acceptance verification:**

| Tag | Status | What to confirm |
|---|---|---|
| `STATE` (ledger master) | New — fixture-only | Confirm TallyPrime maps it to the *State* field on the ledger master screen (not silently dropped). |
| `COUNTRYOFRESIDENCE` | New — fixture-only | Confirm value `India` appears in the *Country of Residence* field. |
| `PAN` | New — fixture-only | Confirm value lands in the PAN field on the master. |
| `GSTREGISTRATIONTYPE` (ledger + voucher) | New — fixture-only | Confirm correct tag name; `Regular`/`Compositionable`/`Unregistered`/`Consumer`/`Others` map to the right Tally GST registration option, and no-GSTIN unregistered customers are not rejected before import. |
| `PLACEOFSUPPLY` (voucher top-level) | New — fixture-only | Confirm GSTR-1 preview reads the correct place of supply; duplicate in `GSTDETAILS.LIST` must not cause a warning or double-entry. |
| `ADDRESS.LIST TYPE="Other"` | Existing — still unverified | Confirm TallyPrime 5.x imports without silent field loss. |

**Fields not yet sent (Tally populates from its own masters):**

| Field | Consequence |
|---|---|
| Per-line GST taxability/classification tags | Falls back to Tally stock-item HSF master; wrong master ⇒ wrong tax report. |
| `REMADVICE` (ledger) | Not sent; defaults in Tally. |
| `ISPARTYLEDGER` effect on statutory | Unverified — confirm on first test invoice. |

## 7. Sign-off

Only after sections 2–5 pass with zero unexplained field loss:

1. Keep `TALLY_OUTBOUND_WRITES_ENABLED=False`; run production in
   `VALIDATION_ONLY` and diff a sample of generated XML against the test
   vouchers.
2. Enable writes behind a per-connection rollout, one customer ledger first,
   then one invoice; monitor the Sync Logs / Ledger Sync screens.
3. Record company identifier + connector key + run date with this procedure.

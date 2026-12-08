# Phase R1.3E — New dispatch readiness (no import)

**Status: NO-GO / waiting for dispatch selection confirmation and admin invoice approval.**
`INV-753-01` was supplied as an app identifier; it is an invoice number, not
the database order ID. The linked dispatch is order **753**, but the user has
not yet explicitly confirmed that this is the intended dispatched order.
No job was claimed or created, and no Tally import was sent.

## Read-only StockFlow lookup

| Field | Observed value |
| --- | --- |
| Invoice number / ID | `INV-753-01` / **11** |
| Dispatch order ID / state | **753** / `DISPATCHED` |
| Order created | 2026-11-11 19:45:41 UTC |
| Order and invoice dispatched | 2026-11-11 19:46:06 UTC |
| Dispatch date in configured `Asia/Kolkata` timezone | **2026-11-12** |
| Company | Customer company ID 1; order creator brand ID 1; `Stock_flow` connection belongs to brand ID 1 |
| Customer | **Trends** (customer ID 1567) |
| Invoice review | `AWAITING_REVIEW`; `approved_at` absent; **no approved Tally snapshot** |
| One dispatch line | StockFlow item name `1736`, quantity 1 set × 9 pieces, selling price ₹360/piece, line amount ₹3,240 |
| Invoice subtotal / tax / total | ₹3,240 / ₹0 / ₹3,240 (pending-review values, not immutable approved accounting totals) |
| Existing invoice sync jobs | **0** for invoice ID 11 or number `INV-753-01` |
| Tally item mapping in invoice snapshot | Not yet frozen; no verified Tally identity, HSN or unit in its pending `item_snapshot` |

This lookup does **not** select the invoice for import. Confirm order **753**
and complete invoice review in the admin app first. Approval may produce
different final tax/total from the pending-review display; inspect the
approved snapshot before suggesting any write. Never substitute an older
invoice or R1.3C's ₹25,150 offline fixture.

## Local TallyPrime readiness (read-only)

- `tally.exe` was running; XML endpoint `http://localhost:9000/TALLYWS`
  responded to a company export. `Stock_flow` returned GUID
  `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`, `STARTINGFROM=20260401`.
  This confirms the company identity and books' start date, **not** that an
  arbitrary November voucher date is permitted.
- [Previous local verification](HSN_EXTRACTION_ROOT_CAUSE.md) identified this
  installation as **Educational Mode** on 2026-11-11. Current licence mode
  could not be read reliably from the XML/company export or the process
  title and needs checking in TallyPrime's licence/About screen. Tally's
  [licensing guidance](https://help.tallysolutions.com/licensing-best-practices)
  restricts Educational Mode vouchers to the 1st, 2nd and 31st. The **actual**
  local dispatch date here is the **12th**, so if still Educational Mode this
  is a hard stop and may explain the earlier (7th-of-month) date rejection.
  Do not backdate or otherwise change either dispatch date.
- Connected brand-1 test-company accounting config currently has
  `invoice_tax_mode=NORMAL_GST`, `voucher_type=Gst Sale`, sales ledger
  `Local Sale`, representation `INVENTORY`; auto invoice sync is disabled.
  `NO_GST_TEST` is **not** authorized in the saved config. Global outbound
  and invoice write gates remain off; test-import gate is enabled. No GST
  setting or gate was changed.
- Imported Tally voucher types: `Gst Sale` reports `Automatic` numbering and
  inventory capability; `Sales` reports `None` numbering and **unknown**
  inventory capability. Do not treat its numbering as verified. Imported
  `Trends` is classified under Sundry Debtors and `Local Sale` under Sales
  Accounts. `Juniour Shirt` exists in backend master data (HSN `62052000`,
  unit `pcs`), but the *new* pending invoice line is not yet mapped to it.
  A read-only Tally item export showed `Juniour Shirt` with **925 pcs**
  closing balance at inspection; no stock was changed. If this invoice
  ultimately maps to that stock item as 9 pieces, an inventory Sales
  voucher may deduct **9 pcs in Tally**; that mapping and the effect are
  **not yet approved**. A brand-1 test-company stock-deduction authorization
  row exists, but verify its scope and fresh tenant-admin approval for this
  exact transaction before any stock-affecting import. StockFlow remains
  authoritative for inventory.
- No desktop connector or SyncRunner process was observed during inspection.
  No recoverable Tally backup was confirmed by the local archive search.

## Connector and duplicate preflight

R1.3B/C tests cover strict date serialization, agent-token selection,
single-flight XML transport, circuit breaker, identity readback and unknown
outcome protection. **No desktop agent was running here**; the installed
executable has not been proved to match the tested source. The previous
claimed-state HTTP failure report returned
`400 {"status":"Invalid invoice job status."}`; its deployed view source
matched local source, but an actual successful claimed-state report over
HTTP has **not** been verified. This is a hard blocker.

No approved invoice reference exists yet, so a reference-based duplicate
readback for `INV-753-01` cannot be performed. The new invoice has no job;
the old `INV-751-01` job remains `NEEDS_REVIEW` and is out of scope. Recheck
the frozen reference against the exact company immediately before any later
authorized claim/import, and stop for manual reconciliation if a candidate
appears. Never auto-retry a lost or unknown import outcome.

## XML, import response and voucher

No approved payload, final XML, import response, Tally voucher number/GUID,
or readback exists for this new invoice. Do not build a replacement using a
fabricated date or modify existing StockFlow invoices to make one. No live
import was performed in this phase, and no code or production configuration
was changed.

## Tests and remaining blockers

No new logic was changed in this phase and no tests were rerun. R1.3C's last
targeted results were .NET **183 passed / 1 skipped** and disposable
PostgreSQL Django **155 passed**; the entire `apps.tally` suite had timed out.
These results do not prove that the currently installed connector or live
backend report path works.

**NO-GO** until: (1) explicit confirmation that order 753 is the intended
dispatch; (2) tenant-admin approval freezing invoice 11's accounting snapshot;
(3) verified current Tally licence mode and date permissibility without
altering the real date; (4) authorized test-only `NO_GST_TEST` config if
required, with the correct Sales numbering and stock mapping; (5) confirmed
backup and explicit stock-effect consent; (6) deployed connector and live
failure-report API verified; (7) bounded no-duplicate reconciliation; and
(8) a separate pre-import approval identifying the exact frozen order, date,
amount, stock effects, company GUID and authorized gates. After such an
approval, a **single** `TEST_IMPORT` may be attempted; none is authorized now.

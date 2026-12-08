# Tally Invoice XML Verification

**Status:** Builder and protocol verified with automated fixtures; identity verified against local `Stock_flow`; live invoice import not performed.  
**Date:** 2026-11-09

## Automated XML checks

`dotnet test tally-agent/StockFlowTallyAgent.sln` passed 162 tests; one opt-in local read-only test is skipped by default. The tests cover the inventory invoice representation, stable external reference, imported stock item identity/name separation, quantities/rates/HSN/unit, explicit tax allocations, Optional flag emission, and readback state classification.

The builder rejects invoice payloads that lack the explicitly selected `INVENTORY` representation, imported stock identity/HSN/unit, or reconciled positive line values. Regular synchronization requires a readback that explicitly establishes a non-Optional voucher. Missing Optional state is reported for review rather than treated as regular.

## Local XML endpoint checks

- Read-only Export requests to `http://127.0.0.1:9000` succeeded for company, ledger, stock, unit, and voucher-type data.
- The company export returned two named companies: `Stock_flow` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`) and `Test` (`a4bc3e90-0425-43b8-99a4-00d8ff1e58c1`). The app import payload now carries a distinct verified company GUID; readback verifies that GUID while the XML request sets `SVCURRENTCOMPANY` to the verified company name. The collection does not identify the Tally UI's current selection.
- Scoped exports returned 34 ledgers, 5 stock items, 2 units, and 25 voucher types. Sales candidates are `Hello` (`…-000000ed`), `Local Sale` (`…-000000ea`), and `Testtt` (`…-000000ec`); tax-ledger candidates are Output CGST (`…-000000f8`), SGST (`…-000000f9`), and IGST (`…-000000fa`). All 5 stock items reported HSN `Not Found`; 3 had units `Not Applicable`. The standard `Sales` voucher reported `Default` numbering and no inventory-capability value; `Gst Sale` reported `None` numbering and no inventory-capability value.
- The read-only company export left GSTIN, state, country, and GST registration type blank. Tax ledger masters exist in Tally, but their rows are not currently imported into the local StockFlow connection.
- A Stock_flow-scoped voucher export returned HTTP 200 with zero voucher nodes; the prior 17-record unscoped result is not a safe pre-import baseline.

## Not verified

No invoice XML was sent to Tally's Import endpoint. The following live behavior is therefore unverified: Tally accepts the generated XML, assigns an invoice number, preserves line/tax values, reports a stable voucher identity, and maintains stock neutrality for Optional vouchers. The local company lacks verified HSN and voucher capability data, so importing now is blocked.

No test invoice or voucher identifier exists. Do not interpret passing builder tests or successful read-only exports as proof of an actual Tally import.

## R1.2C Junior Shirt HSN trace

The exact stock item `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` was re-exported from Stock_flow and re-imported into the local backend. Its direct HSN is Tally's `Not Found` sentinel; its GST details contain no HSN code; its parent is `Primary` and the scoped stock-group export returned no groups. The backend now stores HSN empty/source `NONE`, unit `pcs`, GST classification `Taxable`, and the raw XML GST-rate block. No code was fabricated. Invoice import remains blocked pending a valid source HSN. See `PHASE_R1_2C_READINESS_REPORT.md` for the raw XML evidence and backend record values.

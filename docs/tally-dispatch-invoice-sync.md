# Dispatched orders to Tally invoices

Research and implementation review: 7 November 2026.

## Mobile workflow

1. Sync Tally masters using the desktop connector.
2. Open Tally Integration > Invoice Setup. Select the inventory Sales voucher type with automatic numbering, sales ledger, supplier GST state, and an imported shared invoice stock item with its HSN and unit. The unit comes from this master.
3. Configure the actual GST ledgers and rates for the goods. Both local CGST/SGST (or UTGST) and interstate IGST can be stored together; each invoice selects the applicable split from its place of supply. Rates are configured by the business, never inferred from ledger names.
4. Dispatch an order. Review / Sync Invoice opens the dispatch-specific invoice. Partial dispatches invoice only the dispatched portion.
5. Review the combined price groups, expand a group to inspect the original designs, quantities, and piece counts, and approve the invoice.
6. Request Sync Invoice to Tally (or use existing automatic sync after approval). Keep the desktop connector and correct Tally company running.
7. The invoice is shown as synced only after voucher read-back verifies the customer, amounts, tax allocations, quantities, rate, stock item, sales allocation, and Tally invoice number.

Example: Design A at 330 for 9 pieces and Design B at 330 for 11 pieces produce one line at 330 for 20 pieces, amount 6,600. A 340-price line remains separate. Prices sort numerically from lowest to highest.

The shared Tally stock item determines the inventory movement and HSN/unit for all grouped lines. Select a master appropriate to the dispatched goods. Existing item/category mappings remain available in Advanced tools; incompatible mappings within one price group block approval until a correct shared master is selected. Goods requiring different HSNs, units, or tax treatment cannot safely be represented as one price-only line.

## Issues corrected

- Review readiness used unresolved stock snapshots, so the mobile approval button could stay disabled even with configured mappings. Review now projects the same resolved data as approval without modifying the invoice.
- Preview and connector used separate, unsorted grouping algorithms. One shared backend projection now combines all items at a price and preserves the source breakdown.
- Connector sent stock GUID/external ID as STOCKITEMNAME. The payload now carries identity and actual Tally name separately.
- Generated dispatch invoices started with zero tax and never calculated the configured tax during approval. Review now calculates applicable configured ledger allocations; approval persists the reviewed tax and total.
- Customer, tax, company, ledger, and accounting configuration could change between approval and queueing. New approvals freeze the entire outbound payload.
- A repeated sync request after validation-only returned the completed validation job. With writes enabled, an explicit request now queues the same immutable job safely.
- Unknown outcomes had no usable recovery path. Check Tally for Invoice schedules a read-only reconciliation, gated so older connectors cannot mistake it for permission to create a voucher.
- XML now includes stable REMOTEID/GUID, invoice view, and customer New Ref bill allocation; it avoids an incorrect UTF-16 declaration when transported as UTF-8.
- Backend GST registration and supply fields were dropped by the connector parser.
- Read-back now checks voucher date and nested sales allocations, in addition to the existing inventory/tax/customer checks.
- Claim reports verify the connector owner and lease; repeated delivery of the same result is idempotent.
- Invoice reads and repeated approval requests enforce company ownership before returning data.
- Dispatch invoice creation serializes sequence allocation on the original order and reuses an existing dispatch invoice.
- Mobile refresh/polling starts after approval. Setup links open the actual editable forms and reload the invoice after return.
- Removed unsupported accounting mode, optional customer ledger, and editable duplicate unit controls. The main management page has one connection card per company; migration, legacy stock mappings, ledger provisioning, and raw data browsing are under Advanced tools.

## Rollout and limits

Apply orders migration 0023 and tally migration 0027 in the deployment process, then deploy the backend and updated mobile app and replace the desktop connector with the rebuilt artifact. The migration files are included; production migrations and live voucher writes were not performed.

Server write flags remain authoritative. With writes disabled the connector validates without importing; enabling writes remains an environment configuration decision.

Newly approved invoices are frozen. Previously approved invoices/jobs retain their existing payloads; do not blindly resend or rewrite historical financial documents. Unknown or timed-out outcomes always require read-back. If the read-only check finds no matching voucher, investigate the target company/date and Tally records before authorizing any new import.

This implementation supports domestic inventory invoices using the configured tax rates. It does not invent HSN-specific/slab rates, support arbitrary line discounts or charges, mix incompatible goods into a price line, or provide export/SEZ accounting. Those cases remain blocked or require a separate design.

Automated backend tests use an isolated SQLite database and cannot prove PostgreSQL concurrency behavior. PostgreSQL invoice locking explicitly targets the invoice row to avoid nullable outer-join locks. Connector tests simulate Tally HTTP; acceptance in the actual company's TallyPrime version and GST configuration still requires a controlled test-company check.

## Primary research

- [Tally XML sales invoice examples](https://help.tallysolutions.com/sample-xml/): inventory quantities/rates, accounting allocations, bill allocations and invoice view.
- [Tally XML integration](https://help.tallysolutions.com/xml-integration/): HTTP transport, company context and import envelope.
- [Tally import FAQ](https://help.tallysolutions.com/import-data-faq/): voucher numbering follows the voucher type; unique voucher identities and import overwrite settings matter for duplicates.
- [Integration initiated by third-party applications](https://help.tallysolutions.com/integration-initiated-from-tpas/): structured import results and checking created/error counts.
- [GST sales documentation](https://help.tallysolutions.com/docs/te9rel63/Tax_India/gst/recording_gst_sales_and_printing_invoices.htm): inventory invoices and local versus interstate tax ledgers. This older reference informs the accounting structure; actual rates are intentionally supplied by configuration.

Implementation inference: a unique reference by itself does not prove exactly-once delivery across timeouts. The connector therefore performs pre-write lookup and post-write verification, while ambiguous failures are never automatically replayed.

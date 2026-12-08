# StockFlow–Tally Phase 5 customer synchronization gap analysis

29 November 2026 · Assessment basis · Phase 5A synthetic implementation completed; live writes remain held

## 1. Executive summary

Phase 5 customer-ledger synchronization was feasible by reusing the current ledger-sync job pipeline, approval flow, workspace-revision guards, customer publication path and import XML parser. The core gap was two narrow wiring gaps: customer create did not enqueue the existing ledger job, and the outbound ledger snapshot did not carry the GST fields that the connector model and XML builder already understood but the connector claim parser did not read.

Phase 5A implemented the synthetic part of that scope. No model, migration, endpoint family, XML format, scheduler, approval workflow or new job model was added. Actual outbound writes remain held by Phase 0 and production remains **NO-GO** until controlled test-company readback is verified.

## 2. Scope and constraints

This assessment informed Phase 5A. Phase 5A did not enable outbound writes, change business data or authorize live Tally access. It used existing synthetic fixtures, backend tests and Windows connector tests as evidence. Standalone customers and untouched local work remain ledger-free.

## 3. Existing reusable architecture

`enqueue_ledger_sync_job()` at `backend/apps/tally/services.py:1646` already creates or reuses customer-ledger create/update jobs. It enters `commercial_operation(brand_id)` and refuses a customer outside the current dataset at `:1650-L1652`. `_enqueue_ledger_sync_job()` at `:1656-L1749` resolves the connection, requires the same dataset and tenant, calls `require_operational_connection()`, finds the existing ledger, detects duplicate name/GSTIN, computes an idempotency key, validates the snapshot, binds `workspace_revision`, sets `VALIDATION_REQUIRED` or `AWAITING_APPROVAL`, and records `SYNC_REQUESTED`.

The admin endpoint at `backend/apps/tally/views.py` already calls this service. It rejects `test_import` with the Phase 0 hold, scopes the connection to the admin company and returns the job serializer. A job is a reviewable intent; it is not an outbound write.

`TallyLedgerSyncJob`, action audit, claim, approval and connector report paths are reused unchanged.

## 4. Customer publication boundary

`publish_customers(run)` at `backend/apps/tally/customer_workflow.py` is only for finalized sync runs. It calls `require_operational_connection()` and rejects a run whose `workspace_revision` differs from `operating_context(company.pk).provenance`. Its docstring states the key identity rule: never match legacy identities by name.

`_publish_customers(run)` creates or updates Tally-sourced customers from imported ledgers, keeps missing customers for explicit review, resolves ownership from ledger ancestry and group assignments, and only creates an operational ledger link when none exists. It does not redirect historical foreign keys.

`validate_customer_access()` rejects inactive or unauthorized customers, invalid Tally identities and imported customers still in `REVIEW`. `_propagate_customer_fields_from_ledger()` populates only empty customer fields, validates state/GSTIN consistency, normalizes GST registration type, normalizes `INDIA`/`BHARAT` to `IN`, and refuses to invent place of supply from invalid state data. These safety rules remain intact.

## 5. Customer create/update wiring gap

The original recommendation to enqueue only for already-linked or explicitly published Tally customers was corrected. An already-linked customer is not the Phase 5A gap.

Phase 5A changed `CustomerViewSet.perform_create()` at `backend/apps/customers/views.py:71` so every StockFlow-origin customer created in `TALLY` mode calls `enqueue_ledger_sync_job()`. No ledger identity is required. If no operational connection can be resolved, the customer is created normally and `import_status` is set to `REVIEW` for explicit recovery through the existing admin ledger-sync endpoint.

No new endpoint was added. No ledger-sync `UPDATE` job was added to customer edits. The pre-existing local mirror refresh for already-linked Tally-sourced customers remains unchanged and performs no outbound write.

## 6. Outbound ledger snapshot gap

The backend snapshot built in `_enqueue_ledger_sync_job()` now contains `customer_id`, `name`, `gstin`, `contact`, `address`, `state`, `country`, `pincode`, `pan`, `gst_registration_type`, group and existing ledger identity fields.

The added fields use the existing `gst.tally_gst_registration_type()` helper. `ParseOutboundLedger()` now reads the same keys. The XML builder now emits `STATE`, `COUNTRYOFRESIDENCE`, `PINCODE`, `PAN`, `GSTDETAILS.LIST.GSTIN`, `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE`.

Contact was deliberately left StockFlow-only. No phone/mobile ledger tag was invented. `state_code`, `place_of_supply_code`, `supply_classification` and `gst_treatment` remain invoice classification fields and were not forced into the customer-ledger snapshot.

## 7. Connector and XML risks

`TallyLedgerXmlBuilder.cs` retains the shortcut warning that GST/address tags must be verified once against the controlled test company before enabling writes. That condition still applies.

The duplicate `ADDRESS.LIST` block was corrected. `PINCODE` is now emitted. `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE` use the normalized registration type instead of a hardcoded `Regular` value.

Controlled test-company confirmation is still required for the Tally meaning of internal `COMPOSITION`, `UNREGISTERED`, `COMPOSITION_UNREGISTERED`, `CONSUMER` and `OTHER` values.

The import parser already reads ledger state, country, pincode and registration type, so synthetic readback can be validated without a new parser.

## 8. Minimal implementation shape

The implemented Phase 5A shape was:

1. Extend the existing snapshot with the five ledger GST fields.
2. Extend `ParseOutboundLedger()` with the same keys.
3. Call `enqueue_ledger_sync_job()` from customer creation in `TALLY` mode.
4. Add focused tests beside the existing ledger job and customer workflow tests.
5. Fix the duplicate address block and wire registration-type tags while keeping live-write verification as a gate.

This shape added no new table, column, migration, endpoint, rules engine, job state or dependency.

## 9. Validation performed

Backend tests now assert that a TALLY-mode customer create enqueues exactly one idempotent `CREATE` job, that offline creation is explicitly marked `REVIEW`, that missing ledger group produces `VALIDATION_REQUIRED`, that standalone local work stays ledger-free, and that the snapshot contains the new GST fields.

Connector tests assert that `ParseOutboundLedger()` carries the new fields, one `ADDRESS.LIST` is emitted, and the expected GST/PINCODE tags use the normalized registration type. Existing approval, claim, report and Phase 0 hold tests remain passing.

## 10. Decision

Phase 5A is a **CONDITIONAL PASS for synthetic implementation only**. Production customer-ledger writes remain **NO-GO** until controlled test-company GST/address tag verification, readback evidence and the approval boundary are complete.

# Phase R1.2G — Local invoice readiness verification

Date: 2026-11-10. **Not production-ready. No Tally import was attempted.** Scope: local `Stock_flow` TallyPrime and local Compose connection 2, GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. HSN `62052000` on `Juniour Shirt` was already fixed in R1.2F; it was not changed here.

## Findings and verified draft corrections

| Requirement | Live/local evidence and result |
| --- | --- |
| Voucher type and numbering | A GUID-verified read-only collection returns `Gst Sale` (imported voucher type ID 25) with **`NUMBERINGMETHOD=None`**. One existing `Gst Sale` voucher dated 2026-04-01 reports `NUMBERINGSTYLE=Auto Renumber` and `VOUCHERNUMBER=1`. An older voucher's style/number is not proof that the current voucher type will automatically number a new import. Backend correctly reports `voucher_numbering_invalid`; no numbering override was set. The builder omits `VOUCHERNUMBER`, and readback requires Tally's assigned number, as tested. |
| Inventory and stock neutrality | Voucher-type export omits `ISINVENTORYVOUCHER`, although it reports `AFFECTSSTOCK=No`. Live `Juniour Shirt` opening is **1,000 pcs** and closing is **925 pcs**. The only exported voucher containing that item is the `Gst Sale` voucher with **55 + 20 = 75 pcs** billed. This correlation is a serious stock-movement concern; it is not a before/after controlled-import proof. Local DB's last imported closing balance still says 1,000 pcs, so it is stale. **No stock-neutrality claim or new import.** |
| Sales ledger | Saved `Trends` was a customer/debtor ledger. The imported `Local Sale` ledger (ID 24, `Sales Accounts`) passes the backend's Sales-ledger classification. A GUID-guarded, local-only draft update selected `Local Sale` and `Gst Sale`, preserving other config values and marking state `NEEDS_REVIEW`; an audit row was recorded. Per-invoice customer ledger selection remains `enqueue_dispatch_invoice`'s lookup by customer/approved snapshot, not the Sales ledger. |
| Supplier GSTIN | The live company collection (`GSTIN`, `CMPGSTIN`, GST-registration list) and ODBC Company `$GSTIN`, `$GSTREGNUMBER`, `$GSTREGISTRATIONNUMBER`, `$CMPGSTIN` return no current GSTIN. The **historical** Gst Sale voucher has a 15-character company GSTIN starting `32`, but that alone does not verify current company registration; nothing was copied into the accounting config. `supplier_gstin_missing` remains blocking. No GST rate or tax ledger was invented. |
| Stock mapping / line integrity | `Juniour Shirt` is present as imported stock master ID 5 with HSN `62052000` and unit `pcs`. No StockFlow item/category in this local DB is named Junior; no stock-master configuration is verified. A global mapping to this master would misclassify unrelated garments, so none was approved. Existing item/category mappings can converge on one imported master. A regression test keeps distinct 55×330 and 20×350 lines with original item references and amounts 18,150 and 7,000; .NET XML builder and readback tests check separate lines and allocations. Existing grouping still combines *same-rate* compatible items into a group while retaining `original_items` in the immutable snapshot. |
| Flutter readiness | Invoice Setup already displays backend blocking issue messages/actions and reloads persisted drafts. It now disables the "I verified automatic numbering" checkbox when the selected voucher type reports explicit `None`/manual numbering, resets confirmation on voucher change, and explains why an old voucher number is insufficient. Backend remains authoritative; `voucher_numbering_verified=True` does not make `NUMBERINGMETHOD=None` valid. |

## Local readiness after correction

Persisted draft: `Gst Sale` / `Local Sale`, `voucher_numbering_verified=False`, state `NEEDS_REVIEW`. `accounting_config_readiness` blocks on:

1. `voucher_inventory_capability_unverified` — the voucher-type collection does not return an inventory-capability field; stock-neutrality is also unproven.
2. `voucher_numbering_invalid` — current type reports `None`, despite one historical voucher with Auto Renumber.
3. `supplier_gstin_missing` — no verified **current** company registration was exported.

A read-only readiness check of one existing local invoice also reports `customer_ledger_missing`, `intra_state_cgst_sgst`, and `stock_mapping_incomplete`. The existing local config has no approved tax-ledger rules. No invoice can be treated as GST-ready from the zero-tax excerpt.

The running desktop connector is configured with an **external backend target** (`https://backendtest.xlapparals.in`), not local Compose. It was not triggered/reconfigured. Local write gates `TALLY_OUTBOUND_WRITES_ENABLED`, `TALLY_INVOICE_WRITES_ENABLED`, `TALLY_TEST_IMPORT_ENABLED` and `TALLY_OPTIONAL_VOUCHER_ENABLED` all remain **false**; automatic invoice sync is off. No production endpoint was contacted. Neither a new Tally import response nor a readback GUID/number or stock-neutrality before/after comparison exists for StockFlow-generated XML. Do not infer acceptance or idempotency from unit tests alone.

## Changes and checks

- `backend/scripts/r1_2g_probe_local_tally.ps1`: read-only, company-GUID-verified export of voucher-type fields, one historical voucher and live stock balances; masks GSTIN.
- `backend/manual_verification/r1_2g_local_invoice_draft.py`: one-off local Compose draft correction with live company GUID, DB host, ledger-classification and imported voucher-identity checks; uses existing accounting config/readiness and audit models. It does not mark the configuration verified.
- `backend/apps/tally/test_approval.py`: explicit `NUMBERINGMETHOD=None` cannot be overridden by a manual-numbering confirmation.
- `backend/apps/tally/test_invoice_flow.py`: two different price lines sharing the same approved Tally master retain their original StockFlow item references, rates, quantities and amounts.
- `mobile/lib/features/tally/tally_accounting_screen.dart`, `mobile/test/tally_accounting_screen_test.dart`: disabled invalid voucher-numbering confirmation with actionable explanation and test.

Checks: **126 Django tally tests passed** (`DJANGO_SETTINGS_MODULE=config.settings_local_test`); **166 .NET tests passed, 1 skipped**; **365 Flutter tests passed**. `flutter analyze --no-pub` returned informational deprecations/style notices and one unrelated existing unused-import warning, with no errors. A read-only local backend query confirmed persisted draft, ledger classification and remaining blockers.

## Prerequisites before any controlled import

Verify the *current* Gst Sale numbering setting and inventory capability in TallyPrime; establish a supported stock-neutral invoice representation with attributable before/after stock-balance evidence (the observed 75-piece discrepancy must be explained); obtain the current company GST registration from a verifiable source; approve a *specific* StockFlow item/category mapping, customer ledger and applicable CGST/SGST or IGST ledger/rate rules. Then repeat invoice readiness and use only the explicit local test-write authorization with a connector targeting local Compose. Read back Tally's assigned number and identity, compare stock balances, and verify a retry does not create another voucher. Until then this phase remains blocked, and no invoice was imported.

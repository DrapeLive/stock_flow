# Phase R1.2H — Voucher numbering interpretation fix

Date: 2026-11-10. **Not production-ready. No Tally import was attempted.** Scope: local `Stock_flow` TallyPrime and local Compose connection 2, GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. No TallyPrime configuration was changed.

## What the live exports actually return

Read-only probes were extended to every supported shape tried so far:

| Request | Result |
| --- | --- |
| Expanded `VoucherType` collection (`NUMBERINGMETHOD` requested) | `Gst Sale` → `NUMBERINGMETHOD=None` |
| `Object` / `VoucherType` / ID type GUID | `Could not find VoucherType:<guid>!` |
| `Object` / `VoucherType` / ID type Name | Full object, **all tags exposed**; still `NUMBERINGMETHOD=None` |
| `Object` / `Voucher Type`, `VoucherType` by name | `Could not find …` |
| `Data` / `Voucher Types` report | Empty (`0`) |
| ODBC `SELECT $Name, $NUMBERINGMETHOD FROM VoucherType` | `Gst Sale` → `None` |
| ODBC `$VCHNUMBERINGMETHOD`, `$NUMBERINGSTYLE` | empty |

The full `Object`/Name export does include `BEGINNINGNUMBER=1`, `WIDTHOFNUMBER=0`, `LASTNUMBER`, `LASTVCHNUMSERIES`, `ISACTIVE=Yes` and the whole native tag list, but no field that reports Automatic vs Renumber vs Manual. `None` is therefore the endpoint's literal representation for this voucher type, corroborated by the independent ODBC path — not a parsing bug and not a missing request field.

Conclusion: StockFlow must treat `None` (like `Default`) as **inconclusive**, not as proof of manual numbering. A historical voucher's `NUMBERINGSTYLE=Auto Renumber` and `VOUCHERNUMBER=1` still do not establish current settings. The earlier `voucher_numbering_invalid` verdict for `None` was over-claiming; the correct verdict is "unverified until the current setting is confirmed by a human in TallyPrime".

## Changes

- `backend/apps/tally/services.py` — `voucher_numbering_issue()` and the Optional-voucher branch treat `""`/`default`/`none`/`not found`/`not applicable` as inconclusive: blocked as `voucher_numbering_unverified` while `voucher_numbering_verified` is false, cleared only by explicit confirmation. Explicit methods such as `Manual` remain `voucher_numbering_invalid` even when confirmed. Readiness message/action no longer claims `None` means manual.
- `backend/apps/tally/test_approval.py` — `None` asserts `voucher_numbering_unverified` and no `voucher_numbering_invalid`; confirmation clears it; new `Manual` test proves an explicit non-automatic method stays invalid even when confirmed.
- `mobile/lib/features/tally/tally_accounting_screen.dart` — the numbering checkbox is enabled for `None`/`Default`/empty (human must confirm current settings) and disabled for explicit non-automatic methods; subtitle states that XML does not expose numbering behaviour and that a past voucher number is not proof; voucher dropdown shows the reported method.
- `mobile/test/tally_accounting_screen_test.dart` — `None` now expects an enabled confirmation checkbox and the inconclusive explanation.
- `backend/scripts/r1_2h_numbering_probe.ps1` — read-only probe (company GUID checked) for collection, object-by-name/GUID/subtype, `Data` report, and ODBC numbering fields.

No `.NET` change was needed: `ParseVoucherTypes` already preserves the literal `NUMBERINGMETHOD` value, and the interval/ODBC probes confirm `None` arrives from Tally rather than being normalized away.

## Local state (unchanged, read-only verified)

Local DB voucher type `Gst Sale` (ID 25) already stores `numbering_method=None`, matching the live export; no master refresh was required. Persisted draft remains `Gst Sale` / `Local Sale`, `voucher_numbering_verified=False`, state `NEEDS_REVIEW`. Remaining blocking issues after this fix:

1. `voucher_inventory_capability_unverified` — `ISINVENTORYVOUCHER` is still not exported.
2. `voucher_numbering_unverified` — current Automatic/Renumber setting still needs explicit human confirmation.
3. `supplier_gstin_missing` — no current company GST registration exported.

The 75-piece `Juniour Shirt` opening/closing discrepancy, missing stock mapping, customer ledger and CGST/SGST rules also remain unresolved from R1.2G. Local write gates remain false; automatic sync is off; the desktop connector still targets the external backend and was not triggered. No import, readback or idempotency proof exists.

## Checks

- **351 Django tally tests passed** (`DJANGO_SETTINGS_MODULE=config.settings_local_test`; 11 skipped).
- **Flutter tally screen tests passed** (3/3 in `tally_accounting_screen_test.dart`); `flutter analyze` on the two files is info-only (pre-existing `DropdownButtonFormField.value` deprecations).
- The running Compose `backend-web-1` container has the image-baked older code and was not rebuilt/restarted; verification used local test settings and the live read-only probes. This does not affect the conclusion, but the new interpretation is not yet served by the running container.

## Prerequisites before any controlled import

Confirm Automatic + Renumber current settings in TallyPrime (then set `voucher_numbering_verified`), establish inventory/stock-neutral representation with evidence, obtain the current supplier GSTIN, and approve a specific stock mapping, customer ledger and GST ledger rules. Then use the explicit local test-write authorization with a connector targeting local Compose, read back Tally's assigned number/identity, compare stock balances, and verify a retry does not create another voucher.

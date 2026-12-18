# Batch 6 accounting readiness and GST history

Reviewed from `d9d0adc2` on 18 December 2026. This batch uses the existing Invoice Setup, Sales Rules, server-side invoice calculation and immutable approval snapshot.

## Corrected readiness checks

The shared configuration check previously scanned every active GST rate for each invoice. A conflict on an unrelated item blocked even an invoice whose mapped stock and GST evidence were independently verified. Invoice readiness now checks the stock masters in the resolved invoice when every line has a verified mapping and explicit GST and Cess evidence. It also checks the configured shared stock item and all group and connection-wide rates. If any required mapping or rate is missing, it retains the broader conflict check. Setup reports an unselected item conflict as a warning and keeps blocking shared and selected stock conflicts. No rates or previously approved snapshots are changed by these checks.

Normal GST Accounting Invoice readiness previously required an inventory-capable voucher type, even after the accounting layout was verified. The check now applies the inventory capability requirement independently from the existing verified accounting layout. Both modes retain their existing company, numbered voucher, Sales ledger, mappings, GST, Optional execution and write checks. The Sales Rule path still binds verified Accounting Invoice evidence to the matching representation and voucher type. The Item Invoice path still requires its verified capability, class and explicit stock-effect authorization.

## Committed data and archived source

A read-only PostgreSQL check on the isolated Brand 11, connection 8, dataset 15 found 807 active rates with 108 unequal overlaps across 18 stock items. The saved Inventory configuration selects `INTERSTAE SALE` and remains `NEEDS_REVIEW`. Both stock-effect authorization and the risk acknowledgment are false. The selected archived type reports Automatic numbering but omits explicit inventory capability. Its class allocations and `AFFECTSSTOCK=No` do not establish a verified layout or the result of an Optional stock-effect check.

An archive replay using the existing Batch 5 parser and matching retained rate sets reproduced the reduction from 108 to 27. No live stock master publication has applied those corrections. The remaining pairs are localized below. The isolated verified database has no change in conflict count.

| Archived stock | Pairs | Source findings and next exact check |
| --- | ---: | --- |
| Machine Spares 12% (1166) | 21 | The eight dated records run from 1 April 2017 to 20 June 2019. CGST and SGST are 6% except the 1 April 2019 revision at 9%, and IGST is 12% except that revision at 18%. Original XML also switches between not-applicable and value-based Cess. Review the actual dated duty and Cess applicability before publishing normalized records. |
| Battery (1195) | 3 | Archived direct rates specify 14% each for CGST and SGST and 28% IGST from 1 July 2017, then 9%, 9% and 18% from 21 April 2026. The full projected rate set differs from the retained set. Re-extract the current stock master and compare its complete source and retained component sets. |
| AYM OFFICE CHAIR (1302) | 3 | The 1 April 2023 record inherits the applicable company or stock group rates. Direct CGST and SGST of 9% each and IGST of 18% begin 31 August 2024. Direct rates of 4.50%, 4.50% and 9% begin 30 October 2024. Verify the inherited association, dates and the two direct revisions in the current authoritative source. |

The provider workstream's exact read-only Machine Spares export confirmed the same eight dates, 12% value-based Cess on 1 July 2017 and 4 October 2018, explicit Not Applicable Cess with zero on the other revisions, and a separate zero State Cess. The scope checked the same native GUID in the restored 100005 copy. Raw source SHA-256 `AB56CFEE690D8A3F3BAC3FCD846CF70C003C2C4CA50A2591EA4CE79BC4E8F46A`. The current flat GST projection cannot establish these separate components and effective boundaries as one verified executable rate schedule. The unqualified history remains blocked for affected invoices.

Archived location was `Any` for these raw stock histories. The flat rows do not identify registration-specific applicability, so the archive does not authorize assigning a current supplier registration to those findings. Full source-row details and replay controls are in `D:/dev-cache/stockflow-development-builds/controlled-batch6-20261218/accounting-evidence`.

The existing mapped-invoice path checked applicable CGST, SGST and IGST but could use an explicit zero Cess mapping even when the selected item had contradictory imported Cess evidence. It now checks the same date, item, supply and place for Cess. An ambiguous or incompatible observed Cess blocks readiness with an actionable diagnostic. A matching configured Cess rule still supplies the existing tax allocation. The flat import provides no new authority to calculate unsupported Cess. Six focused PostgreSQL regressions passed in 13.751 seconds, including matching Cess allocation, a disjoint other-place rate, and the existing zero-rate and stock-authorization protections.

## Verification and installed blockers

**Focused readiness and existing approval tests PASS.** The isolated PostgreSQL suite passed 59 tests in 74.324 seconds. The new tests cover an unrelated conflict through the actual accounting setup and approve endpoints, the unchanged approved invoice, group and unknown dependencies, a B2C Sales Rule with an unaffected item then a genuine mapped ambiguity, and the distinct Accounting and Inventory capability checks. Existing B2C registration, explicit zero-rate evidence, Cess, repeated master publication and approved calculations remain covered.

**Installed accounting and GST publication remain BLOCKED.** Publish refreshed provider-scoped stock/GST master evidence through the existing trusted master flow after provider qualification. Reconcile the resulting conflicts before approving any affected invoice. Keep the current business-selected voucher type, class and representation pending independent evidence. A taxable Accounting Invoice still needs its matching verified layout. An Item Invoice still needs the type/class/layout, exact item map, GST treatment and authorized stock-effect proof. No live Tally writes, test vouchers, manual rate amendments or readiness changes took place in this workstream.

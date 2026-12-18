# P14B GST history and accounting readiness

Batch 5 reviewed from `1bc98249` on 18 December 2026. This work uses the existing master capture, GST rate projection, Invoice Setup and Sales Rule workflow.

## GST history

StockFlow flattened Tally's nested `GSTDETAILS.LIST` and `STATEWISEDETAILS.LIST` into rate components. Each imported applicable-from date remained open-ended. The verified master transport also discarded raw stock XML, so the stored flat rows could not distinguish successive revisions from parallel applicability conditions. The read-only database query found 807 active rates for Brand 11, connection 8 and dataset 15. There were 108 unequal overlap pairs across 18 stock items. None of the 228 retained stock masters had source XML. None of the 807 rates had an end date, a supply classification or a place-of-supply code.

The independently retained `stage4-evidence/independent/Masters-100005.xml` export has SHA-256 `182831bb2eb940763eac4a0d9bb9b834e1c4ffafa3763dc146f64a22cb0e3879`. It matched all 18 affected stock GUIDs. One fixed-rate item had 2.50% CGST from 1 July 2017, 6.00% from 15 December 2017 and 2.50% from 22 September 2025. Each revision specified the rate directly for state `Any`, and the retained components explicitly used value-based calculation. That establishes one successive series for this item. Other source entries included inherited treatment and differing conditions. Tally documents both applicable-from history and independent GST hierarchy, state and slab settings. [Tally GST rate history](https://help.tallysolutions.com/india-gst-rate-setup-tally/), [rate and HSN hierarchy](https://help.tallysolutions.com/tally-prime/gst-master-setup/india-gst-manage-hsn-code-sac-and-tax-rates-tally/)

The connector now derives an inclusive end date one day before the next revision only when the entire native history proves a unique, directly specified, unconditioned stock-item sequence. It matches every projected component, amount and applicable-from date to source evidence. It preserves observed explicit ends and leaves inherited, registration-restricted, regional, slab, per-unit, conflicting same-date and otherwise unqualified histories on the existing validation path. An absent cess amount stays absent. GST registration, invoice HSN, supply treatment, item or Accounting Invoice layout, and stock-effect checks remain independent. Existing selected rules and approved invoice totals retain their original data.

Qualifying master rows retain the bounded original GST and HSN XML with the stock GUID. A later verified row replaces the prior displayed evidence and rates together. The stock master pages retain their 500-row bound and keep serialized record bodies under 4 MiB before the server envelope. The existing trusted publication and source validation still apply. The new material fields change the material digest for those stock rows. An old checkpoint remains usable for operations that do not require an updated master projection. The changed material requires a genuine verified refresh of the affected records before it can be used. A compatibility comparison can reject material divergence. This batch neither edits flat historical rates nor advances checkpoints using an archive.

| Evidence | Original | Replay result |
| --- | ---: | ---: |
| Retained active rates | 807 | 807 |
| Unequal overlap pairs | 108 | 27 |
| Newly derived bounds, only for exact archived and retained rate sets | — | 93 |
| Unresolved pairs with unsupported archived applicability | — | 24 |
| Unresolved pairs with differing archived and retained rate sets | — | 3 |

The actual candidate .NET parser found 23 qualifying native item histories when replaying the approved archive. Twenty-one had exact archived and retained projected rate sets. Reconciliation used only those exact matches and left the three rate-set disagreement pairs unresolved. Original scoped XML for all 23 parsed items totaled 88,756 bytes. Parse and comparison took 102 ms in the first archive run and 2.953 seconds in a later run during concurrent development work. These were local archive measurements. The current database still reports 108 overlap pairs pending verified publication on the live isolated source.

## Accounting readiness

Recovered archived GUID `0cb08f8c-463a-4ebd-9672-1cec700ff63c-000005e7` for the selected `INTERSTAE SALE` type matches the imported master. Its numbering is Automatic. Its class list includes three classes with inventory allocations. The type omits `ISINVENTORYVOUCHER` and reports `AFFECTSSTOCK=No`. A class allocation and the type's stock side effect do not prove Item Invoice eligibility. The parser now accepts only one explicit type-level Yes or No capability field. Missing, unrecognized, nested and contradictory fields stay unverified. The setup diagnostic identifies the selected voucher type and the exact class and Item Invoice layout check needed.

The GST conflict diagnostic now identifies a deterministic stock scope, tax component, rates and validity windows. The existing setup and Sales Rule paths reuse unchanged valid verification. Their separate configuration evidence still governs eligibility. `AccountingVoucherVerified` remains required where applicable. `TallyStockDeductionAllowed` and the risk acknowledgment remain false in the restored inventory configuration. No class, mapping or invoice mode was changed automatically.

**Installed accounting readiness remains BLOCKED.** P14A owns live source qualification. The provider hold prevented a fresh stock or voucher-type read during P14B. Reverify the exact isolated 100005 company through the existing recovery path, publish the refreshed stock master evidence, and reconcile any remaining histories with the authoritative source. Separately verify the selected provider's class, Item Invoice layout, item unit and stock effect. Request authorization for a specific isolated Optional voucher only after the applicable prerequisites pass. No Tally or accounting writes were made.

## Verification

**Focused implementation and archive replay PASS.** The .NET stock master and provider compatibility suite passed 39 tests with no skips. Cases verified exact successor dates, duplicate dates, explicit end dates, distinct supply and registration scope, inherited and regional rates, slab and quantity conditions, original source retention, bounded master pages, and explicit voucher type capability. The disposable PostgreSQL 18 suite passed 18 cases in 31.596 seconds. It covered historical date boundaries, preservation across repeated master imports, removing stale evidence on replacement, unchanged conflict blocking, existing GST calculations, unregistered B2C using the selected supplier registration, and explicit evidence for zero tax. Logs and the replay tools are under `D:/dev-cache/stockflow-development-builds/controlled-batch5-20261218/p14b-evidence`.

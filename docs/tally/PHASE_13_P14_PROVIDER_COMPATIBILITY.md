# P14 automatic provider detection and compatibility

Batch 4 starts from `fad3ec43`. The accepted Sales Rule implementation and remembered preferences are already integrated at `d689fdba`.

## Automatic provider detection and compatibility

**PASS for scoped compatibility observation. BLOCKED for automatic publication resumption after a release change.**

The previous installed attempt stopped before XML. The runtime pin combined provider release and exact directory, so a release difference prevented testing the available read interface. The fleet master scope, connected financial verifier authority and Optional execution grants also bind provider release independently. Those operations still require matching authority.

The existing Windows discovery screen now shows the running version and process alongside local listeners and compatible installed ODBC drivers and DSNs. Automatic first setup continues to use the release reported by the local executable. This requires no release list or manual version setting.

The normal desktop poll and dashboard recognize a release different from the enrolled read runtime. They reuse the installation worker lock, guarded local Export client, single-open-company discovery, exact company and fiscal date observation, verified currency resolution and the existing Statistics parser. Before any export they require the same-account loopback Tally process and the enrolled numbered directory's open files. The observation checks process start time, executable path, release and executable metadata, and repeats source checks around the exports. It has an 18-second deadline and records a scoped diagnostic. Within the same connector process, unchanged listener and workspace evidence suppresses repeated exports. Failed probes wait five minutes. Existing provider holds and pending invoice reports retain their original recovery paths.

| Capability | Evidence and status |
| --- | --- |
| Listener and HTTP XML | Real Windows listener identity observed. Exact enrolled directory rejected before live XML. Synthetic Export compatibility passed. |
| Company identity, financial dates and currency | The scoped synthetic cases passed. The probe requires one open company and verifies GUID, name and directory number. Reviewed successor dates remain mandatory. Live company identity and currency remain unverified on the running process. |
| Master reads | Synthetic Statistics passed for groups, ledgers and voucher types. Full master extraction and publication remain unqualified for a changed release. |
| ODBC | Existing process-bitness-aware driver and DSN discovery is shown separately. ODBC communication and driver change have no live evidence. |
| Voucher and financial reports and incremental publication | Existing verification, checkpoint and publication authority remain mandatory. The diagnostic grants no changed-release publication authority. |
| Accounting-only and inventory execution, GST and class behaviour, exact readback | Existing authority and version fences remain mandatory. These capabilities have no installed qualification for the changed release. |

The successful probe is process-scoped and logged for diagnostics. Durable master, financial and write grants still require a safe server-side compatibility contract to authorize a changed release. Existing checkpoints, publications, enrollment and incremental state were preserved.

The Windows inspection found TallyPrime release `1.1.7.2`, executable `tally.exe`, listener PID `39796`. The acceptance tool used the new compatibility path and stopped at native open-file ownership for `D:/dev-cache/stockflow-development-builds/phase13-tally-testing/100005-restore-verification/100005`. It sent **zero provider XML requests**. A read-only PostgreSQL check retained Brand 11, connection 8, dataset `15@15`, GUID `0cb08f8c-463a-4ebd-9672-1cec700ff63c`, checkpoint 11, publication 534, source epoch `51ff197f-6a51-55ad-ae58-48fad413bc7f` and 2,108 voucher records. Batch 3 verified all seven master components at this revision. Stored metadata is independent of the live file-ownership check.

Desktop built in 8.15 seconds with zero warnings and errors. The focused .NET suite passed 76 cases with one separately gated Windows worker case skipped. The nine new synthetic cases cover compatible Export responses without a release allowlist, ambiguous companies, wrong folders, different fiscal dates, a changed closing identity, invalid Statistics and replacement at each runtime fence. They qualify the diagnostic only. Raw logs and the local preflight program are in `D:/dev-cache/stockflow-development-builds/controlled-batch4-20261218/p14-evidence`.

## Automatic accounting configuration verification

**BLOCKED on source and business evidence.** The existing backend readiness function was run in a PostgreSQL read-only transaction against this isolated connection. It reproduced `NEEDS_REVIEW` and three invoice-blocking codes.

| Blocker | Isolated evidence | Required resolution |
| --- | --- | --- |
| `voucher_inventory_capability_unverified` | Saved representation is Inventory. The selected imported `INTERSTAE SALE` voucher type reports Automatic numbering and has no inventory-capability value. | Verify the intended Inventory type and layout from the exact provider, or select the applicable independently verified layout. |
| `tally_stock_deduction_not_allowed` | Existing stock-effect authorization and risk acknowledgment both report false. | An Inventory write requiring stock deductions needs its separately authorized stock-effect evidence. An Accounting-only configuration requires its own `AccountingVoucherVerified` evidence. |
| `gst_rate_conflict` | There are 807 active rate rows and 108 overlapping pairs at the same priority and stock scope with different values. For one stock item the imported CGST records contain 2.50% from 1 July 2017, 6.00% from 15 December 2017 and 2.50% from 22 September 2025, each with an open end. | Reconcile date-effective GST history with the verified company source. Keep the existing conflict guard until source evidence establishes the applicable boundaries. |

The existing two Sales Rules, one active GST registration and three selected tax ledgers are retained. Existing setup verification reuses compatible proof and checks freshness, party and stock dependencies. This batch used those diagnostics and preserved both accounting safety gates. The fixture check found no installed Optional execution grant.

## Installed invoice acceptance

**BLOCKED.** Reopen only XL APPARAL - 26-27 from the authorized isolated restore at the exact path above and confirm normal report navigation. Re-run the read-only check before interpreting live identity, fiscal dates, currency, GST registration or report capability. Resolve the accounting blockers and authorize the exact dummy voucher actions only after intended eligibility is established.

The Samsung and browser Sales Rule matrix, authorized Optional import and exact readback, regularization, cancellation, full pipeline timings, P07 order-linked invoice reference update and P13 physical retained document opening remain pending.

### Synthetic history correlation

The Batch 3 history test returned HTTP 403 because its database login lacked `stockflow_lifecycle_rehearsal` membership. A new loopback PostgreSQL 18 test cluster under the existing Phase 3D temporary-directory contract confirmed rejection without membership. With the existing lifecycle group and read-only access to PostgreSQL runtime settings for the dedicated non-superuser test login, `test_phase9b_verified_history_correlates_optional_invoice_without_replacing_it` passed in **6.233 seconds**. It verified preservation of the original protected invoice, correlation of the observed Optional voucher, conflict handling and duplicate prevention while publication and review competed. The guards and application settings outside the fixture stayed in force. The logs are `p14-history-final-test.log` and `p14-history-final-roles.log` under the Batch 4 `browser-evidence` directory. This was a PostgreSQL regression using a synthetic voucher. Installed Tally execution remains blocked.

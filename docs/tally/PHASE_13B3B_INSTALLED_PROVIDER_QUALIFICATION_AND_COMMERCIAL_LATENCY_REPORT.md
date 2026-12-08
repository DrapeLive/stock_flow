# Phase 13B.3B — Installed provider qualification and commercial latency

6 December 2026 · **Production NO-GO**

The installed Day Book API failed date-scope verification on both authorized copies. The commercial changes allow draft creation and single-item reservations to overlap when their orders and stock are independent. The previous financial publication contracts and bulk implementation still apply. [Phase 13B.3A baseline](PHASE_13B3A_ACCOUNTING_PERFORMANCE_AND_ROUTINE_PROVIDER_QUALIFICATION_REPORT.md)

## Installed coverage decision

The listener executable's registered installation is TallyPrime Series A 7.1.0 Build 29327 at the matching executable path. The executable file and product version are 1.1.7.1. The operator previously reported Educational Mode. Both read windows checked the Windows runtime files, sole loaded company name and GUID, previously verified source epoch and exact fleet scope. The actual qualification API ran on loopback port 8014. The synthetic window used the disposable database and its single installation. The Windows connector was closed and the other qualification fleet was drained during each read. The business API and workers stayed outside the qualification. Both used serialized export-only XML through the existing 30-second and 8 MiB limits. Both fleets returned to `DRAINED` with no blockers.

| Source and test | Observed result | Qualified use |
| --- | --- | --- |
| Restored synthetic opening and closing metadata, April–May 2026 | The two capped collections matched all four archived identities, MasterIDs and AlterIDs. Markers were 10, 12, 15 and 17. | Exact stable observation of this tiny copy. Matching opening and closing maxima supply no independent upper-anchor evidence. |
| Synthetic Day Book, April 1, April 2–30, May 1–31 | April 1 returned three rows, including one cancellation. The expected-empty interval returned the same three April 1 rows. May returned zero rows and omitted the archived May 1 sale. | This API request shape cannot supply a partition census. The earlier exact May 1 control remains evidence for its single-date scope. |
| Actual Day Book, April 12 and April 29 | The documented typed dates and `DayBook` ID returned the same November 1 identity, MasterID and AlterID for both requests. Each requested date had a distinct independently exported voucher. The November identity and marker match the archived row, with a voucher-type label case difference. | Equal response counts can conceal both date and identity omissions. The independent archive remains point-in-time evidence. |
| Saved actual full-period Day Book and bounded collection | The independent archive covers 2,106 identities, including 2,069 regular posting vouchers, 31 Delivery Challans, five cancellations and one optional voucher. | Verified archival baseline with those categories. The read-only API probes establish no general inclusion contract for optional or non-posting vouchers. |
| Saved synthetic Statistics | Three Sales vouchers, including one cancelled, and one Receipt match the independently captured Day Books. | Aggregate corroboration by type and status for this scope. The installed XML supplies no native identities or revisions. |

The native lightweight collection supports bounded marker and identity controls on the tested scopes. Automatic installed company-wide terminal coverage, an independent upper anchor and snapshot consistency during concurrent activity remain unqualified. Tally documents a default Day Book XML export and request-local TDL extensions. This installed contract needs a supported independent report or extension that emits exact identities and has explicit date, type, terminal and continuity semantics. A different release also needs positive retesting. Evaluate either option against the same date controls, full identity references and controlled transitions before enabling it. The tested full-census fingerprint strategy requires independently verified complete coverage, then compares records locally. The mandatory native incremental requirement remains open. [Tally XML export](https://help.tallysolutions.com/sample-xml/) · [Tally Day Book](https://help.tallysolutions.com/tally/day-book-tally/) · [Tally Statistics](https://help.tallysolutions.com/statistics-report-tally/)

## Deletion and restore

The retained D01 control disappeared from native voucher reads without an explicit retirement event. Cancellation remained visible. The controlled period move kept the same identity under a different date. A second stable independently complete observation can identify a missing identity for review. Keep retirement diagnostic until the source proves company-wide coverage and the retirement policy, including cancellation, movement across periods and transient omissions. Never turn a date-filtered absence into a retirement. Existing reconciliation rejects company or epoch changes, marker regression, identity reuse, unexpected records behind the cursor, and differing complete opening and closing observations. [Controlled lifecycle evidence](PHASE_13B2_CONTROLLED_NATIVE_INCREMENTAL_LIFECYCLE_REPORT.md) · [Existing census reconciliation](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlVoucherAlterWindow.cs)

For a planned restore, pause admission, positively drain the fleet and retain its checkpoints and immutable versions. Record and verify the backup checksum. Restore to the approved isolated directory, then verify the exact GUID, directory, company-wide census and new source epoch. Resume the affected path only after a reviewer approves that exact rebaseline manifest and the old cursor is rejected. The retained same-GUID rewind from AlterID 18 to 17 is positive evidence for this rejection path. An unannounced same-directory restore followed by new higher markers can evade marker-based continuity checks. [Restore rehearsal and obsolete cursor rejection](PHASE_13B2_CONTROLLED_NATIVE_INCREMENTAL_LIFECYCLE_REPORT.md#phase-13b2c-restore-rewind-and-disposable-publication)

## Commercial transaction scope

Before the change, two independent draft creations and two reservations against distinct variants each exceeded the held-transaction test's 12-second wait. The existing advisory orders lock covered the entire tenant order write. Only draft creation and a single-item add now take the existing orders lane in shared mode. Customer and workspace locks remain. A reservation still locks its order and the required size rows before checking and deducting stock. Other mutations retain the exclusive lane. The change feed stages these events in the same transaction and allocates tenant sequence numbers after the commercial locks release. A rejected transaction leaves no durable event. [Order scope](../../backend/apps/orders/views.py) · [Workspace and advisory locks](../../backend/apps/business/datasets.py) · [Durable change feed](../../backend/apps/sync/events.py)

The competing draft creation committed in 70 ms and the distinct-variant reservation in 77 ms while the holder remained idle in transaction. Each used a separate PostgreSQL session. The same-stock control still waited on the first reservation and rejected the second with HTTP 400, leaving exactly zero stock. An injected post-save rejection rolled back both the order and its feed event. All 21 focused PostgreSQL regressions passed, including customer reassignment, workspace revision, installed-publication fixture isolation, stock rollback and separate-process financial authorization. [PostgreSQL barrier fixtures](../../backend/apps/tally/test_dispatch_readiness.py)

### Matched four-reader request profile

| Measurement | Exclusive orders lane | Shared lane for draft creation and item add |
| --- | ---: | ---: |
| Successful commercial mutations | 14 | 14 |
| Request median / p95 / max | 718 / 3,801 / 3,801 ms | 802 / 3,888 / 3,888 ms |
| Advisory SQL median / max across measured requests | 21 / 1,150 ms | 20 / 101 ms |
| Draft creation advisory SQL median / max | 268 / 1,150 ms | 40 / 77 ms |
| Row-lock SQL median / max | 117 / 366 ms | 124 / 361 ms |
| All SQL median / max | 650 / 3,533 ms | 690 / 3,658 ms |
| Stock validation and deduction median / max | 124 / 132 ms | 53 / 89 ms |
| Dispatch readiness median / max | 1,043 / 1,075 ms | 1,035 / 1,163 ms |
| Serializer median / max | 144 / 699 ms | 169 / 1,187 ms |
| JSON renderer median / max | 0.04 / 0.16 ms | 0.05 / 0.16 ms |
| Test worker queue median / max, six sampled starts | 5 / 6 ms | 3 / 96 ms |
| Request thread CPU median / max | 31 / 203 ms | 31 / 297 ms |
| Process peak working set | 154 MB | 150 MB |
| Successful financial reads / successful finalizers | 893 / 9 | 884 / 9 |
| Open transactions after drain / additional deadlocks | 0 / 0 | 0 / 0 |

Both runs passed the exact financial reference and expected rejection checks. The samples reused warm database connections. SQL timings include execution and waits within the driver call, and stock, serializer and readiness spans can include SQL. Application-worker timings cover the disposable executor, so deployed server queuing and cold connection acquisition remain unmeasured. The measured advisory wait improved. Overall request median and tail were slightly higher in this sample. The longest dispatch still spent most of its time in database calls. Preserve the readiness and invoice revalidation boundaries until their individual query costs can be reduced without changing accounting authority.

### Targeted accounting profile

The 2,000-voucher timed sample passed the existing eight waves and both independent financial comparisons. The sampled full refresh staged in 4.18 seconds with 240 SQL statements and finalized in 1.85 seconds with 83. Its first finalizer lock return to response took 1.54 seconds. The upload checked the connector credential on five requests, accounting for 1.26 seconds cumulatively. Voucher page validation and staging took 1.22 seconds across four page requests. The credential verification, batch replay and validation gates remain in force.

In the 20-record native change wave, finalization took 664 ms with 77 SQL statements. The credential check took 259 ms, window verification took 74 ms and the bounded version and projection updates took 40 ms cumulatively. At 200 changed records those updates took 337 ms and finalization took 1.02 seconds. The full refresh spent 768 ms on its bounded update calls. These inclusive profile samples measure different parts of the same transaction and can overlap. The small run identifies the work inside the finalizer; the installed capacity and long-transaction limits remain open.

Both report dates used 16 SQL statements and ran in 451 and 504 ms. Report evidence materialization and authorization took 379 and 435 ms. PostgreSQL execution plans timed the 2,000 winning bill rows at 32 ms and the 286 selected prior-period voucher rows at 51 ms, with full read and verification inside the report path. The earlier 31.14-second October result remains the large reporting measurement. Keep the existing bulk path and immutable proof, and qualify installed reporting and publication latency before release. [Matched capacity baseline](PHASE_13B3A_ACCOUNTING_PERFORMANCE_AND_ROUTINE_PROVIDER_QUALIFICATION_REPORT.md#matched-100000-voucher-benchmark)

## Actual outstanding, stock and responsiveness

One new bounded Ledger Outstandings control matched both gross signed totals in the saved group report. All six independently exported named bills matched by date, reference, signed pending amount and due date. The installed drill-down returned a seventh row, an explicit on-account credit without a due date. It brings the observed omissions from independent company-wide bill exports to at least four such credits across the targeted controls. The documented Net Pending Receivables and Payables summaries remain candidates for corroboration. Their pending totals and ledger drill-down do not establish independently complete gross identity or explicit-zero coverage, and a bounded scope selector remains unqualified. The 1,188 customers without independent company-wide bill rows still lack qualified zero or omission semantics. Official outstanding and complete allocation history remain held. [Prior outstanding evidence](PHASE_13B1_ACTUAL_TALLY_READONLY_SYNCHRONIZATION_REPORT.md#official-customer-outstanding-qualification) · [Tally Pending Documents](https://help.tallysolutions.com/pending-documents-tally/) · [Tally Pending Bills summaries](https://help.tallysolutions.com/outstandings-tally/)

The exact two actual tax units returned AlterIDs. The active GST unit returned 85944, which matches the independently exported statutory master for that GUID. The default unit returned 85841, with no independent default-unit marker in that export. Its purpose, tax type and registration number remained empty. The archived GST summary separately confirms the item is taxable at 5% IGST effective 14 June 2023. Its columns supply no Cess amount. The historical State Cess valuation for Chilly Boys Juniour Shirt remains `Based on Value`. The saved collection shows zero and the dated history export omits the amount. The effective historical State Cess amount and the full stock and tax gate remain held. [Prior dated stock and tax evidence](PHASE_13B1_ACTUAL_TALLY_READONLY_SYNCHRONIZATION_REPORT.md)

The operator described idle report rendering as “instant.” The bounded synthetic responses took 24–108 ms and the actual-company responses took 15–76 ms. These measure provider response time. Installed responsiveness acceptance still needs stopwatch timings for the same read-only Day Book and Ledger Vouchers actions at idle and during representative full and incremental extraction.

The read-only database audit confirmed 1,423 reciprocal customer links, 58 groups, 2,120 ledgers, 2,120 closing observations, 2,106 voucher versions, 44 verified financial receipts, both approved master checkpoint digests and one posted-movement checkpoint with native cursor zero.

Raw captures and their comparison hashes remain in the private local `phase13b3b-coverage-evidence` and `phase13b3b-readonly` directories. The commercial and accounting profiles are in the private `phase13b2/synthetic` evidence directory with the `phase13b3b-` prefix.

## Remaining decisions and operator actions

- Choose a supported independent provider report or scoped extension for a separately authorized qualification, or accept a separately qualified complete-census fallback while the mandatory native requirement stays open.
- When representative installed extraction is approved, record Day Book and Ledger Vouchers render times at idle and during both modes. Keep the current verified copy selected and use the existing pause, drain and exact-company recovery procedures.
- Release any held actual components only after complete gross and settlement evidence and the remaining stock-tax observations pass their component approval gates. Retain the installed capacity, commercial independence and final integration and lifecycle gates.

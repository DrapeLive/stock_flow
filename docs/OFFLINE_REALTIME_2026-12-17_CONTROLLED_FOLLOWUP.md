# Controlled offline and realtime follow-up

**17 December 2026 · tally-integration · Production NO-GO**

All development and tests used disposable laptop and device fixtures. Live Tally remained outside the test boundary. The eight-hour entitlement separates authorization from retained records and cursors. Ordinary expiry preserves encrypted records, document versions and eligible drafts. A valid reconnect resumes from the stored cursor. The Android reboot boundary remains in force.

## Financial report performance

The matched runs used the existing guarded PostgreSQL 18 loopback rehearsal, 30 distinct JWT readers, one outsider, four commercial workers and four report admission slots. The end-to-end clock included queueing. Both runs finished the 25 additional orders and 164 successful commercial mutations, reconciled INR 680.00 receivable and INR 639.50 pending bills, and drained to zero open transactions.

| Measurement | Baseline | Reuse locked workspace rows |
| --- | ---: | ---: |
| Successful reports / other report responses | 1,430 / 0 | 1,469 / 0 |
| Report p50 / p95 | 5.360 / 15.673 s | 5.044 / 10.112 s |
| Admission p95 | 13.296 s | 9.188 s |
| SQL statements p95 | 19 | 18 |
| Successful commercial mutation p95 | 2.214 s | 2.268 s |

The report derives managed workspace context from the Brand and ordered dataset rows it already locks. Legacy scope still uses the existing resolver. The request continues to validate authorization, workspace and publication scope. Queueing remains the largest measured delay. The **2.000-second** OR-10 criterion still fails. The initial setup attempt was rejected because its database name fell outside the rehearsal naming rule. The matched runs used fresh names within the existing rule. The 100-, 250- and 500-user financial tiers remain gated.

The eight-slot tuning run retained the 30-reader fixture, completed all 25 extra orders and 164 commercial mutations, and drained to zero open transactions. It served 2,392 successful reports with zero other report responses over 590.199 seconds of overlap. Report p50 reached 7.144 s, p95 reached 9.624 s and admission p95 reached 7.157 s. SQL statements p95 returned to 19. Commercial mutation p95 rose to 5.647 s. The candidate still missed the report gate and worsened commercial latency, so the runtime admission defaults stay at their existing values.

## Retained records and screens

- The ledger backfill requests exact voucher document versions. An older link can still open a compatible enriched document online, with its actual returned version. The client saves a background document only under its matching version. A missing or superseded document remains pending while other eligible documents continue. Authorized reconciliation compares the retained document count to completed coverage and repairs missing records through the existing mirror.
- The isolated checkpoint audit found 1,423 authorized customer-to-ledger links, 2,108 current vouchers, 353 authorized ledgers with a voucher relationship and 1,146 distinct vouchers touching those ledgers. These ledger relationships produce 1,161 prospective document keys before applying the statement's date and visibility rules. The audit preserved dataset `15@15`, checkpoint 11, publication 534 and zero outbound jobs.
- The authorized endpoint sweep completed in 697.516 seconds with three workers. All 1,423 ledger indexes succeeded. There were 1,070 complete empty indexes and 353 nonempty indexes. All 1,161 indexed rows matched their returned fingerprints, and all 1,161 exact document responses matched the requested version, representing 1,146 unique versions. The detail state was available for 1,160 responses and source-unavailable for one. Ten repeated indexes accepted their prior marker without returning an index again. This covers the isolated server's authorized fixture. Full encrypted backfill reconciliation on the installed phone and the 100,000-voucher HTTP capacity gate remain open.
- The native catalogue prefetches eligible variant and thumbnail URLs after the existing catalogue publishes. It reuses the cache and the backend's versioned image URLs. The scan is limited to 2,000 URLs, 5 MiB per image and a 128 MiB selection budget. It evicts removed or replaced prefetch URLs and cancels pending acquisition at the account boundary. Category lists reopen from the current owner's last successful read on a network failure, with realtime changes invalidating that stored list.

## Connector and verification

- The Windows Release build passed with warnings treated as errors. The former ODBC nullable conversion handles a missing string, and the three unsupported master readers still return empty completed results. Their verified entry points continue to verify the company.
- The disposable Windows shell verified settings navigation, search, cancelled logout, the waiting state for an in-progress operation, logout after release and signed-out restart. The connector regression verified that the first backend's parked enrollment, valid financial progress and unresolved invoice journal stay in its own profile while a second backend gets a distinct enrollment. Native monitor DPI above 100% and a manual round trip across two live enrolled HTTPS backends still need installed acceptance.
- Connector regression rerun completed with 586 passed and two opt-in skips. An initial run encountered a disappearing temp fixture directory. The dedicated temporary directory run passed. The guarded PostgreSQL suite passed 69 tests, including exact-version enrichment, finance authorization, browser session checks and commercial overlap. The targeted Flutter suite passed 62 tests with realtime enabled and skipped one native-only case on the host.
- The protected Flutter run passed 17 tests with the local finance and realtime flags enabled. The first run seeded its sign-out test in the legacy store. Seeding through the secure session path corrected the fixture. Web passed 153 tests and TypeScript checks. Automatic approval review rejected the isolated Chrome launch with remote debugging as blocked by policy. Standalone PWA acceptance remains open.
- The Samsung run verified the separately signed Capacity Test package `com.xlapparals.stock_flow_admin.fixture.capacity` build 3, APK SHA-256 `81c7bdd3f883ade4b582e833cb9e513fbbdc8b0cb428052171c7897a7394fbc0`. The original signed product test app stayed on build 107. The first physical run exposed that SQLCipher failed to find a bound binary size marker. An explicit text comparison recognized the existing encoded marker. The rerun verified rollback, reopening, legacy and chunked document reads, the size limit, missing data and document counts scoped to the correct workspace. The native log emitted SQLite code 11 during a scratch database reopen. The subsequent keying, reads and assertions passed. Installed migration and rollback of retained product data remain separate checks.

Raw traces, tests, screenshots and the local read-only audit are in `D:\dev-cache\stockflow-development-builds\or10-controlled-20261217`. The full device-retained reconciliation, remaining installed web/PWA and second-device checks, and annual fiscal carry-forward remain release gates. [Local evidence checksums](evidence/offline-realtime/2026-12-17-controlled-followup.sha256)

# P02 offline financial backfill

**17 December 2026 · Isolated PostgreSQL publication · Samsung SM-S901E**

The existing finance scheduler populated the authorized customer projection and fetched ledger indexes. An interrupted projection snapshot restarted its pages, and an interrupted statement deleted its staged rows. The scan stopped after some individual ledger failures. A saved statement index did not establish that its rows and exact document versions were readable. Removing one customer also invalidated the entire ledger mirror.

The customer finance projection saves the signed continuation and staged page together. Only the completed projection can receive a serving checkpoint and an offline grant. A statement retains staged pages by fingerprint and publishes the rows, current marker and expected row count together. Each row request remains limited to 50. Existing row and document versions are reused. Progress reports saved statements and documents separately and identifies incomplete source coverage. Customer removal purges the affected history while leaving other retained statements in place.

The existing Android SQLCipher store and same-boot entitlement remain in force. Expiry hides retained data. The existing projection cursor and document versions remain available for authorized incremental renewal. Temporary network failure pauses the worker, and an isolated ledger failure leaves that ledger pending while the worker continues. Browser financial storage and outstanding-bill pagination are outside this change.

## Fixture and verification

The read-only HTTP rehearsal used Brand 11, workspace `dataset:15@15`, connection 8, checkpoint 11 and publication 534. The verified publication contained 2,108 current vouchers and zero outbound invoice jobs. The retained statement period was 1 April through 16 December 2026. The isolated PostgreSQL audit independently counted 1,423 authorized links, 353 with activity and 1,070 with verified empty statements. The current scope control returned HTTP 200 for the authorized ledger, 404 for a mismatched customer and 409 for a stale workspace. Both denials withheld the index.

The Samsung fixture uses `com.xlapparals.stock_flow_admin.fixture.capacity`. Build `0.1.4+5` was verified before installation with APK SHA-256 `b0d70b473a07fcb6b367e8d80b8b67217339d9a4216db0cacb582d43cee28b96` and the existing fixture certificate `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. Its backend is reachable through the isolated USB tunnel on port 19085. An initial APK produced the standard package ID and was rejected before installation.

Build `0.1.3+4` reconciled all 1,423 retained statements and 1,161 voucher versions after the test tunnel was removed. Its screen-test selector skipped a native `GST SALE` invoice placed in the fixture's `other` reporting category. Flutter drive's default cleanup then uninstalled the disposable Capacity Test app. The repeat uses the known itemized source invoice and keeps the fixture installed.

The phone finished the encrypted backfill before opening any ledger or invoice screen. After the test removed its USB route to PostgreSQL's API and verified that a new connection failed, it read every authorized statement through the normal local pagination API. Each statement's period, coverage flag, opening, closing, debit and credit totals matched the authorized HTTP response. Each transaction and document payload matched its exact server record and version, including running balances and original voucher details. A mismatched customer lookup returned no retained statement.

| Coverage | Authorized server | Retained on Samsung |
| --- | ---: | ---: |
| Customer ledger statements | 1,423 | 1,423 |
| Opening and closing balances | 1,423 each | 1,423 each |
| Transaction and document references | 1,161 each | 1,161 each |
| Distinct voucher document versions | 1,146 | 1,146 |
| Native Sales invoice versions | 386 | 386 |
| Distinct itemized document versions across voucher types | 435 | 435 |
| References with available original details | 1,160 | 1,160 |
| References marked `SOURCE_UNAVAILABLE` | 1 | 1 |

The 386 Sales invoices comprise 110 `GST SALE` and 276 `INTERSTAE SALE` source vouchers. Native types also include 564 receipt references, 18 payment references, 25 Credit Notes, 144 Journal references and 24 Delivery Challans. Both custom Sales types fall under the fixture's `other` reporting category. The count uses the original types. The phone opened the previously unopened ledger and original invoice `FY2627KER033` while disconnected.

| Measurement | Result |
| --- | --- |
| Initial backfill including the injected interruptions | 735.627 seconds |
| Initial successful HTTP responses | 2,995, comprising 58 directory, 1,776 statement and 1,161 document responses |
| Initial HTTP response bodies | 11,557,169 bytes |
| Shared protected SQLite file on the Samsung | 19,156,992 bytes |
| Unchanged reconnect | 17.027 seconds, 1,237 response bytes, one directory delta request |
| Ledger, transaction or document requests on reconnect | 0 |

The hardware control staged 100 of 121 transaction rows, interrupted the next request, and recovered those 100 rows without requesting them again. It reopened page three after publication and fetched one changed row on the next revision. The actual finance directory resumed its signed continuation after a separate injected interruption. The largest statement in the verified publication had 16 rows. The 121-row control exercised pagination and a changed row without modifying the fixture. Targeted Flutter regressions passed 26 tests, covering ledger pagination, document versions, retained finance, entitlement expiry and workspace isolation. Focused analysis passed with zero errors or warnings and 23 lint infos.

**P02 result · PASS on the isolated verified publication and signed Samsung fixture.**

Device logs and fixture measurements are stored locally in `D:\dev-cache\stockflow-development-builds\p02-financial-backfill-20261217`.

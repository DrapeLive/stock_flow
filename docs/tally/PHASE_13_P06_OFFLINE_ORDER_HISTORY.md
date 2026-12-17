# P06 offline order history

P05 was verified at local commit `55f67bfe9ecc1929534a0f2e6308630cf636ab1f` before P06. P01–P05 acceptance was carried forward.

The native projection inherited the recent-order API’s 30-day dispatch window, stored summary rows and read at most 150 locally. The dashboard restricted those summaries to the first page without search or date, customer or agent filters. Order details were written only after opening a recent order online, with a separate short detail lease. The order state model has no Cancelled state. Deleted orders must leave the retained projection.

The native order projection now sends confirmed orders with recorded line quantities and rates, packing and dispatch details, delivery information, notes and available invoice references. Pages contain at most 25 orders. They stage in the existing encrypted directory and publish together after a complete snapshot and catch-up. Subsequent synchronization uses the durable feed to apply only affected records. The existing Orders and historical screens read the same retained data with local pagination and search filters. Where a confirmed Tally invoice has a verified document reference, the screen uses the exact existing encrypted P02 voucher version. StockFlow has no separate native order PDF in this workflow.

The profile enforces the existing eight-hour entitlement, binds retained records to the active workspace and authenticated account, and keeps order visibility with its original agent after a customer reassignment. Historical company access follows the existing verified archive permissions. An incomplete projection displays a notice until it finishes. Offline order details are read-only and local drafts and unconfirmed operations retain their own identities. Existing server validation remains in force for confirmed orders, reservations, packing and dispatch.

## Isolated PostgreSQL and Samsung acceptance

The disposable `stockflow_p06_orders` database extends the existing verified fixture for Brand 11, workspace `dataset:15@15`, with eligible historical dataset 16. It includes confirmed orders older than 30 days and line prices that differ from the current catalogue. The following are authorized server totals before the incremental test. Order line values use the recorded rate, quantity and pieces per set. Archived and agent rows are shown under their corresponding access scopes.

| Access scope | Orders | Lines | Pending | Packed | Dispatched | Line value |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Administrator, active company | 257 | 769 | 85 | 85 | 87 | ₹59,879.25 |
| Administrator, historical company | 2 | 4 | 0 | 0 | 2 | ₹361.50 |
| Agent 25, active company | 206 | 616 | 68 | 68 | 70 | ₹48,024.00 |
| Agent 27, active company | 51 | 153 | 17 | 17 | 17 | ₹11,855.25 |

The signed Samsung fixture is `com.xlapparals.stock_flow_admin.fixture.orderhistory` version `0.6.0+1`. APK SHA-256 is `d327726baeefe36940ce7f719d44be740459d7819e405d35f34d18e34836bee8`. Its signing certificate SHA-256 is `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. Transfer measurements count JSON response bodies and exclude transport headers. Line totals use integer minor units in the device reconciliation. Device timings use the isolated backend through the fixture’s own ADB port.

PostgreSQL passed 27 focused tests for change visibility, history access, partial dispatch, invoice identity, stock and duplicate order submission protection. Flutter passed 31 focused order, entitlement and HTTP catch-up tests with realtime enabled. Focused Flutter analysis completed with no errors or warnings.

The Samsung SM-S901E matched the initial administrator projections exactly, with 257 active orders and 769 lines plus two historical orders and four lines. It compared order IDs, customer names, statuses, dates and exact line IDs, item names, rates, quantities, packed quantities and pieces per set. The incremental test changed one order from Pending to Packed and changed its first line quantity, removed one dispatched order and added one pending order. The active result remained 257 orders and 769 lines and reconciled to ₹59,721.00. After the update the two agents retained 206 orders and 616 lines for ₹47,865.75, and 51 orders and 153 lines for ₹11,855.25, respectively. The original agent kept access to the order whose customer was reassigned. The receiving agent lacked access to that order and to the original agent’s draft. A stale workspace revision was rejected on PostgreSQL, and switching the device’s authenticated workspace hid the other company’s copied rows.

| Samsung measurement | Result |
| --- | --- |
| First page before interruption | 2.345 s, 46,214 bytes, 25 orders staged |
| Resumed backfill, including historical orders | 2.244 s, 440,041 bytes, 234 additional orders |
| Combined request and persistence time | 4.589 s, 486,255 bytes, excluding the time spent stopped |
| Encrypted directory file at reconciliation | 962,560 bytes, including active and historical projections |
| Encrypted directory file after both agent checks | 3,284,992 bytes, including retained customer data and the encrypted draft |
| Incremental update | 130 ms, 4,659 bytes, two upserts and one removal |
| Unchanged reconnect | 77 ms, 1,023 bytes, zero order rows |
| Offline SQLite reads | 19 ms for a 50-order page, 16 ms for order-number search, 3 ms for detail |
| Offline populated order-detail frames | 1,253 ms for the active order and 89 ms for the archive order in the device harness |

The first page remained staged while the fixture process was stopped. The first request after reconnect reused its signed continuation. With the isolated backend port disconnected, the device opened a previously unopened order more than 30 days old, searched for it, filtered by date and status, and opened a historical-company order from its existing archive. A simulated lost submission left the encrypted draft unconfirmed, and retry reused the same operation UUID. The PostgreSQL order submission regressions separately verified the server-side duplicate and stock checks. No verified order-linked Tally PDF existed in this fixture. The exact invoice-to-document version mapping was covered by the backend regression.

The final cold restart ran with the fixture backend port still disconnected. The encrypted session and workspace reopened the new order from the incremental update and retained access to the historical order. The new order’s first populated detail frame took 1,279 ms. All three Samsung test phases passed. The Graphify code graph was updated. Raw device logs, response oracles, tool timings and the signed APK are in `D:\dev-cache\stockflow-development-builds\p06-offline-orders-20261218`.

**P06 result · PASS on the isolated PostgreSQL and signed Samsung fixtures.**

## Controlled parallel review

The independent review reconciled the report with all three Samsung logs, the signed APK checksum and the focused PostgreSQL and Flutter logs. The acceptance measurements above remain from commit `ea6ff92602a41f0673b76a8081caebf82a98b4b8`.

The retained order invoice link omitted the voucher document type. The router supplied an empty value, which the voucher endpoint rejects and which cannot address the matching encrypted document. The link now supplies `kind=capture` with the original voucher, ledger, version and customer. Two focused Flutter widget tests passed with realtime enabled. They verify the navigation parameters and that invoices without a verified document remain text references.

The Samsung fixture did not include a verified order-linked voucher, so opening that particular link was verified by the widget tests. Physical opening of a linked voucher remains unverified. Retained voucher detail viewing and online PDF generation still use the existing P02 behavior.

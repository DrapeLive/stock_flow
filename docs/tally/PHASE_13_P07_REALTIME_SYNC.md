# P07 application-wide realtime synchronization

Reviewed 18 December 2026 from `f9e23e0f6b80229419a750521acfc8ab11f3e04f` on the isolated P07 branch. P01–P06 acceptance was carried forward, including the P06 retained order document route. This batch used the existing durable feed and application screens. Browser financial views retain P09's online-only policy.

## Confirmed gaps and changes

- The official voucher publication updated the financial and voucher projections after the related outbound invoice job had finished. The native order projection only followed order and label messages. An already retained order could therefore keep its old invoice reference after the exact voucher document became available. Verified capture publication now emits the existing administrator-scoped `invoice` event for matching jobs in the same company, connection, workspace revision and source epoch. The existing order projection resolves that event to the authorized dispatch order. The native client wakes the projection once per catch-up page. Changes use the existing durable cursor and the original voucher and invoice job records remain unchanged.
- Android Imported Data fetched the voucher list on entry and when filtering. It did not subscribe to voucher publication. Its open Vouchers tab now performs one coalesced, filtered read per burst. A hidden tab remembers that its data changed and reads on entry. Unrelated tabs stay undisturbed.
- The Android imported voucher accounting details screen created one request and kept the result after the current voucher changed or the workspace was replaced. The current view now refreshes on the matching voucher ID or an existing company-wide invalidation. An explicitly selected posting version remains pinned. Workspace or authentication change removes the previous screen's financial content. Older responses cannot replace the current future.

## Surface review

| Surface | Existing route or signal checked | Evidence in this batch |
| --- | --- | --- |
| Products, variants, stock and images | Existing item and inventory feed, native catalogue invalidation, encrypted scope for retained directories, image prefetch and versioning from P04 | Focused server stock publication and reservation cases. Installed image acceptance remains from P04. |
| Customers, groups and assignments | Existing customer and agent label routes, role-filtered change feed and directory revocations | Focused PostgreSQL unauthorized customer and order access, revocation and workspace cases. |
| Orders, packing and dispatch | Existing scoped order events, dashboard and order details invalidation, P06 native order profile | Focused PostgreSQL order and order-item changes. Verified financial publication subsequently supplied the missing exact invoice link for one retained order. |
| Statements, invoices and bills | Existing financial and supplier events, authorized ledgers and document store, native invoice listeners and P09 online web finance | PostgreSQL rejected a bad publication and served the verified invoice link after a valid publication. Flutter checked invoice status, voucher list and detail, verified zero display and unrelated voucher events. |
| Reference data and imported Tally masters | Existing transport, category, ledger group and master projection and screen listeners | Focused exact transport/category feed and existing visible ledger refresh cases. P05 offline acceptance remains on its original evidence. |
| Analytics and derived reports | Existing mounted analytics listeners for order, customer, agent and catalogue invalidations | Source reviewed. Mounted multi-client latency for derived reports remains open. |
| Company switching and historical access | Existing workspace and session revision checks, archived source ownership and support for pinned document versions | Flutter verified the old voucher disappears on a workspace change and stale recovery responses cannot restore an old scope. Full installed switch matrix remains open. |

## Focused evidence

- Disposable PostgreSQL passed 30 tests in 38.510 seconds. An intentionally incompatible publication produced no order delta. The matching publication added the precise ledger, version and voucher identity for one order. Reading from the resulting cursor returned zero further rows. Tests covered scoped feed replay, pruning, publication rollback, stock changes, customer revocation and workspace restrictions.
- Flutter passed 20 focused tests with realtime enabled. Cases covered missed changes before the socket handshake and after disconnect, HTTP catch-up after ticket 503, session replacement, delayed reads, visible invoice state and scoped voucher refresh. The visible voucher list issued one read for two notifications and zero while hidden. Focused analysis reported no errors or warnings.
- With one synthetic capture in the PostgreSQL test harness, successful finalize took 287.8 ms. The subsequent native order delta took 53.6 ms and returned 1,280 response bytes. The Flutter widget test observed 128 ms from the injected voucher signal to rendered list content using a simulated 16 ms frame clock. These are separate observations. They do not establish installed application commit-to-visible latency or actual Tally detection time.
- Raw evidence is in `D:\dev-cache\stockflow-development-builds\controlled-batch2-20261218\p07-evidence`. No live Tally, production, APK or standalone browser operations were run for this P07 change.

**P07 implementation and focused regression results · PASS. P07 application-wide release acceptance · BLOCKED.** Representative mixed-load commit-to-visible results, a second installed Android observer, installed PWA and financial company reconnect testing, and separately measured provider detection remain required. The existing 1-second commercial and 2-second ordinary committed-change targets remain in force.

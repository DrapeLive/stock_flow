# Order integrity and missing-order prevention

Production gate OR-15 is open. The source and database rehearsals used local branches and disposable PostgreSQL. The persistent test backend, its database and live Tally data were left untouched.

## Reproduced defects

- The local historical `origin/main` revision `074836b5` was exported to a scratch directory. A two-session PostgreSQL test paused the actual DRF update after it constructed a serializer for a DRAFT. Placement from the other connection returned HTTP 200 and committed PENDING. The paused notes-only autosave returned HTTP 200, rewrote the stale DRAFT state and left the stock deduction in place. Advancing the disposable row past expiry and invoking the historical sweep deleted it. This reproduces the mechanism in available source. The deployed revision and previously lost orders have not been independently identified.
- On the starting `tally-integration` revision `23848640`, the tenant orders lane already serialized most API writes, but the generic update still allowed unsafe writes to lifecycle and ownership fields. A separate deterministic test against that revision reproduced lazy edit cleanup removing a line from an order whose edit had already committed.
- Legacy reservations for placement and saved edits checked each overlapping size against the same stock level before deducting. Multiple lines could pass individual checks even when their combined requirement exceeded that level. The database rejects negative stock, so that path could fail during a write with a database error instead of a recoverable shortage.
- The two clients ran delivery PATCHes on independent timers. The duplicate-line merge wrote a quantity change and a series of deletions before placing. An interruption could therefore leave a partly merged server draft. Some ambiguous local submission rejections also previously made the frozen operation editable again.

## Correction and verification boundaries

| Path | Control and evidence |
| --- | --- |
| Create and autosave | Generic creation accepts draft fields only. Delivery PATCH permits notes, expected date and preferred transport, checks the current order under lock, and only writes those columns and the revision. New clients serialize writes, pin their draft and workspace, and send the last verified details revision. Older clients can omit the revision and remain unable to change lifecycle through a delivery update. Existing packing status transitions remain available through the separately validated status action. |
| Placement, admin acceptance and stock | Successful placement records a submission timestamp and an actor-scoped lifecycle record in the stock and order transaction. The database rejects DRAFT with a submission timestamp. An authorized retry returns the existing order ID. The reviewed duplicate-line merge runs in the same transaction and keeps unequal rates separate. Stock budgets account for overlapping quantities. |
| Local drafts | The server uses the existing actor, operation UUID, payload fingerprint and workspace receipt. Shared-lane submission locks products and variants in a consistent order so unrelated products can proceed. Clients keep an uncertain operation frozen through access or network failures. Explicit pre-commit stock and price conflicts permit correction. |
| Edits, packing, dispatch and cancellation | The edit save and restore paths lock the order before touching inventory. The item API limits mutations to quantity, size group and packing progress, with stock adjustments in the same transaction. Explicit cancellation releases the active reservation, including the original reservation for an editing order. Deletion of a dispatched order does not restore shipped stock. Accounting and provider flows retain their existing safeguards. |
| Draft and edit cleanup | Eligibility is checked under the order lock, including independent submission audit evidence. Expiry releases only still-held reservations and logs an ordinary server draft deletion after commit. Agent drafts still expire at 30 minutes. Administrator drafts keep their configurable timeout, defaulting to 30 minutes. The 15-minute timeout concerns editing orders. Retained local drafts have their existing policy. Ordinary expired server drafts are still permanently deleted. Deletion log retention depends on the operations log sink. |

## Acceptance still required

The signed Samsung fixture was observed at `0.2.113+173`. Profile candidate `0.2.113+174` built successfully with the existing fixture package and signer. APK SHA-256 `726e5d38488d4f0be8625eaff7a75a0b9e3f91307cb82c83462e93d3a2f03b40`. The Samsung keeps build 173 while the backend is pending migration `orders.0028_order_submission_integrity`. The candidate's atomic delivery and merge requests require that backend. Operator authorization is required before creating or submitting an actual test order. Installed restart, lost-response recovery, delayed cross-device changes, workspace switching while submitting, and end-to-end placement latency remain open. A representative mixed-workload throughput benchmark remains open.

The historical scratch replay establishes a possible explanation for the earlier incident. Finding specific prior orders needs authorized historical backups or audit evidence. No records were restored or reconstructed.

## Regression results

- The historical PostgreSQL fixture reproduced two successful HTTP responses, a reverted lifecycle state and draft deletion. The separate historical edit-cleanup replay reproduced loss of a committed line.
- On the candidate, all 147 order and cleanup tests passed with real PostgreSQL migrations. The guarded two-session scenarios cover stale autosave after placement, duplicate operation keys, two agents competing for the same quantity, customer reassignment before authorization, and progress on an unrelated product while another product is locked. The order suite also verifies stock rollback, guarded edits, existing packing and dispatch behavior, and atomic duplicate merging.
- All 11 concurrency and cleanup checks passed on the final test source. The reassignment and independent-product tests confirmed the waiting connection through PostgreSQL's blocking-session information before letting the competing action proceed.
- All 10 focused web tests and TypeScript checks passed. All 12 focused Flutter order form and utility checks passed, including placement while a delivery autosave timer was still pending. The four additional Flutter creation smoke cases passed before the final merge change.

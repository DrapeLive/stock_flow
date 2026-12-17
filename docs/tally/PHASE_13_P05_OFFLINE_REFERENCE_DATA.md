# P05 offline reference data

P04 was verified at local commit `7f6ebdb8b2d6b088f3180e51ee83297e24080622` before starting P05. P01–P04 acceptance was carried forward.

| Existing reference dependency | Native offline source |
| --- | --- |
| Catalogue category and type labels, product attributes, variants, sizes, units sold as sets, and QR identities | Existing authorized catalogue and its size options. Offline order sizing reads the retained options. Product category management and category filters read the shared category projection. |
| Transport choices in order preparation and customer forms | Shared active transport projection, verified again at server-authoritative order placement or edit. |
| Customer names, groups, assignments, and saved delivery fields | Existing encrypted customer directory and active accounting ledger groups. |
| Administrator agent selectors | Shared administrator-only agent labels. Customer assignments keep their existing company scope. |
| Tally stock items, stock groups, units, voucher types and GST registrations | Existing verified master publications, scoped to the exact active company. GST state codes come from the existing reference list. |
| Suppliers | Existing administrator supplier and financial projections. There is no separate native supplier selector requiring another dataset. |

The app uses the existing durable feed and encrypted directory database. Shared selectors survive a financial workspace change. Accounting selectors require the active workspace and an applicable verified master publication. Signed snapshots resume from the last saved page. Row-level events update or remove existing references. An unavailable projection is distinct from a successfully published empty projection.

The original category, transport and agent options depended on live requests or on a screen having populated its cache before disconnect. Offline order preparation also bypassed the synchronized size options. The live Tally list endpoints did not populate a retained verified reference projection. Descriptive Tally catalogue rows retain their source identities and stay read-only. The application continues to require live authorization for accounting actions and checks current transport availability at order placement, edit and dispatch.

## Isolated acceptance

The `stockflow_p05_references` PostgreSQL clone uses the existing verified publication for Brand 11, workspace `dataset:15@15`, connection 8. Only the disposable reference fixtures were changed. One inactive transport is deliberately excluded. The Samsung reconciled row IDs and names against the authorized server projection for the following reference sets.

| Reference | Authorized | Retained |
| --- | ---: | ---: |
| Product categories | 122 | 122 |
| Active transports | 122 | 122 |
| Active agent labels | 2 | 2 |
| Ledger groups | 58 | 58 |
| Tally units | 8 | 8 |
| Tally stock items | 228 | 228 |
| Tally stock groups | 3 | 3 |
| Voucher types | 33 | 33 |
| GST registrations | 1 | 1 |

The agent retained and read shared references and its assigned stock and customer reference. The server denied the agent the administrator agent directory and the new administrator-only master lists. The device retained shared rows across an isolated workspace scope change, hid the old company’s master references and restored them only under their original workspace. PostgreSQL rejected an outdated commercial workspace revision for Tally masters while serving the shared references. Reentering the original authenticated agent scope restored access to its encrypted local draft.

PostgreSQL passed 23 focused tests covering shared reference changes, master publication and native deltas, descriptive catalogue safety, stale workspace rejection and commercial validation. Flutter passed 18 focused entitlement, fallback and order-flow tests. Focused Flutter analysis completed with zero errors or warnings.

## Samsung measurements

Both physical integration runs passed on the Samsung SM-S901E. The signed fixture was `com.xlapparals.stock_flow_admin.fixture.references` build `0.5.0+1`, APK SHA-256 `b3b079582a634c7e60084908cc529cd3b749a5deab157f7a037e133f4230286a`. Its signing certificate SHA-256 was `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`.

| Measurement | Result |
| --- | ---: |
| Agent snapshot segment through interruption, including test-store setup | 2.219 s, 16,034 JSON body bytes |
| Agent continuation, including assigned customer and catalogue bootstrap | 2.829 s, 797,987 JSON body bytes |
| Administrator reference import | 2.177 s, 190,062 JSON body bytes, 577 rows |
| Category and transport additions, renames and removals | 216 ms, 2,214 JSON body bytes, four upserted rows and two removals |
| Unchanged reconnect for both shared projections | 125 ms, 1,928 JSON body bytes of cursor and authorization responses, zero rows |
| Retained selector read | 6 ms |
| Offline category screen and order review render in the widget harness | 2,171 ms and 834 ms |
| Retained storage after both roles were exercised | 3,600,384 bytes for the encrypted directory and 69,632 bytes for the catalogue |

The first transport page saved 100 records before the injected interruption. The process stopped and restarted with the isolated API route disconnected. The retained category list was readable at startup. On reconnect, the first transport request used the saved continuation and returned the remaining 22 records. The complete local transport projection became readable after catch-up. The reported storage includes existing customer and catalogue projections and the encrypted draft. Body measurements exclude HTTP headers.

The device checked that the isolated port was unreachable before opening the category list, order item sizing and cart. It prepared a local order with the retained customer, QR variant, size and transport. The same package later opened Imported Masters and Agent Assignment offline, including the 228 verified Tally stock items. Workspace isolation used the existing local scope handoff and the PostgreSQL stale-revision check.

Graphify was updated. Raw logs, row oracles and the signed APK are in `D:\dev-cache\stockflow-development-builds\p05-offline-references-20261217`.

**P05 result · PASS on the isolated PostgreSQL and signed Samsung fixtures.**

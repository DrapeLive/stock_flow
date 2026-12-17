# P03 offline outstanding bills pagination

**17 December 2026 · Isolated PostgreSQL · Samsung SM-S901E**

The native customer finance projection embedded all bills in each customer row. The server replaced bill sets larger than 200 with an empty array and a null count. The encrypted database already paged retained rows in groups of 15, but it had no way to obtain the omitted rows.

The existing authenticated finance endpoint now serves bounded bill manifests and details. Each manifest page covers up to 50 records, binds to the exact verified revision and contains fingerprints for the original bill details. The client requests missing fingerprints only. It retains source observations separately on the wire so a new publication or accounting date can update provenance and aging while reusing unchanged bill details. Older clients still receive the original response format.

The existing SQLCipher database saves each page and its next offset together beside the active projection. It validates the expected row count and publishes the complete bill set with its customer metadata. Interrupted deltas leave the previous complete set readable. If the server requires a same-scope projection reset, the previous rows stop serving immediately and their encrypted bill details may be reused only for matching fingerprints in the authorized replacement. The normal authorization, workspace and eight-hour entitlement checks remain in force. Older omitted sections backfill from the existing directory without resetting its cursor.

The offline list displays the captured aging date and keeps unavailable information and covered subtotals distinct from verified zero. Bills, amounts and aging come from the authorized publication. On-account values remain separate from named bills.

## Isolated verification

The new disposable PostgreSQL database is `stockflow_p03_outstanding`. It was cloned from the verified development publication, with Brand 11, workspace `dataset:15@15` and connection 8. The test adds staged financial publications directly to the clone. The independent database regression uses a separate temporary PostgreSQL server and the existing disposable database identity guard. No Tally provider connection participates in these tests.

The isolated Samsung application was `com.xlapparals.stock_flow_admin.fixture.outstanding` build `0.3.1+2`, APK SHA-256 `b5b0728537066782dcf3bdde24f1413a66fcf281759b8d7bcd01761ec6591bc9`. Its signer SHA-256 was `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. The first fixture launch stopped before a financial response because the disposable API had no reachable host port. The corrected loopback route was verified before the passing run.

| Verified observation | Initial snapshot 555 | Changed snapshot 556 |
| --- | ---: | ---: |
| Authorized and retained bill rows | 237 | 237 |
| Gross INR receivable | 52,102.75 | 51,901.50 |
| Gross INR credit | 700.50 | 700.50 |
| On-account INR debit | 350.00 | 350.00 |
| On-account INR credit | 125.00 | 125.00 |
| Captured aging date | 16 December 2026 | 17 December 2026 |

The phone compared every bill identity, original and pending amount, sign, reference, due date, advance flag, source and aging category with the PostgreSQL publication. All aging totals matched, including INR 106.25 with no verified due date. The phone opened the previously unopened bills screen with the fixture tunnel disconnected, then read all 16 retained UI pages through the same repository. The initial download resumed from offset 100 without fetching the two completed pages again. The partial refresh exposed only the entire prior verified bill set until the new publication was saved.

The changed publication reduced one bill by INR 100.00, settled one bill, removed one bill, added a bill and changed a due date. The phone matched the changed aging buckets for the new accounting date, including changes to unchanged bill bodies. A stale workspace request returned HTTP 409. A different workspace exposed no local bills. The former agent received 404 after reassignment and the newly assigned agent received 200. The former agent's device removed the retained projection on catch-up.

| Measurement | Initial and resumed | Changed and resumed | Unchanged reconnect |
| --- | ---: | ---: | ---: |
| End-to-end duration | 154.197 s | 3.034 s | 0.217 s |
| Finance projection response bytes | 6,778,980 | 60,370 | 1,242 |
| Finance projection responses | 537 | 10 | 1 |
| Target bill response bytes | 144,048 | 39,078 | 0 |
| Target bill responses | 10 | 8 | 0 |
| Target bill bodies downloaded | 237 | 4 | 0 |
| Target bill bodies reused from previous publication | 0 | 233 | 237 |

The shared SQLCipher file was 8,773,632 bytes after the initial finance projection. Three guarded PostgreSQL tests passed. Nine focused Flutter regressions passed and one Android-only case skipped on Windows. The signed Samsung integration passed. Focused Flutter analysis reported zero errors or warnings and 20 lint infos.

**P03 result · PASS on the isolated verified publication and the signed Samsung fixture.**

Raw logs and the signed fixture APK are stored locally in `D:\dev-cache\stockflow-development-builds\p03-outstanding-20261217`.

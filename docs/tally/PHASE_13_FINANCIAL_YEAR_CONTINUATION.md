# Phase 13 financial-year switching continuation

15 December 2026 · **Production NO-GO.**

The laptop resumed from local commit `395922f3b8a6c6a2944ee4c71afca413b74f6855`. That commit preserves the reviewed offline and realtime fixes based on `f074faae867aa8c139799e9b66b2a1d448a4bee8`. This continuation used the isolated fiscal fixture and a disposable PostgreSQL database. No Tally accounting mutation, invoice send or operational workspace switch was performed. [Offline and realtime laptop evidence](../OFFLINE_REALTIME_LAPTOP_VERIFICATION.md)

## Recovered installed checkpoint

Both company directories are under `D:\dev-cache\stockflow-development-builds\phase13-tally-testing\100005-restore-verification`.

| Role | Tally company | Folder | Books and financial year beginning |
| --- | --- | --- | --- |
| Predecessor | StockFlow FY Test | `100000` | 1 April 2025 |
| Successor | StockFlow FY Test - (from 1-Apr-26) | `100001` | 1 April 2026 |

Both use GUID `38b52ad9-04ab-4c87-9bc4-37ef87eb22c2` and INR. The predecessor's `Company.1800`, `CmpSave.1800`, `Manager.1800`, `TranMgr.1800` and `VchStatus.1800` still match the separate pre-split restore byte for byte. The native backup SHA-256 is `7a9a50a0ad8083746fa31a300985c7c72769c507a1dc09256034486b249c899f`. Windows verified that the Tally process listening on port 9000 held the successor directory open and neither the predecessor nor the isolated product copy. The recorded last provider hold preceded the Tally restart. The existing exact-company health check recovered it before further reads. The runtime file version was `1.1.7.1`. [Pre-split baseline and successor readback](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md#installed-1-april-split-and-successor-readback)

The successful first-finance capture used the existing Windows extraction path and its bounded terminal census for 1–2 April 2026. It observed 29 ledger groups, 16 ledger identities, 24 voucher types, both posted vouchers and 16 reconciled opening and closing balances. The independent Trial Balance returned 10 rows. The successful capture issued 83 XML requests, received 347,871 bytes and took 6.77 seconds from its first to last logged reply. Requests accounted for 902 ms in total, with a maximum of 52 ms. The earlier held untyped/typed collection probes were not repeated. The read harness used the recovered fixture identity without an existing financial checkpoint. The disposable StockFlow database still has no FY connection, publication or checkpoint for either company.

- Census SHA-256 `8bb5f068309ad19a3cc31d65bda780cdb42d3378f836b1f051e36cdd2f122261`.
- Financial reference SHA-256 `fad2a1b3b54d343c856c6f06028d369d8828bbb03df92ab1f3e42b31cc08d0ab`.
- Private evidence under the same `phase13-tally-testing` root in `fiscal-successor-laptop-continuation` and `fiscal-successor-finance-candidate`.
- Previously staged `connector-fy-pinned\StockFlowTallyAgent.Desktop.exe` version `1.0.21.0`, SHA-256 `c1f2e5f591f8966c97a2134c4d6a32e241f871b8be2a6a674f63eecf53095ee2`. The staged connector targets a different isolated HTTPS endpoint from the running laptop acceptance API.

## Close-to-open reconciliation and remaining differences

Eight non-nominal predecessor closings match the successor openings. Sales and Purchases reset at the split and their ₹2,300 net credit carries into Profit & Loss. The reconciled bank opening is ₹2,950 debit. The non-bill-wise customer opens at ₹700 debit and closes at ₹950 after the 2 April sale. The ₹350 on-account credit carries as a ledger opening. Its successor outstanding classification remains unavailable.

| Opening bill | 1 April 2026 | 2 April 2026 |
| --- | ---: | ---: |
| `SF-FY-UNPAID` | ₹1,200 receivable | ₹1,100 receivable after Receipt #1 |
| `SF-FY-PARTIAL` | ₹1,200 receivable | ₹1,200 receivable |
| `SF-FY-ADV` | ₹500 advance credit | ₹500 advance credit |
| `SF-FY-PAYABLE` | ₹1,400 payable | ₹1,400 payable |
| `SF-FY-PAYABLE-PARTIAL` | ₹1,500 payable | ₹1,500 payable |

The two zero-balance controls have explicit zero openings and no named opening allocations. The gross-offset control has a ₹1,000 receivable and a separate ₹1,000 advance on the predecessor, and both are missing from the successor's opening allocations and contemporaneous Bills reports. Preserve that discrepancy. A zero net balance and empty named-bill output are insufficient evidence of zero gross outstanding.

The backend now requires complete predecessor closing evidence for both gross signs and on-account amounts before it carries forward an inferred inactive or settled zero across a reviewed split. The check binds the proof to the exact predecessor connection, source epoch, workspace revision and day before the split. Missing, named-only and nonzero evidence leave the derived zero unavailable. The guard also applies when the connector resumes from older zero proofs and when an application opens a previously stored result. Direct verified successor evidence uses the existing publication path. [Outstanding synchronization guard](../../backend/apps/tally/ledger_outstandings.py)

## Regression results

- Disposable PostgreSQL 18 passed all 13 focused financial lifecycle, onboarding and publication cases in 120.891 seconds. The reviewer connection used its own role and the database authority guards remained active. The same-GUID test now uses the reviewed Optional contract with an admitted provider window and verifies that it has no invoice to claim.
- Flutter passed 20 workspace and financial-document cases. Vitest passed 24 workspace, catalogue and synchronization cases across four files. These are automated client checks.
- No schema or deployment-default changes are required for this patch.

## Switching audit and acceptance status

| Area | Evidence and remaining work |
| --- | --- |
| Enrollment and preparation | The existing reviewed-source flow distinguishes the directory, dates and source epoch even when GUIDs match. The disposable API at `127.0.0.1:19081` has no fiscal predecessor or successor enrollment, no lineage review and no installed split qualification configured. Prepare the predecessor there under the existing signed onboarding and record the exact provider qualification and reviewed lineage before enrolling the successor. |
| Publication and scheduled incremental sync | The bounded installed successor capture reconciled its opening and closing balances. PostgreSQL tests exercise initial publication without a prior checkpoint, paged publication and replay, and signed delta publication. Exact successor publication and the first scheduled cycle under its new active workspace revision remain open on the installed connector. |
| Pause, drain, activation and return | PostgreSQL fixtures exercise positive drain, one active dataset, reversible A → B → A and rejection of stale connector requests. The same-GUID suite checks the separate successor dataset and epoch. Repeat on the connected Windows connector and real split fixtures. Keep the predecessor active until the successor is prepared. Confirm the preview after positive outgoing drain and let the existing flow recheck pending accounting outcomes. Use the same guards on return. |
| Shared and isolated data | Disposable backend fixtures exercise shared catalogue, physical stock and agent access, and dataset-scoped customers, orders, invoices and financial reports. Record these controls in each installed phase, including administrator continuity. |
| Android, web and PWA | Focused automated client regressions exercise archive navigation, switch controls, stale workspaces and scope changes. Run the installed handoff and return on Android, authenticated browser and installed PWA. Verify offline drafts, finance caches, delayed responses, revoked or stale sessions and separate synchronization cursors in both firms. |
| History and invoices | The existing archive views can read authorized historical records without activating that company. Verify invoice and voucher access during the installed handoff. Verify invoice readiness for the successor. Execution requires a separate authorized operator test. |
| Interruption and recovery | Exact-company provider hold recovery is verified on the successor. Run installed interruption before and after confirmation, verify the actual active revision and restore service through the existing switch and provider recovery flows. The pre-split backup and separate restore are retained. |

Offline operation, application-wide realtime and installed financial company switching all remain mandatory release gates. [Release gates](../OFFLINE_REALTIME_RELEASE_GATES.md) · [Client deployment and workspace scope](../realtime-sync-deployment.md)

## Installed acceptance setup · 15 December 2026

The reconciliation patch and prior evidence were reviewed and committed locally as `08705d72eb05a202f5bd4a3f37594b2527c0caa7` on `tally-integration`.

The disposable backend now has a dedicated fiscal tenant, Brand 11, using the existing `stockflow_desktop_acceptance` database. Its starting workspace is standalone dataset 13 at revision 1. The shared control is item 1011, assigned to agent 12, with stock of 37. The tenant was seeded before either fiscal company was enrolled. Existing disposable and product workspaces were kept outside this fixture.

The rebuilt connector uses the previous installer version `1.0.21.0` and a separate Windows profile pinned to `https://localhost:19445`. The existing local TLS certificate and a loopback-only proxy route it to the disposable acceptance API. The protected workspace endpoint returned HTTP 401 without credentials, and the TLS health request succeeded with certificate verification. The executable SHA-256 is `cf5b6dcf911e0dc5bbe1638f267364e577817a2c01b541638f5b06f0c4355002`. Its managed assembly SHA-256 is `e84b76ed2e41ed02df42638c79b96a9c7aec8b61b946b5636a808d998912a2e4`. The certificate SHA-256 is `b33d3e394f4430c7630db20ecbf53c37d5dc0f1e5cd7fa514eb407c21f4c4c20`. The build, probe logs and client artifacts are under `D:\dev-cache\stockflow-development-builds\phase13-fiscal-installed-20261215`.

The operator could open the predecessor's Day Book. Windows still showed both numbered runtimes, `100000` and `100001`, open in the listening Tally process. The runtime check stopped the onboarding path before any provider request. A separate read-only check verified each exact numbered directory before its named company read, then verified the reported number, Books From, financial-year start, shared GUID and INR. It completed in four XML requests. The first-master workflow requires a single company and rejects two companies with the same GUID. Continue once Windows shows only the predecessor under the verified data root.

The named identity captures, verified pre-split backup, reconciliation and carried bills are indexed by `fiscal-lineage-review-candidate.json`, SHA-256 `7919791c4716a371abc47a4b48958dc627fa258fe9c30213dc6aad814426b638`. It records the outstanding discrepancy and preserves the ₹350 classification as unverified. The installed provider qualification and independent source review remain pending. The fiscal tenant has zero Tally enrollments and zero financial checkpoints. The active workspace is still `dataset:13@1`. No Tally accounting change, invoice send, or live workspace switch occurred.

The optimized web build `74VjK6MIqMU7LBDhrHJzM` runs at `http://127.0.0.1:13037`. The sign-in page, PWA manifest and service worker returned HTTP 200. The admin Tally route redirected to sign-in and the unauthenticated API returned HTTP 401. The authenticated browser and installed PWA handoff still need testing.

The connected Samsung SM-S901E now has the separate XL Apparals Test package `com.xlapparals.stock_flow_admin.fixture` version `0.2.75+86`. APK SHA-256 `3e94659467db7a66a5fe986ae52aa3fdc752d9e41c5017851b9386b2ec1e8da5`. Signing certificate SHA-256 `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. The existing Catalogue, Finance and Capacity test packages stayed installed. The build retry regenerated the release plugin registration and disabled Kotlin incremental compilation in the out-of-tree build to handle cross-drive paths. Fixture sign-in and Android workspace switching remain open.

## Predecessor enrollment · 16 December 2026

Windows verified that the Tally XML listener held only the exact predecessor directory `100000`. Tally confirmed the company name, shared GUID, 1 April 2025 Books From and financial-year start, and INR. The predecessor's five recorded runtime files still match the separate pre-split restore.

The Windows connector built from `08705d72` signed in through the pinned HTTPS endpoint and redeemed its setup code. StockFlow recorded enrollment for Brand 11, connection 7, dataset 14, and accepted the read-only authorization request. The numbered data folder was verified through the connector's Setup verification method and saved in its separate profile. The connector then reached the installed initial master detail checks.

The first master import stopped on `Kerala Registration`. A separate scoped read of the predecessor returned an explicit GST-purpose unit with a Regular, active registration detail dated 1 April 2026. Both the `TAXREGISTRATION` attribute and the `GSTREGNUMBER` field were blank. This differs from the other tax unit, which had no explicit GST purpose or registration detail. The installed import cannot verify the active registration from the available evidence. The raw export SHA-256 is `4bc9bb220718515b503ee89079f9216d71bc530a77ffcdda9893a73d13f61a78`. The fiscal connector was closed normally to stop retrying the same check. Its enrollment and verified folder remain saved.

Dataset 14 remains `PREPARING` with zero published master and financial checkpoints. Standalone dataset 13 at revision 1 is still active. Shared stock is 37 and the agent assignment is intact. The next control is a read-only check of the GSTIN in the exact predecessor's Tally registration screen or a separate authoritative export. The successor review, financial publication and installed switch remain open. No accounting mutation, invoice send or switch occurred.

The operator confirmed that the predecessor's GSTIN is blank in Tally. The available alternative for installed company-switch testing is the separate `XL APPARAL - 26-27` restore at `D:\dev-cache\stockflow-development-builds\phase13-tally-testing\100005-restore-verification\100005`. Its original restore reconciled 2,107 voucher identities. The underlying company previously passed the seven-component master import and GST verification. Verify GST and the exact restored runtime before enrolling it. This company can support installed switching and data-isolation checks with a second independently enrolled company. Annual carry-forward acceptance still requires a valid predecessor and verified next-year successor. [Installed restore controls](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md#14-december-2026--installed-retirement-controls-and-financial-year-preparation)

## Alternative installed company · 16 December 2026

The operator opened only the designated restore. Windows verified its exact directory before any provider read and checked that the original copy, rewind copy and both fiscal fixtures were closed. Tally confirmed GUID `0cb08f8c-463a-4ebd-9672-1cec700ff63c`, 1 April 2026 Books From and financial-year start, and INR. The live preflight verified 58 ledger groups, 2,122 ledgers, 3 stock groups, 228 stock items, 8 units, 33 voucher types and 1 qualifying GST registration.

The signed connector workflow enrolled the restore as Brand 11, connection 8, dataset 15 and verified the numbered folder. The earlier fiscal enrollment remains in dataset 14 with its own saved profile. The pinned Windows connector published all seven master components in run 482 with 11 accepted pages. Installed master verification took 5.846 seconds. The existing first-company flow activated the restore in the disposable tenant at `dataset:15@3`, with source epoch `51ff197f-6a51-55ad-ae58-48fad413bc7f`. The previous standalone dataset is archived. The active company contains 2,122 ledgers and 1,423 linked customers. Shared stock is still 37 and the agent's item assignment is present.

The disposable API stopped responding after local extraction and before the first publication. One authentication request timed out after 20 seconds and the proxy recorded a 504 on a connector workspace poll. The API was restarted after confirming that no database transaction remained active. The enrolled installation closed its original window and positively acknowledged a maintenance drain. After resume, the administrator queued read-only request 156. The retry matched the same 2,108-voucher census and reused the saved detail for all 206 voucher days and 22 balance pages. It did not reread any bounded or named voucher details. Existing master run 483 and refresh run 484 remained complete.

Financial run 485 committed at 00:41:39 IST with checkpoint 6 for 1 April–16 December 2026. It retained 2,108 vouchers, comprising 2,101 Regular, 6 Cancelled and 1 Optional, with 7,386 postings and 2,122 reconciled opening and closing rows. The outstanding pass reported 691 verified inactive zeroes. The point-in-time database check found 259 ledgers and 1,011 bill rows in scoped reports. Several individual Ledger Outstandings reports returned invalid XML and remain unverified. The client's stale standalone cursor requested a resync and returned no changes. The authenticated current customer list returned 1,423. Evidence files are under the existing fiscal acceptance directory, including `restored-100005-published-finance.log` and `restored-100005-client-check.log`.

This completes the alternate company's installed first import. A second independently enrolled company is still required for installed A → B → A, and annual carry-forward still needs a genuine reviewed successor. Neither Tally accounting data nor the original product company's enrollment was changed.

## Installed switch readiness · 16 December 2026

The continuation started at `07f7bf5d11174a32d544da90e18c8b0d2c984160` on `tally-integration`. The isolated fiscal tenant (Brand 11) still has XL APPARAL - 26-27, connection 8, active at `dataset:15@3`. A repeatable-read audit confirmed run 485 and checkpoint 6, with 2,108 vouchers, 7,386 postings, 2,122 reconciled ledger balances and 1,423 linked customers. The shared stock control has 37 units and the agent assignment and administrator and agent accounts are present. The audit found zero orders, invoice jobs, ledger jobs and open synchronization requests.

The administrator requested a retirement pause through the existing fleet endpoint. The installed Windows connector acknowledged the drain and closed normally. The server reported `DRAINED` with pause `fb11e4c4-4d36-4ace-8c0d-42562bb15a56`, one positive acknowledgement and zero open provider windows. The fleet remains paused while Tally is open on the independent test restore. Resume Company A's connector only after verifying the exact restored 100005 directory again.

### Candidate company and GST checks

The fiscal predecessor's TaxUnit export and operator check confirmed an active Regular Kerala GST registration without a GSTIN. The same export has a separate `Default Tax Unit` placeholder with no GST type or registration details. The connector permits a company with no qualifying registrations. It rejects a declared active Regular registration with missing registration evidence. Both conditions were visible in the installed provider data.

| Independent candidate | Installed identity and result | TaxUnit export SHA-256 |
| --- | --- | --- |
| StockFlow Native Incremental 13B2 | `861ff1f1-a186-464d-8b3f-a5ebe78ee410`, `%LOCALAPPDATA%\StockFlow\phase13b2\synthetic\restore-rehearsal\verify-target\100000`. Windows verified the numbered restore before XML. Five XML responses confirmed INR books beginning 1 April 2026 and an active Regular Kerala GST registration with both number fields blank. | `fde8d66ce601e21e27a3f1445ea8b284a0ab027373573e0f255d9bbf8c9342c4` |
| StockFlow Synthetic Finance 13B1 | `29e1a613-6ce0-4095-9927-66644e2e61b3`, `%LOCALAPPDATA%\StockFlow\phase13b2\synthetic\restore-target\100000`. Windows verified the separate numbered restore. Tally returned five successful XML responses in the read-only preflight. The active Regular GST unit had a blank GSTIN and state. | `daf27578d5d6b0b43c12898dac36d1c750f2a446a292265e06c1281d1694fff8` |

Both preflights stopped at GST validation and neither candidate was enrolled. An eligible destination needs an independent, verified directory and GUID with complete registration evidence or a genuinely unregistered company. An existing company with valid configuration is suitable. A fresh disposable company with GST disabled can be considered after operator authorization and exact-path verification.

### Installed administrator controls

The authenticated switch preview for fiscal dataset 14 returned HTTP 200 and reported `FINANCIAL_YEAR_APPROVAL_REQUIRED` and `OPTIONAL_VOUCHER_REVIEW`. It issued no switch confirmation. The Optional finding matches the outgoing company's imported, non-cancelled Tally voucher `FY2627INT283`, dated 26 October 2026, AlterID `81638`. It is a separate blocker from the lack of an eligible destination and requires an authorized accounting decision for that exact isolated voucher. No invoice send, voucher state change, company switch or production operation occurred.

Authenticated Chrome 159 using web build `74VjK6MIqMU7LBDhrHJzM` displayed Company A and the drained, blocked preview. Reloading before confirmation kept Company A active. The service worker was registered. The connected Samsung SM-S901E signed in as the fixture administrator on `com.xlapparals.stock_flow_admin.fixture` `0.2.75+86`, showed Company A active and Sync paused, and displayed the same blocked preview without a confirmation control. No application reinstall or data clearing was used.

The authenticated customer endpoint returned 1,423 customers. A synchronization request using the archived standalone cursor `dataset:13@1` returned the current scope `dataset:15@3`, requested a resync and returned zero changes. The snapshot endpoint tagged its result with the active scope even when the old scope was requested. These checks used the existing standalone-to-A change.

Private evidence in `D:\dev-cache\stockflow-development-builds\phase13-fiscal-installed-20261215` includes `roundtrip-after.log`, `roundtrip-blocked-preview.log`, the two candidate preflight directories, `roundtrip-blocked-web.png` and `roundtrip-android-blocked-controls.png`. The screenshot hashes are `634eff488717529c2aac8d0c7553507fcc718a32a4ca201e3a1903ca80f1d300` and `8fe2e42650937758b69c742e9d249c3efc0dd6d24d628de4f92bc8a93ad448ae`, respectively.

Installed A → B → A remains open. The first publication and scheduled cycle under a new active revision, historical Tally access after archiving, post-confirmation recovery, and Android, browser and installed PWA cache, stale-response and offline-draft checks across the handoff still require the permitted switch. Annual carry-forward is a separate gate. The missing ₹1,000 receivable and ₹1,000 advance and the unverified ₹350 credit classification remain unresolved. Production remains **NO-GO**.

## Optional voucher readback and independent fixture preparation · 16 December 2026

Windows matched the live port 9000 process to the numbered restore `D:\dev-cache\stockflow-development-builds\phase13-tally-testing\100005-restore-verification\100005` before any XML request. The provider listed only XL APPARAL - 26-27 with the enrolled GUID, confirmed INR and 1 April 2026 books, then returned the exact voucher object. Windows verified the same runtime after the read. Four read-only XML requests succeeded. The provider logged a 26 ms voucher-object request.

| Field | Result |
| --- | --- |
| Identity | `FY2627INT283`, 26 October 2026, MasterID `34326`, AlterID `81638` |
| Source type and state | `INTERSTAE SALE`, Item Invoice, Optional, uncancelled |
| Party and amount | DX Mens Kids Hub Poovar, ₹12,500.00. One line for Chilly Boys Juniour Shirt, 50 Nos at ₹250.00. The party and sales allocation agree on ₹12,500.00. No separate tax ledger, bill allocation or reference was present in the object. |
| Origin | Tally supplies entry and alteration user fields and reports the last alteration on 15 November 2026. The creation source field is blank. The isolated database received this voucher through financial import in run 485. The audit found zero dispatch invoices in dataset 15 and no matching StockFlow invoice, outbound job or outbound action across Brand 11. |
| Accounting impact | Financial checkpoint 6 classifies it as `NON_ACCOUNTING`, with zero posted entries. Sales and customer amounts in the Optional document are proposed allocations. Physical Tally stock impact was not independently measured. |

The current switch guard requires resolution of the non-cancelled Optional voucher. Leaving it as Optional preserves the voucher and keeps the switch blocked. If the accounting operator confirms it is an unused draft, cancellation of the exact isolated voucher can retain its history and requires separate authorization and a subsequent readback and sync. If it represents a real sale, an authorized operator would need to confirm tax and stock treatment before posting it. The source object shows no separate tax entry. No Tally write, company switch or accounting decision occurred during this readback. The restore remains active in StockFlow at `dataset:15@3`, with the installed fleet drained and paused.

The empty isolated data parent for **StockFlow Company Switch Test** is prepared at `D:\dev-cache\stockflow-development-builds\phase13-tally-testing\independent-company-switch`. The requested creation settings are INR, Books Beginning and Financial Year Beginning on 1 April 2026, and GST disabled. The company name and its Tally-assigned directory, separate GUID, exact runtime, dates and GST unit evidence must all pass the existing checks before signed enrollment. No company files were created. Company creation and any accounting test data require separate operator authorization. The first signed preparation, complete A → B → A round trip and installed client handoff remain pending.

The original annual split evidence remains in place. The native pre-split backup and the lineage review candidate still match the previously recorded SHA-256 digests. An authorized fiscal fixture correction or a new genuine native split must qualify independently, preserving the missing ₹1,000 receivable, missing ₹1,000 advance and unresolved ₹350 credit classification in the existing record.

The private evidence is in the acceptance directory under `optional-fy2627int283` and `optional-fy2627int283-db.log`. Voucher object SHA-256 `d3b267698d7656ff0a1d88c3ea8e0c41c26c491bd59403d2e0f6b5417db5807c`. Production remains **NO-GO**.

## Installed cancellation synchronization · 16 December 2026

The operator cancelled `FY2627INT283` in the isolated 100005 restore. Before reading, Windows verified the exact `100005-restore-verification\100005` runtime and Tally listed only the enrolled company. The exact object read returned MasterID `34326`, the original GUID, voucher number and 26 October 2026 date, and updated AlterID `81658`. Tally returned both its cancelled flag and the original Optional flag. The cancelled source object had no party, item or accounting allocations. The readback SHA-256 is `ce4989ca3cb8d776279d1fb6dc3f1d513b6f6bc47816b0d8a484a2b192a9e9a1`.

The approved isolated connector resumed using the existing retirement-pause workflow. Request 158 completed in 8.54 seconds from request to completion. Delta publication 492 contained one changed voucher and zero postings. Checkpoint 6 retained its original baseline 485 and 2,108 total records. The same StockFlow voucher row, 12865, advanced to `CANCELLED` at AlterID `81658`. The original `OPTIONAL` version at AlterID `81638` remains in the baseline. Both versions report `NON_ACCOUNTING`. Shared stock remains 37 units. The agent assignment is present and no outbound jobs were created.

The administrator requested a new retirement pause. Pause `3ccf8151-9b68-4b28-8987-ee1a6f79e737` reached `DRAINED`, and the isolated connector exited normally. The signed switch preview for the existing fiscal dataset 14 returned no `OPTIONAL_VOUCHER_REVIEW` finding. The authenticated browser and the physical Samsung fixture showed the same result. `FINANCIAL_YEAR_APPROVAL_REQUIRED` remains for that fiscal candidate. Company A remains active at `dataset:15@3`.

Evidence is in the acceptance directory under `cancelled-fy2627int283`, `cancellation-sync-audit.log`, `cancellation-switch-preview.log`, `cancellation-android-preview.png` and `cancellation-browser-preview.png`. The installed PWA check remains open. The available DevTools session did not expose PWA installation and automated launch of a separate non-headless Chrome test profile was blocked.

The operator authorized creation of the independent GST-disabled Company Switch Test. The first native creation attempt opened `authorized StockFlow Company Switch Test` under `100005-restore-verification\100003`. The exact prepared directory `independent-company-switch` was empty. Runtime verification found only directory `100003` open within the restore parent. Tally returned the mismatched company name, so preparation stopped before enrollment. The operator was asked to use `StockFlow Company Switch Test` and the prepared data path in the native creation screen. The extra isolated company was left intact.

### Independent Company B prepared

The operator created `StockFlow Company Switch Test`. Tally used `D:\dev-cache\stockflow-development-builds\phase13-tally-testing\100005-restore-verification\100004`. The prepared data parent remained empty. The test used the operator-created numbered folder in the same isolated environment. Windows verified only that runtime before XML. Tally confirmed the exact name, independent GUID `a830dc8c-2093-4447-b040-a491d36f3d3f`, 1 April 2026 financial year and Books Beginning dates, INR, and zero qualifying GST registrations. The original 100005 source and fiscal pair were closed in Tally during the Company B reads.

The existing signed connector workflow enrolled Brand 11, connection 9 and dataset 16, with source epoch `f7256c79-6c13-56ab-86f0-164c8638cd79`. Installed master verification took 978 ms. Request 159 completed in run 495 with all seven batches accepted. They covered 28 groups, two ledgers, 24 voucher types and zero stock groups, stock items, units and GST registrations. The new company remains in `PREPARING`, with zero open provider windows and no financial checkpoint.

The existing administrator switch preview from `dataset:15@3` to dataset 16 returned zero blockers, zero pending sync requests and a confirmation. The authenticated browser showed the confirmation and kept Company A active after the page was reloaded without submitting it. The physical Samsung showed Company B as ready to activate with the verified master counts. Company A still has 1,423 active customers and its outgoing fleet is positively drained. The approval for Company B is scoped to revision 5. Returning to archived Company A requires a separate activation decision for revision 7 from an independent reviewer. The active fixture accounts in Brand 11 are an administrator and an agent. Neither has reviewer privileges. The forward switch is held so an authorized return is available before archiving A. An independent fixture reviewer was requested.

The Company B preflight, enrollment, seven-component preparation and blocker-free preview are recorded in the acceptance directory under `independent-100004-*` and `independent-a-to-b-preview.log`. The installed PWA baseline remains pending. Automatic approval review also blocked opening Android Chrome on the isolated fixture URL through ADB. No accounting transaction was created, no invoice was sent, and production remains **NO-GO**.

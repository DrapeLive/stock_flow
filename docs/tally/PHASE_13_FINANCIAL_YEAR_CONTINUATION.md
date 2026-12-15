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

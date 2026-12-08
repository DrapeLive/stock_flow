# Phase 13B.1A — Automatic discovery and simplified setup

2 December 2026 · **Qualification build** · **Production NO-GO**

The Windows connector now has two setup steps. The user pairs the device with StockFlow and explicitly confirms the approved Tally company. Transport settings and advanced enrollment remain available in Advanced settings. The qualification build pins its backend to `http://127.0.0.1:8014`. A deployment build can receive its approved HTTPS origin through `StockFlowBackendOrigin` at build time. The normal pairing flow requires that trusted configuration.

## Setup workflow

1. Open **Setup** in the Windows connector and copy its device ID.
2. In StockFlow admin, open **Tally → Connect Tally Device**. Enter that ID and generate a pairing code for the current approved managed workspace.
3. Paste the five-minute code into the connector and select **Pair device**.
4. Open the approved company in TallyPrime. The connector lists verified local company identities. Select the approved company and choose **Confirm company**.
5. Open **Dashboard** for the StockFlow and Tally status, server-verified synchronization evidence, manual **Sync Now** and **Sync History**.

The existing fleet registration and enrollment authority verify the tenant, workspace revision, registration, company GUID and installation. The single-use code is bound to the device ID, checked under the workspace lock and rate-limited. Five conflicting attempts exhaust a code. An administrator can revoke a pending code or an enrolled device that has never opened a provider window. A fleet pause invalidates pending pairing codes and retains its enrolled-device census. Started installations follow the existing drain and credential replacement procedure. The connector saves its own installation credential with the existing Windows DPAPI protection. It receives no shared connector key.

## Discovery and reconnection

The connector inspects running Tally processes and their Windows TCP listener ownership. It checks the previously verified loopback endpoint first when owned by Tally, then port 9000 and other local Tally-owned ports. XML identity requests are bounded, serialized per endpoint and contain company name and GUID fields. The scan reads no accounting masters or vouchers. Process images and known Tally installation paths supply installation and executable architecture information when available. ODBC Driver Manager registry entries filter User and System DSNs to compatible installed drivers. The XML qualification path requires no DSN. [Microsoft listener API](https://learn.microsoft.com/en-us/windows/win32/api/iphlpapi/nf-iphlpapi-getextendedtcptable) · [Microsoft ODBC architecture guidance](https://learn.microsoft.com/en-us/troubleshoot/sql/connect/odbc-tool-displays-32-bit-64-bit)

On this laptop, discovery found one x64 Tally process, a local installation and two loaded company identities through IPv4 XML on port 9000. It found no compatible registered ODBC driver or DSN. This identity export carries no verified reporting period, so the setup omits it.

A restart reloads the protected installation and checks its workspace and confirmed GUID. Rediscovery can recognize the same company on a different Tally-owned port. Publication still uses the backend-approved endpoint and source profile. The same-name diagnostic labels distinguish different GUIDs. A closed company directs the user to reopen the approved company. In releases where enumeration is unavailable, enter the local XML endpoint and exact company name in Advanced settings, choose **Verify entered XML company**, and confirm the verified selection. That option checks the local listener owner before querying identity.

## Qualification boundary

The actual `XL APPARAL - 26-27` qualification workspace is bound and paired. The connector discovered the isolated Tally company on port 9000, confirmed its identity and reused protected credentials across processes. A replayed code was rejected. Two actual customer-only baselines completed on the isolated backend on port 8014. Automatic acquisition remains disabled in qualification. A manually acknowledged pause continues to use the existing fleet drain. [Phase 13B.1 report](PHASE_13B1_ACTUAL_TALLY_READONLY_SYNCHRONIZATION_REPORT.md)

## Artifacts

- [Qualification connector executable](../../tally-agent/artifacts/desktop/phase13b1a-setup/StockFlowTallyAgent.Desktop.exe)
- [Setup screenshot](examples/phase13b1a-setup.png)
- [Dashboard screenshot](examples/phase13b1a-dashboard.png)

The screenshots were rendered from the Release build with a clean, unpaired profile. The qualification executable uses a separate profile and was left open.

## Verification

The release checks cover local default-port discovery, simulated custom ports and unavailable listeners, multiple installations and company identities, missing and incompatible ODBC drivers, pairing authority and replay, protected profile restart, backend disconnection, company closure and rediscovery of the same GUID. The test suites also cover the existing fleet and staging interfaces. Live custom-port and multi-installation checks and production HTTPS enrollment remain open. Financial and full-master publication remain separate release gates.

| Check | Result |
| --- | --- |
| Windows connector | 361 passed, 2 opt-in tests skipped |
| Isolated PostgreSQL fleet, registration, security, sync and Windows HTTP bridges | 54 passed, 2 skipped |
| Frontend Tally administration tests | 4 passed |
| Frontend TypeScript check | Passed |
| Qualification Django and schema checks | Passed, no migration required |
| Qualification HTTP smoke | Health returned 200 and pairing in the held workspace returned 403 |
| Windows Release | Built, launched and captured |
| Graphify and whitespace | Completed |


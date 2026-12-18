# S06 native protected storage migration

Baseline `65993584fb03e0889cf4c3b8e875f229ca741d05` includes the accepted native catalogue, order history and financial projections.

Native builds with the catalogue flag off previously used the ordinary Hive session box for bearer credentials. Order activity and other HTTP responses also used a generic Hive box, and the compatibility realtime mirror wrote protected customer and order rows alongside its cursor.

Session storage now uses the existing platform secure-storage plugin regardless of catalogue feature flags. The migration opens secure storage before importing a legacy session, writes the secure copy before exposing it, and compacts the old session box. A restart after the secure write prefers that copy. If secure storage cannot import a legacy credential, the app removes the old plaintext and requires sign-in. An existing secure session remains unreadable while its key is unavailable and can recover when access returns. Logout fences pending writes and leaves a durable signed-out marker if key deletion needs to be retried.

The former HTTP and realtime response mirrors are process-local. The migration discards prior raw response rows, which have no durable authorization proof, while preserving the workspace, change cursor and event metadata. Order activity reads the existing scoped API when connected and the authorized SQLCipher order history when retained. The older plaintext ledger file is removed on startup. Definitive logout or account replacement clears retained authority and cached records, including prior SQLCipher records if the new build has disabled their feature flags. Signed grants, encrypted drafts, document versions and financial projections keep their existing storage and renewal contracts. This does not change the accepted catalogue and image storage model.

The mobile API endpoint is selected at build time. Existing unbound session data migrates within its installed package and assumes the same endpoint across that upgrade. Isolated fixture packages use distinct application IDs. The old credential formats have no trustworthy original endpoint to compare. A rollout that intentionally changes the backend must require a new sign-in or a different isolated package. Newly saved sessions include the exact endpoint and the migration tests reject already-bound credentials from another endpoint.

## Offline entitlement boundary

The existing server grant takes the earliest of eight hours, the access JWT expiry, the session expiry and any stricter projection deadline. Flutter also validates the access expiry and the native boot/elapsed-time anchor. A fresh rotating credential normally lasts ten minutes. Consequently a rotating native session can receive much less than eight hours of offline access, even when the session itself can be refreshed online. S06 leaves this approved cap unchanged and does not treat expiry as revocation. Extending rotating native offline access would require an explicit decision about whether the server may issue an independent offline grant beyond the access JWT expiry and a focused requalification of revocation and renewal behavior.

## Verification

The Flutter tests exercise migration on real temporary Hive files with a mocked platform keychain. They cover interrupted secure migration, failed key access, cleanup after a failed deletion, a late secure write racing logout, origin binding, rejection of a delayed cache response after a scope change and rejection of a retired account's delayed profile. The checks inspect migrated Hive bytes and verify signed-out restart and preservation of the realtime cursor.

The six-file focused suite with realtime enabled passed 93 tests in 38 seconds. One financial widget case requiring the ledger mirror flag was skipped in that run.

The physical Samsung SM-S901E ran Android 16 and the isolated fixture `com.xlapparals.stock_flow_admin.fixture.securestorage` version `0.6.1+1`. The installed APK SHA-256 was `7BB8A82AA21F79BDCCA796A33A79A42FBA2E31E7F25EBE5600A131D32F48F908`. Its debug signer SHA-256 was `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. The driver force-stopped the fixture between phases. The phases used production storage paths with synthetic credentials and records inside the fixture's own package.

| Device phase | Duration | Verified result |
| --- | ---: | --- |
| Construct legacy state | 883 ms | Wrote legacy Hive credentials and raw responses, an encrypted draft and its operation identity, and a workspace cursor. |
| Migrate | 759 ms | Android secure storage retained the session with local catalogue disabled. Plaintext credentials and response bodies were absent from the migrated Hive files. The work cursor and exact draft operation identity remained available, and the wrong owner and workspace were rejected. |
| Restart and sign out | 960 ms | A cold process restored the secure session and draft, then sign-out cleared protected data. |
| Restart after sign-out | 720 ms | The fixture stayed signed out and the draft and cursor were cleared. |

The debug APK build took 279.2 seconds. The latest host regression checks also cover the final immediate compatibility-read logout fence added after that APK build. This exercise used one isolated APK to construct and migrate legacy data. A signed upgrade from a distinct older APK remains part of installed release acceptance. The standard and earlier acceptance packages stayed installed. Raw artifact, package and phase logs are in `D:\dev-cache\stockflow-development-builds\controlled-batch3-20261218\s06-evidence`.

The integrated branch passed 17 focused Flutter tests with realtime enabled. These covered migration and logout while retaining the existing order, packing and Sales Rule preparation paths. The retained-finance widget case skipped in the earlier flag-disabled run passed separately with `REALTIME_SYNC`, `LOCAL_CATALOGUE`, `LOCAL_DIRECTORY` and `LOCAL_FINANCIAL` enabled. It verified that retained finance opens without a live workspace and is cleared on resynchronization.

**S06 PASS for the isolated native storage migration.** Release-signing and full installed application gates are tracked separately.

# Tally storage and recovery gates

Production remains **NO-GO**. The installed test connector stays on signed version 1.0.65 in verified Local-only mode. Future builds restrict Trusted Network Apply and Restore to the installed test release for `backendtest.xlapparals.in`. A non-test connector reports carried-over Trusted settings as unsafe and can apply Local only to close them. The source changes were not installed on the workstation.

## Portable backup and restoration

`backend/scripts/Protect-RecoveryBackup.ps1` protects an existing consistent backup file with OpenSSL CMS authenticated encryption. It uses AES-256-GCM and RSA-OAEP with SHA-256. The existing DPAPI utility remains a separate workstation recovery path. [OpenSSL CMS commands](https://docs.openssl.org/3.5/man1/openssl-cms/)

1. The recovery custodian provisions an approved RSA recovery certificate and keeps the corresponding protected private key off the backup host. Give the backup host the public PEM certificate and the SHA-256 of that exact certificate file through an authenticated channel.
2. Create a consistent database dump or application-supported backup in protected staging outside the repository and Docker build context. Run the command with `-Protect -PlainFile ... -ArchiveFile ... -RecipientCertificate ... -CertificateSha256 ...`. Use an approved and maintained OpenSSL installation. Each source file is limited to 256 MiB. Plan a qualified backup tool for artifacts that exceed that limit.
3. Store the encrypted archive off-host and record the returned certificate, ciphertext and plaintext digests in an access-controlled backup catalogue. Bind that entry to the source, backup time and database/media snapshot. Keep the catalogue and key recovery material independently accessible to the recovery custodian.
4. On the recovery host use `-Restore` with the same file and certificate parameters plus the approved `-RecoveryKey`, `-ArchiveSha256` and `-PlainSha256`. Use a new destination on protected storage. Publish the restored file only after authentication and digest verification. Check for abandoned `.pending` files in protected staging after an interrupted restore. Restore PostgreSQL into an isolated target, verify its application-level invariants and confirm media consistency before any service cutover.
5. Rotate by provisioning a new recovery certificate and pin for new backups. Keep old recovery material available to the custodian until the last archive using it expires. Run a new independent restore rehearsal after rotation.

The Windows PowerShell 5.1 regression qualified portable file recovery with synthetic bytes, wrong-key rejection, certificate pinning, authenticated corruption rejection and refusal to overwrite outputs. It used disposable keys on one workstation. Independent-host recovery, actual database/media restoration, off-host storage and operator-managed key custody still require acceptance.

## Remaining work

| Gate | Status |
| --- | --- |
| Trusted Network | Deferred. Positive grant, expiry, revocation and rollback remain unverified. Existing workstation rules prevented the temporary grant. |
| Sync speed | Deferred. Matched installed initial import, larger changed-volume samples and percentile timings remain open. |
| Connector storage | Full SQLite, WAL and journal protection and migration preserving enrollment and receipts are unqualified. The installed SQLite file has a standard plaintext header. |
| Backend storage | Confirm active protection for the test PostgreSQL Docker backing disk and media mount. The last privileged evidence showed BitLocker protection Off on both volumes. Current readback was denied without administrator access. Obtain fresh status and verify protected recovery material before changing protectors. |
| Disaster recovery | Qualify approved key custody, rotation and independent recovery. Demonstrate an actual off-host database and media restore, including protected staging and recovery validation. |
| Installed reliability | Complete the initial-import and fault matrix, including lost publication acknowledgments and positive native deletion evidence. |

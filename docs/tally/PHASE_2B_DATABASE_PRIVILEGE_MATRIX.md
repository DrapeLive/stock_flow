# Phase 2B disposable PostgreSQL privilege matrix

This installation runs only in the explicitly opted-in disposable test database. The setup checks the loopback server, test database name and exact temporary cluster directory before provisioning roles. No migration or application startup installs these objects.

| Database identity | Login | Source tables | Approval and execution | Protected audit |
| --- | --- | --- | --- | --- |
| Bootstrap test owner | Yes | Owns the test database and installs the schema | Test fixture setup and fault injection | Test inspection and setup only |
| `phase2b_source` | No | Owns the captured tables and the static table-locking function | No reviewer or executor membership | No audit writes |
| `phase2b_core` | No | SELECT on captured tables. UPDATE of `dataset_id` on four root tables and four connection verification fields. UPDATE on the ID column of six parent tables supplies row-lock privilege. | Owns protected approval and transaction staging tables and fixed SQL entry points | SELECT and INSERT only |
| `phase2b_auditor` | No | No source grants | No approval or execution grants | Owns the append-only result table |
| `phase2b_reviewer_a`, `phase2b_reviewer_b` | Yes, independent | SELECT on disposable synthetic sources | Checkpoint and one independent vote each. No execution or direct approval DML. | No audit changes |
| `phase2b_executor` | Yes | No direct source DML or SELECT | Execute by approval and execution UUIDs. No vote or direct staging DML. | Result through the exact committed replay |
| `phase2b_app` | Yes | SELECT on the captured tables and fixture grants for ordinary stock update and direct dataset-write regression checks | Trigger helpers evaluate the caller's transaction. No access to voting, execution or protected tables. | No access |
| `phase2b_report` | Yes | SELECT on disposable sources | No execution or voting | No access |
| PUBLIC | — | No new source privileges, and CREATE in `public` is revoked | Private and API schemas granted explicitly. Function execution revoked after creation. | No access |

Fixed SQL entry points use explicit schema references and a search path with `pg_catalog` ahead of trusted `public` and `pg_temp` last. Private relations are schema-qualified. Authorization uses `session_user` for the authenticated login, because `current_user` changes inside a security-definer function. There are no memberships from ordinary identities into the privileged owners, reviewer roles or executor. The connector, staff and worker application entry points receive no executor credentials or routes.

The bootstrap owner can deliberately change source, role or audit ownership. Audit protection applies to the two reviewer roles, executor, ordinary app and reporting identities. A future production design would first have to separate ordinary application logins from object ownership, tightly scope reviewer reads, remove the disposable trust authentication and require independently managed access and deployment authorization.

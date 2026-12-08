# StockFlow–Tally company lifecycle design

Phase 3A establishes guards and read-only analysis. Phase 3B adds synthetic retirement and preparation. Phase 3C adds synthetic atomic activation and same-GUID restoration. Phase 3D verifies the full lifecycle and closes gaps in authorization, enrollment, and current accounting scope. The Phase 0 outbound Sales, Optional Sales and ledger creation holds apply throughout this design.

## Identity and ownership

| Identity | Purpose |
| --- | --- |
| Brand primary key | Tenant and owner of catalog, warehouse stock, users, agents and permanent assignments |
| CommercialDataset primary key | Stable commercial history for a standalone workspace or one Tally company |
| Verified Tally GUID | Identity of a Tally company within a Brand, reserved even while its dataset is archived |
| Technical connection primary key | Pairing and owner of sync history, mappings, accounting projections and connection audit records |
| Connector UUID and credential | Provenance of an installation and the authority of the specific token or Brand key |
| Workspace revision | Monotonic fence for commercial mutations, drafts, jobs, connector reports, realtime tickets and client caches |

Company labels can change. Credential rotation and connector reinstallation preserve dataset identity. The same Brand and verified GUID resolve the original dataset in any state. The same name with another GUID represents a different company. A legacy external identifier alone establishes neither verified identity nor ownership. [Dataset safety and provenance](PHASE_1E_CUTOVER_SAFETY_REPORT.md)

## Implemented in Phase 3A

- Ordinary registration and mapping use the Brand-locked provisioning service. The first legacy setup can create one technical row. Subsequent workflows require the same configured identity and an eligible connection. Archived or preparing data never qualifies for ordinary accounting. Inherited eligible duplicates yield no operational selection.
- The PostgreSQL managed invariant checks the active Tally dataset on connection eligibility changes, entry into ACTIVE and first entry into managed operation. A retired timestamp requires a disabled connection and cannot be cleared through ordinary DML. Phase 3A supplies no path that sets that timestamp in operation.
- Registered tokens are scoped to one connection. Brand API keys still require an eligible connection and the write path rechecks credential state under lock. The read-only observation challenge retains the original connector provenance.
- Admin removal permits only an unused, unbound, unretired connection with no related history. ORM and PostgreSQL controls protect retained technical history and existing dataset ownership.
- The internal readiness service reads a consistent, tenant-authorized snapshot and describes unfinished work. Its fingerprint signals changes in the snapshot. The destination resolver classifies consumed verified evidence against reserved datasets. Neither service writes records or grants authority to switch. [Phase 3A implementation and verification](PHASE_3A_CONNECTION_LIFECYCLE_READINESS_REPORT.md)

## Implemented in Phase 3B for synthetic rehearsal

1. An active Brand administrator authorizes an exact managed source using a short-lived signed grant. The grant binds the source IDs, revision, identity observation, reason and mocked drain reference. Initial legacy attribution remains on its separate Phase 2 path.
2. Recorded work must settle before the controller installs the Brand pause. The existing scoped report route remains available for valid attempts before the pause. Unknown or expired outcomes remain blockers. After the pause, ordinary claims and commercial mutations are fenced. The same grant can cancel an uncommitted pause without changing revision.
3. A single PostgreSQL transaction revalidates the source, sets its durable retirement marker, revokes its registered credential, archives its dataset, appends the audit and clears the pause. The ACTIVE-state trigger advances the revision once. The managed Brand is closed when no dataset is active. Permanent inventory and agents remain available.
4. An explicitly authorized closed-workspace proposal can prepare a standalone dataset or enroll a nonoperational technical connection for a Tally company. The limited token can use the existing identity challenge and metadata paths. Trusted evidence for a new or staged GUID enables a PREPARING binding. A previously archived GUID resolves its original dataset, and the new technical connection remains unbound until restoration is authorized.
5. An authorized historical review reads one retired job's bounded metadata and appends a review audit. Warehouse quantities, customer and order IDs, approved invoice hashes, mappings and original connector evidence remain retained. [Phase 3B report](PHASE_3B_DISCONNECTION_AND_PREPARATION_REPORT.md)

## Synthetic before-and-after example

The IDs below illustrate the verified lifecycle scenario.

| Record or scope | Before | After retirement and verified preparation of a different company |
| --- | --- | --- |
| Managed workspace | Revision 1, dataset 21 ACTIVE in TALLY mode | Revision 2, explicit closed workspace |
| Source technical connection | ID 81, eligible for ordinary work | ID 81, retired and disabled, old registration revoked |
| Source dataset and books | Dataset 21, source customer 410, order 512, invoice 613 and job 714 | Dataset 21 ARCHIVED, same IDs, same approved invoice hash and job ownership |
| Destination | Unverified proposal | Connection 82 and distinct dataset 22 PREPARING after trusted observation, no ordinary visibility |
| Permanent data | QR variant 310, stock 37, agent 171 and item assignment 918 | Same variant, stock, agent and assignment |

A proposal for the original GUID would resolve dataset 21 and retain its archived status. Preparation and credential issuance do not change revision 2.

## Implemented in Phase 3C for synthetic rehearsal

- Separate activation and restoration grants bind the closed revision, exact prepared destination, verified observation, preparation credential and reviewed synthetic master capture. Execution recomputes readiness under the Brand transaction lock.
- A same-GUID restore binds a fresh technical connection to the original dataset while still inside the transaction. The operational customer ledger pointer moves only to the fresh ledger with the same stable GUID. Previous reverse ledger links, accounting rows, jobs and invoice snapshots remain on their original connections. Existing customers keep their primary keys. Eligible group assignments use the original group GUID and parent hierarchy, with Brand and agent validity rechecked.
- New, restored and explicitly standalone destinations become visible at one ACTIVE boundary. The workspace trigger advances revision once. The preparation token is invalidated before commit and a fresh scoped operational token uses the existing administrator registration exchange. Matching committed retries return the original audit without credentials.
- Missing stock, category and invoice configuration remain explicit operation-level findings. Old configuration and deduction permissions are not copied. Current balance reads use only the selected connection.
- A separately authorized forward recovery pause fences the current activation and retains newer drafts and the monotonic revision. The rehearsal covers rollback and concurrent activations. [Phase 3C report](PHASE_3C_ACTIVATION_AND_RESTORATION_REPORT.md) · [Verified A → B → A example](examples/PHASE_3C_SYNTHETIC_COMPANY_RESTORATION.json)

## Verified and hardened in Phase 3D

- The database separately checks relationship validity and authority to move a customer ledger link. A delegated rehearsal login appends an exact permit, and PostgreSQL binds it to its backend and transaction. The existing Brand, dataset, GUID, credential and field-level checks still execute. The migration grants no privileges.
- Current managed connector work waits for operational enrollment. The same single-use exchange supports safe reissue after a lost response. Workspace mode remains Tally while the connector is unavailable.
- Master refresh resolves equivalent stable UUID spellings to current rows, and a restored customer feed requires stable ledger and group identities. Historical review addresses the retired connection even after the dataset returns to active use.
- Current balances require the operational connection and current workspace generation. The summary distinguishes an absent snapshot from a completed snapshot with zero balances.
- The complete rehearsal preserves commercial and permanent identities through workspace revisions 1–7. The authorization, replay, forward recovery, safe migration reversal and refused downgrade results are in the report. [Phase 3D report](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md) · [Complete synthetic rehearsal](examples/PHASE_3D_FULL_LIFECYCLE_VERIFICATION.json)

## Remaining dependencies

Live read-only identity and master continuity, durable connector report and scheduler drain, historical reconciliation support, and reviewed SQL privileges require separate work and authorization. Optional voucher regularization and full financial synchronization remain later work. [Read-only Tally verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md) · [Phase 2 boundary and recovery runbook](PHASE_2_INITIAL_MIGRATION_RUNBOOK.md)

## Phase 4A standalone lifecycle extension

- The existing operating context exposes mode and maintenance through workspace metadata. Managed mode comes from the active dataset. Legacy mode follows retained, unretired registrations, including ambiguous or disabled registrations. Operational accounting selection still requires exactly one eligible connection.
- An exact, signed standalone retirement grant uses the existing maintenance pause, Brand and actor locks, readiness snapshot, and retirement audit. The closed revision advances once. A standalone grant has no technical connection or company identity proof. Unfinished local work blocks retirement. Ordinary local invoices and empty drafts remain retained.
- Closed standalone workspaces use the same verified Tally preparation and activation paths. A return to standalone either expressly creates a fresh dataset or explicitly selects an archived Brand-owned standalone dataset by ID. Archived selection preserves the dataset and requires a separate restoration grant. No Tally registration or customer republishing occurs during standalone restoration.
- StockFlow invoice detail identifies standalone invoices so Flutter exposes their ordinary sale details without Tally approval or mapping prompts. The existing outbound hold applies across both modes. [Phase 4A verification](PHASE_4A_OPERATING_MODES_AND_STANDALONE_LIFECYCLE_REPORT.md) · [Synthetic round trip](examples/PHASE_4A_SYNTHETIC_OPERATING_MODE_TRANSITIONS.json)

# Tally-managed customer transition

Existing Customer.is_active and deactivated_at provide soft deletion. Orders and
DispatchInvoice protect Customer foreign keys; Order.agent records historical
ownership. Tally outstanding snapshots reference ledgers, independently of customer
master details. No financial amounts or historical foreign keys are rewritten.
No standalone payment model was found in the customer/order paths; any reverse
references remain attached to the original customer because records are retained.

Schema migrations add tenant/source/import identity and deletion reason only.
Legacy tenant ownership is inferred from the current agent until explicitly set;
unowned legacy identities require review and are never adopted by name.

Only successful complete syncs publish Tally customer details and ancestry. The
stable ledger FK identifies imported customers. Missing ledgers are retained and
marked for review after a complete sync; failed syncs leave published access
unchanged. Reclassification blocks new orders after successful reconciliation.

Admin verifies legacy-to-ledger mappings using the existing manual mapping API or
unique valid GSTIN matching. Similar names are never merged. The migration preview
lists only verified replacements with completed imports; unmatched/conflicting
records remain active. Confirmation requires the exact current preview token.
Execution locks company/customer rows, changes only active/deactivation metadata,
and records before/after state in the existing management audit. Retry returns the
same audit. Rollback restores only unchanged migration-owned states, skips later
edits and never rewrites customer/agent or historical order relationships.

Apply schema migrations in staging first, resolve any existing multiple-agent
assignment conflicts before adding the exclusive-group constraint, then complete a
sync, assign groups, review preview conflicts, and explicitly confirm if appropriate.
Never execute legacy migration at startup, in a schema migration, or during sync.

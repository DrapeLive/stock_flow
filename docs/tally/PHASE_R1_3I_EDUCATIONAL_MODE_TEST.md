# Phase R1.3I — Educational Mode isolated invoice preflight

**Verdict: NO-GO for live import. Offline regression checks passed; no voucher was imported or read back.** This report distinguishes historical observations from a current live verification. The only new invoice is a **TEST DATA fixture in the .NET test process**; it is not a business transaction, backend record, receivable, or Tally voucher.

## 1. Current environment and protected invoice

The previous [R1.3F verification](PHASE_R1_3F_QUEUED_INVOICE_VERIFICATION.md) records order 753 / `INV-753-01` (invoice ID 11), approved on 2026-11-11, actual dispatch date **2026-11-12** in Asia/Kolkata, customer Trends, ₹3,402 (₹3,240 + ₹81 CGST + ₹81 SGST), and a verified `Juniour Shirt` mapping. Connection 2 is `Stock_flow`, GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. Its `Gst Sale` / `Local Sale` / `INVENTORY` / `NORMAL_GST` setup authorizes stock deduction; an import could deduct 9 pcs. R1.3F reports Job 2 `STANDARD` and Job 3 `TEST_IMPORT` both `QUEUED`, attempt count 0. These are **historical observations, not fresh database readback**: Docker's database daemon is unavailable here. Neither job or the real invoice was edited, deleted, claimed or reported in this phase.

**Approved snapshot audit:** R1.3F §9 explicitly says it refreshed *both existing job snapshots* with `tally_stock_deduction_allowed=true` after the approval, following a change to connection config. This is a post-approval mutation of job payloads and requires comparison against the original immutable `DispatchInvoice.approved_tally_snapshot` before any use; the original values and hashes cannot be independently reconstructed here. Current `enqueue_dispatch_invoice` copies the approved snapshot and returns existing jobs without overwriting them, and the offline approval test verifies a snapshot remains frozen when masters/config change. Neither test retrospectively validates Jobs 2/3. Do not “repair” or rewrite their snapshots.

Previous R1.3F gates say test-import is enabled and the global outbound/invoice gates are off. The `STANDARD` claim path does **not** require those global write gates; `TEST_IMPORT` can be claimed on an authorized test company while they are off. Thus **Jobs 2/3 are still potentially claimable** in the deployed service; do not start a connector or poll the claim endpoint for this company. A local process listing found `tallyscheduler` but no desktop agent or SyncRunner; this is a point-in-time observation, not an enduring lock. Offline source changes are not deployed safeguards. Verify connector processes and independently isolate the live jobs before any controlled claim. No production gate was enabled.

## 2. Educational Mode date and company period

R1.3E's read-only Tally export identified `Stock_flow`, the GUID above, and `STARTINGFROM=20260401` (books start, **not** proof of permitted dates or full current period). Earlier inspection identified Educational Mode; Tally guidance cited there restricts voucher entry to the **1st, 2nd and 31st**. The current licence mode, complete active company period, and acceptance of any proposed date were **not verified in this run**: the local HTTP probe timed out. No particular voucher date is certified as permitted. `2026-11-02` below is a *candidate synthetic date*, not a real sale date or an approved Tally import date; it must be confirmed in TallyPrime's live licence/company-period UI before use. The real invoice's November 12 date must never change. The older November 7 import rejection (`Voucher date is missing for: 'Sales' voucher 1`, `CREATED=0`, `EXCEPTIONS=1`) remains unresolved; a well-formed XML date alone does not prove eligibility.

## 3. Isolated TEST DATA fixture (offline only)

`InvoiceSafetyTests.SyntheticEducationalCandidateSerializesWithoutForgingTallyNumber` constructs `EDU-TEST-001` with reference `edu-test-001`, `TEST CUSTOMER`, `Juniour Shirt` (HSN `62052000`, unit `pcs`), **2 pcs × ₹350 = ₹700**, candidate date `2026-11-02`, and `Gst Sale` / `Local Sale`. The fixture uses ₹17.50 CGST + ₹17.50 SGST = **₹735 total**, calculated using the previously documented approved 2.5% + 2.5% config of the real company *as offline test inputs*, not as newly validated tax advice or authority to use these rates on a live test customer. No new business order, Django invoice/job, customer ledger, Tally master, reporting entry, or receivable was created. Before a live test, verify tax treatment for the synthetic party and that `TEST CUSTOMER` exists as an eligible ledger in a disposable test company; no master creation was authorized.

## 4. Master and stock verification status

Previous R1.3E/R1.3F exports list `Gst Sale` with **Automatic** numbering and inventory capability, `Local Sale` in Sales Accounts, `Juniour Shirt` with HSN `62052000` and `pcs`, and the actual customer `Trends` under Sundry Debtors. The existing config names `Output CGST` and `Output SGST` at 2.5% each. The sanitized exported voucher excerpt in `tally-agent/tests/StockFlowTallyAgent.Tests/Fixtures/muflih_gst_sale_excerpt.xml` has `DATE`, `VOUCHERTYPENAME`, `VOUCHERNUMBER` (export only), `OBJVIEW`, `VCHENTRYMODE`, stock rows, and a negative party amount. This is **not a complete export** and does not establish all tax allocations or that `EFFECTIVEDATE` is mandatory for import. The current live master state, company period, numbering method, stock balance, test-party ledger, exact GST setup, and negative-stock policy were not re-read. An `INVENTORY` import may reduce `Juniour Shirt` by **2 pcs**, not create a stock-neutral test; that effect and its reversal/recovery need explicit acceptance. No Tally masters were changed.

## 5. Generated XML analysis

The isolated test invokes the real `TallySalesVoucherXmlBuilder.Build` and parses the result, asserting `SVCURRENTCOMPANY=Stock_flow`; `DATE=20261102`; `VCHTYPE=VOUCHERTYPENAME=Gst Sale`; `OBJVIEW=Invoice Voucher View`; `VCHENTRYMODE=Item Invoice`; `PARTYLEDGERNAME=TEST CUSTOMER`; `REFERENCE=edu-test-001`; quantity `2 pcs`, rate `350.00/pcs`, item amount `700.00`, sales allocation `Local Sale`, party debit `-735.00` and both tax-ledger credits `17.50`. `EFFECTIVEDATE` is absent: Tally's documented Sales import example only requires `DATE`, whereas the historical export includes `EFFECTIVEDATE`. `VOUCHERNUMBER` is absent: the previously observed `Gst Sale` numbering is Automatic, but this must be reconfirmed against the exact target company before import. The external reference is **not** Tally's invoice number. The existing readback path requires a Tally-assigned voucher number and identity before a `SYNCED` report. XML structure and arithmetic passed offline; **no live Tally acceptance or full-export equivalence is claimed**.

## 6. Code changes and offline workflow results

- `backend/apps/tally/views.py`: invoice claim now serializes claims for a company and excludes a queued job when another job for the same invoice is `CLAIMED`, `PROCESSING`, `NEEDS_REVIEW`, `SYNCED`, or `OPTIONAL_PENDING`. This closes the cross-job claim path without deleting Jobs 2/3; a previously queued job remains queued. This source fix must be deployed and verified in the intended disposable environment before it protects any live endpoint.
- `backend/apps/tally/test_invoice_flow.py`: disposable SQLite API test approves a fixture invoice, queues `STANDARD` and `TEST_IMPORT` jobs, claims the first, and verifies the other is not claimed while the first is claimed, awaiting review or synchronized. Existing tests cover approval snapshot immutability, GST classification, claim-owner reporting, duplicate report delivery, and unknown-outcome read-only reconciliation.
- `.NET InvoiceSafetyTests.cs`: adds the explicit synthetic XML/date/GST/auto-numbering assertion. Existing tests cover rejection of invalid dates, response parsing/readback, duplicate reference, lost response, disabled writes, and no blind import retry.

Commands and results:

| Check | Result |
| --- | --- |
| `python manage.py test apps.tally.test_invoice_flow apps.tally.test_accounting_safety --settings=config.settings_local_test --noinput` (from `backend/`, disposable in-memory SQLite) | **66 passed** |
| `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore` | **184 passed, 1 skipped**, existing compiler warnings |
| Docker daemon / production DB | Unavailable; no live database inspection or disposable PostgreSQL run |
| Local Tally HTTP GET probe | Timed out; no current licence, period, master or voucher readback |

The prior live connector failure report was HTTP **400** `{"status":"Invalid invoice job status."}` even though `NEEDS_REVIEW` is accepted by the source view and disposable API tests. The deployed request parsing discrepancy is **not resolved** by these checks. No claimed-state report over deployed HTTP was attempted. No Tally import response for `EDU-TEST-001` exists.

## 7. Remaining blockers and pre-import proof

1. Fresh read-only backend comparison of invoice 11 and Jobs 2/3 (statuses, attempts, timestamps and approved-vs-job snapshot hashes), plus independently enforced isolation so neither existing job can be claimed during the test. Verify no other agent/worker is polling; do not rely on local source changes until deployed.
2. Live TallyPrime licence screen and active company period; confirm the **specific synthetic** voucher date is permitted without backdating business activity.
3. Disposable test company/environment and dedicated `TEST CUSTOMER` ledger, verified company GUID, automatic `Gst Sale` numbering, sales/item/HSN/unit/tax masters and correct test tax treatment. If any is missing, report it; do not auto-create masters. Confirm no `edu-test-001` or `stockflow-invoice-11` duplicate via bounded read-only voucher export immediately before any later write.
4. Recoverable, recent Tally backup and agreed 2-pcs stock effect/recovery plan; independently verify stock balances and deduction behavior.
5. Create/approve a **separate test-only invoice and immutable snapshot** in a disposable backend with no production order or receivable, then pin exactly one new `TEST_IMPORT` job, company GUID and write permissions. The current fixture is intentionally **not** an importable job.
6. Verify claimed-state failure reporting end-to-end over the intended backend HTTP path, and deployed connector version. Investigate the prior 400 before trusting an unknown outcome to be reported correctly. No automatic retries after rejected, lost, or ambiguous responses.

## 8. Exact authorization request (conditional; no approval presumed)

After the above evidence is presented and checked, request: **“I authorize exactly one TEST_IMPORT of isolated TEST DATA invoice EDU-TEST-001, job ID [new disposable-backend job ID], immutable snapshot hash [hash], synthetic voucher date [Tally-verified eligible date], taxable ₹700, verified tax [ledgers/rates/amounts], total [amount], 2 pcs of Juniour Shirt with the agreed Tally stock effect, into disposable test company [name and verified GUID], under the test-import gate only. I confirm a recoverable backup, no existing matching voucher, isolated Jobs 2/3 and no competing connector. Do not retry a failed or unknown-outcome import without asking me again.”**

Before requesting this approval, supply the filled-in values and results; blank fields or this document alone do not authorize an import. After authorization, execute exactly one import and read back the GUID, Tally-generated number, date, party, sales and tax ledgers, item, quantity, rate, tax and total, then verify the corresponding job reaches the correct terminal state. If rejected, capture the exact XML response and stop for investigation.

## 9. Final verdict

**NO-GO: end-to-end Tally sync unverified.** Only isolated offline XML and workflow regression tests ran. No eligible date was verified, no production invoice or job was changed, and no voucher was written to or read back from TallyPrime. Jobs 2/3 remain a live isolation blocker until independently protected.

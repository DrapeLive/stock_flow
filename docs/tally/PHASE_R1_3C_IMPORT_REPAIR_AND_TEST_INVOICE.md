# Phase R1.3C — Import investigation and correct NO_GST_TEST preview

**Verdict: NO-GO for a live import.** No existing invoice, Tally master, job,
write gate, deployment or service was changed. No Tally import was performed.
The ₹25,150 example has no approved business source in the connected backend.

## 1. Root cause findings: voucher date

- The already approved `INV-751-01` dispatched on 2026-11-07. Its approval and
  job snapshots have the same `invoice_date=2026-11-07`; rebuilding the
  connector's exact envelope from that payload (offline, redacting the party
  and GST identities) produces `<DATE>20261107</DATE>` immediately under
  `<VOUCHER VCHTYPE="Gst Sale" ...>`, with `Invoice Voucher View` and
  `VCHENTRYMODE=Item Invoice`. The Tally [Sales XML import example](https://help.tallysolutions.com/sample-xml/)
  specifies YYYYMMDD in that location. This excludes a missing/incorrectly
  formatted `DATE` in the reconstructed request, **not** all causes of Tally's
  earlier “Voucher date is missing for: 'Sales' voucher 1” error.
- An existing exported `Gst Sale` voucher in `Stock_flow` contains `DATE`,
  `EFFECTIVEDATE`, and `VCHSTATUSDATE`, each `20260401`. Those extra fields
  appear on an **export**, while Tally's documented **import** examples use
  `DATE` alone. Copying them into a live import would be an unverified guess.
- Read-only company export: name `Stock_flow`, GUID
  `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`, `STARTINGFROM=20260401`.
  No verified fiscal-period restriction explains a November 2026 rejection.
  The previous response was `CREATED=0`, `ALTERED=0`, `ERRORS=0`,
  `EXCEPTIONS=1`, with the above `LINEERROR`.
- `C:\Program Files\TallyPrime\tallyerr.log` showed older TDL/internal errors,
  not a dated voucher-import explanation. No `Tally.imp` was found under the
  configured Tally installation or data directory; `tallyhttp.log` did not
  contain `20261107` or the error text. Tally currently loads an external
  `LebleDeskODBC.TDL` and has optimized batch processing enabled; neither is
  established as the cause and neither setting was changed.

**Date root cause remains unresolved.** Obtain Tally's import diagnostics or
verified same-company import evidence before changing the voucher structure.
No diagnostic voucher was posted.

## 2. Code changes and previously identified safeguards

- `backend/apps/tally/services.py`: readiness now checks the **candidate**
  normalized `invoice_tax_mode` passed to `accounting_config_readiness`,
  rather than accidentally replacing it with the connection's old saved tax
  mode. `NO_GST_TEST` still requires a test company and verified matching
  company identity; GSTIN/rate requirements still apply to `NORMAL_GST`.
- `backend/apps/tally/test_sync_audit.py`: the fixture's customer ledger is
  now actually under `Sundry Debtors`. This restores five broken audit tests
  without weakening customer classification or loosening claim/report gates.
- `backend/apps/tally/test_auto_config.py`: the “masters intact, ready”
  fixture supplies the required tenant-admin stock-deduction authorization
  and an explicit test GST rate; the original readiness assertion remains.
- `backend/apps/tally/test_approval.py`: the NO_GST readiness fixture now
  identifies its connection as a test company. Tests for rejecting non-test
  and unverified companies remain in place.
- `tally-agent/tests/StockFlowTallyAgent.Tests/TallyBackendClientTests.cs`:
  asserts the actual JSON report `Content-Type`, serialized `NEEDS_REVIEW`
  value, company identifier, and agent-token selection.
- `docs/tally/test-runs/R1_3C_NO_GST_TEST_PREVIEW.json`: non-importable,
  date-free, reference-free offline preview; no job or dispatch record.

R1.3B's builder strict date validation, preserved tax-mode parsing, omission
of GST fields in NO_GST_TEST, and rejected-report error handling remain in
place. No speculative `EFFECTIVEDATE`/`VCHSTATUSDATE` or voucher number was
added. The source-only changes have not been deployed or used for a live
import.

## 3. Deployment and HTTP report diagnostics

- `backend-web-1` runs image `sha256:b2d40dc24a03b4d6c86ad445b95e55282bf9a5afae2c454e480bda69f2f61729`
  with only `/app/media` bind-mounted; changes to workspace backend source
  are **not** automatically reflected in this running image.
- An SHA-256 comparison of `inspect.getsource(inspect.unwrap(...))` for both
  `ConnectorInvoiceJobView` and `ConnectorInvoiceJobReportView` yielded
  identical deployed/local hashes, respectively
  `3f31056395a8f63580987a16d2bf02cc55298b22a460ed46d89ccfbc6b0f89be`
  and `477505bcc65f19779815eb7e9474308d8777bb2ba2d74f98d0261043ba7c95b3`.
  Python 3.11 vs container 3.12 bytecode differs; **source hashes match**.
  No deployed view-version mismatch is established and no deployment occurred.
- The registered agent token successfully claimed the old job and was its
  claim owner. Its live report returned HTTP 400 with sanitized body
  `{"status":"Invalid invoice job status."}`. The connector-side request
  serialized `status=NEEDS_REVIEW`; an independent JSON request with that
  status got the same live 400 while the job was claimed. The deployed view
  includes `NEEDS_REVIEW` in its allowed statuses. Offline authenticated
  API requests using the same report schema succeed, including on disposable
  PostgreSQL. This establishes neither a backend enum mismatch nor an
  authentication failure; the precise live HTTP request parsing discrepancy
  is **unresolved**. Do not bypass view validation, alter a claimed job, or
  call this API repaired until an actual authorized end-to-end failure report
  succeeds through HTTP. The old job is already `NEEDS_REVIEW` and cannot be
  used to re-test the claimed-state report without a new authorized claim.

## 4. Tests

| Suite | Result |
| --- | --- |
| .NET connector (`dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore`) | **183 passed, 0 failed, 1 skipped**, 184 total |
| Django focused (`test_sync_audit` after fixture repair, in-memory SQLite) | **16 passed, 0 failed, 0 skipped** |
| Django `test_auto_config test_approval test_rule_engine` after candidate-mode and fixture fixes (in-memory SQLite) | **74 passed, 0 failed, 0 skipped** |
| Django `test_accounting_safety test_invoice_flow test_sync_audit test_auto_config test_approval test_rule_engine` on isolated, disposable PostgreSQL 16 using `settings_tally_offline` | **155 passed, 0 failed, 0 skipped** |
| Broader `python manage.py test apps.tally --settings=config.settings_local_test --noinput` | **timed out after 300 s**; several failures printed before timeout, no reliable final count. Do not claim the entire `apps.tally` suite passes. |

The disposable PostgreSQL container was stopped and removed after testing;
the business PostgreSQL database was not used as a test database. Offline
preview arithmetic checked 55×330 + 20×350 = ₹25,150, zero GST, 75 pcs.
Earlier R1.3B tests also cover invalid dates, company GUID mismatch,
readback, unknown outcomes, disabled write gates and idempotent job identity.

## 5. Correct invoice preview — **not a business invoice**

See [`test-runs/R1_3C_NO_GST_TEST_PREVIEW.json`](test-runs/R1_3C_NO_GST_TEST_PREVIEW.json).
The connected backend has **no** `DispatchInvoice` or `TallyInvoiceSyncJob`
for customer `Shalu`; no approved source date/reference exists. The prior
₹25,150 XML in R1.2 was a GST-taxed preview (₹29,677 including tax), not an
approved NO_GST_TEST invoice. The new preview intentionally has `null`
source ID, approved invoice date, external reference, and voucher number.
No fake dispatched order, approved invoice, or sync job was created.

| Line | Stock item | Quantity | Rate | Amount |
| --- | --- | ---: | ---: | ---: |
| 1 | Juniour Shirt | 55 pcs | ₹330 | ₹18,150 |
| 2 | Juniour Shirt | 20 pcs | ₹350 | ₹7,000 |

Subtotal/total: **₹25,150**; GST: **₹0** in `NO_GST_TEST`. Voucher type:
`Sales`; sales ledger `Local Sale`; customer ledger `Shalu`. Distinct rates
remain distinct lines. The offline connector XML test validates these two
lines and no GST fields, but the preview is **not importable** until an
authorized real business source is dispatched, reviewed, approved and frozen
through application workflows with a real date and reference.

## 6. Inventory and reconciliation safety

The current connector's `INVENTORY` item invoice has
`ALLINVENTORYENTRIES.LIST`. Tally may reduce `Juniour Shirt` by **75 pcs**
for the preview; tax mode `NO_GST_TEST` removes tax, **not** stock movements.
No automatic negative-stock setting or stock neutrality is verified. A
ledger-only `ACCOUNTING` representation has no itemized stock entries and
requires separate company-specific readback verification; it cannot be
substituted for the requested two item lines. StockFlow remains the stock
authority, but the Tally stock balance may diverge if an inventory Sales
voucher is later authorized. Tenant-admin approval of the exact stock effect
is required before any import.

`INV-751-01` remains a single `NEEDS_REVIEW` job (attempt count 10) under
`dispatch-invoice:9`; approval snapshot and job snapshot remain equal (SHA-256
`3dcbca0e731649b668bcea5ef013b4fe23fcdd5f514b8e2883a9761cfea5e509`),
and its three action records are intact. It remains `Gst Sale`/
`NORMAL_GST`/9 pcs×₹360/₹3,402. A bounded read-only export of 17 vouchers
in the verified company found no `stockflow-invoice-9` reference and no
`Shalu` Sales candidate; the new preview has no approved reference to
reconcile yet. Check again immediately before any separately authorized
write. Existing readback-only admin reconciliation, `NEEDS_REVIEW` retry
block, idempotency uniqueness, company GUID verification, single-flight
Tally XML transport and circuit breaker were not weakened.

## 7. Remaining blockers and GO/NO-GO

**NO-GO.** Required before even requesting one-import approval:

1. A real Shalu business source, dispatch, review and approval creating a
   separate immutable `NO_GST_TEST` invoice with two rates and an approved
   date/reference; no rewriting of job 1.
2. Evidence-based resolution of Tally's rejection of the otherwise correctly
   placed `DATE`; no experimental imports on the live company.
3. Successful claimed-state `NEEDS_REVIEW` report over the deployed HTTP
   endpoint, including request-body diagnostics and response verification.
4. Confirmed recoverable Tally backup, company GUID, repeated bounded
   no-duplicate readback, approved 75-pcs stock effect/negative-stock policy,
   and zero competing connectors.
5. Re-run applicable tests for any further repair; the complete
   `apps.tally` suite has not finished successfully. Global outbound/invoice
   write gates are unchanged and off; test-import authorization alone must
   not be treated as authorization to create an invoice.

No import approval is requested in this phase. No production data or Tally
masters were modified; no backend process was restarted or deployed.

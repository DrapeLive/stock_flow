# Phase R1.3B — Invoice import investigation and retry gate

**Verdict: NO-GO. No additional Tally import was sent in this phase.** The requested
₹25,150, two-line, `Sales`, `NO_GST_TEST` voucher is **not** the immutable
`INV-751-01` in the connected backend. The Tally date rejection and live HTTP
reporting failure are not yet explained by an independently verified cause.

## 1. Voucher date pipeline and rejection

`DispatchInvoice` 9 has `dispatched_at=2026-11-07 10:12:40+00:00`. Its approved
snapshot and `TallyInvoiceSyncJob` 1 snapshot are equal, including
`invoice_date="2026-11-07"` (SHA-256 of sorted JSON, with `default=str`:
`3dcbca0e731649b668bcea5ef013b4fe23fcdd5f514b8e2883a9761cfea5e509`).
The connector reads this through `TallyBackendClient.ParseOutboundInvoice`, and
`TallySalesVoucherXmlBuilder` writes `DATE=20261107` directly under `VOUCHER`.
The final XML is parsed by `XmlTallyDataSource.PostXmlAsync` before it is sent as
UTF-8 `text/xml`. A read-only reconstruction through the real deserializer and
builder from the job API yielded that same date, type, and reference. This is
**not evidence that DATE was omitted**. Tally replied:

```xml
<LINEERROR>Voucher date is missing for: 'Sales' voucher 1.</LINEERROR>
<CREATED>0</CREATED><ALTERED>0</ALTERED><ERRORS>0</ERRORS><EXCEPTIONS>1</EXCEPTIONS>
```

The Tally [Sales XML sample](https://help.tallysolutions.com/sample-xml/) puts
`DATE` (YYYYMMDD) under `VOUCHER`; its import examples do not require
`EFFECTIVEDATE` or `VCHSTATUSDATE`. An existing exported `Gst Sale` voucher from
this company has all three set to `20260401`, but an *exported* voucher is not
proof those additional fields are required for *import*. No arbitrary date,
`EFFECTIVEDATE`, `VCHSTATUSDATE`, or namespace was added. The company's exported
`STARTINGFROM` is `20260401`; that alone does not establish a date-period error.
The actual reason Tally rejects a present DATE still requires verified Tally
import diagnostics (for example its import log or a known-valid import from the
same company), before another live attempt.

## 2. Sanitized final XML and before/after comparison

The pre-repair standalone debug XML had `<DATE>20261107</DATE>` but had reversed
party/tax posting signs and an additional top-level sales-ledger entry. It is
not a valid surrogate for the connector request and must not be reposted.
The connector-generated request, reconstructed offline from the same approved
job after the change (customer/registration identifiers redacted), contains:

```xml
<ENVELOPE><HEADER><TALLYREQUEST>Import Data</TALLYREQUEST></HEADER>
<BODY><IMPORTDATA><REQUESTDESC><REPORTNAME>Vouchers</REPORTNAME>
<STATICVARIABLES><SVCURRENTCOMPANY>Stock_flow</SVCURRENTCOMPANY></STATICVARIABLES>
</REQUESTDESC><REQUESTDATA><TALLYMESSAGE>
<VOUCHER VCHTYPE="Gst Sale" ACTION="Create" OBJVIEW="Invoice Voucher View">
  <DATE>20261107</DATE><VOUCHERTYPENAME>Gst Sale</VOUCHERTYPENAME>
  <REFERENCE>stockflow-invoice-9</REFERENCE>
  <PARTYLEDGERNAME>[REDACTED]</PARTYLEDGERNAME>
  <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW><VCHENTRYMODE>Item Invoice</VCHENTRYMODE>
  <LEDGERENTRIES.LIST><LEDGERNAME>[REDACTED]</LEDGERNAME>
    <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE><AMOUNT>-3402.00</AMOUNT></LEDGERENTRIES.LIST>
  <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Juniour Shirt</STOCKITEMNAME>
    <ACTUALQTY>9 pcs</ACTUALQTY><BILLEDQTY>9 pcs</BILLEDQTY>
    <RATE>360.00/pcs</RATE><AMOUNT>3240.00</AMOUNT>
    <ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Local Sale</LEDGERNAME>
    <AMOUNT>3240.00</AMOUNT></ACCOUNTINGALLOCATIONS.LIST>
  </ALLINVENTORYENTRIES.LIST>
</VOUCHER></TALLYMESSAGE></REQUESTDATA></IMPORTDATA></BODY></ENVELOPE>
```

The omitted sections contain existing GST fields, CGST ₹81, SGST ₹81, and
party bill allocation; this excerpt is **not** the complete transport body.
The reconstructed *full* XML was 2,958 characters; the failed run did not log
the raw transport body. Before → after: valid approved DATE remains `20261107`
in the same hierarchy; invalid/missing invoice dates now fail **before**
serialization; `NO_GST_TEST` is now deserialized and GST data is omitted for
that mode. Neither change establishes the live date rejection's root cause.

## 3. Changes

- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySalesVoucherXmlBuilder.cs`:
  strict approved ISO calendar-date validation and invariant `yyyyMMdd` output;
  refuse tax allocations and GST fields in `NO_GST_TEST`.
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs`:
  preserve the approved `invoice_tax_mode` from the snapshot; prefer the
  registered agent token for invoice claim/report when both credentials exist;
  surface a rejected report instead of returning `false` unnoticed.
- `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs`,
  `tally-agent/tests/StockFlowTallyAgent.Tests/TallyBackendClientTests.cs`,
  `backend/apps/tally/test_invoice_flow.py`: offline regression coverage.
- This report. No live company, GST setting, Tally master, or write gate was changed.

## 4. HTTP 400 on connector failure report

The connector claimed the job with its registered agent token. It sent an
invoice failure report using `PostAsJsonAsync`; the backend returned **400**
with sanitized response body:

```json
{"status":"Invalid invoice job status."}
```

A direct, correctly authenticated JSON request containing
`{"status":"NEEDS_REVIEW","error_code":"OUTCOME_UNKNOWN",...}` also returned
this 400 while the job was `CLAIMED`. `NEEDS_REVIEW` is explicitly allowed in
`ConnectorInvoiceJobReportView.post`. An in-process authenticated call of that
view with the same status succeeded (200), as does the disposable-database
JSON API regression test. Thus **the live HTTP request/parse mismatch is still
unresolved**; do not claim the status schema was wrong or remove backend
validation. The earlier failure was recorded as `NEEDS_REVIEW` through the
authenticated view, leaving no voucher identifier/number. The connector now
raises on a non-2xx report so a caller cannot mistake `ProcessNextAsync()` for
successful reporting. Live API verification remains a required gate.

## 5. Authentication

The saved connector had both an API key and an `sfat_` registered agent token.
The API key could access connector context, but the authorized `TEST_IMPORT`
claim requires the bound agent identifier. A single in-memory credential choice
through the normal connector code successfully claimed job 1; the server
recorded the registered agent identifier as claim owner. The scoped client
change selects this token for invoice claim/report and retains API-key
authentication for context and mapping. This source fix has **not** been
deployed to a running desktop agent.

## 6. Offline regression results

- .NET: `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore`:
  **183 passed, 1 pre-existing environment-dependent skip**. The final XML
  test checks approved date, envelope, reference, `Sales`, both item lines
  (₹18,150 + ₹7,000 = ₹25,150), no GST entries, no fabricated voucher number;
  it asserts no `EFFECTIVEDATE` until import evidence warrants adding one.
  Tests reject missing/invalid dates and tax allocations in `NO_GST_TEST`.
  Existing safety tests cover wrong-company GUID, lost/unknown response,
  duplicate reference, readback and disabled write gates.
- Django disposable in-memory SQLite: `python manage.py test
  apps.tally.test_accounting_safety apps.tally.test_invoice_flow
  --settings=config.settings_local_test --noinput`: **65 passed** (including
  accepted `NEEDS_REVIEW` report, read-only reconciliation and retry refusal).
- Broader Django suite including `apps.tally.test_sync_audit`: **81 run,
  3 failures and 2 errors** (the same five also occurred before the new test):
  audit fixture assumptions about claimability/ledger classification and claim
  owner. These remain unresolved; do not report a full green suite. The Docker
  backend is a separate image, not a bind mount of new local source; running
  its tests does not verify local changes.
- Disposable PostgreSQL was not available at the offline settings' configured
  host/port; no business database was used for testing.

## 7. Read-only duplicate reconciliation and job state

Tally verified company: `Stock_flow`, GUID
`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`. A bounded export of all 17
voucher metadata records found **zero** entries with reference
`stockflow-invoice-9`, and zero `Trends` Sales vouchers dated `20261107`;
no `Trends` Sales candidate appeared on other dates in that export. This does
not prove a different unreferenced or unexported voucher cannot exist. The
original import reply had `CREATED=0`. The single job for idempotency key
`dispatch-invoice:9` is `NEEDS_REVIEW`, `error_code=OUTCOME_UNKNOWN`, with no
Tally voucher number or identifier. The approved snapshot matches the job.
No new job was created and no job was moved into a write-claimable state.

The existing admin `reconcile_only` API queues the **same** job for read-back
only with audit and row locking; full retry from `NEEDS_REVIEW` is intentionally
rejected. `AdminInvoiceReconcileView` uses `select_for_update` outside an
explicit transaction; the locked `AdminInvoiceSyncRetryView(reconcile_only)`
is the documented safe option. There is currently **no authorized full
reconcile-and-retry transition** from this job state. Design and test such a
transition only after the intended snapshot and live import defects are
resolved and a separate retry is approved.

## 8. Retry readiness and stock effects

| Gate | Evidence / result |
| --- | --- |
| Exact test company/GUID | Verified in Tally and backend |
| Recoverable Tally backup | **Not confirmed** |
| No competing connector / auto invoice sync | No agent/SyncRunner process; connection `auto_invoice_sync_enabled=False`; no queued sync requests at inspection |
| Approved snapshot identity | Equal, but **wrong invoice content for requested retry** |
| Date and XML | `2026-11-07` → `20261107`, valid syntax; Tally still rejects it |
| Duplicate check | No reference/candidate found among 17 exported vouchers; read-only check must be repeated immediately before any later write |
| Failure-report API | **Live 400 unresolved** |
| Test-mode permission | Enabled for registered test agent; current job cannot be write-claimed |
| Stock behavior | Actual `INVENTORY` job has `tally_stock_deduction_allowed=True`, `stock_neutrality_verified=False`: a successful import may deduct **9 pcs**. Requested two-line stock effect is not authorized by this snapshot. |
| Global write gates | Both outbound and invoice gates remain off; no temporary changes were made |

The **actual** frozen job is `Gst Sale`, `NORMAL_GST`, one Juniour Shirt line
(`9 pcs × ₹360 = ₹3,240`), CGST ₹81, SGST ₹81, **₹3,402 total**. The user's
requested `Sales`, `NO_GST_TEST`, two lines (`55 × ₹330` and `20 × ₹350`),
**₹25,150 total** cannot be produced from this immutable job without replacing
approved accounting data. Do not do so.

## 9. Retry result

No new import attempted; no new Tally voucher or number. A retry-approval
request is **premature** while the gates above fail. Once the intended
invoice/job identity, date rejection, reporting API, stock effects, backup and
concurrency gates are resolved, present a fresh preflight and obtain explicit
permission for **one** controlled import. Do not enable global write gates.

## 10. Remaining issues / GO-NO-GO

**NO-GO:** reconcile which approved invoice is meant by the ₹25,150
two-line request; establish why Tally rejects the present DATE using import
diagnostics rather than XML guesswork; isolate the live HTTP 400 despite
passing offline view tests; confirm recoverable backup and approved stock
effect; and implement an authorized/audited full retry transition only if
still needed. Do not retry the existing ₹3,402 GST voucher on this request.

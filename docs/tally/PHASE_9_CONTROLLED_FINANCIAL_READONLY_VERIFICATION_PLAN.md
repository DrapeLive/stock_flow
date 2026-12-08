# Proposed controlled read-only Tally financial verification

This proposal grants no permission to access Tally. Obtain explicit approval for each named read-only stage before scheduling it. Use a disposable company and a dedicated StockFlow workspace. Keep outbound accounting operations disabled throughout.

## Approval record

| Item | Required record |
| --- | --- |
| Tally target | Exact disposable company name and independently confirmed nonzero GUID. Record the installed release and build. |
| StockFlow target | Isolated Brand, commercial dataset, technical connection, workspace revision, and currently registered connector. Record the connector and backend versions and schema revision. |
| Authority | Named authorized operator, independent approver, time window, and contact responsible for stopping the rehearsal. |
| Allowed reads | Record the exact read-only request and response scope for company identity, the selected ledger and outstanding reports, and any separately authorized inventory control or voucher and bill capability checks. Specify company, ledger identities, accounting period, row limits and criteria for completion. |
| Fixtures | Confirm independent expected opening and closing balances, explicit zero, missing data, positive and negative effects, ledger balances that differ from bill-wise outstanding, one supported currency case and an independent non-base currency case. Include an independently known pending bill and a settled bill for a separately approved capability check. |
| Before-state | Record approved fixture totals, source ledgers, stable identifiers, current historical snapshots, protected voucher and invoice hashes, physical stock, reservations and shipment records. Record the permitted network routes. |

## Proposed stages

1. Independently confirm the disposable company GUID, active workspace and current connector registration. Establish whether the same financial response contains trustworthy company proof. Test incomplete, wrong-company and delayed results using the approved read-only scope. A separate company listing cannot establish the identity of an unrelated financial response.
2. Compare captured opening, closing and outstanding values to independent fixture expectations for the exact accounting period. Record whether the installed release returns an explicit zero, omits a field, returns an empty field, or declares the record unavailable. Capture positive and negative signs, debit and credit classification, reported precision, and any accounting suffix with its documented semantics. Record which values are transaction or base currency and the source field establishing that fact.
3. Confirm a genuine difference between the ledger closing and outstanding reports using the fixture, with exact report identity and as-of details. Verify stable ledger identity and authorized customer attribution. Show that multi-currency results can remain grouped without exchange-rate inference.
4. Establish what a complete response means for the installed release. Validate boundaries, paging, duplicate rows, verified-empty results, and safe handling of partial or failed capture. Determine whether a source chronology or as-of marker can safely order overlapping responses. Compare captured scope and counts against the independent fixture. Transport success and declared row counts alone establish delivery.
5. If separately approved, compare previously prepared Sales, Receipt, Payment, Credit Note and Debit Note fixtures to the installed release's read-only reports. Record the native type and party posting, explicit Optional and cancellation state, stable voucher GUID, master identity and change marker. Compare corrections, renumbering, deliberate omission from a bounded report, and explicit deletion evidence. Verify what source scope and chronology can establish for each case.
6. Compare provider and StockFlow after-state with the before-state. Preserve original customer and shipment identities, approved invoice and review evidence, historical snapshots, reservations and physical stock. Check request logs for zero CREATE, ALTER, DELETE, import, or other accounting mutation requests. Keep the final report separate from any proposed rollout.

## Voucher and bill capability checks

Use existing prepared fixtures and record observed source fields and independent expectations side by side. Add each check to the read-only request allowlist and require evidence for the exact installed build, company and report scope.

| Check | Required observation |
| --- | --- |
| Stable bill attribution | Same name on different ledgers, reused reference on one ledger, renamed bill and an opening balance without a local invoice. Confirm native bill and ledger identities and how they persist through those cases. |
| Receipts and payments | One receipt across two bills, multiple receipts against one bill, a partial settlement and an explicit payment reversal. Reconcile signed allocations and evidenced residuals against the identified party posting. Record missing sections and the actual completeness signal. |
| Credits and advances | Distinguish an excess receipt, a fully unallocated advance, an on-account amount, a debit or credit adjustment and a credit-balance bill. Capture the native reference to the original voucher and allocation for a reversal. |
| Sign and currency | Confirm source debit and credit conventions, explicit zero, decimal precision, transaction and base currencies, and any source FX representation. Preserve source signs and compare only compatible amounts. |
| Due dates and aging | Record native bill dates, due dates, credit periods, missing and unsupported representations, local accounting calendar and report date. Compare dates at the overdue boundary and verify the treatment of partially settled and settled bills. |
| Transport and completeness | Confirm exact XML response shape, replay and omitted rows for a bounded report. Record supported reports individually. ODBC empty stubs and display labels provide insufficient evidence of identity, completeness or zero. |

Stop on company, credential, ledger, currency, sign, precision or source-period ambiguity, or on a result that cannot establish completeness. Preserve the last verified snapshot and record the diagnostic. Phase 9B uses synthetic fixtures. Actual provider access, production freshness policy, switching and deployment require separate authorization.

## Customer and agent reporting comparison

If separately approved, compare each independent source report with its StockFlow projection inside the agreed accounting period. Include a receipt whose gross amount differs from its customer posting, an allocated and reversed receipt, a deleted or cancelled voucher, and a pending bill with no native due date. Record publication time, provider capture time and accounting date separately. Confirm whether the source positively establishes empty coverage for an observed ledger or category. Review whether the proposed currency and covered subtotal labels communicate the source boundaries. Agree on reversal reporting and due-date bands before using them for production reporting.

Validate the administrator, directly assigned agent and nested assignment audience with isolated StockFlow accounts. Rehearse assignment removal and workspace invalidation in the disposable application. Compare alternate paths to the same customer for deduplication. Keep raw financial responses with the approved operator and expose only authorized report fields. This plan authorizes no provider request or accounting mutation.

## Archived generation comparison

Keep the original company GUID, dataset, connection, capture identity, source period and authorization together when comparing an archived StockFlow observation. Verify provenance and role gates against the isolated archive before an operator sees any raw provider evidence. Test restored current visibility using synthetic transitions and fresh positive capture. Perform any actual lifecycle or installed-provider comparison only under separate explicit approval. This plan grants no permission to query a provider, migrate business data, restore a real workspace or mutate accounting records.

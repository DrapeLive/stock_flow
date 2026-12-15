"use client";

import Link from "next/link";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { useAuth } from "@/context/AuthContext";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";

type Amounts = { currency: string } & Record<string, string | undefined>;
type Source = { capture_id: string; report: string; freshness: string; source_as_of: string; accounting_as_of?: string; currency?: string };
type Row = {
  id?: number;
  name?: string;
  currencies?: Amounts[];
  bill_guid?: string;
  snapshot_row_id?: string;
  original_amount?: string;
  bill_reference?: string;
  is_advance?: boolean;
  bill_date?: string;
  pending_amount?: string;
  due_date?: string;
  aging_bucket?: string;
  voucher_guid?: string;
  voucher_number?: string;
  voucher_date?: string;
  currency?: string;
  state?: string;
  status?: string;
  category?: string;
  customer_posting_amount?: string;
  source_voucher_amount?: string;
  allocations?: { source_id: string; classification: string; amount: string; bill_guid?: string; voucher_guid?: string }[];
  allocation_coverage?: string;
  allocation_observations?: { bill_reference: string; bill_type: string; amount: string; currency: string; due_date?: string }[];
  settlement_observations?: { voucher_guid: string; voucher_number: string; voucher_date: string; amount: string; currency: string }[];
  source?: Source;
  document_ref?: { ledger: number; voucher: number; version: number };
};
type FinancialReport = {
  workspace: string;
  mode: string | null;
  availability?: string;
  bill_tracking?: string;
  coverage?: string | { customers: number; verified_outstanding: number; outstanding_scope: string; activity_scope: string; bill_scope?: string };
  verified_zero_bills?: Source;
  ledger_outstandings?: {
    currency: string; receivable: string; credit: string; on_account_receivable?: string; on_account_credit?: string;
    report_scope?: string; source: Source;
  };
  period?: { from: string; to: string };
  currencies?: Amounts[];
  sources?: Record<string, Source[]>;
  ledger_balance?: { currency: string; closing_amount?: string; source: Source; opening?: { amount: string; source: Source; basis?: string } }[];
  held_count?: number;
  results?: Row[];
  previous?: string;
  next?: string;
};

const metrics: Record<string, string> = {
  receivable: "Official receivable", credit: "Official credit", pending_bills: "Pending bills",
  receipt: "Receipts", payment: "Payments", credit_note: "Credit adjustments", debit_note: "Debit adjustments",
  advance: "Receipt advances", on_account: "On account", reversal: "Reversals", bill_credit: "Bill credit",
  aging_current: "Due today or later", aging_overdue_1_30: "1–30 days overdue",
  aging_overdue_31_60: "31–60 days overdue", aging_overdue_61_90: "61–90 days overdue",
  aging_overdue_over_90: "Over 90 days overdue", aging_covered: "Pending with verified aging",
  aging_unavailable: "Pending with aging unavailable",
};

function AmountList({ rows }: { rows: Amounts[] }) {
  return rows.map(({ currency, ...values }) => (
    <dl key={currency} className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1">
      {Object.entries(metrics).filter(([key]) => values[key] != null).map(([key, label]) => (
        <div className="contents" key={key}>
          <dt>{label}</dt><dd className="font-medium tabular-nums">{currency} {values[key]}</dd>
        </div>
      ))}
    </dl>
  ));
}

function SourceLine({ source }: { source: Source }) {
  const imported = new Date(source.source_as_of);
  return <small className="block text-gray-600">
    {[
      source.accounting_as_of && `As of ${source.accounting_as_of}`,
      Number.isFinite(imported.getTime()) &&
        `Imported ${imported.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" })}`,
      source.freshness === "STALE" && "May be out of date",
    ].filter(Boolean).join(" · ")}
  </small>;
}

export type VoucherDocument = {
  business?: { name?: string };
  customer?: { name?: string; address?: string; gstin?: string };
  voucher_number: string; voucher_date: string; voucher_type: string; voucher_class?: string;
  voucher_format?: string; state: string; currency?: string; narration?: string; category?: string;
  source_detail_state?: "PENDING" | "SOURCE_UNAVAILABLE" | "AVAILABLE" | "RESTRICTED";
  allocations?: { bill_reference?: string; bill_type: string; amount: string; currency?: string }[];
  total_quantity?: string;
  item_lines?: { tally_stock_item_name: string; quantity_pieces: string; unit?: string;
    source_rate: string; source_amount: string; discount?: string; hsn?: string }[];
  particulars?: { ledger: string; amount?: string; source_amount?: string }[];
  taxes?: { ledger: string; amount?: string; rate?: string }[];
  rounding?: { ledger: string; amount?: string }[];
  charges?: { ledger: string; amount?: string }[];
  postings?: { ledger_name: string; debit?: string; credit?: string }[];
  totals?: { subtotal?: string; total?: string };
};

function ImportedVoucher({ row, customer, workspace }: { row: NonNullable<Row["document_ref"]>; customer: number; workspace: string }) {
  const [open, setOpen] = useState(false);
  const [result, setResult] = useState<VoucherDocument | null>();
  useEffect(() => {
    if (!open) return;
    const controller = new AbortController();
    void api.get<VoucherDocument>(`/api/tally/ledgers/${row.ledger}/vouchers/${row.voucher}/`, {
      ...commercialRequest(workspace), signal: controller.signal,
      params: { customer, kind: "capture", version: row.version },
    }).then(({ data }) => {
      if (!controller.signal.aborted && captureCommercialWorkspace() === workspace) setResult(data);
    }, () => {
      if (!controller.signal.aborted) setResult(null);
    });
    return () => controller.abort();
  }, [open, row, customer, workspace]);
  return <details onToggle={(event) => setOpen(event.currentTarget.open)} className="mt-2">
    <summary className="cursor-pointer font-semibold">View voucher</summary>
    {open && !result && <p role="status">{result === null ? "Refresh the ledger to open this voucher." : "Loading voucher…"}</p>}
    {open && result && <TallyVoucherContents document={result} />}
  </details>;
}

export function TallyVoucherContents({ document: result }: { document: VoucherDocument }) {
  const lines = result.item_lines ?? [];
  const notice = result.source_detail_state === "PENDING" ? "Original voucher details will be retrieved by Tally sync."
    : result.source_detail_state === "SOURCE_UNAVAILABLE" ? "The last Tally sync did not return the original voucher details."
    : result.source_detail_state === "RESTRICTED" ? "Only entries for this ledger can be displayed." : null;
  const accountingPrimary = !lines.length && !result.particulars?.length && result.category !== "sales";
  return <div className="mt-2 space-y-2">
      <p className="font-semibold">{result.business?.name} · {result.voucher_number}</p>
      <p>{[result.voucher_date, result.voucher_type, result.voucher_class, result.voucher_format, result.state]
        .filter(Boolean).join(" · ")}</p>
      <p className="whitespace-pre-line">{[result.customer?.name, result.customer?.address,
        result.customer?.gstin && `GSTIN ${result.customer.gstin}`].filter(Boolean).join("\n")}</p>
      {lines.length > 0 && <div className="overflow-x-auto"><table className="w-full text-left">
        <thead><tr>{["Item", "Qty", "Rate", "Amount"].map((column) => <th className="pr-2" key={column}>{column}</th>)}</tr></thead>
        <tbody>{lines.map((line, index) => <tr key={index} className="border-t">
          <td className="pr-2">{line.tally_stock_item_name}
            {line.hsn && <small className="block">HSN {line.hsn}</small>}
            {line.discount && Number(line.discount) !== 0 && <small className="block">Discount {line.discount}</small>}</td>
          <td className="pr-2">{line.quantity_pieces} {line.unit}</td><td className="pr-2">{line.source_rate}</td><td>{line.source_amount}</td>
        </tr>)}</tbody>
      </table></div>}
      {notice && <p role="status">{notice}</p>}
      {result.total_quantity && <p>Total quantity · {result.total_quantity}</p>}
      {!!result.particulars?.length && <p className="font-semibold">Voucher particulars</p>}
      {result.totals?.subtotal != null && <p>Subtotal · {result.currency} {result.totals.subtotal}</p>}
      {[...(result.particulars ?? []), ...(result.taxes ?? []), ...(result.rounding ?? []), ...(result.charges ?? [])]
        .map((line, index) => <p key={index}>{line.ledger}
          {"rate" in line && typeof line.rate === "string" && !line.ledger.includes("%") && ` ${line.rate}%`}
          {" · "}{result.currency} {line.amount ?? ("source_amount" in line && typeof line.source_amount === "string" ? line.source_amount : "")}</p>)}
      {result.totals?.total != null && <p className="font-semibold">Grand total · {result.currency} {result.totals.total}</p>}
      {result.narration && <p className="whitespace-pre-line">{result.narration}</p>}
      {(!!result.postings?.length || !!result.allocations?.length) && <details open={accountingPrimary}>
        <summary className="cursor-pointer">Accounting Details</summary>
        {!!result.postings?.length && <table className="w-full text-left">
          <thead><tr><th>Particulars</th><th>Debit</th><th>Credit</th></tr></thead>
          <tbody>{result.postings.map((posting, index) => <tr key={index}>
            <td>{posting.ledger_name}</td><td>{posting.debit}</td><td>{posting.credit}</td>
          </tr>)}</tbody>
        </table>}
        {!!result.allocations?.length && <div>
          <p className="font-semibold">Bill allocations</p>
          {result.allocations.map((line, index) => <p key={index}>
            {[line.bill_reference, line.bill_type, line.currency ?? result.currency, line.amount].filter(Boolean).join(" · ")}
          </p>)}
        </div>}
      </details>}
  </div>;
}

function subscribeConnectivity(listener: () => void) {
  window.addEventListener("online", listener);
  window.addEventListener("offline", listener);
  return () => {
    window.removeEventListener("online", listener);
    window.removeEventListener("offline", listener);
  };
}

export default function FinancialPanel({ customerId, administrator = false }: { customerId?: number; administrator?: boolean }) {
  const { user, accessToken } = useAuth();
  const userId = user?.id;
  const authorized = Boolean(userId && (!administrator || user?.role === "ADMIN"));
  const workspace = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const [open, setOpen] = useState(false);
  const [part, setPart] = useState("overview");
  const [nativeId, setNativeId] = useState<string>();
  const [page, setPage] = useState(1);
  const [range, setRange] = useState<{ from: string; to: string }>();
  const [result, setResult] = useState<{ scope: string; token: string; data?: FinancialReport }>();
  const [revision, setRevision] = useState(0);
  const online = useSyncExternalStore(subscribeConnectivity, () => navigator.onLine, () => false);
  const request = useRef<object | null>(null);
  const scope = JSON.stringify([userId, workspace, administrator, customerId, part, page, nativeId, range, revision]);

  useEffect(() => {
    if (!open) return;
    const invalidate = () => {
      request.current = null;
      setRevision((number) => number + 1);
    };
    const stopEvents = subscribeSyncRefresh((event) => {
      if (customerId == null) return ["customer", "agent", "financial"].includes(event.entity);
      if (event.entity === "agent") return true;
      if (event.entity === "customer" && Number(event.entity_id) === customerId &&
          (event.action === "deleted" || event.action === "invalidated")) {
        invalidate();
        return false;
      }
      return (event.entity === "customer" && Number(event.entity_id) === customerId) ||
        (event.entity === "financial" && [0, customerId].includes(Number(event.entity_id)));
    }, async () => invalidate(), invalidate);
    const stopConnectivity = subscribeConnectivity(invalidate);
    window.addEventListener("focus", invalidate);
    return () => {
      stopEvents();
      stopConnectivity();
      window.removeEventListener("focus", invalidate);
    };
  }, [customerId, open]);

  useEffect(() => {
    if (!open || !authorized || !accessToken || !workspace || !online || !navigator.onLine) return;
    const identity = {};
    const controller = new AbortController();
    request.current = identity;
    const valid = () => request.current === identity && !controller.signal.aborted && captureCommercialWorkspace() === workspace;
    const path = customerId ? `/api/tally/customers/${customerId}/outstanding/`
      : `/api/tally/outstanding/${administrator ? "summary" : "agent"}/`;
    void api.get<FinancialReport>(path, {
      ...commercialRequest(workspace), signal: controller.signal,
      params: { report: "financial", part, page, id: nativeId, ...range },
    }).then(({ data }) => {
      if (valid()) {
        setResult({ scope, token: accessToken, data: data.workspace === workspace ? data : undefined });
      }
    }, () => {
      if (valid()) {
        setResult({ scope, token: accessToken });
      }
    });
    return () => controller.abort();
  }, [open, authorized, accessToken, workspace, online, administrator, customerId, part, page, nativeId, range, scope]);

  const navigate = (tab: string, id?: string) => {
    setPart(tab);
    setNativeId(id);
    setPage(1);
  };
  const current = authorized && online && workspace && result?.scope === scope &&
    result?.token === accessToken ? result : undefined;
  const data = current?.data;
  const coverage = typeof data?.coverage === "object" ? data.coverage : undefined;
  return (
    <section className="my-4 rounded-xl border border-gray-200 bg-white p-4 text-sm text-gray-900">
      <button type="button" className="w-full text-left font-semibold" aria-expanded={open}
        onClick={() => { request.current = null; setRevision(revision + 1); setOpen(!open); }}>
        {customerId ? "Customer finances" : administrator ? "Company financial overview" : "Customer financial overview"}
      </button>
      {open && <div className="mt-3 space-y-3">
        <nav aria-label="Financial report" className="flex flex-wrap gap-2">
          {(customerId ? ["overview", "bills", "vouchers"] : ["overview", "customers"]).map((tab) => (
            <button type="button" key={tab} aria-pressed={part === tab} className="rounded border px-2 py-1 capitalize"
              onClick={() => navigate(tab)}>{tab === "vouchers" ? "Receipts and payments" : tab}</button>
          ))}
          <button type="button" className="rounded border px-2 py-1" onClick={() => setRevision(revision + 1)}>Refresh</button>
        </nav>
        <form className="flex flex-wrap items-end gap-2" onSubmit={(event) => {
          event.preventDefault();
          const fields = new FormData(event.currentTarget);
          setRange({ from: String(fields.get("from")), to: String(fields.get("to")) });
          setPage(1);
        }}>
          <label>From <input name="from" type="date" required className="rounded border p-1" /></label>
          <label>To <input name="to" type="date" required className="rounded border p-1" /></label>
          <button type="submit" className="rounded border px-2 py-1">Apply dates</button>
        </form>
        {!data && <p role="status">{!authorized || !workspace || !online || current
          ? "Financial data unavailable. Reconnect and refresh to verify access." : "Loading financial data…"}</p>}
        {data && data.mode !== "TALLY" && <p>Financial data unavailable in this workspace.</p>}
        {data?.mode === "TALLY" && <>
          {data.period && <p>Activity period {data.period.from} to {data.period.to}</p>}
          {coverage && <p>{coverage.verified_outstanding} of {coverage.customers} customers have verified outstanding.
            {coverage.outstanding_scope === "COVERED_SUBTOTAL" && " Showing a covered subtotal."}
            {coverage.activity_scope !== "COMPLETE" && " Activity coverage is incomplete."}</p>}
          {coverage?.bill_scope === "COVERED_SUBTOTAL" && <p>Pending bills reflect the captured observations.</p>}
          {!data.currencies?.length && !data.results?.length && data.availability === "UNAVAILABLE" && <p>No verified amounts are available.</p>}
          {data.verified_zero_bills && <><p>{data.verified_zero_bills.currency
            ? `Verified outstanding ${data.verified_zero_bills.currency === "INR" ? "₹" : `${data.verified_zero_bills.currency} `}0.00`
            : "No outstanding bills or bill credits in this Tally snapshot."}</p>
            <SourceLine source={data.verified_zero_bills} /></>}
          {data.bill_tracking === "NON_BILL_WISE" && <p>This ledger does not track bills individually.</p>}
          {data.ledger_outstandings && <div>
            <p>{data.ledger_outstandings.report_scope === "NAMED_BILLS_ONLY"
              ? "Named bills reported by Tally" : "Amounts reported by Tally for this ledger"}</p>
            <p>Debit {data.ledger_outstandings.currency} {data.ledger_outstandings.receivable}
              {" · Credit "}{data.ledger_outstandings.currency} {data.ledger_outstandings.credit}</p>
            {data.ledger_outstandings.on_account_receivable != null
              ? <p>On account · Debit {data.ledger_outstandings.on_account_receivable}
                {" · Credit "}{data.ledger_outstandings.on_account_credit}</p>
              : <p>On-account amounts unavailable</p>}
            <SourceLine source={data.ledger_outstandings.source} />
          </div>}
          <AmountList rows={data.currencies ?? []} />
          {data.ledger_balance?.map((line) => <div key={line.source.capture_id}>
            <p>Closing balance {line.closing_amount == null ? "unavailable" : `${line.currency} ${line.closing_amount}`}</p>
            <SourceLine source={line.source} />
            <p>{line.opening?.basis === "RETAINED_OBSERVATION" ? "Retained opening observation" : "Opening balance"}
              {" "}{line.opening ? `${line.currency} ${line.opening.amount}` : "unavailable"}</p>
            {line.opening && <SourceLine source={line.opening.source} />}
          </div>)}
          {Object.entries(data.sources ?? {}).filter(([metric]) => metrics[metric]).map(([metric, sources]) => (
            <div key={metric}><span>{metrics[metric]}</span>{sources.map((source) => <SourceLine key={source.capture_id} source={source} />)}</div>
          ))}
          {!!data.held_count && <p>Some voucher evidence is held for verification.</p>}
          {data.results?.map((row) => <article className="border-t pt-2" key={row.id ?? row.snapshot_row_id ?? row.bill_guid ?? row.voucher_guid}>
            {row.id && <Link className="font-semibold underline"
              href={`${administrator ? "/admin/users" : "/agent"}/customers/${row.id}`}>{row.name}</Link>}
            {row.currencies && <AmountList rows={row.currencies} />}
            {row.id && !row.currencies?.length && <p>Financial evidence unavailable.</p>}
            {(row.bill_guid || row.snapshot_row_id) && <><p>{row.bill_reference} · {row.is_advance ? "Advance" : row.status} · {row.currency} {row.pending_amount}</p>
              {row.original_amount != null && <p>Original {row.currency} {row.original_amount}</p>}
              <p>Bill date {row.bill_date ?? "unavailable"} · Due {row.due_date ?? "unavailable"}</p>
              {row.aging_bucket && <p>Aging {row.aging_bucket.toLowerCase().replaceAll("_", " ")}</p>}
              {row.settlement_observations?.map((settlement, index) => <p key={`${settlement.voucher_guid}:${index}`}>
                {settlement.voucher_number} · {settlement.voucher_date} · {settlement.currency} {settlement.amount}
              </p>)}</>}
            {row.voucher_guid && <><p>{row.voucher_number} · {row.category?.replaceAll("_", " ")} · {row.state} · {row.voucher_date}</p>
              <p>Customer posting {row.currency} {row.customer_posting_amount}</p>
              {row.source_voucher_amount != null && <p>Source voucher amount {row.currency} {row.source_voucher_amount}</p>}</>}
            {row.document_ref && customerId && workspace && (
              <ImportedVoucher key={`${scope}:${row.document_ref.version}`}
                row={row.document_ref} customer={customerId} workspace={workspace} />
            )}
            {row.source && <SourceLine source={row.source} />}
            {row.allocation_coverage === "VOUCHER_OBSERVATIONS" && !!row.allocation_observations?.length && <details>
              <summary className="cursor-pointer">Bill allocations</summary>
              {row.allocation_observations.map((allocation, index) => <p key={index}>
                {[allocation.bill_reference, allocation.bill_type, `${allocation.currency} ${allocation.amount}`,
                  allocation.due_date && `Due ${allocation.due_date}`]
                  .filter(Boolean).join(" · ")}
              </p>)}
            </details>}
            {row.allocations?.map((allocation) => <div key={`${allocation.voucher_guid ?? ""}:${allocation.source_id}`}>
              {allocation.classification.replaceAll("_", " ")} · {row.currency} {allocation.amount}
              {row.voucher_guid && allocation.bill_guid && <button type="button" className="ml-2 underline"
                onClick={() => navigate("bills", allocation.bill_guid)}>View bill</button>}
              {row.bill_guid && allocation.voucher_guid && <button type="button" className="ml-2 underline"
                onClick={() => navigate("vouchers", allocation.voucher_guid)}>View voucher</button>}
            </div>)}
          </article>)}
          <div className="flex gap-2">
            {data.previous && <button type="button" className="rounded border px-2 py-1" onClick={() => setPage(page - 1)}>Previous</button>}
            {data.next && <button type="button" className="rounded border px-2 py-1" onClick={() => setPage(page + 1)}>Next</button>}
          </div>
        </>}
      </div>}
    </section>
  );
}

"use client";

import Link from "next/link";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";
import { useAuth } from "@/context/AuthContext";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";

type Amounts = { currency: string } & Record<string, string | undefined>;
type Source = { capture_id: string; report: string; freshness: string; source_as_of: string; accounting_as_of?: string };
type Row = {
  id?: number;
  name?: string;
  currencies?: Amounts[];
  bill_guid?: string;
  snapshot_row_id?: string;
  bill_reference?: string;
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
  source?: Source;
};
type FinancialReport = {
  workspace: string;
  mode: string | null;
  availability?: string;
  coverage?: string | { customers: number; verified_outstanding: number; outstanding_scope: string; activity_scope: string; bill_scope?: string };
  verified_zero_bills?: Source;
  diagnostics?: { code: string; action: string }[];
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
  return <small className="block text-gray-600">
    {source.report.replaceAll("_", " ")} · {source.freshness.toLowerCase()} · captured {source.source_as_of}
    {source.accounting_as_of && ` · accounting date ${source.accounting_as_of}`}
  </small>;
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
    const stopEvents = syncClient.subscribe((event) => {
      if (["customer", "agent", "financial"].includes(event.entity)) invalidate();
    });
    const stopResync = syncClient.onResync(invalidate);
    const stopConnectivity = subscribeConnectivity(invalidate);
    window.addEventListener("focus", invalidate);
    return () => {
      stopEvents();
      stopResync();
      stopConnectivity();
      window.removeEventListener("focus", invalidate);
    };
  }, [open]);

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
          {data.diagnostics?.map((item) => <p key={item.code} className="text-gray-700">{item.action}</p>)}
          {!data.currencies?.length && !data.results?.length && data.availability === "UNAVAILABLE" && <p>No verified amounts are available.</p>}
          {data.verified_zero_bills && <><p>No outstanding bills or bill credits in this Tally snapshot.</p>
            <SourceLine source={data.verified_zero_bills} /></>}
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
            {(row.bill_guid || row.snapshot_row_id) && <><p>{row.bill_reference} · {row.status} · {row.currency} {row.pending_amount}</p>
              <p>Bill date {row.bill_date ?? "unavailable"} · Due {row.due_date ?? "unavailable"}</p>
              {row.aging_bucket && <p>Aging {row.aging_bucket.toLowerCase().replaceAll("_", " ")}</p>}</>}
            {row.voucher_guid && <><p>{row.voucher_number} · {row.category?.replaceAll("_", " ")} · {row.state} · {row.voucher_date}</p>
              <p>Customer posting {row.currency} {row.customer_posting_amount}</p>
              <p>Source voucher amount {row.currency} {row.source_voucher_amount}</p></>}
            {row.source && <SourceLine source={row.source} />}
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

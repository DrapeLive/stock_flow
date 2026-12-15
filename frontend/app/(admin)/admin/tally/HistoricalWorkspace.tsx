"use client";

import { useState } from "react";
import { TallyVoucherContents, type VoucherDocument } from "@/components/pages/agent/FinancialPanel";
import { useTallyRead } from "./health";

const components = {
  LEDGER_BALANCE: { label: "Ledger balances", part: "balances" },
  OUTSTANDING: { label: "Outstanding balances", part: "balances" },
  VOUCHER_HISTORY: { label: "Vouchers", part: "vouchers" },
} as const;

type Component = keyof typeof components;
type Capture = { capture_id: string; accounting_as_of: string; period_start?: string; period_end?: string };
type Row = Partial<Capture> & {
  connection_id?: number; name?: string; id?: number; customer?: string; status?: string; dispatched_at?: string;
  invoices?: { invoice_number: string; total: string }[];
  ledger_name?: string; signed_amount?: string; opening_amount?: string; currency?: string;
  receivable?: string; credit?: string; on_account_receivable?: string; on_account_credit?: string;
  report_scope?: string; bill_reference?: string; pending_amount?: string; bill_date?: string; due_date?: string;
  aging_bucket?: string; voucher_number?: string; voucher_type?: string; voucher_date?: string; state?: string;
  version_id?: number;
  postings?: { ledger_name?: string; amount: string; currency?: string }[];
};
type Archive = { workspace: string; results?: Row[]; previous: string | null; next: string | null; document?: VoucherDocument };

export default function HistoricalWorkspace({ dataset }: { dataset: number }) {
  const [open, setOpen] = useState(false);
  const [connection, setConnection] = useState<number>();
  const [component, setComponent] = useState<Component>("LEDGER_BALANCE");
  const [capture, setCapture] = useState<string>();
  const [view, setView] = useState("captures");
  const [version, setVersion] = useState<number>();
  const [page, setPage] = useState(1);
  const changeView = (value: string) => { setView(value); setPage(1); };
  const part = connection === undefined ? "generations" : view;
  const query = new URLSearchParams({ report: "archive", part, dataset: String(dataset), page: String(page), page_size: "15" });
  if (connection !== undefined) {
    query.set("connection", String(connection));
    query.set("component", component);
  }
  if (capture) query.set("capture", capture);
  if (part === "voucher_document" && version !== undefined) query.set("version", String(version));
  const result = useTallyRead<Archive>(open ? "/api/tally/outstanding/summary/" : null, query.toString());
  const document = result.data?.document;
  return <details className="space-y-3 rounded border p-3" onToggle={(event) => setOpen(event.currentTarget.open)}>
    <summary className="cursor-pointer font-semibold">Historical records</summary>
    <p>Read-only records from this company.</p>
    {connection !== undefined && <div className="flex flex-wrap gap-3">
      <button type="button" onClick={() => { setConnection(undefined); setCapture(undefined); changeView("captures"); }}>Choose company record</button>
      <button type="button" onClick={() => { setCapture(undefined); changeView("orders"); }}>Orders, dispatches and invoices</button>
      <label>Financial report <select className="rounded border p-1" value={component} onChange={(event) => {
        setComponent(event.target.value as Component); setCapture(undefined); changeView("captures");
      }}>{Object.entries(components).map(([key, { label }]) => <option key={key} value={key}>{label}</option>)}</select></label>
      <button type="button" onClick={() => { setCapture(undefined); changeView("captures"); }}>Choose reporting date</button>
      {part === "voucher_document" && <button type="button" onClick={() => changeView("vouchers")}>Back to vouchers</button>}
      {capture && component === "OUTSTANDING" && <>
        <button type="button" onClick={() => changeView("balances")}>Balances</button>
        <button type="button" onClick={() => changeView("bills")}>Pending bills</button>
      </>}
    </div>}
    {open && (result.pending ? <p role="status">Loading historical records…</p> : !result.data ?
      <p role="status">Historical records are unavailable. Refresh and try again.</p> : document ?
      <section aria-label="Historical voucher" className="space-y-2">
        <TallyVoucherContents document={document} />
      </section> : !result.data.results?.length ?
      <p>No verified records are available for this selection.</p> : <ul className="divide-y">
        {result.data.results.map((row, index) => <li key={row.id ?? row.capture_id ?? index} className="py-2">
          {part === "generations" && <button type="button" onClick={() => { setConnection(row.connection_id); changeView("captures"); }}>{row.name}</button>}
          {part === "captures" && <button type="button" onClick={() => { setCapture(row.capture_id); changeView(components[component].part); }}>
            {row.accounting_as_of}{row.period_start && ` · ${row.period_start} to ${row.period_end}`}
          </button>}
          {part === "orders" && <><p>Order #{row.id} · {row.customer} · {row.status}{row.dispatched_at && ` · Dispatched ${row.dispatched_at}`}</p>
            {row.invoices?.map((invoice) => <p key={invoice.invoice_number}>{invoice.invoice_number} · ₹{invoice.total}</p>)}</>}
          {part === "balances" && <><p>{row.ledger_name}</p>
            <p>{row.currency} {row.signed_amount}{row.opening_amount != null && ` · Opening ${row.opening_amount}`}
              {row.receivable != null && ` · Receivable ${row.receivable} · Credit ${row.credit}`}
              {row.on_account_receivable != null && ` · On account ${row.on_account_receivable} / ${row.on_account_credit}`}
              {row.report_scope && " · Partial coverage"}</p></>}
          {part === "bills" && <p>{row.ledger_name} · {row.bill_reference} · {row.currency} {row.pending_amount}
            {row.bill_date && ` · Bill date ${row.bill_date}`}{row.due_date && ` · Due ${row.due_date}`}
            {row.aging_bucket && ` · Aging ${row.aging_bucket.toLowerCase().replaceAll("_", " ")}`}</p>}
          {part === "vouchers" && (row.postings && row.version_id ? <button type="button"
            onClick={() => { setVersion(row.version_id); changeView("voucher_document"); }}>
            {row.voucher_number} · {row.voucher_type} · {row.voucher_date} · {row.state}
          </button> : <p>{row.voucher_number} · {row.voucher_date} · {row.state}</p>)}
        </li>)}
      </ul>)}
    {(result.data?.previous || result.data?.next) && <div className="flex gap-3">
      <button type="button" disabled={!result.data.previous} onClick={() => setPage(page - 1)}>Previous</button>
      <button type="button" disabled={!result.data.next} onClick={() => setPage(page + 1)}>Next</button>
    </div>}
  </details>;
}

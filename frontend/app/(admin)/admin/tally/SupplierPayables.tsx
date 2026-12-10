"use client";

import { useState } from "react";
import { useTallyRead } from "./health";

const root = "/api/tally/supplier-payables/";
const amounts = { gross_payable: "Gross payable", gross_debit: "Supplier debit and advances",
  on_account_payable: "On-account payable", on_account_debit: "On-account debit" } as const;
type Amounts = { currency: string } & Partial<Record<keyof typeof amounts, string>>;
type Ledger = Amounts & { id: number; name: string; opening: string; closing: string };
type Activity = {
  bill_guid?: string; bill_reference?: string; bill_date?: string; due_date?: string; status?: string;
  pending_amount?: string; aging_bucket?: string; voucher_guid?: string; voucher_number?: string; voucher_date?: string;
  state?: string; category?: string; supplier_posting_amount?: string; currency: string;
  allocations?: { source_id: string; classification: string; amount: string }[];
};
type Report = { workspace: { company_id: number; workspace: string }; availability: string;
  accounting_as_of?: string; period?: { from: string; to: string }; currencies?: Amounts[]; ledger?: Ledger;
  results?: (Ledger | Activity)[]; next?: string; previous?: string };

function Totals({ row }: { row: Amounts }) {
  return <dl className="grid grid-cols-[1fr_auto] gap-x-4">
    {Object.entries(amounts).map(([key, label]) => <div className="contents" key={key}>
      <dt>{label}</dt><dd>{row.currency} {row[key as keyof typeof amounts]}</dd>
    </div>)}
    {Object.entries(row).filter(([key]) => key.startsWith("aging_")).map(([key, amount]) => <div className="contents" key={key}>
      <dt className="capitalize">{key.replaceAll("_", " ")}</dt><dd>{row.currency} {amount}</dd>
    </div>)}
  </dl>;
}

export default function SupplierPayables() {
  const [open, setOpen] = useState(false);
  const [ledger, setLedger] = useState<number>();
  const [part, setPart] = useState("overview");
  const [page, setPage] = useState(1);
  const report = useTallyRead<Report>(open ? ledger ? `${root}${ledger}/` : root : null, `part=${part}&page=${page}`);
  const data = report.data;
  const navigate = (part: string, ledger?: number) => { setPart(part); setLedger(ledger); setPage(1); };
  return <section className="rounded-xl border bg-white p-4">
    <button className="font-semibold" aria-expanded={open} onClick={() => setOpen(!open)}>Supplier payables</button>
    {open && <div className="mt-3 space-y-3">
      <nav className="flex flex-wrap gap-3" aria-label="Supplier reports">
        <button onClick={() => navigate("overview")}>Company totals</button>
        <button onClick={() => navigate("ledgers")}>Supplier ledgers</button>
        {ledger && <>
          <button onClick={() => navigate("overview", ledger)}>Statement balances</button>
          <button onClick={() => navigate("bills", ledger)}>Bills and aging</button>
          <button onClick={() => navigate("vouchers", ledger)}>Payments and adjustments</button>
        </>}
      </nav>
      {(!data || data.availability === "UNAVAILABLE") && <p role="status">
        {report.pending ? "Loading supplier evidence…" : "Verified supplier figures are unavailable."}
      </p>}
      {data?.availability === "VERIFIED_EMPTY" && <p>The verified capture contains no suppliers.</p>}
      {data?.accounting_as_of && <p>Balances as of {data.accounting_as_of} · Activity {data.period?.from} to {data.period?.to}</p>}
      {data?.currencies?.map((row) => <Totals key={row.currency} row={row} />)}
      {data?.ledger && <div><h3 className="font-medium">{data.ledger.name}</h3>
        <p>Opening {data.ledger.currency} {data.ledger.opening} · Closing {data.ledger.currency} {data.ledger.closing}</p>
        <Totals row={data.ledger} /></div>}
      {data?.results?.map((row) => "id" in row
        ? <button key={row.id} className="block underline" onClick={() => navigate("overview", row.id)}>{row.name}</button>
        : <article key={row.voucher_guid ?? row.bill_guid} className="border-t pt-2">
          {row.bill_guid && <><p>{row.bill_reference} · {row.status} · {row.currency} {row.pending_amount}</p>
            <p>Bill date {row.bill_date} · Due date {row.due_date ?? "unavailable"}{row.aging_bucket && ` · ${row.aging_bucket.toLowerCase().replaceAll("_", " ")}`}</p></>}
          {row.voucher_guid && <><p>{row.voucher_number} · {row.category?.replaceAll("_", " ")} · {row.state} · {row.voucher_date}</p>
            <p>{row.currency} {row.supplier_posting_amount}</p>
            {row.allocations?.map((item) => <p key={item.source_id}>{item.classification.replaceAll("_", " ")} · {row.currency} {item.amount}</p>)}</>}
        </article>)}
      {data?.previous && <button onClick={() => setPage(page - 1)}>Previous</button>}
      {data?.next && <button onClick={() => setPage(page + 1)}>Next</button>}
    </div>}
  </section>;
}

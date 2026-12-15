"use client";

import { useState } from "react";
import { useAuth } from "@/context/AuthContext";
import type { DirectorySupplier } from "@/lib/sync/catalogueStore";
import { useNamedDirectory } from "@/lib/sync/useCatalogue";
import { useTallyRead } from "./health";

const root = "/api/tally/supplier-payables/";
const affectsPayables = (entity: string) => entity === "financial" || entity === "supplier";
const amounts = { gross_payable: "Gross payable", gross_debit: "Supplier debit and advances",
  on_account_payable: "On-account payable", on_account_debit: "On-account debit" } as const;
type Amounts = { currency: string } & Partial<Record<keyof typeof amounts, string>>;
type Ledger = Amounts & { id: number; name: string; opening?: string; closing?: string; report_scope?: string };
type Activity = {
  bill_guid?: string; snapshot_row_id?: string; bill_reference?: string; bill_date?: string; due_date?: string; status?: string;
  is_advance?: boolean;
  pending_amount?: string; aging_bucket?: string; voucher_guid?: string; voucher_number?: string; voucher_date?: string;
  state?: string; category?: string; supplier_posting_amount?: string; currency: string;
  allocations?: { source_id: string; classification: string; amount: string }[];
  settlement_observations?: { voucher_guid: string; voucher_number: string; voucher_date: string; amount: string; currency: string }[];
};
type Report = { workspace: { company_id: number; workspace: string }; availability: string;
  bill_tracking?: string;
  verified_zero_bills?: { currency: string };
  ledger_balance?: { name: string; currency: string; closing: string; closing_side: string; source: { accounting_as_of: string } };
  accounting_as_of?: string; period?: { from: string; to: string }; currencies?: Amounts[]; ledger?: Ledger;
  observed_ledgers?: number; results?: (Ledger | Activity)[]; next?: string; previous?: string };

function Totals({ row }: { row: Amounts }) {
  return <dl className="grid grid-cols-[1fr_auto] gap-x-4">
    {Object.entries(amounts).filter(([key]) => row[key as keyof typeof amounts] != null).map(([key, label]) => <div className="contents" key={key}>
      <dt>{label}</dt><dd>{row.currency} {row[key as keyof typeof amounts]}</dd>
    </div>)}
    {Object.entries(row).filter(([key]) => key.startsWith("aging_")).map(([key, amount]) => <div className="contents" key={key}>
      <dt className="capitalize">{key.replaceAll("_", " ")}</dt><dd>{row.currency} {amount}</dd>
    </div>)}
  </dl>;
}

export default function SupplierPayables() {
  const { user } = useAuth();
  const [open, setOpen] = useState(false);
  const [ledger, setLedger] = useState<number>();
  const [part, setPart] = useState("overview");
  const [page, setPage] = useState(1);
  const saved = useNamedDirectory<DirectorySupplier>(user, "suppliers", open && part === "ledgers" && !ledger, "", page, 50);
  const report = useTallyRead<Report>(open ? ledger ? `${root}${ledger}/` : root : null,
    `part=${part}&page=${page}`, 0, undefined, affectsPayables);
  const data = report.data;
  const scoped = data?.availability === "COVERED_SUBTOTAL";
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
          {!scoped && <button onClick={() => navigate("vouchers", ledger)}>Payments and adjustments</button>}
        </>}
      </nav>
      {(!data || data.availability === "UNAVAILABLE") && <p role="status">
        {report.pending ? "Loading supplier figures…" : "Verified outstanding amounts are unavailable."}
      </p>}
      {data?.availability === "VERIFIED_EMPTY" && <p>The verified capture contains no suppliers.</p>}
      {data?.bill_tracking === "NON_BILL_WISE" && <p>This ledger does not track bills individually.</p>}
      {data?.verified_zero_bills && part === "bills" && <p>Verified outstanding {data.verified_zero_bills.currency === "INR" ? "₹" : `${data.verified_zero_bills.currency} `}0.00</p>}
      {scoped && data.observed_ledgers !== undefined && <p>Ledger reports available for {data.observed_ledgers} suppliers. Company totals are unavailable.</p>}
      {data?.accounting_as_of && <p>Balances as of {data.accounting_as_of}{data.period && ` · Activity ${data.period.from} to ${data.period.to}`}</p>}
      {data?.ledger_balance && <div>
        {!data.ledger && <h3 className="font-medium">{data.ledger_balance.name}</h3>}
        <p>Verified ledger closing · {data.ledger_balance.currency} {data.ledger_balance.closing}
          {data.ledger_balance.closing_side === "DEBIT" ? " Dr" : data.ledger_balance.closing_side === "CREDIT" ? " Cr" : ""}
          {` · As of ${data.ledger_balance.source.accounting_as_of}`}</p>
      </div>}
      {data?.currencies?.map((row) => <Totals key={row.currency} row={row} />)}
      {data?.ledger && <div><h3 className="font-medium">{data.ledger.name}</h3>
        {data.ledger.report_scope === "NAMED_BILLS_ONLY" && <p>Named bills only. On-account amounts unavailable.</p>}
        {data.ledger.opening !== undefined && data.ledger.closing !== undefined &&
          <p>Opening {data.ledger.currency} {data.ledger.opening} · Closing {data.ledger.currency} {data.ledger.closing}</p>}
        <Totals row={data.ledger} /></div>}
      {saved && saved.count > 0 && (!data || data.availability === "UNAVAILABLE") && <>
        <p>Last synced supplier names · {new Date(saved.checkpoint.savedAt).toLocaleString()}</p>
        {saved.rows.map((row) => <button className="block underline" key={row.id}
          onClick={() => navigate("overview", row.id)}>{row.name}</button>)}
        {page > 1 && <button onClick={() => setPage(page - 1)}>Previous</button>}
        {page * 50 < saved.count && <button onClick={() => setPage(page + 1)}>Next</button>}
      </>}
      {data?.results?.map((row) => "id" in row
        ? <button key={row.id} className="block underline" onClick={() => navigate("overview", row.id)}>{row.name}</button>
        : <article key={row.voucher_guid ?? row.bill_guid ?? row.snapshot_row_id} className="border-t pt-2">
          {(row.bill_guid || row.snapshot_row_id) && <><p>{row.bill_reference} · {row.is_advance ? "Advance" : row.status} · {row.currency} {row.pending_amount}</p>
            <p>Bill date {row.bill_date} · Due date {row.due_date ?? "unavailable"}{row.aging_bucket && ` · ${row.aging_bucket.toLowerCase().replaceAll("_", " ")}`}</p>
            {row.settlement_observations?.map((settlement, index) => <p key={`${settlement.voucher_guid}:${index}`}>
              {settlement.voucher_number} · {settlement.voucher_date} · {settlement.currency} {settlement.amount}
            </p>)}</>}
          {row.voucher_guid && <><p>{row.voucher_number} · {row.category?.replaceAll("_", " ")} · {row.state} · {row.voucher_date}</p>
            <p>{row.currency} {row.supplier_posting_amount}</p>
            {row.allocations?.map((item) => <p key={item.source_id}>{item.classification.replaceAll("_", " ")} · {row.currency} {item.amount}</p>)}</>}
        </article>)}
      {data?.previous && <button onClick={() => setPage(page - 1)}>Previous</button>}
      {data?.next && <button onClick={() => setPage(page + 1)}>Next</button>}
    </div>}
  </section>;
}

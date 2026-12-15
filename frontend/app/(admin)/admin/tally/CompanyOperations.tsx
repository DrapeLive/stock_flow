"use client";

import { useEffect, useState } from "react";
import Link from "next/link";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { toastError } from "@/lib/toast";
import { MasterChoice } from "./AccountingPreferences";
import { useTallyRead } from "./health";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";

type Scope = { workspace: string; connection: number };
type Group = { id: number; name: string; customer_count: number; assignment_id: number | null; assigned_agent: number | null };
type Rule = { id: number; rule_name: string; category_filter: string; is_active: boolean };
type TaxRule = { id: number; rule_name: string; tax_kind: string; ledger_name: string; is_active: boolean };
type Job = { id: number; invoice_number: string; customer_name: string; status: string; order: number; error_message: string };
type PendingInvoice = { id: number; invoice_number: string; customer_name: string; review_status: string; order: number; total: string };
const affectsInvoicePreferences = (entity: string) => entity === "tally_configuration";

export function CompanyOperations({ workspace, connection }: Scope) {
  const [section, setSection] = useState("");
  const [tick, setTick] = useState(0);
  const [data, setData] = useState<{ section: string; groups?: Group[]; rules?: Rule[]; taxes?: TaxRule[]; jobs?: Job[]; pending?: PendingInvoice[] }>();
  const [failed, setFailed] = useState(false);
  const [jobPage, setJobPage] = useState(1);
  const [nextJobs, setNextJobs] = useState(false);
  const [group, setGroup] = useState<number>();
  const [agent, setAgent] = useState<number | null>();
  const [nested, setNested] = useState(true);
  const [name, setName] = useState("");
  const [category, setCategory] = useState("");
  const [sales, setSales] = useState<number | null>();
  const [stock, setStock] = useState<number | null>();
  const [tax, setTax] = useState({ name: "", kind: "CGST", minimum: "0", maximum: "", states: "", ledger: null as number | null });
  const [busy, setBusy] = useState(false);
  const rulePath = `/api/tally/connections/${connection}/mapping-rules/`;
  const taxPath = `/api/tally/connections/${connection}/tax-ledger-rules/`;
  useEffect(() => {
    if (!section) return;
    return subscribeSyncRefresh((event) => {
      if (section === "groups") return event.entity === "ledger_group";
      if (section === "rules" || section === "taxes") return event.entity === "tally_configuration";
      return event.entity === "invoice" || event.entity === "tally_status";
    }, async () => setTick((value) => value + 1));
  }, [section]);
  useEffect(() => {
    if (!section) return;
    const controller = new AbortController();
    const options = { ...commercialRequest(workspace), signal: controller.signal };
    const active = () => !controller.signal.aborted && workspace === captureCommercialWorkspace();
    const run = async () => {
      try {
        if (section === "groups") {
          const { data } = await api.get<{ results: Group[] }>("/api/tally/customer-groups/", { ...options, params: { connection } });
          if (active()) setData({ section, groups: data.results });
        } else if (section === "rules") {
          const { data } = await api.get<{ rules: Rule[] }>(rulePath, options);
          if (active()) setData({ section, rules: data.rules });
        } else if (section === "taxes") {
          const { data } = await api.get<{ rules: TaxRule[] }>(taxPath, options);
          if (active()) setData({ section, taxes: data.rules });
        } else if (section === "pending") {
          const { data } = await api.get<{ results: PendingInvoice[]; next?: string }>("/api/tally/invoice-sync/",
            { ...options, params: { view: "pending", page: jobPage, page_size: 25 } });
          if (active()) { setData({ section, pending: data.results }); setNextJobs(Boolean(data.next)); }
        } else {
          const { data } = await api.get<{ results: Job[]; next?: string }>("/api/tally/invoice-sync/",
            { ...options, params: { page: jobPage, page_size: 25 } });
          if (active()) { setData({ section, jobs: data.results }); setNextJobs(Boolean(data.next)); }
        }
        if (active()) setFailed(false);
      } catch { if (active()) setFailed(true); }
    };
    void run();
    return () => controller.abort();
  }, [connection, jobPage, rulePath, section, taxPath, tick, workspace]);
  const active = data?.section === section && !failed ? data : undefined;
  const selected = active?.groups?.find((row) => row.id === group);
  const scope = { workspace, connection };
  async function mutate(method: "post" | "delete", path: string, payload?: object) {
    if (busy || captureCommercialWorkspace() !== workspace) return;
    setBusy(true);
    try {
      if (method === "post") await api.post(path, payload, commercialRequest(workspace));
      else await api.delete(path, commercialRequest(workspace));
      setTick((value) => value + 1);
    } catch (error) {
      if (captureCommercialWorkspace() === workspace) toastError(error);
    } finally { setBusy(false); }
  }
  return <div className="space-y-3">
    <nav aria-label="Company accounting operations" className="flex flex-wrap gap-3">
      <button type="button" onClick={() => setSection("groups")}>Agent group assignments</button>
      <button type="button" onClick={() => setSection("rules")}>Sales mapping rules</button>
      <button type="button" onClick={() => setSection("taxes")}>GST ledger rules</button>
      <button type="button" onClick={() => { setSection("pending"); setJobPage(1); }}>Pending invoices</button>
      <button type="button" onClick={() => { setSection("jobs"); setJobPage(1); }}>Invoice queue and diagnostics</button>
    </nav>
    {failed && <p role="status">These records are unavailable for the selected workspace.</p>}
    {section === "groups" && active?.groups && <div className="space-y-2">
      <label>Customer group <select className="rounded border p-2" value={group ?? ""}
        onChange={(event) => { setGroup(Number(event.target.value) || undefined); setAgent(null); }}>
        <option value="">Select</option>
        {active.groups.map((row) => <option key={row.id} value={row.id}>{row.name} · {row.customer_count} customers</option>)}
      </select></label>
      {selected && <>
        <MasterChoice {...scope} collection="agents" label="Agent" value={agent ?? selected.assigned_agent} onChange={setAgent} />
        <label className="block"><input type="checkbox" checked={nested} onChange={(event) => setNested(event.target.checked)} /> Include nested groups</label>
        <button type="button" className="rounded border px-2 py-1" disabled={busy || !(agent ?? selected.assigned_agent)} onClick={() => {
          const target = agent ?? selected.assigned_agent;
          const replacing = Boolean(selected.assigned_agent && selected.assigned_agent !== target);
          if (replacing && !window.confirm(`Replace the assignment for ${selected.name}?`)) return;
          void mutate("post", "/api/tally/assignments/", { group, agent: target, include_nested: nested, confirm_change: replacing });
        }}>Save assignment</button>
        {selected.assignment_id && <button type="button" className="ml-3" disabled={busy}
          onClick={() => void mutate("delete", `/api/tally/assignments/${selected.assignment_id}/`)}>Remove assignment</button>}
      </>}
    </div>}
    {section === "rules" && active?.rules && <div className="space-y-2">
      {active.rules.filter((rule) => rule.is_active).map((rule) => <div key={rule.id}>{rule.rule_name} · {rule.category_filter || "All categories"}
        <button type="button" className="ml-3" disabled={busy}
          onClick={() => void mutate("delete", `${rulePath}${rule.id}/`)}>Disable rule</button></div>)}
      <form className="space-y-2" onSubmit={(event) => { event.preventDefault(); void mutate("post", `${rulePath}create/`, {
        rule_name: name.trim(), category_filter: category.trim(), ledger_id: sales, stock_master_id: stock,
        match_condition: category.trim() ? { category: category.trim() } : {}, action: {}, mode: stock ? "REQUIRED" : "OPTIONAL",
      }); }}>
        <label>Rule name <input required className="rounded border p-2" value={name} onChange={(event) => setName(event.target.value)} /></label>
        <label className="ml-2">Category <input className="rounded border p-2" value={category} onChange={(event) => setCategory(event.target.value)} /></label>
        <MasterChoice {...scope} collection="ledgers" purpose="sales_rule" label="Mapped sales ledger" value={sales} onChange={setSales} />
        <MasterChoice {...scope} collection="stock-masters" label="Mapped stock item" value={stock} onChange={setStock} />
        <button type="submit" className="rounded border px-2 py-1" disabled={busy || (!sales && !stock)}>Create mapping rule</button>
      </form>
    </div>}
    {section === "taxes" && active?.taxes && <div className="space-y-2">
      {active.taxes.filter((rule) => rule.is_active).map((rule) => <div key={rule.id}>
        {rule.rule_name} · {rule.tax_kind} · {rule.ledger_name}
        <button type="button" className="ml-3" disabled={busy}
          onClick={() => void mutate("delete", `${taxPath}${rule.id}/`)}>Disable GST rule</button>
      </div>)}
      <form className="space-y-2" onSubmit={(event) => { event.preventDefault(); void mutate("post", `${taxPath}create/`, {
        rule_name: tax.name.trim(), tax_kind: tax.kind, ledger_id: tax.ledger,
        rate_thresholds: [{ min_rate: Number(tax.minimum), max_rate: Number(tax.maximum) }],
        place_of_supply_codes: tax.states.split(",").map((code) => code.trim()).filter(Boolean),
      }); }}>
        <label>GST rule name <input required className="rounded border p-2" value={tax.name}
          onChange={(event) => setTax({ ...tax, name: event.target.value })} /></label>
        <label className="ml-2">Tax kind <select value={tax.kind} onChange={(event) => setTax({ ...tax, kind: event.target.value })}>
          {["CGST", "SGST", "UTGST", "IGST", "CESS"].map((kind) => <option key={kind}>{kind}</option>)}
        </select></label>
        <label className="block">Minimum rate <input required type="number" min="0" max="100" step="0.01"
          value={tax.minimum} onChange={(event) => setTax({ ...tax, minimum: event.target.value })} /></label>
        <label className="block">Maximum rate <input required type="number" min="0" max="100" step="0.01"
          value={tax.maximum} onChange={(event) => setTax({ ...tax, maximum: event.target.value })} /></label>
        <label className="block">Place-of-supply codes, comma separated <input className="rounded border p-1" value={tax.states}
          onChange={(event) => setTax({ ...tax, states: event.target.value })} /></label>
        <MasterChoice {...scope} collection="ledgers" purpose="tax_rule" label="Duties and taxes ledger" value={tax.ledger}
          onChange={(ledger) => setTax({ ...tax, ledger })} />
        <button type="submit" className="rounded border px-2 py-1" disabled={busy || !tax.ledger}>Create GST rule</button>
      </form>
    </div>}
    {section === "jobs" && active?.jobs && <div className="space-y-2">
      {active.jobs.length === 0 && <p>No invoice jobs in this workspace.</p>}
      {active.jobs.map((job) => <article className="border-t pt-2" key={job.id}>
        {job.order ? <Link className="font-medium underline" href={`/admin/order/status/${job.order}`}>{job.invoice_number}</Link>
          : <p className="font-medium">{job.invoice_number}</p>}
        <p>{job.customer_name} · {job.status.replaceAll("_", " ")}</p>
        {job.error_message && <p>{job.error_message}</p>}
      </article>)}
      {jobPage > 1 && <button type="button" onClick={() => setJobPage(jobPage - 1)}>Previous jobs</button>}
      {nextJobs && <button type="button" onClick={() => setJobPage(jobPage + 1)}>Next jobs</button>}
    </div>}
    {section === "pending" && active?.pending && <div className="space-y-2">
      {active.pending.length === 0 && <p>No pending invoices in this workspace.</p>}
      {active.pending.map((invoice) => <article className="border-t pt-2" key={invoice.id}>
        <Link className="font-medium underline" href={`/admin/order/status/${invoice.order}`}>{invoice.invoice_number}</Link>
        <p>{invoice.customer_name} · {invoice.review_status === "APPROVED" ? "Approved" :
          invoice.review_status === "NEEDS_CORRECTION" ? "Needs correction" : "Awaiting review"} · ₹{invoice.total}</p>
      </article>)}
      {jobPage > 1 && <button type="button" onClick={() => setJobPage(jobPage - 1)}>Previous invoices</button>}
      {nextJobs && <button type="button" onClick={() => setJobPage(jobPage + 1)}>Next invoices</button>}
    </div>}
  </div>;
}

type Preference = { workspace: { company_id: number; workspace: string }; connection: number;
  preference: { ledger_id: number } | null };
export function CustomerSalesPreference({ workspace, customer }: { workspace: string; customer: number }) {
  const [open, setOpen] = useState(false);
  const [chosen, setChosen] = useState<number | null>();
  const [revision, setRevision] = useState(0);
  const [busy, setBusy] = useState(false);
  const url = `/api/tally/customers/${customer}/sales-preference/`;
  const { data } = useTallyRead<Preference>(open ? url : null, "", revision, undefined, affectsInvoicePreferences);
  async function save() {
    if (!chosen || busy || workspace !== captureCommercialWorkspace()) return;
    setBusy(true);
    try {
      await api.patch(url, { sales_ledger_id: chosen }, commercialRequest(workspace));
      setChosen(undefined);
      setRevision((value) => value + 1);
    } catch (error) { toastError(error); }
    finally { setBusy(false); }
  }
  return <details className="rounded border p-3" onToggle={(event) => setOpen(event.currentTarget.open)}>
    <summary>Customer sales ledger preference</summary>
    {open && (data ? <div className="mt-2 space-y-2">
      <MasterChoice workspace={workspace} connection={data.connection} collection="ledgers" purpose="sales_rule"
        label="Preferred sales ledger" value={chosen ?? data.preference?.ledger_id} onChange={setChosen} />
      <button type="button" disabled={!chosen || busy} onClick={() => void save()}>Save preference</button>
    </div> : <p>Preference unavailable in this workspace.</p>)}
  </details>;
}

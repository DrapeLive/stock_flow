"use client";

import { useEffect, useState, type FormEvent } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { toastError } from "@/lib/toast";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";

type Choice = { id: number; name: string };
type Tax = { ledger_id: number; kind: string; rate: string };
type Rule = {
  id?: string; name: string; supply: string; treatment: string; rate: string;
  sales_ledger_id: number; voucher_type_id: number; voucher_class: string; taxes: Tax[];
  registration_id: number | null; starts_on: string | null; ends_on: string | null;
  invoice_representation?: "ACCOUNTING" | "INVENTORY" | null;
  enabled: boolean; verification?: string;
};
type Class = { name: string; sales_ledger: string; tax_ledgers: string[] };
type Settings = {
  rules: Rule[];
  default_registration_id: number | null;
  automatic: boolean;
  catalog: {
    sales_ledgers: Choice[]; voucher_types: (Choice & { classes: Class[] })[];
    tax_ledgers: Choice[]; registrations: (Choice & { gstin: string })[];
  };
};

const emptyRule: Rule = { name: "", supply: "INTRASTATE", treatment: "TAXABLE", rate: "",
  sales_ledger_id: 0, voucher_type_id: 0, voucher_class: "", taxes: [],
  registration_id: null, starts_on: null, ends_on: null, enabled: true };
const field = "mt-1 block w-full rounded border p-2";
const treatments = { TAXABLE: "Taxable", UNREGISTERED: "Unregistered", COMPOSITION: "Composition",
  EXEMPT: "Exempt", NIL: "Nil rated", NON_GST: "Non-GST" };
const zeroTax = new Set(["EXEMPT", "NIL", "NON_GST"]);

export function SalesRules({ workspace, connection }: { workspace: string; connection: number }) {
  const path = `/api/tally/connections/${connection}/sales-rules/`;
  const [data, setData] = useState<Settings>();
  const [pending, setPending] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const [failed, setFailed] = useState(false);
  const [draft, setDraft] = useState<Rule>();
  useEffect(() => subscribeSyncRefresh(event => event.entity === "tally_configuration" &&
    event.entity_id === String(connection), async () => setRefresh(value => value + 1)), [connection]);

  useEffect(() => {
    const controller = new AbortController();
    const current = () => !controller.signal.aborted && captureCommercialWorkspace() === workspace;
    void api.get<Settings>(path, { ...commercialRequest(workspace), signal: controller.signal })
      .then(({ data }) => { if (current()) { setData(data); setFailed(false); } })
      .catch(() => { if (current()) setFailed(true); });
    return () => controller.abort();
  }, [path, refresh, workspace]);

  async function save(payload: object, id?: string, preferences = false) {
    if (pending || workspace !== captureCommercialWorkspace()) return;
    setPending(true);
    try {
      if (id || preferences) await api.patch(id ? `${path}${id}/` : path, payload, commercialRequest(workspace));
      else await api.post(path, payload, commercialRequest(workspace));
      if (!preferences) setDraft(undefined);
      setRefresh((value) => value + 1);
    } catch (error) {
      toastError(error);
    } finally {
      setPending(false);
    }
  }

  if (!data) return failed ? <button type="button" onClick={() => setRefresh((n) => n + 1)}>Retry Sales rules</button>
    : <p role="status">Loading Sales rules…</p>;
  const catalog = data.catalog;
  const classes = catalog.voucher_types.find((row) => row.id === draft?.voucher_type_id)?.classes ?? [];
  const taxKinds = !draft?.rate || Number(draft.rate) === 0 ? []
    : draft.supply === "INTRASTATE" ? ["CGST", "SGST"] : ["IGST"];

  function setClass(name: string) {
    if (!draft) return;
    const selected = classes.find((row) => row.name === name);
    const sales = selected && catalog.sales_ledgers.filter((row) => row.name === selected.sales_ledger);
    setDraft({ ...draft, voucher_class: name, sales_ledger_id: sales && sales.length === 1 ? sales[0].id : draft.sales_ledger_id });
  }

  function submit(event: FormEvent) {
    event.preventDefault();
    if (!draft) return;
    const { id, name, supply, treatment, rate, sales_ledger_id, voucher_type_id, voucher_class, registration_id,
      starts_on, ends_on, enabled } = draft;
    void save({ name, supply, treatment, rate, sales_ledger_id, voucher_type_id, voucher_class, registration_id,
      starts_on, ends_on, enabled, invoice_representation: draft.invoice_representation ?? null, taxes: taxKinds.map((kind) => ({
        kind, ledger_id: draft.taxes.find((tax) => tax.kind === kind)?.ledger_id,
        rate: (Number(rate) / taxKinds.length).toFixed(2),
      })) }, id);
  }

  return <div className="space-y-4">
    <section className="space-y-2" aria-label="General preferences">
      <label className="block">GST registration
        <select className={field} disabled={pending} value={data.default_registration_id ?? ""}
          onChange={(event) => void save({ registration_id: Number(event.target.value) }, undefined, true)}>
          <option value="" disabled>Select an imported GST registration</option>
          {catalog.registrations.map((row) => <option key={row.id} value={row.id}>{row.name} · {row.gstin}</option>)}
        </select>
      </label>
      <label className="flex gap-2"><input type="checkbox" checked={data.automatic} disabled={pending}
        onChange={(event) => void save({ automatic: event.target.checked }, undefined, true)} />Automatic Optional import</label>
    </section>
    <section className="space-y-2" aria-label="Sales rules">
      <div className="flex justify-between">
        <h3 className="font-semibold">Sales rules</h3>
        <button type="button" disabled={pending} onClick={() => setDraft(emptyRule)} className="underline">Add Sales rule</button>
      </div>
      {data.rules.map((rule) => <div key={rule.id} className="flex flex-wrap items-center gap-3 rounded border p-2">
        <span className="mr-auto">{rule.name} · {rule.supply === "INTRASTATE" ? "Intrastate" : "Interstate"} · {rule.rate}% GST · {
          rule.verification === "VERIFIED" ? "Verified" : rule.enabled ? "Checks on invoice" : "Disabled"}</span>
        <button type="button" disabled={pending} className="underline" onClick={() => setDraft(rule)}>Edit rule</button>
        {rule.enabled && <button type="button" disabled={pending} className="underline"
          onClick={() => void save({ enabled: false }, rule.id)}>Disable rule</button>}
      </div>)}
      {draft && <form onSubmit={submit} className="space-y-3 rounded border p-3">
        <label className="block">Rule name<input className={field} required maxLength={100} value={draft.name}
          onChange={(event) => setDraft({ ...draft, name: event.target.value })} /></label>
        <div className="grid gap-3 sm:grid-cols-2">
          <label>Supply type<select className={field} value={draft.supply}
            onChange={(event) => setDraft({ ...draft, supply: event.target.value })}>
            <option value="INTRASTATE">Intrastate</option><option value="INTERSTATE">Interstate</option>
          </select></label>
          <label>GST treatment<select className={field} value={draft.treatment}
            onChange={(event) => {
              const treatment = event.target.value;
              setDraft({ ...draft, treatment, rate: zeroTax.has(treatment) ? "0" : draft.rate });
            }}>
            {Object.entries(treatments).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select></label>
          <label>Total GST rate (%)<input className={field} type="number" min="0" max="100" step="0.01" required
            value={draft.rate} disabled={zeroTax.has(draft.treatment)}
            onChange={(event) => setDraft({ ...draft, rate: event.target.value })} /></label>
          <label>GST registration scope<select className={field} value={draft.registration_id ?? ""}
            onChange={(event) => setDraft({ ...draft, registration_id: Number(event.target.value) || null })}>
            <option value="">Company default</option>
            {catalog.registrations.map((row) => <option value={row.id} key={row.id}>{row.name} · {row.gstin}</option>)}
          </select></label>
          <label>Invoice mode<select className={field} value={draft.invoice_representation ?? ""}
            onChange={(event) => {
              const mode = event.target.value as Rule["invoice_representation"] | "";
              setDraft({ ...draft, invoice_representation: mode || null,
                voucher_class: mode === "ACCOUNTING" ? "" : draft.voucher_class });
            }}>
            <option value="">Company default</option>
            <option value="ACCOUNTING">Accounting Invoice</option>
            <option value="INVENTORY">Item Invoice</option>
          </select></label>
          <label>Voucher type<select className={field} required value={draft.voucher_type_id || ""}
            onChange={(event) => setDraft({ ...draft, voucher_type_id: Number(event.target.value), voucher_class: "" })}>
            <option value="">Select a voucher type</option>
            {catalog.voucher_types.map((row) => <option value={row.id} key={row.id}>{row.name}</option>)}
          </select></label>
          <label>Voucher class<select className={field} value={draft.voucher_class} disabled={draft.invoice_representation === "ACCOUNTING"}
            onChange={(event) => setClass(event.target.value)}>
            <option value="">No class</option>
            {classes.map((row) => <option key={row.name}>{row.name}</option>)}
          </select></label>
          <label>Sales ledger<select className={field} required value={draft.sales_ledger_id || ""}
            onChange={(event) => setDraft({ ...draft, sales_ledger_id: Number(event.target.value) })}>
            <option value="">Select a Sales ledger</option>
            {catalog.sales_ledgers.map((row) => <option value={row.id} key={row.id}>{row.name}</option>)}
          </select></label>
          {taxKinds.map((kind) => <label key={kind}>{kind} ledger<select className={field} required
            value={draft.taxes.find((row) => row.kind === kind)?.ledger_id ?? ""}
            onChange={(event) => setDraft({ ...draft, taxes: [...draft.taxes.filter((row) => row.kind !== kind),
              { kind, ledger_id: Number(event.target.value), rate: "" }] })}>
            <option value="">Select a GST ledger</option>
            {catalog.tax_ledgers.map((row) => <option value={row.id} key={row.id}>{row.name}</option>)}
          </select></label>)}
          <label>Effective from<input className={field} type="date" value={draft.starts_on ?? ""}
            onChange={(event) => setDraft({ ...draft, starts_on: event.target.value || null })} /></label>
          <label>Effective until<input className={field} type="date" value={draft.ends_on ?? ""}
            onChange={(event) => setDraft({ ...draft, ends_on: event.target.value || null })} /></label>
        </div>
        <label className="flex gap-2"><input type="checkbox" checked={draft.enabled}
          onChange={(event) => setDraft({ ...draft, enabled: event.target.checked })} />Enabled</label>
        <button type="submit" className="rounded border px-3 py-2" disabled={pending}>Save rule</button>
        <button type="button" className="ml-2 underline" onClick={() => setDraft(undefined)}>Cancel</button>
      </form>}
    </section>
  </div>;
}

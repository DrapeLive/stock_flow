"use client";

import { useEffect, useState } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { toastError } from "@/lib/toast";
import { useTallyRead } from "./health";

type Option = { id: number; name?: string; display_name?: string; username?: string; gstin?: string };
type Page = { results: Option[]; next?: string; previous?: string };
type LookupProps = { workspace: string; connection: number };
type Tax = { ledger_id: number | null; kind: string; rate: string };
type Config = {
  sales_ledger_id?: number; voucher_type_id?: number; optional_voucher_type_id?: number; unit_id?: number;
  gst_registration_id?: number | null; ledger_group_id?: number | null; tax_ledgers?: Tax[];
  invoice_representation?: string; invoice_tax_mode?: string; invoice_stock_master_id?: number; invoice_stock_catalog_id?: string;
  supplier_state?: string; supplier_state_code?: string; supplier_gstin?: string; optional_voucher_enabled?: boolean;
  invoice_approval_policy?: string; tally_stock_deduction_allowed?: boolean; unit?: string;
};
export type AccountingConnection = { id: number; name: string; accounting_config: Config;
  auto_invoice_sync_enabled?: boolean; installed_optional_preparation?: boolean; hosted_invoice_draft_enabled?: boolean };

export function MasterChoice({ workspace, connection, collection, label, value, onChange, purpose }: LookupProps & {
  collection: string; label: string; value?: number | null; onChange: (id: number | null) => void; purpose?: string;
}) {
  const [search, setSearch] = useState("");
  const [page, setPage] = useState(1);
  const [result, setResult] = useState<{ key: string; data?: Page }>();
  const key = JSON.stringify([workspace, connection, collection, purpose, search, page]);
  useEffect(() => {
    const abort = new AbortController();
    const delay = setTimeout(() => void api.get<Page | Option[]>(`/api/tally/${collection}/`, {
      ...commercialRequest(workspace), signal: abort.signal,
      params: { connection, purpose, search, page, page_size: 50 },
    }).then(({ data }) => {
      if (!abort.signal.aborted && workspace === captureCommercialWorkspace()) {
        setResult({ key, data: Array.isArray(data) ? { results: data } : data });
      }
    }).catch(() => { if (!abort.signal.aborted) setResult({ key }); }), search ? 250 : 0);
    return () => { clearTimeout(delay); abort.abort(); };
  }, [collection, connection, key, page, purpose, search, workspace]);
  const current = result?.key === key ? result.data : undefined;
  const options = current?.results ?? [];
  return <div className="grid gap-1">
    <input aria-label={`Search ${label.toLowerCase()}`} type="search" placeholder={`Search ${label.toLowerCase()}`}
      className="rounded border p-2" value={search} onChange={(event) => { setSearch(event.target.value); setPage(1); }} />
    <label>{label} <select className="max-w-full rounded border p-2" value={value ?? ""}
      onChange={(event) => onChange(event.target.value ? Number(event.target.value) : null)}>
      <option value="">Select</option>
      {value && !options.some((item) => item.id === value) && <option value={value}>Current selection</option>}
      {options.map((row) => <option key={row.id} value={row.id}>
        {[row.name || row.display_name || row.username, row.gstin].filter(Boolean).join(" · ")}
      </option>)}
    </select></label>
    {result?.key === key && !result.data && <p role="status">Options unavailable.</p>}
    {(current?.previous || current?.next) && <div className="space-x-3">
      {current.previous && <button type="button" onClick={() => setPage(page - 1)}>Previous</button>}
      {current.next && <button type="button" onClick={() => setPage(page + 1)}>Next</button>}
    </div>}
  </div>;
}

export function AccountingPreferences({ workspace, book, onSaved }: { workspace: string; book: AccountingConnection; onSaved: () => void }) {
  const [config, setConfig] = useState(book.accounting_config);
  const [automatic, setAutomatic] = useState(book.auto_invoice_sync_enabled ?? false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");
  const hosted = book.hosted_invoice_draft_enabled;
  const standardOptional = !hosted && !book.installed_optional_preparation;
  const lookup = { workspace, connection: book.id };
  const setField = <K extends keyof Config>(field: K, value: Config[K]) => setConfig((prior) => ({ ...prior, [field]: value }));
  const taxRows = config.tax_ledgers ?? [];
  async function save() {
    if (busy || workspace !== captureCommercialWorkspace()) return;
    setBusy(true);
    setMessage("");
    try {
      const { data } = await api.patch<{ ready: boolean }>(`/api/tally/connections/${book.id}/`, {
        invoice_representation: config.invoice_representation || "ACCOUNTING",
        invoice_stock_master_id: config.invoice_stock_master_id ?? null,
        ...(hosted && { invoice_stock_catalog_id: config.invoice_stock_catalog_id ?? null }),
        invoice_tax_mode: config.invoice_tax_mode,
        voucher_type_id: config.voucher_type_id,
        sales_ledger_id: config.sales_ledger_id,
        unit_id: config.unit_id, unit: config.unit,
        gst_registration_id: config.gst_registration_id,
        supplier_gstin: config.supplier_gstin,
        supplier_state: config.supplier_state,
        supplier_state_code: config.supplier_state_code,
        ledger_group_id: config.ledger_group_id,
        optional_voucher_enabled: config.optional_voucher_enabled ?? false,
        tax_ledgers: taxRows,
        ...(standardOptional && {
          optional_voucher_type_id: config.optional_voucher_type_id ?? config.voucher_type_id,
          invoice_approval_policy: config.optional_voucher_enabled ? config.invoice_approval_policy : "MANUAL",
          auto_invoice_sync_enabled: Boolean(config.optional_voucher_enabled && automatic),
          tally_stock_deduction_allowed: config.tally_stock_deduction_allowed ?? false,
        }),
      }, commercialRequest(workspace));
      if (workspace === captureCommercialWorkspace()) {
        setMessage(data.ready ? "Accounting preferences saved." : "Preferences saved. Review invoice readiness.");
        onSaved();
      }
    } catch (error) {
      if (workspace === captureCommercialWorkspace()) toastError(error);
    } finally { setBusy(false); }
  }
  return <form className="space-y-3" onSubmit={(event) => { event.preventDefault(); void save(); }}>
    <MasterChoice {...lookup} collection="ledgers" purpose="sales_rule" label="Default sales ledger"
      value={config.sales_ledger_id} onChange={(id) => setField("sales_ledger_id", id ?? undefined)} />
    <MasterChoice {...lookup} collection="voucher-types" label="Default sales voucher type"
      value={config.voucher_type_id} onChange={(id) => setField("voucher_type_id", id ?? undefined)} />
    <MasterChoice {...lookup} collection="gst-registrations" label="GST registration"
      value={config.gst_registration_id} onChange={(id) => setConfig((prior) => ({ ...prior, gst_registration_id: id,
        ...(!id && { supplier_gstin: "", supplier_state: "", supplier_state_code: "" }) }))} />
    <MasterChoice {...lookup} collection="groups" label="Customer parent group" value={config.ledger_group_id}
      onChange={(id) => setField("ledger_group_id", id)} />
    <MasterChoice {...lookup} collection="units" label="Unit mapping" value={config.unit_id}
      onChange={(id) => setConfig((prior) => ({ ...prior, unit_id: id ?? undefined, unit: "" }))} />
    <fieldset className="space-y-2"><legend className="font-medium">GST ledgers</legend>
      {taxRows.map((tax, index) => <div className="space-y-2 rounded border p-2" key={index}>
        <MasterChoice {...lookup} collection="ledgers" purpose="tax_rule" label={`GST ledger ${index + 1}`} value={tax.ledger_id}
          onChange={(ledger_id) => setField("tax_ledgers", taxRows.map((row, i) => i === index ? { ...row, ledger_id } : row))}/>
        <label>Tax type <select value={tax.kind} onChange={(event) => setField("tax_ledgers",
          taxRows.map((row, i) => i === index ? { ...row, kind: event.target.value } : row))}>
          {["CGST", "SGST", "UTGST", "IGST", "CESS"].map((kind) => <option key={kind}>{kind}</option>)}
        </select></label>
        <label className="ml-3">Rate % <input type="number" min="0.01" max="100" step="0.01" required className="w-24 rounded border"
          value={tax.rate} onChange={(event) => setField("tax_ledgers",
            taxRows.map((row, i) => i === index ? { ...row, rate: event.target.value } : row))} /></label>
        <button className="ml-3" type="button" onClick={() => setField("tax_ledgers", taxRows.filter((_, i) => i !== index))}>Remove tax row</button>
      </div>)}
      <button className="rounded border px-2 py-1" type="button"
        onClick={() => setField("tax_ledgers", [...taxRows, { ledger_id: null, kind: "IGST", rate: "" }])}>Add GST ledger</button>
    </fieldset>
    <label className="block"><input type="checkbox" checked={Boolean(config.optional_voucher_enabled)}
      onChange={(event) => setField("optional_voucher_enabled", event.target.checked)} /> Enable Optional Sales preparation</label>
    {standardOptional && config.optional_voucher_enabled && <>
      <MasterChoice {...lookup} collection="voucher-types" label="Optional Sales voucher type"
        value={config.optional_voucher_type_id ?? config.voucher_type_id}
        onChange={(id) => setField("optional_voucher_type_id", id ?? undefined)} />
      <label className="block">Invoice approval <select value={config.invoice_approval_policy ?? "MANUAL"}
        onChange={(event) => setField("invoice_approval_policy", event.target.value)}>
        <option value="MANUAL">Manual review</option><option value="AUTO">Automatic approval when eligible</option></select></label>
      <label className="block"><input type="checkbox" checked={automatic}
        onChange={(event) => setAutomatic(event.target.checked)} /> Automatically prepare eligible Optional invoices</label>
    </>}
    <button type="submit" className="rounded border px-3 py-2" disabled={busy || taxRows.some((row) => !row.ledger_id)}>
      Save accounting preferences
    </button>
    {message && <p role="status">{message}</p>}
  </form>;
}

type Schedule = { workspace: { company_id: number; workspace: string }; intervals: Record<string, number | null>;
  minimums: Record<string, number>; maximum: number };
const scheduleLabels: Record<string, string> = { master: "Master refresh", invoice_poll: "Invoice polling", ledger_poll: "Ledger polling" };
export function SchedulePreferences({ workspace, connection }: LookupProps) {
  const [revision, setRevision] = useState(0);
  const [edits, setEdits] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const url = `/api/tally/connections/${connection}/schedule/`;
  const { data } = useTallyRead<Schedule>(url, "", revision);
  async function save() {
    if (workspace !== captureCommercialWorkspace() || busy) return;
    setBusy(true);
    try {
      await api.patch(url, { intervals: Object.fromEntries(Object.entries(edits).map(([key, value]) =>
        [key, value === "" ? null : Number(value)])) }, commercialRequest(workspace));
      setEdits({});
      setRevision((value) => value + 1);
    } catch (error) { toastError(error); }
    finally { setBusy(false); }
  }
  return <form className="space-y-2" onSubmit={(event) => { event.preventDefault(); void save(); }}>
    <h3 className="font-medium">Synchronization schedule</h3>
    {data && !Object.keys(data.minimums).length && <p>Scheduled operations are held for this company.</p>}
    {Object.entries(data?.minimums ?? {}).map(([key, minimum]) => <label key={key} className="block">
      {scheduleLabels[key]} interval in seconds
      <input className="ml-2 w-24 rounded border" type="number" min={minimum} max={data?.maximum}
        placeholder="Disabled" value={edits[key] ?? data?.intervals[key] ?? ""}
        onChange={(event) => setEdits({ ...edits, [key]: event.target.value })} />
    </label>)}
    {data && Object.keys(data.minimums).length > 0 && <button type="submit" className="rounded border px-2 py-1"
      disabled={busy || !Object.keys(edits).length}>Save schedule</button>}
  </form>;
}

"use client";

import { useEffect, useState } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { AccountingPreferences, SchedulePreferences, type AccountingConnection } from "./AccountingPreferences";
import { CompanyOperations } from "./CompanyOperations";
import { SalesRules } from "./SalesRules";

type Format = "ACCOUNTING" | "INVENTORY";
type Setup = {
  invoice_representation?: Format;
  invoice_stock_master_id?: number;
  invoice_stock_master_name?: string;
  invoice_stock_catalog_id?: string;
};
type Connection = AccountingConnection & { is_enabled: boolean; retired_at: string | null; accounting_config: Setup };
type Stock = { id?: number; external_id: string; name: string; unit?: string; catalog_only?: boolean };
type StockPage = { results: Stock[]; previous: string | null; next: string | null; catalog?: boolean };
type Saved = { ready: boolean; blocking?: { message?: string; action?: string }[]; accounting_config?: Connection["accounting_config"] };

const stockKey = (row: Stock) => row.catalog_only ? row.external_id : String(row.id);

function SetupForm({ workspace, connection, onSaved }: {
  workspace: string; connection: Connection; onSaved: (configuration?: Connection["accounting_config"]) => void;
}) {
  const current = connection.accounting_config;
  const [format, setFormat] = useState<Format>(current.invoice_representation ?? "ACCOUNTING");
  const [stock, setStock] = useState(String(current.invoice_stock_master_id ?? current.invoice_stock_catalog_id ?? ""));
  const [search, setSearch] = useState("");
  const [lookup, setLookup] = useState<{ term: string; page: number; catalog?: boolean }>({ term: "", page: 1 });
  const [rows, setRows] = useState<StockPage>();
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [status, setStatus] = useState("");

  useEffect(() => {
    if (format !== "INVENTORY") return;
    const controller = new AbortController();
    const config = {
      ...commercialRequest(workspace), signal: controller.signal,
      params: {
        connection: connection.id, search: lookup.term, page: lookup.page, page_size: 50,
        ...(lookup.catalog && { catalog: "true" }),
      },
    };
    const active = () => !controller.signal.aborted && captureCommercialWorkspace() === workspace;
    async function load() {
      setLoading(true);
      try {
        let { data } = await api.get<StockPage>("/api/tally/stock-masters/", config);
        if (!lookup.catalog && !data.results.length && lookup.page === 1 && active()) {
          ({ data } = await api.get<StockPage>("/api/tally/stock-masters/", {
            ...config, params: { ...config.params, catalog: "true" },
          }));
          data = { ...data, catalog: true };
        }
        if (lookup.catalog) data = { ...data, catalog: true };
        if (active()) setRows(data);
      } catch {
        if (active()) {
          setRows(undefined);
          setStatus("Could not load stock items. Search again to retry.");
        }
      } finally {
        if (active()) setLoading(false);
      }
    }
    void load();
    return () => controller.abort();
  }, [connection.id, format, lookup, workspace]);

  async function save() {
    if (captureCommercialWorkspace() !== workspace) return;
    setSaving(true);
    setStatus("");
    try {
      const selected = format === "INVENTORY" ? stock : "";
      const master = /^[1-9]\d*$/.test(selected);
      const { data } = await api.patch<Saved>(`/api/tally/connections/${connection.id}/`, {
        invoice_representation: format,
        invoice_stock_master_id: master ? Number(selected) : null,
        invoice_stock_catalog_id: selected && !master ? selected : null,
      }, commercialRequest(workspace));
      if (captureCommercialWorkspace() === workspace) {
        setStatus(data.ready ? "Invoice setup saved." :
          data.blocking?.find((issue) => issue.action || issue.message)?.action
          ?? data.blocking?.find((issue) => issue.message)?.message
          ?? "Setup saved. Review the company’s accounting checks before sending invoices.");
        onSaved(data.accounting_config);
      }
    } catch {
      if (captureCommercialWorkspace() === workspace) {
        setStatus("Could not save invoice setup. Check the selected stock item and active company, then retry.");
      }
    } finally {
      if (captureCommercialWorkspace() === workspace) setSaving(false);
    }
  }

  const matches = rows?.results ?? [];
  const listed = matches.some((row) => stockKey(row) === stock);
  const savedStock = String(current.invoice_stock_master_id ?? current.invoice_stock_catalog_id ?? "");
  return <div className="mt-3 space-y-3">
    <p>{connection.name}</p>
    <label className="block">Invoice format <select className="rounded border p-2" value={format}
      disabled={saving} onChange={(event) => { setFormat(event.target.value as Format); setStatus(""); }}>
      <option value="ACCOUNTING">Accounting Invoice</option>
      <option value="INVENTORY">Item Invoice</option>
    </select></label>
    {format === "INVENTORY" && <>
      <form className="flex flex-wrap items-end gap-2" onSubmit={(event) => {
        event.preventDefault();
        setStatus("");
        setLookup({ term: search.trim(), page: 1 });
      }}>
        <label>Find a stock item <input type="search" className="rounded border p-2"
          value={search} onChange={(event) => setSearch(event.target.value)} /></label>
        <button type="submit" className="rounded border px-3 py-2" disabled={loading || saving}>Search</button>
      </form>
      <label className="block">Stock item <select className="max-w-full rounded border p-2" value={stock}
        disabled={saving || loading} onChange={(event) => setStock(event.target.value)}>
        <option value="">{loading ? "Loading stock items…" : "Select a stock item"}</option>
        {stock && !listed && <option value={stock}>{stock === savedStock ? current.invoice_stock_master_name || "Saved stock item" : "Selected stock item"}</option>}
        {matches.map((row) => <option key={stockKey(row)} value={stockKey(row)}>
          {row.name}{row.unit ? ` · ${row.unit}` : ""}
        </option>)}
      </select></label>
      <div className="flex gap-2">
        {rows?.previous && <button type="button" disabled={loading || saving} className="rounded border px-2 py-1"
          onClick={() => setLookup({ ...lookup, catalog: rows.catalog, page: lookup.page - 1 })}>Previous items</button>}
        {rows?.next && <button type="button" disabled={loading || saving} className="rounded border px-2 py-1"
          onClick={() => setLookup({ ...lookup, catalog: rows.catalog, page: lookup.page + 1 })}>Next items</button>}
      </div>
    </>}
    <button type="button" className="rounded border px-3 py-2" disabled={saving || (format === "INVENTORY" && !stock)}
      onClick={() => void save()}>Save invoice setup</button>
    {status && <p role="status">{status}</p>}
  </div>;
}

export default function InvoiceSetup({ workspace }: { workspace: string }) {
  const [open, setOpen] = useState(false);
  const [advanced, setAdvanced] = useState(false);
  const [refresh, setRefresh] = useState(0);
  const [connection, setConnection] = useState<Connection | null>();
  useEffect(() => {
    if (!open) return;
    const controller = new AbortController();
    const save = (value: Connection | null) => {
      if (!controller.signal.aborted && captureCommercialWorkspace() === workspace) setConnection(value);
    };
    void api.get<Connection[]>("/api/tally/connections/", {
      ...commercialRequest(workspace), signal: controller.signal,
    }).then(({ data }) => {
      const enabled = data.filter((row) => row.is_enabled && !row.retired_at);
      save(enabled.length === 1 ? enabled[0] : null);
    }).catch(() => save(null));
    return () => controller.abort();
  }, [open, refresh, workspace]);
  return <details className="rounded-xl border bg-white p-4" onToggle={(event) => setOpen(event.currentTarget.open)}>
    <summary className="cursor-pointer font-semibold">Invoice setup</summary>
    {open && (connection ? <div className="space-y-4">
      <button type="button" className="mt-3 underline" onClick={() => setAdvanced(!advanced)}>
        {advanced ? "Back to Invoice Setup" : "Advanced settings and diagnostics"}
      </button>
      {advanced ? <>
        <AccountingPreferences workspace={workspace} book={connection} onSaved={() => setRefresh((value) => value + 1)} />
        <SchedulePreferences workspace={workspace} connection={connection.id} />
        <CompanyOperations workspace={workspace} connection={connection.id} />
      </> : <><SalesRules key={connection.id} workspace={workspace} connection={connection.id} />
      <SetupForm workspace={workspace} connection={connection} onSaved={(accounting_config) => {
        if (accounting_config) setConnection({ ...connection, accounting_config });
      }} /></>}
    </div>
      : <p className="mt-3" role="status">{connection === null ? "Open a workspace with one active Tally connection." : "Loading invoice setup…"}</p>)}
  </details>;
}

"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import type { DispatchSalesLedgers } from "@/lib/api/order";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";
import { toastError } from "@/lib/toast";

type Selection = { sales_rule_id?: string; sales_ledger_id?: number; voucher_type_id?: number; voucher_class?: string };
type SalesRuleChoice = { id: string; name: string; rate: string; treatment: string; voucher_type?: string; voucher_class: string; sales_ledger?: string; selectable?: boolean; tax_ledgers?: { ledger: string; rate: string }[] };
type Preview = {
  invoice_id?: number;
  company?: string;
  customer: string;
  invoice_format?: string;
  ready: boolean;
  connection_hold?: "PAUSED" | "OFFLINE";
  preview_digest?: string;
  class_check?: { status: string; message: string; can_refresh?: boolean; refresh_connection?: number };
  options: DispatchSalesLedgers & { configured_voucher_class?: string; default_voucher_class?: string; company_sales_rules?: boolean; sales_rules?: SalesRuleChoice[]; sales_rule?: { id: string; name: string }; preferred_sales_rule_id?: string | null };
  blockers: { message?: string }[];
  subtotal: string;
  shipment_items: { item_name: string; quantity: number; piece_count: number; line_total: string }[];
  invoiceable_items?: { order_item_id: number; item_name: string; remaining_quantity: number; quantity_pieces: number }[];
  invoice?: { invoice_date: string; total: string; round_off?: { ledger: string; amount: string }; taxes: { ledger: string; amount: string }[];
    lines: { tally_stock_item_name?: string; sales_ledger?: string; quantity_pieces: number; amount: string }[] };
};
type Check = { status: string; request: number; message?: string };

export default function TallyInvoicePreparation({ orderId, onPrepared }: {
  orderId: number; onPrepared: (invoiceId: number) => void;
}) {
  const [workspace] = useState(captureCommercialWorkspace);
  const [selection, setSelection] = useState<Selection>();
  const [quantities, setQuantities] = useState<Record<number, number>>();
  const [preview, setPreview] = useState<Preview>();
  const [message, setMessage] = useState("");
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [revision, refresh] = useState(0);
  const sending = useRef(false);
  const refreshedMasters = useRef(new Set<number>());
  const url = `/api/orders/${orderId}/prepare-dispatch-invoice/`;
  const verify = `/api/orders/${orderId}/verify-tally-invoice-setup/`;
  useEffect(() => subscribeSyncRefresh(event => event.entity === "tally_configuration", async () => {
    if (workspace !== captureCommercialWorkspace() || sending.current) return;
    setLoading(true);
    refresh(value => value + 1);
  }), [workspace]);

  useEffect(() => {
    const controller = new AbortController();
    const options = { ...commercialRequest(workspace), signal: controller.signal };
    const active = () => !controller.signal.aborted && workspace === captureCommercialWorkspace();
    const lookup = async () => (await api.get<Preview>(url, { ...options, params: {
      ...selection, ...(quantities && { quantities: JSON.stringify(quantities) }),
    } })).data;
    async function load() {
      setLoading(true);
      setMessage("");
      try {
        let result = await lookup();
        if (!active()) return;
        if (result.invoice_id) { onPrepared(result.invoice_id); return; }
        setPreview(result);
        const connection = result.class_check?.refresh_connection;
        if (!result.ready && connection && !refreshedMasters.current.has(connection)) {
          refreshedMasters.current.add(connection);
          setMessage("Refreshing the active company’s Tally masters.");
          const sync = "/api/tally/sync-requests/";
          const { data: request } = await api.post<{ id: number }>(sync, { connection }, options);
          let completed = false;
          for (let attempt = 0; active() && attempt < 20; attempt++) {
            await new Promise((resolve) => setTimeout(resolve, 3000));
            if (!active()) return;
            const { data: jobs } = await api.get<{ results: { id: number; status: string }[] }>(sync, {
              ...options, params: { connection },
            });
            const status = jobs.results.find(job => job.id === request.id)?.status;
            if (status === "FAILED") break;
            if (status === "COMPLETED") { completed = true; break; }
          }
          if (!active()) return;
          if (completed) refresh(value => value + 1);
          else setMessage("The master refresh did not complete. Check the sync status, then refresh this invoice.");
          return;
        }
        if (!selection && !(result.options.company_sales_rules && result.options.sales_rules)) {
          const defaults = result.options;
          const voucherId = defaults.saved_voucher_type?.id ?? defaults.default_voucher_type_id;
          const classes = defaults.voucher_types?.find((voucher) => voucher.id === voucherId)?.classes ?? [];
          const savedClass = defaults.default_voucher_class ?? defaults.configured_voucher_class;
          setSelection({
            sales_ledger_id: defaults.saved_ledger?.id ?? defaults.default_ledger_id ?? undefined,
            voucher_type_id: voucherId ?? undefined,
            voucher_class: classes.some((option) => option.name === savedClass) ? savedClass : undefined,
          });
          return;
        }
        const ruleId = result.options.sales_rule?.id;
        if (!result.ready && !result.connection_hold && result.class_check?.can_refresh &&
            (!result.options.company_sales_rules || !result.options.sales_rules ||
              (ruleId && (!selection?.sales_rule_id || ruleId === selection.sales_rule_id)))) {
          setMessage("Verifying the selected accounting masters in Tally.");
          let { data: check } = await api.post<Check>(verify, ruleId ? { sales_rule_id: ruleId } : selection, options);
          for (let attempt = 0; active() && ["QUEUED", "READING"].includes(check.status) && attempt < 30; attempt++) {
            await new Promise((resolve) => setTimeout(resolve, 2000));
            if (!active()) return;
            ({ data: check } = await api.get<Check>(verify, { ...options, params: { request: check.request } }));
          }
          if (!active()) return;
          result = await lookup();
          if (!active()) return;
          if (result.invoice_id) { onPrepared(result.invoice_id); return; }
          setPreview(result);
          setMessage(check.status === "VERIFIED" ? "" : check.message ?? "Verification is still pending. Refresh to check again.");
        }
      } catch (error) {
        if (active()) {
          // Keep the choices usable, but never save a previous selection's preview.
          setPreview(current => current && { ...current, ready: false, invoice: undefined, preview_digest: undefined });
          setMessage("Invoice preview could not be refreshed. Retry or select another Sales Rule.");
          toastError(error);
        }
      } finally { if (active()) setLoading(false); }
    }
    void load();
    return () => controller.abort();
  }, [url, verify, workspace, selection, quantities, revision, onPrepared]);

  function select(values: Selection) {
    setLoading(true);
    setSelection({ ...selection, ...values });
  }

  async function prepare() {
    if (sending.current || loading || !preview?.ready || workspace !== captureCommercialWorkspace()) return;
    if (managed && !previewMatchesRule) return;
    sending.current = true;
    setSubmitting(true);
    try {
      const { data } = await api.post<{ invoice_id: number }>(url, {
        ...(managed ? { sales_rule_id: confirmedRuleId } : selection),
        ...(quantities && { quantities }), preview_digest: preview.preview_digest,
      }, commercialRequest(workspace));
      if (workspace === captureCommercialWorkspace()) onPrepared(data.invoice_id);
    } catch (error) {
      toastError(error);
      refresh((previous) => previous + 1);
    } finally {
      sending.current = false;
      setSubmitting(false);
    }
  }

  const managed = preview?.options.company_sales_rules && !!preview.options.sales_rules;
  const confirmedRuleId = preview?.options.sales_rule?.id;
  const previewMatchesRule = !!confirmedRuleId &&
    (!selection?.sales_rule_id || confirmedRuleId === selection.sales_rule_id);
  const selectedRule = preview?.options.sales_rules?.find(
    rule => rule.id === (selection?.sales_rule_id ?? confirmedRuleId));
  const types = preview?.options.voucher_types?.filter((voucher) => voucher.selectable !== false) ?? [];
  const classes = preview?.options.voucher_classes_ready
    ? types.find((voucher) => voucher.id === selection?.voucher_type_id)?.classes ?? [] : [];
  const invoiceableItems = preview?.invoiceable_items ?? [];
  return <section aria-label="Prepare Tally Invoice" className="my-4 space-y-3 rounded-lg border p-4">
    <h2 className="font-semibold">Prepare Tally Invoice</h2>
    {preview && <>
      <p>{preview.customer} · {preview.company} · {preview.invoice_format === "INVENTORY" ? "Item Invoice" : "Accounting Invoice"}</p>
      {preview.connection_hold ? <div role="status">
        <p>{preview.connection_hold === "PAUSED"
          ? preview.ready
            ? "Tally synchronization is paused. You can prepare and save this invoice. Resume the connection before syncing it to Tally."
            : "Tally synchronization is paused. Resume the connection before syncing an invoice to Tally."
          : "The Windows connector is offline. Reconnect it before syncing to Tally."}</p>
        <Link className="underline" href="/admin/tally#connection-status">View Connection Status</Link>
      </div> : <Link className="underline" href="/admin/tally">Invoice company settings</Link>}
      {managed ? <div className="space-y-2">
        <label>Sales Rule <select className="block w-full rounded border p-2" disabled={submitting}
          value={selectedRule?.id ?? ""} onChange={(event) => {
            setLoading(true); setSelection(event.target.value ? { sales_rule_id: event.target.value } : {});
          }}>
          <option value="" disabled>Select a Sales rule</option>
          {(preview.options.sales_rules ?? []).map((rule) =>
            <option key={rule.id} value={rule.id} disabled={rule.selectable === false}>{rule.name} · {rule.rate}%</option>)}
        </select></label>
        {selectedRule && selectedRule.selectable !== false && <div className="rounded border p-3 text-sm space-y-1">
          {selectedRule.id === preview.options.preferred_sales_rule_id && <p>Customer preference</p>}
          <p>Voucher type: {selectedRule.voucher_type}</p>
          <p>Voucher class: {selectedRule.voucher_class || "—"}</p>
          <p>Sales ledger: {selectedRule.sales_ledger}</p>
          <p>GST ledgers: {selectedRule.tax_ledgers?.map((tax) => tax.ledger).join(", ") || "None"}</p>
        </div>}
      </div> : <div className="grid gap-3 sm:grid-cols-3">
        <label>Voucher type <select className="block w-full rounded border p-2" disabled={submitting || preview.options.company_sales_rules}
          value={selection?.voucher_type_id ?? ""} onChange={(event) => select({
            voucher_type_id: Number(event.target.value) || undefined, voucher_class: undefined,
          })}>
          <option value="">Select a type</option>
          {types.map((voucher) => <option key={voucher.id} value={voucher.id}>{voucher.name}</option>)}
        </select></label>
        {classes.length > 0 && <label>GST class <select className="block w-full rounded border p-2" disabled={submitting || preview.options.company_sales_rules}
          value={selection?.voucher_class ?? ""} onChange={(event) => {
            const option = classes.find((row) => row.name === event.target.value);
            const ledger = preview.options.ledgers.find((row) => row.name === option?.sales_ledger);
            select({ voucher_class: option?.name, sales_ledger_id: ledger?.id ?? selection?.sales_ledger_id });
          }}>
          <option value="">Select a class</option>
          {classes.map((option) => <option key={option.name}>{option.name}</option>)}
        </select></label>}
        <label>Sales ledger <select className="block w-full rounded border p-2" disabled={submitting || preview.options.company_sales_rules}
          value={selection?.sales_ledger_id ?? ""} onChange={(event) => select({ sales_ledger_id: Number(event.target.value) || undefined })}>
          <option value="">Select a ledger</option>
          {preview.options.ledgers.map((ledger) => <option key={ledger.id} value={ledger.id}>{ledger.name}</option>)}
        </select></label>
      </div>}
      {!loading && preview.class_check && (!preview.connection_hold || preview.class_check.status === "CONFLICT") && <p>{preview.class_check.message}</p>}
      {invoiceableItems.map((row) => <label key={row.order_item_id} className="flex items-center gap-2">
        {row.item_name} quantity
        <input type="number" inputMode="numeric" min={0} max={row.remaining_quantity} step={1} disabled={submitting}
          className="w-24 rounded border p-2" value={quantities?.[row.order_item_id] ?? row.quantity_pieces}
          onChange={(event) => {
            const value = Math.min(row.remaining_quantity, Math.max(0, Math.trunc(Number(event.target.value)) || 0));
            setLoading(true);
            setQuantities((previous) => ({ ...Object.fromEntries(invoiceableItems.map((item) => [item.order_item_id, item.quantity_pieces])),
              ...previous, [row.order_item_id]: value }));
          }} />
        <span className="text-sm">{row.remaining_quantity} available</span>
      </label>)}
      {!loading && (preview.invoice ? <>
        {preview.invoice.lines.map((row, index) => <p key={index}>{row.tally_stock_item_name || row.sales_ledger} · {row.quantity_pieces} · ₹{row.amount}</p>)}
        {preview.invoice.taxes.map((row, index) => <p key={index}>{row.ledger} · ₹{row.amount}</p>)}
        {preview.invoice.round_off && <p>{preview.invoice.round_off.ledger} · ₹{preview.invoice.round_off.amount}</p>}
        <p className="font-medium">Grand total ₹{preview.invoice.total}</p>
      </> : <>
        {preview.shipment_items.map((row, index) => <p key={index}>{row.item_name} · {row.quantity} × {row.piece_count} · ₹{row.line_total}</p>)}
        <p>Shipment subtotal ₹{preview.subtotal}</p>
      </>)}
      {!loading && preview.blockers.map((blocker, index) => <p key={index} className="text-sm">{blocker.message}</p>)}
    </>}
    {loading && <p role="status">{message || "Loading current invoice evidence."}</p>}
    {!loading && message && <p role="status">{message}</p>}
    <button type="button" disabled={loading || submitting} onClick={() => refresh((previous) => previous + 1)}
      className="mr-3 rounded border px-3 py-2">Refresh invoice evidence</button>
    <button type="button" className="rounded bg-black px-3 py-2 text-white disabled:opacity-50"
      disabled={loading || submitting || !preview?.ready || (!!managed && !previewMatchesRule)} onClick={() => void prepare()}>Prepare Tally Invoice</button>
  </section>;
}

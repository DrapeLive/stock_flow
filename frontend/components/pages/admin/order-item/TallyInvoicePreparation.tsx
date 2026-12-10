"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import type { DispatchSalesLedgers } from "@/lib/api/order";
import { toastError } from "@/lib/toast";

type Selection = { sales_ledger_id?: number; voucher_type_id?: number; voucher_class?: string };
type Preview = {
  invoice_id?: number;
  company?: string;
  customer: string;
  invoice_format?: string;
  ready: boolean;
  preview_digest?: string;
  class_check?: { status: string; message: string; can_refresh?: boolean };
  options: DispatchSalesLedgers & { configured_voucher_class?: string };
  blockers: { message?: string }[];
  subtotal: string;
  shipment_items: { item_name: string; quantity: number; piece_count: number; line_total: string }[];
  invoice?: { invoice_date: string; total: string; taxes: { ledger: string; amount: string }[];
    lines: { tally_stock_item_name?: string; sales_ledger?: string; quantity_pieces: number; amount: string }[] };
};
type Check = { status: string; request: number; message?: string };

export default function TallyInvoicePreparation({ orderId, onPrepared }: {
  orderId: number; onPrepared: (invoiceId: number) => void;
}) {
  const [workspace] = useState(captureCommercialWorkspace);
  const [selection, setSelection] = useState<Selection>();
  const [preview, setPreview] = useState<Preview>();
  const [message, setMessage] = useState("");
  const [loading, setLoading] = useState(true);
  const [submitting, setSubmitting] = useState(false);
  const [revision, refresh] = useState(0);
  const sending = useRef(false);
  const url = `/api/orders/${orderId}/prepare-dispatch-invoice/`;
  const verify = `/api/orders/${orderId}/verify-tally-invoice-setup/`;
  useEffect(() => {
    const controller = new AbortController();
    const options = { ...commercialRequest(workspace), signal: controller.signal };
    const active = () => !controller.signal.aborted && workspace === captureCommercialWorkspace();
    const lookup = async () => (await api.get<Preview>(url, { ...options, params: selection })).data;
    async function load() {
      setLoading(true);
      setMessage("");
      try {
        let result = await lookup();
        if (!active()) return;
        if (result.invoice_id) { onPrepared(result.invoice_id); return; }
        setPreview(result);
        if (!selection) {
          const defaults = result.options;
          const voucherId = defaults.saved_voucher_type?.id ?? defaults.default_voucher_type_id;
          const classes = defaults.voucher_types?.find((voucher) => voucher.id === voucherId)?.classes ?? [];
          const savedClass = defaults.configured_voucher_class;
          setSelection({
            sales_ledger_id: defaults.saved_ledger?.id ?? defaults.default_ledger_id ?? undefined,
            voucher_type_id: voucherId ?? undefined,
            voucher_class: classes.some((option) => option.name === savedClass) ? savedClass : undefined,
          });
          return;
        }
        if (result.class_check?.can_refresh) {
          setMessage("Verifying the selected accounting masters in Tally.");
          let { data: check } = await api.post<Check>(verify, selection, options);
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
        if (active()) { setPreview(undefined); toastError(error); }
      } finally { if (active()) setLoading(false); }
    }
    void load();
    return () => controller.abort();
  }, [url, verify, workspace, selection, revision, onPrepared]);

  function select(values: Selection) {
    setLoading(true);
    setSelection({ ...selection, ...values });
  }

  async function prepare() {
    if (sending.current || loading || !preview?.ready || workspace !== captureCommercialWorkspace()) return;
    sending.current = true;
    setSubmitting(true);
    try {
      const { data } = await api.post<{ invoice_id: number }>(url, {
        ...selection, preview_digest: preview.preview_digest,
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

  const types = preview?.options.voucher_types?.filter((voucher) => voucher.selectable !== false) ?? [];
  const classes = preview?.options.voucher_classes_ready
    ? types.find((voucher) => voucher.id === selection?.voucher_type_id)?.classes ?? [] : [];
  return <section aria-label="Prepare Tally Invoice" className="my-4 space-y-3 rounded-lg border p-4">
    <h2 className="font-semibold">Prepare Tally Invoice</h2>
    {preview && <>
      <p>{preview.customer} · {preview.company} · {preview.invoice_format === "INVENTORY" ? "Item Invoice" : "Accounting Invoice"}</p>
      <Link className="underline" href="/admin/tally">Invoice company settings</Link>
      <div className="grid gap-3 sm:grid-cols-3">
        <label>Voucher type <select className="block w-full rounded border p-2" disabled={submitting}
          value={selection?.voucher_type_id ?? ""} onChange={(event) => select({
            voucher_type_id: Number(event.target.value) || undefined, voucher_class: undefined,
          })}>
          <option value="">Select a type</option>
          {types.map((voucher) => <option key={voucher.id} value={voucher.id}>{voucher.name}</option>)}
        </select></label>
        {classes.length > 0 && <label>GST class <select className="block w-full rounded border p-2" disabled={submitting}
          value={selection?.voucher_class ?? ""} onChange={(event) => {
            const option = classes.find((row) => row.name === event.target.value);
            const ledger = preview.options.ledgers.find((row) => row.name === option?.sales_ledger);
            select({ voucher_class: option?.name, sales_ledger_id: ledger?.id ?? selection?.sales_ledger_id });
          }}>
          <option value="">Select a class</option>
          {classes.map((option) => <option key={option.name}>{option.name}</option>)}
        </select></label>}
        <label>Sales ledger <select className="block w-full rounded border p-2" disabled={submitting}
          value={selection?.sales_ledger_id ?? ""} onChange={(event) => select({ sales_ledger_id: Number(event.target.value) || undefined })}>
          <option value="">Select a ledger</option>
          {preview.options.ledgers.map((ledger) => <option key={ledger.id} value={ledger.id}>{ledger.name}</option>)}
        </select></label>
      </div>
      {!loading && preview.class_check && <p>{preview.class_check.message}</p>}
      {!loading && (preview.invoice ? <>
        {preview.invoice.lines.map((row, index) => <p key={index}>{row.tally_stock_item_name || row.sales_ledger} · {row.quantity_pieces} · ₹{row.amount}</p>)}
        {preview.invoice.taxes.map((row, index) => <p key={index}>{row.ledger} · ₹{row.amount}</p>)}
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
      disabled={loading || submitting || !preview?.ready} onClick={() => void prepare()}>Prepare Tally Invoice</button>
  </section>;
}

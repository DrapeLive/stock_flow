"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { isAxiosError } from "axios";
import Link from "next/link";
import { useAuth } from "@/context/AuthContext";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";
import { financialConnection, useFinancialConnection } from "@/lib/sync/useFinancialConnection";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";
import { toastError } from "@/lib/toast";

type Invoice = {
  invoice_number: string;
  customer_name: string;
  review_status: string;
  operating_mode: string;
  tax: string;
  total: string;
  round_off?: { ledger: string; amount: string };
  tally_invoice_date?: string;
  grouped_lines: { rate: string; quantity_pieces: number; amount: string; tally_stock_item_name?: string }[];
  tally_mapping: null | {
    ledger_name: string | null;
    sales_ledger_name?: string | null;
    voucher_type_name?: string | null;
    voucher_class?: string | null;
    invoice_representation?: "ACCOUNTING" | "INVENTORY" | null;
    status: string;
    can_prepare: boolean;
    can_send_optional?: boolean;
    can_request_optional?: boolean;
    reviewed_draft?: string;
    connection_message?: string;
    prepared: boolean;
    optional_execution_approved?: boolean;
    optional_verified: boolean;
    tally_voucher_number: string;
    current_tally_voucher?: { state: string; number: string; date: string; totals?: { total?: string };
      e_invoice?: { irn: string; acknowledgement_number: string; acknowledgement_date: string };
      item_lines?: Array<{ tally_stock_item_name: string; quantity_pieces: string; unit: string; rate: string; amount: string }>;
    } | null;
    error_message: string;
  };
};

export default function TallyInvoiceReview({ invoiceId }: { invoiceId: number }) {
  const { user, accessToken } = useAuth();
  const connection = useFinancialConnection();
  const [result, setResult] = useState<{ scope: string; data?: Invoice; pending: boolean }>();
  const [busy, setBusy] = useState(false);
  const [workspaceChanged, setWorkspaceChanged] = useState(false);
  const latestRefresh = useRef(0);
  const submitting = useRef(false);
  const activeScope = useRef<string | null>(null);
  const [workspace] = useState(captureCommercialWorkspace);
  const scope = accessToken && user?.role === "ADMIN" && connection !== null && !workspaceChanged
    ? JSON.stringify([workspace, accessToken, user.id, user.business, invoiceId, connection]) : null;
  const view = scope && result?.scope === scope ? result : null;
  const invoice = view?.data;
  const endpoint = `/api/orders/invoices/${invoiceId}/`;
  useEffect(() => {
    activeScope.current = scope;
    return () => { activeScope.current = null; };
  }, [scope]);
  const authorized = useCallback(() => Boolean(scope && activeScope.current === scope &&
    connection === financialConnection() && workspace === captureCommercialWorkspace()), [connection, scope, workspace]);

  const refresh = useCallback(async (signal?: AbortSignal) => {
    if (!scope || signal?.aborted || !authorized()) return;
    const current = ++latestRefresh.current;
    const valid = () => current === latestRefresh.current && !signal?.aborted && authorized();
    try {
      const { data } = await api.get<Invoice>(endpoint, { ...commercialRequest(workspace), signal });
      const mapping = data.tally_mapping;
      const pending = !!mapping && (mapping.optional_execution_approved === true ||
        ["WAITING_COMPANY_SETUP", "CHECKING_INVOICE", "QUEUED", "CLAIMED", "PROCESSING"].includes(mapping.status));
      if (valid()) setResult({ scope, data, pending });
    } catch (error) {
      if (!valid()) return;
      const httpError = isAxiosError(error) ? error : null;
      const status = httpError?.response?.status ?? httpError?.status;
      const transient = httpError !== null && (status === undefined || status >= 500);
      setResult(previous => ({ scope, pending: transient && previous?.scope === scope && previous.pending }));
    }
  }, [authorized, endpoint, scope]);

  useEffect(() => {
    const controller = new AbortController();
    const unsubscribe = subscribeSyncRefresh(
      event => event.entity === "financial" || (event.entity === "invoice" && event.entity_id === String(invoiceId)),
      () => refresh(controller.signal),
    );
    const unsubscribeWorkspace = syncClient.subscribeWorkspace(() => {
      if (workspace === captureCommercialWorkspace()) return;
      latestRefresh.current++;
      setResult(undefined);
      setWorkspaceChanged(true);
    });
    queueMicrotask(() => {
      if (!controller.signal.aborted) void refresh(controller.signal);
    });
    return () => { unsubscribe(); unsubscribeWorkspace(); controller.abort(); };
  }, [invoiceId, refresh, workspace]);

  const mapping = invoice?.tally_mapping;
  const active = view?.pending === true;
  useEffect(() => {
    if (!active) return;
    const controller = new AbortController();
    const poll = setInterval(() => void refresh(controller.signal), 5000);
    return () => { clearInterval(poll); controller.abort(); };
  }, [active, refresh]);

  async function submit(approve: boolean) {
    if (!authorized() || submitting.current || (!approve && mapping?.connection_message)) return;
    const execute = !approve && (mapping?.can_send_optional || mapping?.can_request_optional);
    if (execute && !window.confirm(
      `Send Optional invoice ${invoice?.invoice_number} for ₹${invoice?.total}${invoice?.tally_invoice_date ? ` dated ${invoice.tally_invoice_date}` : ""} to Tally?`
    )) return;
    submitting.current = true;
    setBusy(true);
    try {
      if (approve) await api.post(endpoint, {}, commercialRequest(workspace));
      else await api.post("/api/tally/invoice-sync/", { invoice: invoiceId,
        ...(execute && { execute: true, ...(mapping?.reviewed_draft && { reviewed_draft: mapping.reviewed_draft }) }),
      }, commercialRequest(workspace));
      await refresh();
    } catch (error) {
      if (authorized()) toastError(error);
    } finally {
      submitting.current = false;
      setBusy(false);
    }
  }

  if (workspaceChanged) return <p role="status">Reopen this invoice in the current workspace.</p>;
  if (connection === null) return <p role="status">Reconnect to view this dispatch invoice.</p>;
  if (!scope) return null;
  if (!view) return <p role="status">Loading dispatch invoice…</p>;
  if (!invoice) return <button type="button" onClick={() => void refresh()}>Reload dispatch invoice</button>;
  if (!invoice || invoice.operating_mode !== "TALLY" || !mapping) return null;
  const itemInvoice = mapping.invoice_representation === "INVENTORY";
  const current = mapping.current_tally_voucher;
  const status = current ? `Current in Tally · ${current.state.toLowerCase()}`
    : mapping.optional_verified ? `Optional Sales verified in Tally${mapping.tally_voucher_number ? ` · ${mapping.tally_voucher_number}` : ""}`
    : mapping.status === "NEEDS_REVIEW" ? "Check the original voucher in Tally before taking further action."
      : ({
          WAITING_COMPANY_SETUP: "Waiting for company setup.",
          CHECKING_INVOICE: "The connector is checking this invoice.",
          QUEUED: "Waiting for the Windows connector.",
          CLAIMED: "The Windows connector is preparing to send this invoice.",
          PROCESSING: "Sending and verifying this invoice in Tally.",
          NEEDS_ATTENTION: "This invoice needs attention before it can be sent.",
          FAILED: "Invoice sync failed.",
        } as Record<string, string>)[mapping.status]
        ?? (mapping.optional_execution_approved ? "Ready to send from the Windows connector."
          : mapping.prepared ? "Prepared. Waiting for execution approval." : "Waiting for invoice approval and preparation.");

  return <section className="my-4 space-y-3 rounded-lg border border-gray-200 p-4" aria-label="Tally invoice review">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <h2 className="font-semibold">Sales Invoice · {current?.number || mapping.tally_voucher_number || invoice.invoice_number}</h2>
      <button type="button" className="rounded border px-3 py-1 text-sm" onClick={() => void refresh()}>Refresh</button>
    </div>
    <p className="text-sm">{invoice.customer_name} · {mapping.ledger_name ?? "Customer ledger required"}</p>
    {mapping.sales_ledger_name && <p className="text-sm">Sales ledger · {mapping.sales_ledger_name}</p>}
    {mapping.voucher_type_name && <p className="text-sm">Sales voucher type · {mapping.voucher_type_name}</p>}
    {mapping.voucher_class && <p className="text-sm">GST voucher class · {mapping.voucher_class}</p>}
    {itemInvoice && <p className="text-sm">Tally format · Item Invoice</p>}
    {mapping.invoice_representation === "ACCOUNTING" && <p className="text-sm">Tally format · Accounting Invoice, ledger entries only</p>}
    {invoice.tally_invoice_date && <p className="text-sm">Tally voucher date · {invoice.tally_invoice_date}</p>}
    <table className="w-full text-left text-sm">
      <thead><tr>{itemInvoice && <th>Stock item</th>}<th>Rate</th><th>Pieces</th><th className="text-right">Amount</th></tr></thead>
      <tbody>{invoice.grouped_lines.map((line, index) => <tr key={index}>
        {itemInvoice && <td>{line.tally_stock_item_name}</td>}
        <td>{line.rate}</td><td>{line.quantity_pieces}</td><td className="text-right">{line.amount}</td>
      </tr>)}</tbody>
      <tfoot>
        <tr><th colSpan={itemInvoice ? 3 : 2}>GST</th><td className="text-right">{invoice.tax}</td></tr>
        {invoice.round_off && <tr><th colSpan={itemInvoice ? 3 : 2}>{invoice.round_off.ledger}</th>
          <td className="text-right">{invoice.round_off.amount}</td></tr>}
        <tr><th colSpan={itemInvoice ? 3 : 2}>Total</th><td className="text-right">{invoice.total}</td></tr>
      </tfoot>
    </table>
    <p role="status" className="text-sm">{status}</p>
    {current?.totals?.total != null && <p className="text-sm">Current Tally total ₹{current.totals.total}</p>}
    {current?.e_invoice && <dl className="space-y-1 break-all text-sm">
      <dt className="font-medium">IRN imported from Tally</dt><dd>{current.e_invoice.irn}</dd>
      {current.e_invoice.acknowledgement_number && <><dt>Acknowledgement number</dt><dd>{current.e_invoice.acknowledgement_number}</dd></>}
      {current.e_invoice.acknowledgement_date && <><dt>Acknowledgement date (Tally)</dt><dd>{current.e_invoice.acknowledgement_date}</dd></>}
    </dl>}
    {!!current?.item_lines?.length && <details>
      <summary className="cursor-pointer">Current Tally items</summary>
      <ul>{current.item_lines.map((item, index) => <li key={index}>
        {item.tally_stock_item_name} · {item.quantity_pieces} {item.unit} × ₹{item.rate} · ₹{item.amount}
      </li>)}</ul>
    </details>}
    {mapping.connection_message && !mapping.optional_verified ? <div role="status">
      <p>{mapping.connection_message}</p>
      <Link className="underline" href="/admin/tally#connection-status">View Connection Status</Link>
    </div> : mapping.error_message && <p className="text-sm text-red-700">{mapping.error_message}</p>}
    {invoice.review_status === "AWAITING_REVIEW" && !mapping.prepared && <button type="button" disabled={busy || !mapping.ledger_name}
      className="rounded border px-3 py-2 text-sm" onClick={() => void submit(true)}>Approve invoice</button>}
    {!mapping.connection_message && (mapping.can_send_optional || mapping.can_request_optional || mapping.can_prepare) && <button type="button" disabled={busy}
      className="rounded border px-3 py-2 text-sm" onClick={() => void submit(false)}>
      {mapping.can_send_optional || mapping.can_request_optional ? "Send Optional Invoice to Tally" : "Prepare Optional Sales"}
    </button>}
  </section>;
}

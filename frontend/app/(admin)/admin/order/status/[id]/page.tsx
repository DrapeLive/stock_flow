"use client";
import { useEffect, useState, useCallback, useRef } from "react";
import { isAxiosError } from "axios";
import { useParams, useRouter } from "next/navigation";
import { orderApi } from "@/lib/api/order";
import type { DispatchSalesLedgers } from "@/lib/api/order";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";
import { useRetainedOrderDetail } from "@/lib/sync/useCatalogue";
import SavedOrderDetail from "@/components/order/SavedOrderDetail";
import { useActiveTransports } from "@/lib/sync/useActiveTransports";
import { OrderResponse } from "@/types/order";
import OrderTabs, { Tab } from "@/components/pages/order/OrderTabs";
import OrderSummary from "@/components/pages/order/OrderSummary";
import OrderItemsSection from "@/components/pages/order/OrderItemsSection";
import OrderFooter from "@/components/pages/order/OrderFooter";
import OrderDetailHeader from "@/components/pages/admin/order-item/OrderDetailHeader";
import TallyInvoiceReview from "@/components/pages/admin/order-item/TallyInvoiceReview";
import TallyInvoicePreparation from "@/components/pages/admin/order-item/TallyInvoicePreparation";
import OrderLogs from "@/components/pages/order/OrderLogs";
import { toastError, toastSuccess } from "@/lib/toast";
import StockFlowButton from "@/components/ui/custom/stockFlowButton";
import { Trash2 } from "lucide-react";
import PinDeleteDialog from "@/components/ui/pinDeleteDialog";
import { useAuth } from "@/context/AuthContext";
import { PageLoading } from "@/components/ui/Loading";

export default function Page() {
  const { isSuperuser, user } = useAuth();
  const params = useParams();
  const id = params.id as string;
  const { saved, load, forget, enabled, viewer, workspace: activeWorkspace } = useRetainedOrderDetail(user, Number(id));
  const router = useRouter();

  const [activeTab, setActiveTab] = useState<Tab>("Packing");
  const [loading, setLoading] = useState(false);
  const [data, setData] = useState<OrderResponse>();
  const request = useRef(0);
  const loadedWorkspace = useRef<string | null>(null);
  const loadedViewer = useRef<string | undefined>(undefined);
  const [isPackingMode, setIsPackingMode] = useState(false);
  const [showDeleteDialog, setShowDeleteDialog] = useState(false);
  const [showDispatchDialog, setShowDispatchDialog] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [dispatchTransportSelection, setDispatchTransport] = useState<string>();
  const [lrNumber, setLrNumber] = useState<string>("");
  const { options: transports } = useActiveTransports();
  const [pinDialogOpen, setPinDialogOpen] = useState(false);
  const [lastDispatchedInvoice, setLastDispatchedInvoice] = useState<{ order: string; invoice: number }>();
  const [dispatchLedgerOptions, setDispatchLedgerOptions] = useState<DispatchSalesLedgers>();
  const [dispatchWorkspace, setDispatchWorkspace] = useState<string | null>(null);
  const [dispatchLedgerOrder, setDispatchLedgerOrder] = useState<string>();
  const [dispatchSalesLedger, setDispatchSalesLedger] = useState("");
  const [dispatchVoucherType, setDispatchVoucherType] = useState("");
  const [dispatchVoucherClass, setDispatchVoucherClass] = useState("");
  const [savingDispatchDefaults, setSavingDispatchDefaults] = useState(false);
  const [dispatchLedgerError, setDispatchLedgerError] = useState(false);

  const fetchData = useCallback(
    async (setInitialTab = false) => {
      const current = ++request.current;
      const workspace = captureCommercialWorkspace();
      try {
        const response = await load();
        if (current !== request.current || workspace !== captureCommercialWorkspace()) return;
        loadedWorkspace.current = workspace;
        loadedViewer.current = viewer;
        setData(response);
        if (setInitialTab && response.status === "PACKED") {
          setActiveTab("Dispatching");
        }
      } catch (error) {
        if (current === request.current && (enabled || (isAxiosError(error) && [401, 403, 404, 409].includes(error.response?.status ?? 0)))) {
          setData(undefined);
        }
      }
    },
    [enabled, load, viewer],
  );

  useEffect(() => {
    setLoading(true);
    void fetchData(true).finally(() => setLoading(false));
    const unsubscribe = subscribeSyncRefresh(
      (event) => {
        const applies = (event.entity === "order" && event.entity_id === id) ||
          (event.entity === "customer" && ["invalidated", "deleted"].includes(event.action));
        if (applies) forget();
        return applies;
      },
      fetchData,
      () => {
        request.current++;
        forget();
        setData(undefined);
      },
    );
    const online = () => { void fetchData(); };
    const offline = () => { request.current++; setData(undefined); setLoading(false); };
    window.addEventListener("online", online);
    if (enabled) window.addEventListener("offline", offline);
    return () => {
      request.current++;
      unsubscribe();
      window.removeEventListener("online", online);
      window.removeEventListener("offline", offline);
    };
  }, [id, enabled, fetchData, forget]);

  const dispatchTransport = dispatchTransportSelection ?? transports.find(
    (row) => row.value === data?.preferred_transport?.toString(),
  )?.value ?? "";

  const handlePackedChange = useCallback(async () => {
    await fetchData();
  }, [fetchData]);

  const handleUpdateStatus = async (newStatus: "PACKED" | "DISPATCHED") => {
    if (newStatus === "DISPATCHED" && anyItemPacked) {
      setDispatchLedgerOptions(undefined);
      setDispatchSalesLedger("");
      setDispatchVoucherClass("");
      setDispatchLedgerError(false);
      setShowDispatchDialog(true);
      return;
    } else if (newStatus === "PACKED") {
      await updateStatus(newStatus);
    }
  };

  useEffect(() => {
    if (!showDispatchDialog) return;
    const controller = new AbortController();
    const workspace = captureCommercialWorkspace();
    orderApi.dispatchSalesLedgers(Number(id), workspace, controller.signal).then((options) => {
      if (controller.signal.aborted || workspace !== captureCommercialWorkspace()) return;
      setDispatchWorkspace(workspace);
      setDispatchLedgerOrder(id);
      setDispatchSalesLedger((options.saved_ledger?.id ?? options.default_ledger_id)?.toString() ?? "");
      setDispatchVoucherType((options.saved_voucher_type?.id ?? options.default_voucher_type_id)?.toString() ?? "");
      setDispatchLedgerOptions(options);
    }).catch(() => {
      if (!controller.signal.aborted) setDispatchLedgerError(true);
    });
    return () => controller.abort();
  }, [id, showDispatchDialog]);

  const updateStatus = async (newStatus: "PACKED" | "DISPATCHED") => {
    try {
      setLoading(true);
      if (newStatus === "DISPATCHED") {
        await orderApi.dispatchOrder(Number(id));
      } else {
        await orderApi.update(Number(id), { status: newStatus });
      }
      await fetchData();
      if (newStatus === "PACKED") setIsPackingMode(false);
    } catch (err) {
      console.error("Error updating status:", err);
      toastError(err);
    } finally {
      setLoading(false);
    }
  };

  const dispatchOptionsReady = dispatchLedgerOrder === id && !!dispatchLedgerOptions && !savingDispatchDefaults;
  const voucherChoiceRequired = dispatchLedgerOptions?.required && !!dispatchLedgerOptions.voucher_types;
  const selectedVoucher = dispatchLedgerOptions?.voucher_types?.find((voucher) => String(voucher.id) === dispatchVoucherType);
  const voucherSelectable = selectedVoucher?.selectable !== false;
  const voucherClasses = selectedVoucher?.classes ?? [];
  const selectedClass = voucherClasses.find((entry) => entry.name === dispatchVoucherClass);
  const classLedgerMatches = !selectedClass || dispatchLedgerOptions?.ledgers.some(
    (ledger) => String(ledger.id) === dispatchSalesLedger && ledger.name === selectedClass.sales_ledger,
  );
  const canPrepareInvoice = dispatchOptionsReady && !dispatchLedgerOptions?.invoice_hold_reason && voucherSelectable &&
    (!dispatchVoucherClass || (dispatchLedgerOptions?.voucher_classes_ready && selectedClass?.selectable !== false && classLedgerMatches)) &&
    (!dispatchLedgerOptions?.required || (!!dispatchSalesLedger && (!voucherChoiceRequired || !!dispatchVoucherType)));

  const saveDispatchDefaults = async () => {
    if (!dispatchOptionsReady || !dispatchSalesLedger || !dispatchVoucherType || !voucherSelectable) return;
    if (dispatchWorkspace !== captureCommercialWorkspace()) {
      toastError("The workspace changed. Open Dispatch again.");
      return;
    }
    setSavingDispatchDefaults(true);
    try {
      await orderApi.saveDispatchDefaults(Number(id), Number(dispatchSalesLedger), Number(dispatchVoucherType), dispatchWorkspace);
      toastSuccess("Saved dispatch choices for this customer");
    } catch (err) {
      toastError(err);
    } finally {
      setSavingDispatchDefaults(false);
    }
  };

  const handleConfirmDispatch = async (stockflowOnly = false) => {
    if (!dispatchOptionsReady || (stockflowOnly ? !dispatchLedgerOptions?.stockflow_only_available : !canPrepareInvoice)) return;
    if (dispatchWorkspace !== captureCommercialWorkspace()) {
      setShowDispatchDialog(false);
      toastError("The workspace changed. Open Dispatch again.");
      return;
    }
    setShowDispatchDialog(false);
    try {
      const result = await orderApi.dispatchOrder(Number(id), {
        transport_company: dispatchTransport
          ? parseInt(dispatchTransport)
          : null,
        lr_number: lrNumber,
        ...(stockflowOnly ? { stockflow_only: true } : {
          ...(dispatchSalesLedger ? { sales_ledger_id: Number(dispatchSalesLedger) } : {}),
          ...(dispatchVoucherType ? { voucher_type_id: Number(dispatchVoucherType) } : {}),
          ...(dispatchVoucherClass ? { voucher_class: dispatchVoucherClass } : {}),
        }),
      }, dispatchWorkspace);
      if (result.invoice_id) {
        setLastDispatchedInvoice({ order: id, invoice: result.invoice_id });
        await fetchData();
      } else router.push("/admin");
    } catch (err) {
      console.error("Error dispatching order:", err);
      toastError(err);
    }
  };

  const handleTabChange = (tab: Tab) => {
    setActiveTab(tab);
    setIsPackingMode(false);
  };

  const handleDeleteClick = () => {
    if (isSuperuser) {
      if (
        !confirm(
          "Delete this order? Stock will be returned to inventory. This cannot be undone.",
        )
      )
        return;
      handleDeleteConfirm("");
      return;
    }
    setPinDialogOpen(true);
  };

  const handleDeleteConfirm = async (pin: string) => {
    if (!id) return;
    setDeleting(true);
    try {
      await orderApi.delete(Number(id), pin);
      toastSuccess("Order deleted successfully");
      router.push("/admin");
    } catch (err) {
      setDeleting(false);
      // Re-throw so PinDeleteDialog shows the error inside the dialog
      throw err;
    }
  };

  const anyItemPacked = data?.items.some(
    (item) => (item.packed_quantity ?? 0) > 0,
  );
  const isDeletable = data?.status === "PENDING" || data?.status === "PACKED";
  const invoiceId = lastDispatchedInvoice?.order === id ? lastDispatchedInvoice.invoice : data?.dispatch_invoice_id;
  const openPrepared = useCallback((invoice: number) => {
    setLastDispatchedInvoice({ order: id, invoice });
    void fetchData();
  }, [id, fetchData]);

  const live = data?.id === Number(id) && loadedWorkspace.current === activeWorkspace && loadedViewer.current === viewer;
  if (!live && saved) return <SavedOrderDetail record={saved} backHref="/admin" />;
  if (!live && loading) return <PageLoading />;
  if (!live) return <p role="status" className="p-4">Order details are unavailable. Reconnect to open the order.</p>;

  return (
    <div className="min-h-screen bg-white pb-20">
      <PinDeleteDialog
        open={pinDialogOpen}
        onClose={() => setPinDialogOpen(false)}
        onConfirm={handleDeleteConfirm}
        title="Delete Order"
        description="Stock will be returned to inventory. This cannot be undone."
      />
      <OrderDetailHeader orderId={id} backHref="/admin" />

      <div className="px-4 pt-4 max-w-4xl mx-auto">
        <OrderTabs activeTab={activeTab} onTabChange={handleTabChange} />

        {isDeletable && (
          <div className="flex justify-end w-full p-2">
            <StockFlowButton
              icon={
                deleting ? (
                  <span className="w-4 h-4 border-2 border-red-300 border-t-red-500 rounded-full animate-spin block" />
                ) : (
                  <Trash2 size={16} />
                )
              }
              onClick={handleDeleteClick}
              disabled={deleting}
              variant="outline"
              className="border-red-200 text-red-500 hover:bg-red-500 hover:text-white transition duration-300"
            />
          </div>
        )}

        {data?.customer_details && data?.agent_details && (
          <OrderSummary
            customer={data?.customer_details}
            agent={data?.agent_details}
            orderDate={data?.created_at?.slice(0, 10) ?? ""}
            status={data?.status ?? ""}
            preferredTransport={
              transports.find(
                (transport) =>
                  Number(transport.value) == data?.preferred_transport,
              )?.label ?? ""
            }
            expectedDeliveryDate={data?.expected_delivery_date ?? ""}
            dispatchTransport={
              transports.find(
                (transport) =>
                  Number(transport.value) == data?.transport_company,
              )?.label ?? ""
            }
            lrNumber={data?.lr_number ?? ""}
            notes={data?.notes ?? ""}
          />
        )}

        <OrderItemsSection
          items={data?.items}
          activeTab={activeTab}
          isPackingMode={isPackingMode}
          onPackedChange={handlePackedChange}
          onTogglePackingMode={async () => {
            await fetchData();
            setIsPackingMode((prev) => !prev);
          }}
          status={data?.status}
          orderId={Number(id)}
        />

        {invoiceId && <TallyInvoiceReview key={`${id}:${invoiceId}`} invoiceId={invoiceId} />}
        {data?.dispatch_invoices && data.dispatch_invoices.length > 1 && (
          <select aria-label="View invoice" value={invoiceId ?? ""}
            onChange={(event) => setLastDispatchedInvoice({ order: id, invoice: Number(event.target.value) })}>
            {data.dispatch_invoices.map((invoice) => <option key={invoice.id} value={invoice.id}>{invoice.invoice_number}</option>)}
          </select>
        )}
        {data?.can_prepare_dispatched_invoice && <TallyInvoicePreparation
          key={`${id}:${data.dispatch_invoice_id ?? ""}`} orderId={Number(id)} onPrepared={openPrepared} />}
        <OrderLogs orderId={Number(id)} />
      </div>

      <OrderFooter
        activeTab={activeTab}
        status={data?.status}
        anyItemPacked={anyItemPacked!}
        isPackingMode={isPackingMode}
        onActionButtonClick={handleUpdateStatus}
      />

      {showDeleteDialog && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50 p-4">
          <div className="bg-white rounded-2xl p-6 max-w-sm w-full shadow-xl">
            <h3 className="text-lg font-bold text-gray-900 mb-2">
              Delete Order?
            </h3>
            <p className="text-sm text-gray-500 mb-6">
              This will return the stock back to the warehouse. This action
              cannot be undone.
            </p>
            <div className="flex gap-3">
              <button
                onClick={() => setShowDeleteDialog(false)}
                className="flex-1 py-3 px-4 rounded-xl border border-gray-200 text-gray-700 font-medium hover:bg-gray-50 transition-colors"
                disabled={deleting}
              >
                Cancel
              </button>
              <button
                onClick={handleDeleteClick}
                disabled={deleting}
                className="flex-1 py-3 px-4 rounded-xl bg-red-500 text-white font-medium hover:bg-red-600 transition-colors disabled:opacity-50"
              >
                {deleting ? "Deleting..." : "Delete"}
              </button>
            </div>
          </div>
        </div>
      )}

      {showDispatchDialog && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50 p-4">
          <div className="bg-white rounded-2xl p-6 max-w-sm w-full shadow-xl max-h-[calc(100dvh-2rem)] overflow-y-auto">
            <h3 className="text-lg font-bold text-gray-900 mb-2">
              Dispatch Order
            </h3>
            <p className="text-sm text-gray-500 mb-4">
              Unpacked items will be returned to the warehouse.
            </p>

            <div className="space-y-4 mb-6">
              {dispatchLedgerError && <p role="alert" className="text-sm text-red-700">Could not load accounting options. Close and reopen Dispatch.</p>}
              {!dispatchLedgerOptions && !dispatchLedgerError && <p role="status" className="text-sm">Checking accounting options…</p>}
              {dispatchLedgerOptions?.invoice_hold_reason && <p role="status" className="text-sm text-amber-800">{dispatchLedgerOptions.invoice_hold_reason}</p>}
              {voucherChoiceRequired && <label className="block text-sm">
                Sales voucher type
                <select value={dispatchVoucherType} disabled={savingDispatchDefaults} onChange={(e) => {
                  setDispatchVoucherType(e.target.value);
                  setDispatchVoucherClass("");
                }} className="mt-1 w-full rounded border px-3 py-2">
                  <option value="">Select a Sales voucher type</option>
                  {dispatchLedgerOptions?.voucher_types?.map((voucher) => (
                    <option key={voucher.id} value={voucher.id}>
                      {voucher.name}{voucher.selectable === false && " (preview only)"}
                    </option>
                  ))}
                </select>
              </label>}
              {voucherClasses.length > 0 && <label className="block text-sm">
                GST voucher class
                <select value={dispatchVoucherClass} disabled={savingDispatchDefaults}
                  onChange={(e) => setDispatchVoucherClass(e.target.value)} className="mt-1 w-full rounded border px-3 py-2">
                  <option value="">No class</option>
                  {voucherClasses.map((entry) => (
                    <option key={entry.name} value={entry.name}
                      disabled={!dispatchLedgerOptions?.voucher_classes_ready || !voucherSelectable || entry.selectable === false}>
                      {entry.name}{entry.selectable === false && " (verification pending)"}
                    </option>
                  ))}
                </select>
                {!dispatchLedgerOptions?.voucher_classes_ready && <span>GST classes apply to GST Item Invoices.</span>}
                {selectedClass && !classLedgerMatches && <span>Sales ledger for this class · {selectedClass.sales_ledger}</span>}
              </label>}
              {dispatchLedgerOptions?.party_ledger && <p className="text-sm">Party account · {dispatchLedgerOptions.party_ledger}</p>}
              {dispatchLedgerOptions?.required && (
                <label className="block text-sm">
                  Sales ledger
                  <select value={dispatchSalesLedger} disabled={savingDispatchDefaults} onChange={(e) => setDispatchSalesLedger(e.target.value)}
                    className="mt-1 w-full rounded border px-3 py-2">
                    <option value="">Select a Sales ledger</option>
                    {(dispatchLedgerOptions.ledgers.length ? dispatchLedgerOptions.ledgers :
                      dispatchLedgerOptions.saved_ledger ? [dispatchLedgerOptions.saved_ledger] : [])
                      .map((ledger) => <option key={ledger.id} value={ledger.id}>{ledger.name}</option>)}
                  </select>
                </label>
              )}
              {voucherChoiceRequired && <>
                <button type="button" onClick={saveDispatchDefaults} disabled={!dispatchOptionsReady || !dispatchSalesLedger || !dispatchVoucherType || !voucherSelectable}
                  className="rounded border px-3 py-2 text-sm font-medium disabled:opacity-50">
                  {savingDispatchDefaults ? "Saving…" : "Save for this customer"}
                </button>
              </>}
              {dispatchLedgerOptions?.stock_item && <p className="text-sm">Invoice stock item · {dispatchLedgerOptions.stock_item.name}
                {dispatchLedgerOptions.stock_item.catalog_draft && " (catalog draft)"}</p>}
              <div>
                <label className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-1.5 block">
                  Transport Company
                </label>
                <select
                  value={dispatchTransport}
                  onChange={(e) => setDispatchTransport(e.target.value)}
                  className="w-full px-4 py-3 bg-gray-50 border border-gray-100 rounded-xl focus:border-primary focus:ring-2 focus:ring-primary/10 text-sm"
                >
                  <option value="">Select Transport</option>
                  {transports.map((t) => (
                    <option key={t.value} value={t.value}>
                      {t.label}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label className="text-xs font-bold uppercase tracking-widest text-gray-400 mb-1.5 block">
                  LR Number
                </label>
                <input
                  type="text"
                  value={lrNumber}
                  onChange={(e) => setLrNumber(e.target.value)}
                  placeholder="Enter LR number"
                  className="w-full px-4 py-3 bg-gray-50 border border-gray-100 rounded-xl focus:border-primary focus:ring-2 focus:ring-primary/10 text-sm"
                />
              </div>
            </div>

            <div className="flex flex-wrap gap-3">
              <button
                onClick={() => setShowDispatchDialog(false)}
                className="flex-1 py-3 px-4 rounded-xl border border-gray-200 text-gray-700 font-medium hover:bg-gray-50 transition-colors"
              >
                Cancel
              </button>
              {dispatchLedgerOptions?.stockflow_only_available && <button type="button"
                onClick={() => handleConfirmDispatch(true)} disabled={!dispatchOptionsReady}
                className="flex-1 rounded-xl border px-4 py-3 font-medium disabled:opacity-50">
                Dispatch without invoice
              </button>}
              {!dispatchLedgerOptions?.invoice_hold_reason && <button
                onClick={() => handleConfirmDispatch()}
                disabled={!canPrepareInvoice}
                className="flex-1 py-3 px-4 rounded-xl bg-primary text-white font-medium hover:bg-primary/90 transition-colors disabled:opacity-50"
              >
                Dispatch
              </button>}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

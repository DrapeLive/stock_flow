"use client";
import OrderItem from "@/components/pages/admin/order-item/OrderItem";
import { customerApi } from "@/lib/api/customer";
import { useActiveTransports } from "@/lib/sync/useActiveTransports";
import { toastError, toastSuccess } from "@/lib/toast";
import { CustomerResponse } from "@/types/customer";
import {
  ChevronLeft,
  Plus,
  User,
  ShoppingBag,
  AlertTriangle,
  MapPin,
  Package,
} from "lucide-react";
import { useParams, useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { orderApi } from "@/lib/api/order";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { OrderResponse, OutOfStockItem, PlaceOrderError } from "@/types/order";
import { PageLoading } from "@/components/ui/Loading";
import StockFlowButton from "@/components/ui/custom/stockFlowButton";
import { AxiosError } from "axios";
import { OrderTotals } from "@/components/order";
import { useBackButton } from "@/util/useBackButton";
import { Modal, ModalButton } from "@/components/ui/custom/Modals";
import { useOrderFlow } from "@/context/OrderFlowContext";
import { extractErrorMessage } from "@/lib/orderFlow";

import type { DraftDelivery } from "@/lib/sync/catalogueStore";
import { draftOrderItems, type LocalOrder } from "@/lib/sync/localOrderDraft";

type LoadError = { kind: "notfound" | "error"; message?: string };

export default function OrderDetailsPage({ local }: { local?: LocalOrder }) {
  const params = useParams();
  const id = local ? String(local.customer.id) : params.id as string;
  const router = useRouter();
  const { basePath, isAdmin, afterPlacePath } = useOrderFlow();

  const [serverCustomer, setData] = useState<CustomerResponse>();
  const data = local ? { name: local.customer.name, agent_name: local.customer.agent_name, address: "" } : serverCustomer;
  const [loadedOrderKey, setLoadedOrderKey] = useState<string>();
  const [placingOrder, setPlacingOrder] = useState(false);
  const [serverOrder, setOrders] = useState<OrderResponse>();
  const orders = local ? { id: 0, items: draftOrderItems(local.draft) } : serverOrder;
  const fromLocal = Boolean(local);
  const locked = placingOrder || local?.draft.pending;
  const addItem = () => {
    if (locked) return;
    if (local) local.show("scanner");
    else router.push(`${basePath}/${id}/scanner`);
  };
  const [loadError, setLoadError] = useState<LoadError | null>(null);
  const [reloadKey, setReloadKey] = useState(0);
  const orderKeyToLoad = `${id}:${isAdmin}:${reloadKey}`;
  const [showOutOfStockModal, setShowOutOfStockModal] = useState(false);
  const [outOfStockItems, setOutOfStockItems] = useState<OutOfStockItem[]>([]);
  const [showMergeWarning, setShowMergeWarning] = useState(false);
  const [expectedDeliveryDate, setExpectedDeliveryDate] = useState(local?.draft.fields?.expected_delivery_date ?? "");
  const [preferredTransportID, setPreferredTransportID] = useState<
    number | null
  >(local?.draft.fields ? local.draft.fields.preferred_transport : local?.customer.preferred_transport_id ?? null);
  const { numericOptions: transports, loading: loadingTransports } = useActiveTransports(!fromLocal || local?.online === true);
  const [showLeaveConfirm, setShowLeaveConfirm] = useState(false);
  const [notes, setNotes] = useState(local?.draft.fields?.notes ?? "");
  const pendingDeliveryWrites = useRef(0);
  const [deliveryRefresh, setDeliveryRefresh] = useState(0);
  const retainedDelivery = local?.draft.fields;
  const defaultTransport = local?.customer.preferred_transport_id;
  useEffect(() => {
    if (!fromLocal || pendingDeliveryWrites.current) return;
    setExpectedDeliveryDate(retainedDelivery?.expected_delivery_date ?? "");
    setPreferredTransportID(retainedDelivery ? retainedDelivery.preferred_transport : defaultTransport ?? null);
    setNotes(retainedDelivery?.notes ?? "");
  }, [defaultTransport, deliveryRefresh, fromLocal, retainedDelivery]);
  const saveDelivery = (change: Partial<DraftDelivery>) => {
    if (!local || locked) return;
    pendingDeliveryWrites.current++;
    void local.saveFields(change).catch((error: Error) => toastError(error.message)).finally(() => {
      if (--pendingDeliveryWrites.current === 0) setDeliveryRefresh((n) => n + 1);
    });
  };

  useBackButton({
    onBack: useCallback(() => {
      if (fromLocal) return;
      setShowLeaveConfirm(true);
    }, [fromLocal]),
    preventNavigation: !fromLocal,
  });

  const isReady = useRef(false);
  const placing = useRef(false);
  const deliveryWrites = useRef(Promise.resolve());
  const deliveryRevision = useRef<number | undefined>(undefined);
  const loadedWorkspace = useRef<string | null>(null);
  const deliveryChanged = useRef(false);
  const loadedDraftId = useRef<number | undefined>(undefined);
  const draftId = serverOrder?.id;

  const deliveryFields = () => ({
    expected_delivery_date: expectedDeliveryDate || null,
    preferred_transport: preferredTransportID ?? null,
    notes: notes || null,
    details_revision: deliveryRevision.current,
  });

  useEffect(() => {
    if (fromLocal || !isReady.current || !deliveryChanged.current || draftId === undefined) return;
    let current = true;
    const workspace = loadedWorkspace.current;
    const timer = setTimeout(() => {
      deliveryWrites.current = deliveryWrites.current.then(async () => {
        if (!current || !isReady.current || placing.current || captureCommercialWorkspace() !== workspace ||
            loadedDraftId.current !== draftId) return;
        const saved = await orderApi.saveDraftDetails(draftId, {
          expected_delivery_date: expectedDeliveryDate || null,
          preferred_transport: preferredTransportID ?? null,
          notes: notes || null,
          details_revision: deliveryRevision.current,
        });
        if (loadedDraftId.current === draftId && loadedWorkspace.current === workspace) {
          deliveryRevision.current = saved.details_revision;
        }
      }).catch((error: AxiosError) => {
        if (error.response?.status === 409 && !placing.current && loadedDraftId.current === draftId &&
            captureCommercialWorkspace() === workspace) {
          toastError("Order details changed. Reload before saving these changes.");
        }
      });
    }, 600);

    return () => { current = false; clearTimeout(timer); };
  }, [expectedDeliveryDate, preferredTransportID, notes, fromLocal, draftId]);

  interface MergeGroup {
    item_name: string;
    size_group: string;
    items: Array<{ id: number; quantity: number }>;
    total: number;
  }

  const duplicateGroups = (() => {
    if (!orders?.items.length) return [];
    const map = new Map<
      string,
      Array<{ id: number; quantity: number; item_name: string }>
    >();
    for (const item of orders.items) {
      if (!item.item || item.variant == null) continue;
      const key = `${item.item.id}-${item.variant}-${item.size_group}-${item.item_price}`;
      const group = map.get(key) || [];
      group.push({
        id: item.id,
        quantity: item.quantity,
        item_name: item.item?.name || item.item_name || "Unknown Item",
      });
      map.set(key, group);
    }
    const groups: MergeGroup[] = [];
    for (const [, items] of map) {
      if (items.length > 1) {
        const total = items.reduce((sum, i) => sum + i.quantity, 0);
        groups.push({
          item_name: items[0].item_name,
          size_group:
            items[0].quantity > 0
              ? orders.items.find((o) => o.id === items[0].id)?.size_group || ""
              : "",
          items: items.map((i) => ({ id: i.id, quantity: i.quantity })),
          total,
        });
      }
    }
    return groups;
  })();

  const outOfStockItemIds = outOfStockItems.map((item) => item.order_item_id);
  const totalSets =
    orders?.items.reduce((sum, item) => sum + item.quantity, 0) || 0;
  const totalPieces =
    orders?.items.reduce(
      (sum, item) => sum + item.quantity * (item.piece_count || 1),
      0,
    ) || 0;
  const totalMoney =
    orders?.items.reduce(
      (sum, item) =>
        sum +
        (Number(item.item_price) || 0) *
          item.quantity *
          (item.piece_count || 1),
      0,
    ) || 0;

  const handlePlaceOrder = async () => {
    if (placing.current) return;
    if (local) {
      placing.current = true;
      setPlacingOrder(true);
      try {
        if (!local.online && !local.draft.pending) {
          await local.queueOffline();
          toastSuccess("Order queued for automatic submission.");
          return;
        }
        const orderId = await local.submit();
        toastSuccess("Order placed successfully!");
        router.push(afterPlacePath(orderId));
      } catch (error) {
        toastError(error instanceof Error ? error.message : "Failed to place order");
      } finally {
        placing.current = false;
        setPlacingOrder(false);
      }
      return;
    }
    const workspace = loadedWorkspace.current;
    if (draftId === undefined || captureCommercialWorkspace() !== workspace) return;
    if (duplicateGroups.length > 0) {
      setShowMergeWarning(true);
      return;
    }
    placing.current = true;
    setPlacingOrder(true);
    try {
      await deliveryWrites.current;
      if (captureCommercialWorkspace() !== workspace || loadedDraftId.current !== draftId) return;
      await orderApi.placeOrder(draftId, deliveryFields());
      if (captureCommercialWorkspace() !== workspace || loadedDraftId.current !== draftId) return;
      isReady.current = false;
      toastSuccess("Order placed successfully!");
      router.push(afterPlacePath(draftId));
    } catch (error) {
      const axiosError = error as AxiosError<PlaceOrderError>;
      if (axiosError.response?.data?.out_of_stock_items) {
        setOutOfStockItems(axiosError.response.data.out_of_stock_items);
        setShowOutOfStockModal(true);
      } else {
        toastError(axiosError.response?.data?.error || "Failed to place order");
      }
    } finally {
      placing.current = false;
      setPlacingOrder(false);
    }
  };

  const handleProceedWithPlaceOrder = async () => {
    setShowMergeWarning(false);
    const workspace = loadedWorkspace.current;
    if (placing.current || draftId === undefined || captureCommercialWorkspace() !== workspace) return;
    placing.current = true;
    setPlacingOrder(true);
    try {
      await deliveryWrites.current;
      if (captureCommercialWorkspace() !== workspace || loadedDraftId.current !== draftId) return;
      await orderApi.placeOrder(draftId, { ...deliveryFields(), merge_duplicates: true });
      if (captureCommercialWorkspace() !== workspace || loadedDraftId.current !== draftId) return;
      isReady.current = false;
      toastSuccess("Order placed successfully!");
      router.push(afterPlacePath(draftId));
    } catch (error) {
      const axiosError = error as AxiosError<PlaceOrderError>;
      if (axiosError.response?.data?.out_of_stock_items) {
        setOutOfStockItems(axiosError.response.data.out_of_stock_items);
        setShowOutOfStockModal(true);
      } else {
        toastError(axiosError.response?.data?.error || "Failed to place order");
      }
    } finally {
      placing.current = false;
      setPlacingOrder(false);
    }
  };

  useEffect(() => {
    if (fromLocal) return;
    let current = true;
    isReady.current = false;
    deliveryChanged.current = false;
    loadedDraftId.current = undefined;
    const workspace = captureCommercialWorkspace();
    const fetchData = async () => {
      try {
        const numericId = parseInt(id, 10);
        const response = await customerApi.getOne(numericId);
        if (!current) return;
        setData(response);
        const key = localStorage.getItem("orderKey");
        if (key) {
          const res2 = await orderApi.getOne(Number(key));
          if (!current) return;
          if (captureCommercialWorkspace() !== workspace || res2.customer_details.id !== numericId) {
            setLoadError({ kind: "notfound" });
            return;
          }
          deliveryRevision.current = res2.details_revision;
          loadedWorkspace.current = workspace;
          loadedDraftId.current = res2.id;
          setOrders(res2);
          setLoadError(null);
          setPreferredTransportID(
            res2.preferred_transport || response.preferred_transport,
          );
          setExpectedDeliveryDate(res2.expected_delivery_date || "");
          setNotes(res2.notes || "");
          isReady.current = true;
        } else if (isAdmin) {
          setLoadError({ kind: "notfound" });
        }
      } catch (e) {
        if (!current) return;
        console.error("Error fetching order details:", e);
        const axiosError = e as AxiosError<{ error?: string; detail?: string }>;
        const status = axiosError.response?.status;
        console.error("Order details load failed:", status ?? "network error");
        if (status === 404) {
          setLoadError({ kind: "notfound" });
        } else {
          setLoadError({
            kind: "error",
            message: extractErrorMessage(
              axiosError.response?.data,
              "Something went wrong",
            ),
          });
        }
      } finally {
        if (current) setLoadedOrderKey(orderKeyToLoad);
      }
    };
    void fetchData();
    return () => { current = false; };
  }, [id, isAdmin, orderKeyToLoad, fromLocal]);

  const handleDeleteItem = (itemId: number) => {
    setOrders((prev) => {
      if (!prev) return prev;
      return {
        ...prev,
        items: prev.items.filter((item) => item.id !== itemId),
      };
    });
  };

  useEffect(() => {
    if (!fromLocal && loadedOrderKey === orderKeyToLoad && loadError && !isAdmin) {
      toastError("Server Error");
      router.push(`${basePath}/`);
    }
  }, [loadError, isAdmin, router, basePath, fromLocal, loadedOrderKey, orderKeyToLoad]);

  if (!fromLocal && loadedOrderKey !== orderKeyToLoad) return <PageLoading />;

  if (!fromLocal && loadError && isAdmin) {
    const isNotFound = loadError.kind === "notfound";
    return (
      <div className="min-h-screen flex items-center justify-center px-6">
        <div className="text-center max-w-sm">
          <div className="w-14 h-14 rounded-2xl bg-amber-100 flex items-center justify-center mx-auto mb-4">
            <AlertTriangle size={26} className="text-amber-500" />
          </div>
          <h1 className="text-lg font-black text-gray-900">
            {isNotFound ? "Order unavailable" : "Something went wrong"}
          </h1>
          <p className="text-sm text-gray-500 mt-2 mb-6">
            {isNotFound
              ? "This order draft has expired or was removed. You can start a new order for this customer."
              : loadError.message}
          </p>
          {isNotFound ? (
            <StockFlowButton
              text="Start new order"
              variant="filled"
              onClick={() => router.push(`/admin/order/new?customer=${id}`)}
              className="w-full h-12 rounded-2xl"
            />
          ) : (
            <StockFlowButton
              text="Retry"
              variant="filled"
              onClick={() => {
                setLoadError(null);
                setReloadKey((k) => k + 1);
              }}
              className="w-full h-12 rounded-2xl"
            />
          )}
        </div>
      </div>
    );
  }

  return (
    <div className="min-h-screen pb-36">
      {/* Header */}
      <div className="bg-white border-b border-gray-100 px-4 py-4 sticky top-0 z-20">
        <div className="max-w-lg mx-auto flex items-center gap-3">
          <button
            onClick={() => local ? local.show("") : setShowLeaveConfirm(true)}
            className="p-2 -ml-1 rounded-xl hover:bg-gray-50 text-gray-400 transition-colors"
          >
            <ChevronLeft size={22} />
          </button>
          <div className="flex-1">
            <h1 className="text-lg font-black text-gray-900 leading-none">
              Order Details
            </h1>
            <p className="text-[10px] text-gray-400 font-bold uppercase tracking-widest mt-0.5">
              Step 2 — Add Items
            </p>
          </div>
          {/* Item count pill in header */}
          {orders && orders.items.length > 0 && (
            <div className="flex items-center gap-1.5 bg-primary/8 border border-primary/15 rounded-full px-3 py-1">
              <Package size={12} className="text-primary" />
              <span className="text-xs font-black text-primary">
                {orders.items.length}
              </span>
            </div>
          )}
        </div>
      </div>

      {isAdmin && (
        <div className="bg-primary/5 border-b border-primary/10 px-4 py-2">
          <div className="max-w-lg mx-auto flex items-center justify-between gap-3 text-[11px]">
            <span className="font-bold text-gray-700 truncate">
              Order for {data?.name ?? "—"}
            </span>
            <span className="text-gray-400 font-medium shrink-0">
              Agent: {data?.agent_name || "—"}
            </span>
          </div>
        </div>
      )}

      <div className="max-w-lg mx-auto px-4 pt-6 space-y-6">
        {local && (!local.online || local.draft.pending || local.draft.submissionIssue) && <p role="status" className="text-sm text-gray-600">
          {local.draft.automatic ? "Queued on this device. StockFlow will submit when the connection and customer access are verified." :
            local.draft.pending ? "Submission unconfirmed. Use Place Order to check the same submission." :
            local.draft.submissionIssue ?? "Draft saved on this device. You can queue it for submission when connected."}
        </p>}
        {/* Customer Card */}
        <div className="bg-white rounded-2xl border border-gray-100 shadow-sm overflow-hidden">
          <div className="items-center gap-4 p-4">
            <div className="flex pb-4 items-center gap-4">
              <div className="w-11 h-11 rounded-xl bg-primary/10 flex items-center justify-center flex-shrink-0">
                <User size={20} className="text-primary" />
              </div>
              <div className="flex-1 min-w-0">
                <p className="text-[10px] font-black uppercase tracking-widest text-gray-400 leading-none mb-1">
                  Customer
                </p>
                <h3 className="text-base font-black text-gray-900 truncate">
                  {data?.name}
                </h3>
              </div>
            </div>
            {data?.address && (
              <div className="flex items-start gap-2 px-4 py-2.5 bg-gray-50 border-t border-gray-100">
                <MapPin
                  size={12}
                  className="text-gray-400 mt-0.5 flex-shrink-0"
                />
                <p className="text-xs text-gray-500 leading-relaxed">
                  {data.address}
                </p>
              </div>
            )}
          </div>

          <div className="bg-white border-t border-gray-100 p-4 space-y-4">
            <h3 className="text-sm font-bold text-gray-900">
              Delivery Options
            </h3>
            <div className="grid grid-cols-2 gap-4">
              <div>
                <label className="text-[8px] md:text-[10px] font-bold uppercase tracking-widest text-gray-400 mb-1.5 block">
                  Expected Delivery Date
                </label>
                <div className="relative">
                  <input
                    type="date"
                    value={expectedDeliveryDate}
                    disabled={locked}
                    onChange={(e) => {
                      deliveryChanged.current = true;
                      setExpectedDeliveryDate(e.target.value);
                      saveDelivery({ expected_delivery_date: e.target.value || null });
                    }}
                    min={new Date().toISOString().split("T")[0]}
                    className="w-full px-2 py-3 bg-gray-50 border border-gray-100 rounded-xl focus:border-primary focus:ring-2 focus:ring-primary/10 text-sm"
                  />
                </div>
                <p className="text-[8px] text-gray-400 mt-1">
                  Leave empty for &quot;Whenever&quot;
                </p>
              </div>

              <div>
                <label className="text-[8px] md:text-[10px] font-bold uppercase tracking-widest text-gray-400 mb-1.5 block">
                  Preferred Transport
                </label>
                <select
                  value={preferredTransportID || ""}
                  onChange={(e) => {
                    deliveryChanged.current = true;
                    const preferred = Number(e.target.value) || null;
                    setPreferredTransportID(preferred);
                    saveDelivery({ preferred_transport: preferred });
                  }}
                  disabled={loadingTransports || locked || local?.online === false}
                  className="w-full px-4 py-3 bg-gray-50 border border-gray-100 rounded-xl focus:border-primary focus:ring-2 focus:ring-primary/10 text-sm appearance-none"
                >
                  <option value="">None</option>
                  {transports.map((t) => (
                    <option key={t.value} value={t.value}>
                      {t.label}
                    </option>
                  ))}
                </select>
              </div>
            </div>
            <div>
              <label className="text-[8px] md:text-[10px] font-bold uppercase tracking-widest text-gray-400 mb-1.5 block">
                Notes
              </label>
              <textarea
                value={notes}
                disabled={locked}
                maxLength={200}
                onChange={(e) => {
                  deliveryChanged.current = true;
                  setNotes(e.target.value);
                  saveDelivery({ notes: e.target.value || null });
                }}
                placeholder="Any special instructions or remarks..."
                rows={3}
                className="w-full px-3 py-2.5 bg-gray-50 border border-gray-100 rounded-xl focus:border-primary focus:ring-2 focus:ring-primary/10 text-sm resize-none"
              />
            </div>
          </div>
        </div>

        {/* Items Section */}
        <div>
          {/* Section header */}
          <div className="flex items-center justify-between mb-3">
            <div>
              <h2 className="text-base font-black text-gray-900">
                Order Items
              </h2>
              <p className="text-[10px] font-bold uppercase tracking-widest text-gray-400 mt-0.5">
                {orders?.items.length
                  ? `${orders.items.length} item${orders.items.length !== 1 ? "s" : ""} added`
                  : "No items yet"}
              </p>
            </div>
            <StockFlowButton
              text="Add Item"
              variant="filled"
              icon={<Plus className="size-4" />}
              onClick={addItem}
              className="shadow-md shadow-primary/20 active:scale-95 transition-all text-sm h-10 px-4 rounded-xl"
            />
          </div>

          {/* Empty state */}
          {!orders || orders.items.length === 0 ? (
            <div
              onClick={addItem}
              className="flex flex-col items-center justify-center py-14 bg-white rounded-2xl border-2 border-dashed border-gray-200 cursor-pointer hover:border-primary/30 hover:bg-primary/2 transition-all group"
            >
              <div className="w-14 h-14 rounded-2xl bg-gray-100 group-hover:bg-primary/10 flex items-center justify-center mb-3 transition-colors">
                <ShoppingBag
                  size={26}
                  className="text-gray-300 group-hover:text-primary transition-colors"
                />
              </div>
              <p className="text-gray-500 text-sm font-bold">
                No items added yet
              </p>
              <p className="text-xs text-gray-400 mt-1">
                Tap to scan or search items
              </p>
            </div>
          ) : (
            <div className="bg-white rounded-2xl border border-gray-100 shadow-sm overflow-hidden">
              <OrderItem
                orderId={orders.id}
                items={orders.items}
                isDeletable={!locked}
                isEditable={!locked}
                removeDraftItem={local?.removeLine}
                editDraftItem={local ? (item) => {
                  const line = local.draft.items[item.id - 1];
                  if (line) local.show(line.qr_code);
                } : undefined}
                outOfStockItemIds={outOfStockItemIds}
                onDeleteItem={handleDeleteItem}
              />
            </div>
          )}
        </div>

        {/* Order Totals */}
        {orders && orders.items.length > 0 && (
          <OrderTotals
            totalSets={totalSets}
            totalPieces={totalPieces}
            totalPrice={totalMoney}
            onPlaceOrder={handlePlaceOrder}
            isLoading={placingOrder}
            disabled={Boolean(local?.draft.automatic || (local?.draft.pending && !local.online))}
            buttonText={local?.draft.automatic ? "Queued" : local?.online === false ? "Queue Order" : "Place Order"}
          />
        )}
      </div>

      {/* ── Modals ── */}

      {/* Out of Stock Modal */}
      {showOutOfStockModal && (
        <Modal
          icon={<AlertTriangle size={18} className="text-red-500" />}
          iconBg="bg-red-100"
          title="Out of Stock"
          description="Some items are unavailable. Stock may have been taken by another agent."
          onClose={() => setShowOutOfStockModal(false)}
          actions={
            <>
              <ModalButton
                variant="ghost"
                onClick={() => setShowOutOfStockModal(false)}
              >
                Cancel
              </ModalButton>
              <ModalButton
                variant="primary"
                onClick={() => setShowOutOfStockModal(false)}
              >
                Remove Items
              </ModalButton>
            </>
          }
        >
          {(() => {
            const grouped = outOfStockItems.reduce(
              (acc, item) => {
                const key = item.order_item_id;
                if (!acc[key]) {
                  acc[key] = {
                    item_name: item.item_name,
                    size_group: item.size_group,
                    required: item.required,
                    available: item.available,
                    order_item_id: item.order_item_id,
                  };
                } else {
                  acc[key].available = Math.min(
                    acc[key].available,
                    item.available,
                  );
                }
                return acc;
              },
              {} as Record<
                number,
                {
                  item_name: string;
                  size_group: string;
                  required: number;
                  available: number;
                  order_item_id: number;
                }
              >,
            );

            return Object.values(grouped).map((item, idx) => (
              <div
                key={idx}
                className="bg-red-50 rounded-xl p-3 border border-red-100"
              >
                <p className="font-bold text-gray-900 text-sm">
                  {item.item_name}
                </p>
                <p className="text-xs text-gray-500 mt-0.5">
                  {item.size_group}
                </p>
                <div className="flex gap-4 mt-2">
                  <span className="text-xs text-gray-500">
                    Requested:{" "}
                    <span className="font-bold text-gray-800">
                      {item.required}
                    </span>
                  </span>
                  <span className="text-xs text-gray-500">
                    Available:{" "}
                    <span className="font-bold text-red-600">
                      {item.available}
                    </span>
                  </span>
                </div>
              </div>
            ));
          })()}
        </Modal>
      )}

      {/* Merge Warning Modal */}
      {showMergeWarning && (
        <Modal
          icon={<AlertTriangle size={18} className="text-amber-500" />}
          iconBg="bg-amber-100"
          title="Duplicate Items"
          description="Some items share the same colour and size range. They'll be combined into one entry with the total quantity."
          onClose={() => setShowMergeWarning(false)}
          actions={
            <>
              <ModalButton
                variant="ghost"
                onClick={() => setShowMergeWarning(false)}
              >
                Cancel
              </ModalButton>
              <ModalButton
                variant="primary"
                onClick={handleProceedWithPlaceOrder}
                disabled={placingOrder}
              >
                {placingOrder ? "Merging…" : "Proceed"}
              </ModalButton>
            </>
          }
        >
          {duplicateGroups.map((group, idx) => (
            <div
              key={idx}
              className="bg-amber-50 rounded-xl p-3 border border-amber-100"
            >
              <p className="font-bold text-gray-900 text-sm">
                {group.item_name}
              </p>
              <p className="text-xs text-gray-500 mt-0.5">{group.size_group}</p>
              <div className="flex items-center gap-1.5 mt-2 flex-wrap">
                {group.items.map((item, i) => (
                  <span key={item.id} className="flex items-center gap-1.5">
                    <span className="text-xs font-bold bg-white border border-amber-200 text-amber-700 rounded-lg px-2 py-0.5">
                      {item.quantity} sets
                    </span>
                    {i < group.items.length - 1 && (
                      <span className="text-gray-400 text-xs">+</span>
                    )}
                  </span>
                ))}
                <span className="text-gray-400 text-xs mx-0.5">=</span>
                <span className="text-xs font-black text-amber-600 bg-amber-100 border border-amber-200 rounded-lg px-2 py-0.5">
                  {group.total} sets
                </span>
              </div>
            </div>
          ))}
        </Modal>
      )}

      {/* Leave Confirmation Modal */}
      {showLeaveConfirm && (
        <Modal
          icon={<AlertTriangle size={18} className="text-amber-500" />}
          iconBg="bg-amber-100"
          title="Leave Order?"
          description="Your current order progress may be lost if you go back."
          onClose={() => setShowLeaveConfirm(false)}
          actions={
            <>
              <ModalButton
                variant="ghost"
                onClick={() => setShowLeaveConfirm(false)}
              >
                Stay
              </ModalButton>

              <ModalButton
                variant="primary"
                onClick={() => {
                  setShowLeaveConfirm(false);
                  router.push(basePath);
                }}
              >
                Leave
              </ModalButton>
            </>
          }
        >
          <div className="bg-amber-50 rounded-xl p-3 border border-amber-100">
            <p className="text-sm text-amber-800 font-medium">
              Are you sure you want to leave this page?
            </p>
          </div>
        </Modal>
      )}
    </div>
  );
}

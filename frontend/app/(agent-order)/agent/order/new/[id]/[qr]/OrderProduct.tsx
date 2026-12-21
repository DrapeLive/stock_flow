"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useParams, useRouter } from "next/navigation";
import axios from "axios";
import { AlertTriangle, Info } from "lucide-react";
import { itemApi } from "@/lib/api/item";
import { orderApi } from "@/lib/api/order";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";
import { PageLoading } from "@/components/ui/Loading";
import { toastSuccess, toastError } from "@/lib/toast";
import type { ItemQRResponse, ItemVariant } from "@/types/item";

import { getAvailableSizeRanges, getAvailableStockForSizeGroup } from "./utils";

import ProductHeader from "./components/ProductHeader";
import ProductImage from "./components/ProductImage";
import ProductInfo from "./components/ProductInfo";
import VariantSelector from "./components/VariantSelector";
import SizeGroupSelector from "./components/SizeGroupSelector";
import QuantitySelector from "./components/QuantitySelector";
import SubmitButton from "./components/SubmitButton";
import { useBackButton } from "@/util/useBackButton";
import { useOrderFlow } from "@/context/OrderFlowContext";
import type { LocalOrder } from "@/lib/sync/localOrderDraft";
import { Modal, ModalButton } from "@/components/ui/custom/Modals";

export default function ProductDetailPage({ local }: { local?: LocalOrder }) {
    const params = useParams<{ id: string; qr: string }>();
    const id = local ? String(local.customer.id) : params.id as string;
    const qr = local?.qr ?? params.qr;
    const localRef = useRef(local);
    useEffect(() => { localRef.current = local; }, [local]);
    const [lastKnown, setLastKnown] = useState(false);
    const router = useRouter();

    const { basePath, agentId } = useOrderFlow();

    const [data, setData] = useState<ItemQRResponse | null>(null);
    const [quantity, setQuantity] = useState<number>(1);
    const [selectedVariant, setSelectedVariant] = useState<ItemVariant | null>(
        null,
    );
    const [selectedSizeGroup, setSelectedSizeGroup] = useState<string | null>(
        null,
    );

    const [showNotAssignedModal, setShowNotAssignedModal] = useState(false);

    // ─── Separated loading states ──────────────────────────────────────────────
    const [pageLoading, setPageLoading] = useState(true); // initial data fetch
    const [submitting, setSubmitting] = useState(false); // submit button only

    const [validationError, setValidationError] = useState<string | null>(null);
    const [existingOrderItems, setExistingOrderItems] = useState<
        Array<{
            id: number;
            variant_id: number;
            size_group: string;
            quantity: number;
            stock_reserved?: boolean;
        }>
    >([]);

    const existingSelectedItem = useMemo(
        () =>
            selectedVariant && selectedSizeGroup
                ? (existingOrderItems.find(
                      (item) =>
                          item.variant_id === selectedVariant.id &&
                          item.size_group === selectedSizeGroup,
                  ) ?? null)
                : null,
        [selectedVariant, selectedSizeGroup, existingOrderItems],
    );
    const isEditMode = existingSelectedItem !== null;
    const editingItemId = existingSelectedItem?.id ?? null;

    const back = useCallback(() => {
        if (local) local.show();
        else router.push(`${basePath}/${id}`);
    }, [local, router, basePath, id]);
    useBackButton({
        preventNavigation: !local,
        onBack: back,
    });

    // ─── Initial data fetch (pageLoading only) ─────────────────────────────────
    useEffect(() => {
        setPageLoading(true);
        let active = true;
        let request = 0;
        let item: ItemQRResponse | null = null;
        const fetchData = async () => {
            const current = ++request;
            const workspace = captureCommercialWorkspace();
            const draft = localRef.current;
            let saved = false;
            try {
                const product = async () => {
                    if (!draft) return itemApi.byqr(qr, agentId);
                    if (navigator.onLine) {
                        try { return await itemApi.byqr(qr, agentId); }
                        catch (error) {
                            if (axios.isAxiosError(error) && error.response) throw error;
                        }
                    }
                    saved = true;
                    return draft.findProduct(qr);
                };
                const [itemResponse, orderResponse] = await Promise.all([
                    product(),
                    (async () => {
                        const orderKey = draft ? null : localStorage.getItem("orderKey");
                        if (orderKey) {
                            return orderApi.getOne(parseInt(orderKey, 10));
                        }
                        return null;
                    })(),
                ]);

                if (!active || current !== request || workspace !== captureCommercialWorkspace()) return;
                if (!itemResponse) throw new Error("This item is unavailable in the saved catalogue.");
                setLastKnown(saved);
                item = itemResponse;
                setData(itemResponse);
                setShowNotAssignedModal(false);
                if (itemResponse.variants?.length > 0) {
                    setSelectedVariant((currentVariant) =>
                        itemResponse.variants.find((variant) => variant.id === currentVariant?.id) ??
                        itemResponse.variants.find(
                            (v) =>
                                v.id === (itemResponse.matched_variant_id || 0),
                        ) ?? itemResponse.variants[0],
                    );
                }

                if (draft) {
                    setExistingOrderItems(draft.draft.items.map((line, index) => ({
                        id: index + 1,
                        variant_id: line.variant_id ?? itemResponse.variants.find((v) => v.qr_code === line.qr_code)?.id ?? 0,
                        size_group: line.size_group,
                        quantity: line.quantity,
                        stock_reserved: false,
                    })));
                } else if (orderResponse) {
                    setExistingOrderItems(
                        orderResponse.items.map((item) => ({
                            id: item.id,
                            variant_id: item.variant || 0,
                            size_group: item.size_group || "",
                            quantity: item.quantity,
                            stock_reserved: item.stock_reserved,
                        })),
                    );
                }
            } catch (e: any) {
                if (!active || current !== request || workspace !== captureCommercialWorkspace()) return;
                setData(null);
                setSelectedVariant(null);
                setExistingOrderItems([]);
                const errorMsg = e?.response?.data?.error || "";
                if (errorMsg.includes("not assigned to you")) {
                    setShowNotAssignedModal(true);
                } else {
                    console.error("Error fetching product details:", e);
                }
            } finally {
                if (active && current === request) setPageLoading(false);
            }
        };
        void fetchData();
        const unsubscribe = subscribeSyncRefresh((event) => {
            const id = Number(event.entity_id);
            switch (event.entity) {
                case "order": return event.entity_id === localStorage.getItem("orderKey");
                case "item":
                case "catalogue_access": return item?.id === id;
                case "item_variant": return !!item?.variants.some((variant) => variant.id === id);
                case "inventory": return !!item?.variants.some((variant) => variant.sizes.some((size) => size.id === id));
                default: return false;
            }
        }, fetchData, () => {
            request++;
            setData(null);
            setSelectedVariant(null);
            setExistingOrderItems([]);
        });
        const onConnect = () => { if (localRef.current) void fetchData(); };
        window.addEventListener("online", onConnect);
        window.addEventListener("offline", onConnect);
        return () => {
            window.removeEventListener("online", onConnect);
            window.removeEventListener("offline", onConnect);
            active = false;
            unsubscribe();
        };
    }, [qr, agentId]);

    const sizeGroups = getAvailableSizeRanges(selectedVariant, data?.type);
    const stockFor = useCallback((group: string) => {
        if (!selectedVariant) return 0;
        const lines = existingOrderItems.filter((item) => item.variant_id === selectedVariant.id);
        const editing = lines.find((item) => item.size_group === group);
        const adjustments = lines.flatMap((item) => {
            if (item.stock_reserved && item.id === editing?.id) {
                return [{ ...item, quantity: -item.quantity }];
            }
            return !item.stock_reserved && item.id !== editing?.id ? [item] : [];
        });
        return getAvailableStockForSizeGroup(selectedVariant, group, adjustments);
    }, [selectedVariant, existingOrderItems]);

    const sizeGroupMeta = useMemo(() => {
        if (!selectedVariant)
            return {} as Record<
                string,
                { stock: number; alreadyAdded: boolean }
            >;

        return Object.fromEntries(
            sizeGroups.map((group) => {
                const stock = stockFor(group);
                const alreadyAdded = existingOrderItems.some(
                    (item) =>
                        item.variant_id === selectedVariant.id &&
                        item.size_group === group &&
                        (isEditMode ? item.id !== editingItemId : true),
                );

                return [group, { stock, alreadyAdded }];
            }),
        );
    }, [
        sizeGroups,
        selectedVariant,
        existingOrderItems,
        isEditMode,
        editingItemId,
        stockFor,
    ]);

    useEffect(() => {
        if (sizeGroups.length > 0 && !selectedSizeGroup) {
            const isAvailable = (group: string) =>
                sizeGroups.includes(group) && stockFor(group) > 0;

            if (data?.type == "kids") {
                if (isAvailable("20-36")) {
                    setSelectedSizeGroup("20-36");
                } else if (!isAvailable("20-24") && isAvailable("26-36")) {
                    setSelectedSizeGroup("26-36");
                } else if (!isAvailable("32-36") && isAvailable("20-30")) {
                    setSelectedSizeGroup("20-30");
                } else if (isAvailable("20-24")) {
                    setSelectedSizeGroup("20-24");
                } else if (isAvailable("32-36")) {
                    setSelectedSizeGroup("32-36");
                }
            } else {
                const firstAvailable =
                    sizeGroups.find((group) => stockFor(group) > 0) ??
                    sizeGroups[0];
                setSelectedSizeGroup(firstAvailable);
            }
        }
    }, [
        sizeGroups,
        selectedSizeGroup,
        existingOrderItems,
        selectedVariant,
        data?.type,
        stockFor,
    ]);

    const availableStock = selectedSizeGroup ? stockFor(selectedSizeGroup) : 0;

    useEffect(() => {
        if (quantity > availableStock) {
            setValidationError(
                `Only ${availableStock} items available for selected size group`,
            );
        } else {
            setValidationError(null);
        }
    }, [quantity, availableStock]);

    const handleVariantSelect = (variant: ItemVariant) => {
        const existingForThisVariant = existingOrderItems.find(
            (item) => item.variant_id === variant.id,
        );
        setSelectedVariant(variant);
        setSelectedSizeGroup(null);
        setQuantity(existingForThisVariant?.quantity ?? 1);
        setValidationError(null);
    };

    const handleSizeGroupSelect = (value: string) => {
        const existingForSize = existingOrderItems.find(
            (item) =>
                selectedVariant &&
                item.variant_id === selectedVariant.id &&
                item.size_group === value,
        );
        setQuantity(existingForSize?.quantity ?? 1);
        setSelectedSizeGroup(value);
        setValidationError(null);
    };

    // ─── Submit: only setSubmitting, page stays intact ─────────────────────────
    const handleSubmit = async () => {
        if (!selectedVariant) {
            setValidationError("Please select a color/variant");
            return;
        }
        if (!selectedSizeGroup) {
            setValidationError("Please select a size group");
            return;
        }
        if (quantity < 1) {
            setValidationError("Quantity must be at least 1");
            return;
        }
        if (quantity > availableStock) {
            setValidationError(
                `Only ${availableStock} items available for selected size group`,
            );
            return;
        }

        setValidationError(null);

        if (local && data) {
            setSubmitting(true);
            try {
                await local.saveLine({
                    name: data.name, item_id: data.id, type: data.type, variant_id: selectedVariant.id,
                    qr_code: selectedVariant.qr_code, variant: selectedVariant.display_order,
                    image: selectedVariant.image, size_group: selectedSizeGroup, quantity, expected_price: data.price,
                });
                local.show();
            } catch (error) {
                setValidationError(error instanceof Error ? error.message : "The item could not be saved.");
                setSubmitting(false);
            }
            return;
        }
        const orderKey = localStorage.getItem("orderKey");
        if (!orderKey) {
            setValidationError(
                "Order session not found. Please restart the order.",
            );
            return;
        }

        setSubmitting(true);
        try {
            const orderId = parseInt(orderKey, 10);

            const existingSameVariant = existingOrderItems.find(
                (item) =>
                    item.variant_id === selectedVariant.id &&
                    item.size_group === selectedSizeGroup,
            );

            if (existingSameVariant && !isEditMode) {
                // ── Update quantity for duplicate variant+size ────────────────────────
                await orderApi.updateItem(existingSameVariant.id, {
                    quantity: existingSameVariant.quantity + quantity,
                    expected_quantity: existingSameVariant.quantity,
                    expected_size_group: existingSameVariant.size_group,
                    expected_status: "DRAFT",
                }, orderId);
                toastSuccess("Quantity Updated");
            } else if (isEditMode && editingItemId) {
                // ── Edit existing item ───────────────────────────────────────────────
                const line = existingOrderItems.find((item) => item.id === editingItemId);
                if (!line) throw new Error("This item is no longer in the cart.");
                await orderApi.updateItem(editingItemId, {
                    quantity,
                    expected_quantity: line.quantity,
                    expected_size_group: line.size_group,
                    expected_status: "DRAFT",
                }, orderId);
                toastSuccess("Item Updated");
            } else {
                // ── Add new item — no extra getOne() round-trip ──────────────────────
                await orderApi.addItem(orderId, {
                    qr_code: selectedVariant.qr_code,
                    quantity,
                    size_group: selectedSizeGroup,
                    expected_absent: true,
                    expected_status: "DRAFT",
                });
            }

            // Navigate once all branches succeed — no setSubmitting(false) needed
            router.push(`${basePath}/${id}`);
        } catch (e) {
            console.error("Error adding item to order:", e);
            toastError("Failed to add item", e);
            setSubmitting(false); // only reset on error; navigation handles success
        }
    };

    // ─── Only the initial fetch blocks the full page ────────────────────────────
    if (pageLoading) return <PageLoading />;

    return (
        <div className="min-h-screen bg-gray-50/50 pb-32">
            <ProductHeader
                isEditMode={isEditMode}
                onBack={back}
            />

            <div className="max-w-md mx-auto px-6 pt-6">
                {lastKnown && <p role="status" className="text-sm text-gray-600">
                    Last known stock · confirmed when the order is placed
                </p>}
                <ProductImage
                    image={selectedVariant?.image}
                    alt={data?.name || "Product"}
                />

                <ProductInfo name={data?.name} />

                <VariantSelector
                    variants={data?.variants || []}
                    selectedVariant={selectedVariant}
                    existingOrderItems={existingOrderItems}
                    selectedSizeGroup={selectedSizeGroup}
                    onSelect={handleVariantSelect}
                />
                <h3 className="font-bold">Description</h3>
                <h4 className="py-2">{data?.description}</h4>

                <SizeGroupSelector
                    sizeGroups={sizeGroups}
                    selectedSizeGroup={selectedSizeGroup}
                    availableStock={availableStock}
                    sizeGroupMeta={sizeGroupMeta}
                    onSelect={handleSizeGroupSelect}
                />

                <QuantitySelector
                    quantity={quantity}
                    availableStock={availableStock}
                    isEditMode={isEditMode}
                    onChange={setQuantity}
                />

                {validationError && (
                    <div className="mb-6 p-4 bg-rose-50 border border-rose-100 rounded-2xl flex items-center gap-3 text-rose-500 animate-in fade-in slide-in-from-top-2">
                        <Info size={18} />
                        <p className="text-xs font-bold uppercase tracking-wider">
                            {validationError}
                        </p>
                    </div>
                )}

                {/* submitting → spinner on button only, not full-page takeover */}
                <SubmitButton
                    isEditMode={isEditMode}
                    loading={submitting}
                    disabled={
                        submitting || availableStock === 0 || !!validationError
                    }
                    onClick={handleSubmit}
                />
            </div>

            {showNotAssignedModal && (
                <Modal
                    icon={
                        <AlertTriangle size={18} className="text-amber-500" />
                    }
                    iconBg="bg-amber-100"
                    title="Color Not Assigned!"
                    description="This color is not assigned to you."
                    onClose={() => setShowNotAssignedModal(false)}
                    actions={
                        <>
                            <ModalButton
                                variant="ghost"
                                onClick={() => {
                                    setShowNotAssignedModal(false);
                                    router.push(
                                        `${basePath}/${id}/scanner`,
                                    );
                                }}
                            >
                                Scan another QR
                            </ModalButton>

                            <ModalButton
                                variant="primary"
                                onClick={() => {
                                    setShowNotAssignedModal(false);
                                    router.push(`${basePath}/${id}`);
                                }}
                            >
                                Back to Orders
                            </ModalButton>
                        </>
                    }
                >
                    <div className="bg-amber-50 rounded-xl p-3 border border-amber-100">
                        <p className="text-sm text-amber-800 font-medium">
                            Ask admin to assign this color to you.
                        </p>
                    </div>
                </Modal>
            )}
        </div>
    );
}

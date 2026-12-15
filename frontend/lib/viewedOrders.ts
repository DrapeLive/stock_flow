import { orderApi } from "@/lib/api/order";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";

export async function markOrderAsViewed(orderId: number) {
    await orderApi.markAsViewed(orderId);
}

export function watchViewedOrderIds(update: (ids: Set<number>) => void) {
    let revision = 0;
    let active = true;
    const refresh = async () => {
        const requested = ++revision;
        const scope = captureCommercialWorkspace();
        try {
            const ids = await orderApi.getViewedIds();
            if (active && requested === revision && captureCommercialWorkspace() === scope) update(new Set(ids));
        } catch {
            // Keep current read-state indicators during a temporary outage.
        }
    };
    void refresh();
    const stop = subscribeSyncRefresh((event) => event.entity === "order_read", refresh,
        () => { revision++; update(new Set()); });
    return () => { active = false; stop(); };
}

export function getViewedOrdersCount(
    orderIds: number[],
    viewedIds: Set<number>,
): number {
    return orderIds.filter((id) => !viewedIds.has(id)).length;
}

export function getUnreadIds(
    orderIds: number[],
    viewedIds: Set<number>,
): number[] {
    return orderIds.filter((id) => !viewedIds.has(id));
}

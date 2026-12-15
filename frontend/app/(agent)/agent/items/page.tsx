"use client";
import { useAuth } from "@/context/AuthContext";
import { agentApi } from "@/lib/api/agents";
import { AssignedItem } from "@/types/agent";
import { useRouter } from "next/navigation";
import { useEffect, useState, useCallback } from "react";
import { ItemList } from "@/components/items";
import { ItemType, UIItem } from "@/types/item";
import { useBackButton } from "@/util/useBackButton";
import { useCatalogue } from "@/lib/sync/useCatalogue";

function normalizeAgentItem(item: AssignedItem): UIItem {
    return {
        id: item.id,
        name: item.name,
        type: item.type as ItemType,
        price: item.price,
        variants: item.variants.map((v) => ({
            id: v.id,
            image: v.image,
            qr_code: v.qr_code,
            sizes: v.size_ranges.map((s) => ({
                size_range: s.size_range,
                stock: s.stock,
            })),
        })),
    };
}

export default function MyItemsPage() {
    const { user } = useAuth();
    const catalogue = useCatalogue(user);
    const [response, setResponse] = useState<{ owner: string; items: UIItem[] }>();
    const router = useRouter();
    const userId = user?.id;
    const owner = user && `${user.brand_id}:${user.id}`;

    useBackButton({
        onBack: useCallback(() => {
            router.push("/agent/");
        }, [router]),
    });

    const useServer = !catalogue.enabled || Boolean(catalogue.fallback && !catalogue.data);

    useEffect(() => {
        if (!userId || !owner || !useServer) return;
        let closed = false;
        const fetchData = () => {
            void agentApi.getProfile(userId).then((agent) => {
                if (!closed) setResponse({ owner, items: (agent.assigned_items ?? []).map(normalizeAgentItem) });
            }, () => { if (!closed) setResponse({ owner, items: [] }); });
        };
        fetchData();
        window.addEventListener("focus", fetchData);
        const interval = setInterval(fetchData, 30000);
        return () => {
            closed = true;
            window.removeEventListener("focus", fetchData);
            clearInterval(interval);
        };
    }, [userId, owner, useServer]);

    const handleOrder = useCallback(() => {
        router.push("/agent/order/new");
    }, [router]);

    const handlePriceCheck = useCallback(() => {
        router.push("/agent/items/scanner");
    }, [router]);

    return (
        <ItemList
            items={catalogue.data?.items ?? (useServer && response?.owner === owner ? response?.items ?? [] : [])}
            loading={catalogue.enabled ? !catalogue.data && catalogue.progress === null && !catalogue.error : response?.owner !== owner}
            context="agent"
            onCatalogueQuery={catalogue.enabled ? catalogue.queryCatalogue : undefined}
            hasMoreCatalogue={catalogue.data?.hasMore}
            catalogueStatus={catalogue.progress !== null ? `Downloaded ${catalogue.progress} items` :
                catalogue.error && `${catalogue.error}${catalogue.data ? ". Showing last synced stock." : ""}`}
            onOrder={handleOrder}
            onPriceCheck={handlePriceCheck}
        />
    );
}

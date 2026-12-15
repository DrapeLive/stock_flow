"use client";

import { useEffect, useState } from "react";
import { useRouter } from "next/navigation";
import { useAuth } from "@/context/AuthContext";
import { itemApi } from "@/lib/api/item";
import { orderApi, UnpackedOrderItem } from "@/lib/api/order";
import { ItemStockEntry, UIItem } from "@/types/item";
import { ItemList, StockTab } from "@/components/items";
import { useCatalogue } from "@/lib/sync/useCatalogue";

interface ListItemsProps {
  initialTab?: StockTab;
}

function normalizeAdminItem(item: ItemStockEntry): UIItem {
  return {
    id: item.id,
    name: item.name,
    type: item.type,
    price: item.price,
    variants: item.variants.map((v) => ({
      id: v.id,
      image: v.image,
      qr_code: v.qr_code,
      sizes: v.sizes,
      display_order: v.display_order
    })),
  };
}
const ListItems: React.FC<ListItemsProps> = ({ initialTab }) => {
  const { isAuthenticated, user } = useAuth();
  const catalogue = useCatalogue(user);
  const router = useRouter();
  const owner = user && `${user.brand_id}:${user.id}:${user.business}`;
  const [data, setData] = useState<{ owner: string; items: UIItem[] }>();
  const [ordered, setOrdered] = useState<{ owner: string; items: UnpackedOrderItem[] }>();
  const needsServer = !catalogue.enabled || Boolean(catalogue.fallback && !catalogue.data);

  useEffect(() => {
    if (!isAuthenticated || !owner) return;
    let closed = false;
    const fetchData = () => {
      if (needsServer) void itemApi.getStockList().then((items) => {
        if (!closed) setData({ owner, items: items.map(normalizeAdminItem) });
      }, () => { if (!closed) setData({ owner, items: [] }); });
      void orderApi.getUnpackedOrderItems().then((items) => {
        if (!closed) setOrdered({ owner, items });
      }, () => {});
    };
    fetchData();
    window.addEventListener("focus", fetchData);
    const interval = setInterval(fetchData, 30000);
    return () => {
      closed = true;
      window.removeEventListener("focus", fetchData);
      clearInterval(interval);
    };
  }, [isAuthenticated, needsServer, owner]);

  const handleEdit = (id: number) => {
    router.push(`/admin/items/edit/${id}`);
  };

  const handlePrintAll = (id: number) => {
    router.push(`/admin/items/qr-print?item=${id}`);
  };

  const handlePrintQR = (qr: string, id: number) => {
    router.push(`/admin/items/qr-print?qr=${qr}&id=${id}`);
  };

  const handleOrderItemClick = (itemId: number) => {
    router.push(`/admin/items/ordered/${itemId}`);
  };

  return (
    <ItemList
      items={catalogue.data?.items ?? (needsServer && data?.owner === owner ? data?.items ?? [] : [])}
      loading={catalogue.enabled ? !catalogue.data && catalogue.progress === null && !catalogue.error : data?.owner !== owner}
      context="admin"
      onCatalogueQuery={catalogue.enabled ? catalogue.queryCatalogue : undefined}
      hasMoreCatalogue={catalogue.data?.hasMore}
      catalogueStatus={catalogue.progress !== null ? `Downloaded ${catalogue.progress} items` :
        catalogue.error && `${catalogue.error}${catalogue.data ? ". Showing last synced stock." : ""}`}
      initialTab={initialTab}
      onAddItem={() => router.push("/admin/items/new")}
      onEdit={handleEdit}
      onPrintAll={handlePrintAll}
      onPrintQR={handlePrintQR}
      orderedItems={ordered?.owner === owner ? ordered?.items : []}
      onOrderItemClick={handleOrderItemClick}
    />
  );
};

export default ListItems;

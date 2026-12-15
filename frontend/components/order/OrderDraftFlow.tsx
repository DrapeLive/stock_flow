"use client";

import { useCallback, useEffect, useState, type ReactNode } from "react";
import { useAuth } from "@/context/AuthContext";
import { PageLoading } from "@/components/ui/Loading";
import OrderCart from "@/app/(agent-order)/agent/order/new/[id]/OrderCart";
import OrderProduct from "@/app/(agent-order)/agent/order/new/[id]/[qr]/OrderProduct";
import OrderScanner from "@/app/(agent-order)/agent/order/new/[id]/scanner/OrderScanner";
import { localOrdersEnabled } from "@/lib/sync/useCatalogue";
import { useLocalOrderDraft } from "@/lib/sync/localOrderDraft";

export default function OrderDraftFlow({ children }: { children: ReactNode }) {
  const { user } = useAuth();
  const [hash, setHash] = useState<string | null>(null);
  useEffect(() => {
    const read = () => setHash(window.location.hash);
    read();
    window.addEventListener("hashchange", read);
    return () => window.removeEventListener("hashchange", read);
  }, []);
  const [, customer, step] = localOrdersEnabled
    ? hash?.match(/^#order\/(\d+)(?:\/(scanner|[a-f0-9-]{36}))?$/i) ?? []
    : [];
  const show = useCallback((screen?: string) => {
    window.location.hash = screen === "" ? "" : `order/${customer}${screen ? `/${screen}` : ""}`;
  }, [customer]);
  const { local, loading } = useLocalOrderDraft(user, Number(customer), step === "scanner" ? undefined : step, show);
  if (!customer) return children;
  if (!local) return <div className="mx-auto max-w-md p-6">
    {loading || !user ? <PageLoading /> : <p role="status">Reconnect to refresh access to this customer.</p>}
    <button type="button" className="mt-4 text-primary" onClick={() => show("")}>Back to customers</button>
  </div>;
  // Keep the shared screen components on the warmed order shell so the PWA
  // can navigate them without a new server-rendered route while offline.
  if (step === "scanner") return <OrderScanner local={local} />;
  if (step) return <OrderProduct key={step} local={local} />;
  return <OrderCart local={local} />;
}

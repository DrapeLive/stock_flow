"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { isAxiosError } from "axios";
import { useAuth } from "@/context/AuthContext";
import { analyticsDay, dashboardApi } from "@/lib/api/dashboard";
import type { AnalyticsResponse } from "@/types/dashboard";
import RangePresets from "@/components/pages/admin/analytics/RangePresets";
import TrendSparkline from "@/components/pages/admin/analytics/TrendSparkline";
import TimeMetricsRow from "@/components/pages/admin/analytics/TimeMetricsRow";
import StatusDonutChart from "@/components/pages/admin/analytics/StatusDonutChart";
import ValueCards from "@/components/pages/admin/analytics/ValueCards";
import AgentHorizontalBarChart from "@/components/pages/admin/analytics/AgentHorizontalBarChart";
import ItemBarChart from "@/components/pages/admin/analytics/ItemBarChart";
import CustomerBarChart from "@/components/pages/admin/analytics/CustomerBarChart";
import { Spinner } from "@/components/ui/spinner";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";
import { syncClient } from "@/lib/sync/syncClient";
import { useOrderDirectory } from "@/lib/sync/useCatalogue";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { sessionExpiry, sessionIdentity } from "@/lib/api/browserSession";

const analyticsEvents = new Set([
  "order", "agent", "agent_label", "customer", "order_customer_label", "item", "item_variant",
]);
type AnalyticsRead = {
  key: string; session: string; data?: AnalyticsResponse; loading: boolean; denied?: boolean;
};

function initialRange() {
  const to = analyticsDay(new Date());
  const from = new Date(to);
  from.setUTCDate(from.getUTCDate() - 30);
  return { from: from.toISOString().slice(0, 10), to };
}

export default function AdminAnalyticsPage() {
  const { user, accessToken: session } = useAuth();
  const workspace = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const [{ from, to }, setRange] = useState(initialRange);
  const key = JSON.stringify([user?.id, user?.brand_id, user?.business, workspace, from, to]);
  const [view, setView] = useState<AnalyticsRead>();
  const isAdmin = user?.role === "ADMIN";
  const retained = useOrderDirectory(user, [], Boolean(isAdmin));
  useEffect(() => {
    if (!isAdmin || !session) return;
    let controller: AbortController | undefined;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    const disconnect = () => {
      controller?.abort();
      setView((previous) => ({ key, session, loading: false,
        denied: previous?.key === key && previous.session === session && previous.denied }));
    };
    const checkExpiry = () => {
      const remaining = sessionExpiry(session) - Date.now();
      if (remaining <= 0) {
        disconnect();
        return;
      }
      // A standard JWT can outlast the browser's signed 32-bit timer.
      expiry = setTimeout(checkExpiry, Math.min(remaining, 0x7fffffff));
    };
    const read = async () => {
      if (workspace !== captureCommercialWorkspace() || session !== sessionIdentity()) return;
      if (!navigator.onLine) { disconnect(); return; }
      controller?.abort();
      const request = new AbortController();
      controller = request;
      const current = () => !request.signal.aborted && workspace === captureCommercialWorkspace() &&
        session === sessionIdentity();
      setView((previous) => previous?.key === key && previous.session === session
        ? { ...previous, loading: true } : { key, session, loading: true });
      try {
        const data = await dashboardApi.getAnalytics(from, to, workspace, request.signal);
        if (current()) {
          if (sessionExpiry(session) <= Date.now()) { disconnect(); return; }
          clearTimeout(expiry);
          checkExpiry();
          setView({ key, session, data, loading: false });
        }
      } catch (error) {
        if (!current()) return;
        const status = isAxiosError(error) ? error.response?.status : undefined;
        setView((previous) => ({ key, session, loading: false,
          denied: previous?.denied || (status !== undefined && status >= 400 && status < 500) }));
      }
    };
    const reconnect = () => void read();
    const unsubscribe = subscribeSyncRefresh(
      (event) => analyticsEvents.has(event.entity),
      read,
      disconnect,
    );
    window.addEventListener("online", reconnect);
    window.addEventListener("offline", disconnect);
    void read();
    return () => {
      controller?.abort();
      clearTimeout(expiry);
      unsubscribe();
      window.removeEventListener("online", reconnect);
      window.removeEventListener("offline", disconnect);
    };
  }, [from, isAdmin, key, session, to, workspace]);

  const authorized = isAdmin && session && session === sessionIdentity() && sessionExpiry(session) > Date.now();
  const selected = authorized && view?.key === key && view.session === session ? view : undefined;
  const data = selected?.data;
  const savedOrders = { DRAFT: 0, PENDING: 0, EDITING: 0, PACKED: 0, DISPATCHED: 0 };
  let savedCount = 0;
  if (authorized && !data && !selected?.denied && retained &&
      (!workspace || retained.checkpoint.workspace === workspace)) {
    for (const order of retained.orders) {
      const timestamp = order.sort_at ?? order.created_at;
      if (typeof timestamp !== "string") continue;
      const day = analyticsDay(new Date(timestamp));
      if (!day || day < from || day > to || !Object.hasOwn(savedOrders, order.status)) continue;
      savedOrders[order.status as keyof typeof savedOrders]++;
      savedCount++;
    }
  }

  return (
    <div className="min-h-screen min-w-full p-1.5">
      <div className="flex items-center justify-between mb-3">
        <h1 className="text-lg font-black text-gray-800">Analytics</h1>
        {authorized && (!selected || selected.loading) && <Spinner className="size-4" />}
      </div>

      <RangePresets onRangeChange={(nextFrom, nextTo) => setRange({ from: nextFrom, to: nextTo })} />

      {!data && savedCount > 0 && retained && (
        <>
          <p role="status" className="my-3 text-sm text-gray-600">
            Saved orders for {from} to {to}. Last synced {new Date(retained.checkpoint.savedAt).toLocaleString()}.
            Totals cover only retained orders. Reconnect for the full report.
          </p>
          <StatusDonutChart kpis={{
            total: savedCount, draft: savedOrders.DRAFT, pending: savedOrders.PENDING,
            editing: savedOrders.EDITING, packed: savedOrders.PACKED, dispatched: savedOrders.DISPATCHED,
          }} />
        </>
      )}
      {!data && !savedCount && (!authorized || (selected && !selected.loading)) && (
        <p role="status" className="my-3 text-sm text-gray-600">
          {!authorized || selected?.denied
            ? "Analytics access is unavailable for this account or company."
            : "Analytics is unavailable for this date range. Reconnect to load the report."}
        </p>
      )}

      {data && (
        <>
          <StatusDonutChart kpis={data.kpis} />
          <ValueCards kpis={data.kpis} />
          <TrendSparkline data={data.trend} from={from} to={to} />
          <TimeMetricsRow metrics={data.time_metrics} />

          <CustomerBarChart
            customers={data.top_customers.map((c) => ({
              id: c.id,
              name: c.name,
              count: c.count,
            }))}
          />

          <AgentHorizontalBarChart agents={data.top_agents} />

          <ItemBarChart items={data.top_items} />
        </>
      )}
    </div>
  );
}

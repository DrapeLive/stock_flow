"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { useAuth } from "@/context/AuthContext";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";
import { financialConnection, useFinancialConnection } from "@/lib/sync/useFinancialConnection";
import { subscribeSyncRefresh } from "@/lib/sync/useSyncEvents";

type ScopedResponse = { workspace: string | { company_id: number; workspace: string } };

export function useTallyRead<T extends ScopedResponse>(
  path: string | null, query: string, refresh = 0, poll?: (data: T) => boolean, live?: (entity: string) => boolean,
) {
  const { user, accessToken } = useAuth();
  const scope = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const connection = useFinancialConnection();
  const company = scope?.split(":")[0];
  const authorized = Boolean(scope && company && accessToken && user?.role === "ADMIN");
  const key = JSON.stringify([path, query, refresh, scope, accessToken, user?.id, user?.business, connection]);
  const [response, setResponse] = useState<{ key: string; data: T | null }>();

  useEffect(() => {
    if (!path || !scope || !company || !authorized || connection === null) return;
    const controller = new AbortController();
    let next: ReturnType<typeof setTimeout> | undefined;
    let request = 0;
    const save = (current: number, data: T | null) => {
      if (current !== request || controller.signal.aborted || captureCommercialWorkspace() !== scope ||
          financialConnection() !== connection) return;
      setResponse({ key, data });
      if (data && poll?.(data)) next = setTimeout(read, 5000);
    };
    const params = Object.fromEntries(new URLSearchParams(query));
    const read = async () => {
      clearTimeout(next);
      if (controller.signal.aborted || financialConnection() !== connection) return;
      const current = ++request;
      try {
        const { data } = await api.get<T>(path, {
          ...commercialRequest(scope), params: { ...params, company }, signal: controller.signal,
        });
        const returnedScope = typeof data.workspace === "string" ? data.workspace
          : `${data.workspace.company_id}:${data.workspace.workspace}`;
        save(current, returnedScope === scope ? data : null);
      } catch {
        save(current, null);
      }
    };
    void read();
    const unsubscribe = live && subscribeSyncRefresh((event) => live(event.entity), read);
    return () => {
      clearTimeout(next);
      controller.abort();
      if (unsubscribe) unsubscribe();
    };
  }, [authorized, company, connection, key, live, path, poll, query, scope]);

  const ready = authorized && connection !== null;
  const current = ready && response?.key === key;
  return { data: current ? response.data : null, pending: Boolean(ready && path && !current), scope, company, key };
}

export type Delivery = {
  channel: string;
  state: string;
  failure: string;
  count: number;
  ambiguous: boolean;
  notice__stage: string | null;
  notice__sequence: number | null;
};

const labels: Record<string, string> = {
  PENDING: "Awaiting delivery", PROCESSING: "Processing", ACCEPTED: "Accepted by notification service",
  RETRY: "Retry scheduled", EXHAUSTED: "Retry exhausted", REVOKED: "Recipient no longer authorized",
  SUPPRESSED: "Suppressed", SUPERSEDED: "Superseded", PERMANENT: "Rejected by notification service",
};

export function deliveryDescription(row: Delivery) {
  const stage = row.notice__stage ? `${row.notice__stage} ${row.notice__sequence}` : "Initial";
  const state = row.failure === "endpoint_invalid" ? "Invalid endpoint" : labels[row.state] ?? "Unavailable";
  return `${stage} · ${row.channel} · ${state} · ${row.count} endpoints${row.ambiguous ? " · Earlier outcome uncertain" : ""}`;
}

export const opaqueIncidentId = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;

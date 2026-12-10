"use client";

import { useEffect, useState, useSyncExternalStore } from "react";
import { useAuth } from "@/context/AuthContext";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";

type ScopedResponse = { workspace: { company_id: number; workspace: string } };

export function useTallyRead<T extends ScopedResponse>(
  path: string | null, query: string, refresh = 0, poll?: (data: T) => boolean,
) {
  const { user, accessToken } = useAuth();
  const scope = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const company = scope?.split(":")[0];
  const authorized = Boolean(scope && company && accessToken && user?.role === "ADMIN");
  const key = JSON.stringify([path, query, refresh, scope, accessToken, user?.id]);
  const [response, setResponse] = useState<{ key: string; data: T | null }>();

  useEffect(() => {
    if (!path || !scope || !company || !authorized) return;
    const controller = new AbortController();
    let next: ReturnType<typeof setTimeout> | undefined;
    const save = (data: T | null) => {
      if (controller.signal.aborted || captureCommercialWorkspace() !== scope) return;
      setResponse({ key, data });
      if (data && poll?.(data)) next = setTimeout(read, 5000);
    };
    const params = Object.fromEntries(new URLSearchParams(query));
    const read = () => void api.get<T>(path, {
      ...commercialRequest(scope), params: { ...params, company }, signal: controller.signal,
    }).then(({ data }) => save(`${data.workspace.company_id}:${data.workspace.workspace}` === scope ? data : null))
      .catch(() => save(null));
    read();
    return () => {
      clearTimeout(next);
      controller.abort();
    };
  }, [authorized, company, key, path, poll, query, scope]);

  const current = authorized && response?.key === key;
  return { data: current ? response.data : null, pending: Boolean(authorized && path && !current), scope, company, key };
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

"use client";

import { useEffect, useMemo, useState } from "react";
import { transportApi } from "@/lib/api/transport";
import type { TransportAllResponse } from "@/types/transport";
import { subscribeSyncRefresh } from "./useSyncEvents";

export function useActiveTransports(enabled = true) {
  const [rows, setRows] = useState<TransportAllResponse>([]);
  const [loading, setLoading] = useState(enabled);
  useEffect(() => {
    if (!enabled) return;
    let active = true;
    let revision = 0;
    const refresh = async () => {
      const requested = ++revision;
      try {
        const result = await transportApi.getActive();
        if (active && requested === revision) setRows(result);
      } catch {
        // Keep the last selection options through a transient connection loss.
      } finally {
        if (active && requested === revision) setLoading(false);
      }
    };
    setLoading(true);
    void refresh();
    const unsubscribe = subscribeSyncRefresh((event) => event.entity === "transport", refresh);
    return () => { active = false; unsubscribe(); };
  }, [enabled]);
  return useMemo(() => ({
    loading: enabled && loading,
    options: rows.map(({ id, name }) => ({ value: String(id), label: name })),
    numericOptions: rows.map(({ id, name }) => ({ value: id, label: name })),
  }), [enabled, loading, rows]);
}

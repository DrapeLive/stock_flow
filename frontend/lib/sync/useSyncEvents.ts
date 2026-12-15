"use client";

import { useEffect, useRef } from "react";

import { SyncEvent, syncClient } from "./syncClient";

export function subscribeSyncRefresh(
  matches: (event: SyncEvent) => boolean,
  refresh: () => Promise<void>,
  invalidate?: () => void,
): () => void {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let active = true;
  let pending = false;
  let generation = 0;
  let running: number | undefined;

  const queue = () => {
    pending = true;
    if (timer || running === generation || !active) return;
    timer = setTimeout(async () => {
      timer = undefined;
      pending = false;
      const current = generation;
      running = current;
      try {
        await refresh();
      } finally {
        if (current === generation) {
          running = undefined;
          if (pending) queue();
        }
      }
    }, 50);
  };
  const unsubscribe = syncClient.subscribe((event) => { if (matches(event)) queue(); });
  const resync = syncClient.onResync(() => {
    generation++;
    clearTimeout(timer);
    timer = undefined;
    invalidate?.();
    queue();
  });
  return () => {
    active = false;
    clearTimeout(timer);
    unsubscribe();
    resync();
  };
}

/// Subscribes a component to realtime sync events for as long as it is mounted.
/// `onResync` fires when the server has pruned the client's cursor and local
/// data must be refetched.
export function useSyncEvents(
  onEvent: (event: SyncEvent) => void,
  onResync?: () => void,
): void {
  useEffect(() => {
    const unsubscribeEvent = syncClient.subscribe(onEvent);
    const unsubscribeResync = onResync ? syncClient.onResync(onResync) : null;
    return () => {
      unsubscribeEvent();
      unsubscribeResync?.();
    };
  }, [onEvent, onResync]);
}

export function useReferenceRefresh(
  entity: "transport" | "item_category",
  refresh: () => Promise<void>,
  enabled = true,
): void {
  const callback = useRef(refresh);
  useEffect(() => { callback.current = refresh; }, [refresh]);
  useEffect(() => {
    if (!enabled) return;
    return subscribeSyncRefresh((event) => event.entity === entity, () => callback.current());
  }, [enabled, entity]);
}

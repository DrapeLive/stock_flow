"use client";

import { useEffect } from "react";

import { SyncEvent, syncClient } from "./syncClient";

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

"use client";

import { useSyncExternalStore } from "react";

let generation = 0;
let pageActive = true;
const listeners = new Set<() => void>();
const events = ["online", "offline", "pagehide", "pageshow"] as const;

function connectionChanged(event: Event) {
  if (event.type === "pageshow" && !(event as PageTransitionEvent).persisted) return;
  if (event.type === "pagehide" || event.type === "pageshow") pageActive = event.type === "pageshow";
  generation++;
  for (const listener of listeners) listener();
}

function subscribe(listener: () => void) {
  if (!listeners.size) {
    pageActive = true;
    for (const event of events) window.addEventListener(event, connectionChanged);
  }
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
    if (!listeners.size) {
      for (const event of events) window.removeEventListener(event, connectionChanged);
    }
  };
}

export function financialConnection() {
  return typeof window !== "undefined" && pageActive && navigator.onLine ? generation : null;
}

export function useFinancialConnection() {
  return useSyncExternalStore(subscribe, financialConnection, () => null);
}

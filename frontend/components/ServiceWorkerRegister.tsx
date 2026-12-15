"use client";

import { useEffect } from "react";
import { serviceWorkerPath } from "@/lib/push";

export default function ServiceWorkerRegister() {
  useEffect(() => {
    if ("serviceWorker" in navigator) {
      void navigator.serviceWorker.register(serviceWorkerPath).catch(() => {});
    }
  }, []);

  return null;
}

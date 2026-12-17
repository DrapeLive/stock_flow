"use client";

import { useEffect } from "react";
import { useAuth } from "@/context/AuthContext";
import { serviceWorkerPath } from "@/lib/push";

export default function ServiceWorkerRegister() {
  const { accessToken, user } = useAuth();
  const role = user?.role;
  useEffect(() => {
    if ("serviceWorker" in navigator) {
      void navigator.serviceWorker.register(serviceWorkerPath).catch(() => {});
    }
  }, []);

  useEffect(() => {
    if (!accessToken || (role !== "ADMIN" && role !== "AGENT") ||
        !serviceWorkerPath.endsWith("&orders=1") || !("serviceWorker" in navigator)) return;
    const workers = navigator.serviceWorker;
    let current = true;
    const warm = () => {
      if (!navigator.onLine) return;
      void workers.ready.then((registration) => {
        if (current) registration.active?.postMessage({ type: "standalone-start-shells", role });
      }).catch(() => {});
    };
    warm();
    workers.addEventListener("controllerchange", warm);
    window.addEventListener("online", warm);
    return () => {
      current = false;
      workers.removeEventListener("controllerchange", warm);
      window.removeEventListener("online", warm);
    };
  }, [accessToken, role]);

  return null;
}

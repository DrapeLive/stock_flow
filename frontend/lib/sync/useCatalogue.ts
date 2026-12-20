"use client";

import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from "react";
import axios from "axios";
import { api } from "@/lib/api/axios";
import { sessionExpiry, sessionIdentity } from "@/lib/api/browserSession";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { orderApi } from "@/lib/api/order";
import type { AuthUser } from "@/types/auth";
import { setSizeRanges } from "@/types/item";
import type { OrderResponse } from "@/types/order";
import { syncClient } from "./syncClient";
import { claimCatalogueStage, discardCatalogueStage, catalogueAccessGeneration, catalogueState, readCatalogue, readCustomerDirectory, readDirectory, readRetainedCustomer, readRetainedOrders,
  invalidateOrderDetails, orderDetailRevision, readOrderDetail, wipeCatalogue, writeCatalogue, writeOrderDetail,
  type CatalogueCheckpoint, type CatalogueItem, type CatalogueQuery, type DirectoryAgent, type SnapshotPosition,
  type DirectoryCustomer, type DirectorySupplier, type OrderDetailRecord, type RetainedDetail, type RetainedOrder } from "./catalogueStore";

export const localCatalogueEnabled = process.env.NEXT_PUBLIC_LOCAL_CATALOGUE === "true";
const localDirectoryEnabled = localCatalogueEnabled && process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true";
export const localOrdersEnabled = localDirectoryEnabled && process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true";
const relevant = new Set(["item", "item_variant", "inventory", "catalogue_access"]);
const initialQuery = { search: "", qr: "", limit: 80 };

type Page = { schema: 2; scope: string; cursor: string; server_time: string; authorized_until: string;
  mode: "snapshot" | "delta" | "reset"; next_snapshot?: string | null; has_more?: boolean;
  items?: CatalogueItem[]; removed_item_ids?: number[]; size_options?: CatalogueCheckpoint["sizeOptions"];
  rows?: (DirectoryCustomer | RetainedOrder | DirectoryAgent | DirectorySupplier)[]; removed_ids?: number[]; workspace?: string };
type DirectoryEntity = "customers" | "orders" | "agents" | "suppliers";

export function catalogueOwner(user?: AuthUser | null) {
  if (!user?.brand_id) return undefined;
  const business = user.role === "ADMIN" && (user.business === "kids" || user.business === "gents") ? user.business : "";
  return JSON.stringify([api.defaults.baseURL,
    `${user.brand_id}:${user.id}:${user.role}:${business}:`]);
}

const jobs = new Map<string, Promise<void>>();

export function synchronizeCatalogue(owner: string, progress?: (value: number | null) => void, entity?: DirectoryEntity) {
  const token = sessionIdentity();
  const access = catalogueAccessGeneration();
  const workspace = entity ? captureCommercialWorkspace() : null;
  const current = () => sessionExpiry(token) > Date.now() && token === sessionIdentity() &&
    access === catalogueAccessGeneration() && (!entity || workspace === captureCommercialWorkspace());
  if (!current()) return Promise.resolve();
  const key = JSON.stringify([owner, token, access, entity, workspace]);
  const running = jobs.get(key);
  if (running) return running;
  const work = run(owner, current, progress, entity).finally(() => jobs.delete(key));
  jobs.set(key, work);
  return work;
}

async function run(owner: string, current: () => boolean, progress: ((value: number | null) => void) | undefined, directory?: DirectoryEntity) {
  const [,, directoryBrand] = JSON.parse(owner) as [string, string, number?];
  const rows = (page: Page) => {
    const values = directory ? page.rows : page.items;
    if (!Array.isArray(values)) throw new Error("Invalid synchronization rows.");
    return values;
  };
  const request = async (params: Record<string, string> = {}) => {
    if (!current()) throw new Error("Catalogue session changed.");
    const { data } = await api.get<Page>(directory ? "/api/sync/snapshot/" : "/api/items/sync/", {
      params: { protocol: 2, ...(directory ? { entity: directory } : {}), ...params },
      timeout: 10000, ...(directory ? commercialRequest(null) : {}),
    });
    if (!current()) throw new Error("Catalogue session changed.");
    const active = directory ? captureCommercialWorkspace() : null;
    if (data.schema !== 2 || !data.scope.startsWith(JSON.parse(owner)[1]) ||
        (directory && (!data.workspace || (active && `${directoryBrand}:${data.workspace}` !== active)))) {
      await wipeCatalogue(owner);
      if (data.schema === 2) window.dispatchEvent(new Event("stockflow-catalogue-authorization"));
      throw new Error("Catalogue authorization changed.");
    }
    return data;
  };
  async function catchUp(scope: string, cursor: string, generation: string, staging: boolean,
    sizeOptions: CatalogueCheckpoint["sizeOptions"], savedAt = Date.now(),
    stage?: { writer: string | undefined; position: SnapshotPosition }) {
    // Each bounded response must advance its cursor. Keep the staged snapshot
    // private until we have applied the last page, even on a long reconnect.
    while (current()) {
      const data = await request({ scope, since: cursor });
      if (data.mode === "reset" || (stage && directory && data.workspace !== stage.position.workspace)) return false;
      if (data.mode !== "delta" || data.scope !== scope || BigInt(data.cursor) < BigInt(cursor) ||
          (data.has_more && data.cursor === cursor)) throw new Error("Invalid catalogue cursor.");
      const verifiedAt = Date.now();
      const duration = Math.min(7200000, Date.parse(data.authorized_until) - Date.parse(data.server_time));
      if (!Number.isFinite(duration) || duration <= 0) throw new Error("Invalid catalogue expiry.");
      const records = rows(data);
      const removed = (directory ? data.removed_ids : data.removed_item_ids) ?? [];
      if (records.length || removed.length) savedAt = verifiedAt;
      const checkpoint: CatalogueCheckpoint | undefined = staging && data.has_more ? undefined : {
        owner, kind: "active", generation, scope, cursor: data.cursor, savedAt,
        expiresAt: data.has_more ? 0 : Math.min(verifiedAt + duration, sessionExpiry()), sizeOptions,
        ...(directory ? { workspace: `${directoryBrand}:${data.workspace}` } : {}),
      };
      await writeCatalogue(owner, generation, current, records, removed, checkpoint,
        staging ? undefined : cursor, stage && { writer: stage.writer,
          position: data.has_more ? { ...stage.position, cursor: data.cursor } : undefined });
      if (!data.has_more) return true;
      cursor = data.cursor;
    }
    throw new Error("Catalogue session changed.");
  }

  try {
    const saved = await catalogueState(owner);
    if (saved) {
      if ((saved.sizeOptions || directory) &&
          await catchUp(saved.scope, saved.cursor, saved.generation, false, saved.sizeOptions, saved.savedAt)) return;
      if (!current()) return;
      await wipeCatalogue(owner);
    }
    const stage = await claimCatalogueStage(owner, current);
    let position = stage.position;
    while (!position || position.next) {
      const page = await request(position?.next ? { snapshot: position.next } : {});
      if (page.mode !== "snapshot" || (position && (position.scope !== page.scope ||
          position.cursor !== page.cursor || position.workspace !== page.workspace))) {
        await discardCatalogueStage(stage, current);
        throw new Error("Catalogue snapshot expired.");
      }
      let last = position?.last ?? 0;
      const records = rows(page);
      for (const item of records) {
        if (!Number.isSafeInteger(item.id) || item.id <= last) throw new Error("Catalogue page is out of order.");
        last = item.id;
      }
      if (page.next_snapshot && records.length === 0) throw new Error("Empty catalogue continuation.");
      position = { scope: page.scope, cursor: page.cursor, next: page.next_snapshot ?? null, workspace: page.workspace,
        count: (position?.count ?? 0) + records.length, last, sizeOptions: page.size_options ?? position?.sizeOptions };
      await writeCatalogue(owner, stage.generation, current, records, [], undefined, undefined, { writer: stage.writer, position });
      progress?.(position.count);
    }
    if ((!position.sizeOptions && !directory) || !await catchUp(position.scope, position.cursor, stage.generation,
        true, position.sizeOptions, Date.now(), { writer: stage.writer, position })) {
      await discardCatalogueStage(stage, current);
      throw new Error("Catalogue snapshot expired during synchronization.");
    }
  } catch (error) {
    if (current() && axios.isAxiosError(error) && (directory ? [401, 403, 409] : [401, 403]).includes(error.response?.status ?? 0)) {
      await wipeCatalogue(owner);
      if (error.response?.status === 403) window.dispatchEvent(new Event("stockflow-catalogue-authorization"));
    }
    throw error;
  } finally {
    progress?.(null);
  }
}

function useDirectoryProjection(user: AuthUser | null, enabled: boolean, entity: DirectoryEntity) {
  const identity = enabled ? catalogueOwner(user) : undefined;
  const owner = identity && JSON.stringify([...JSON.parse(identity), user?.brand_id,
    ...(entity === "customers" ? [] : [entity])]);
  const workspace = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const [revision, setRevision] = useState(0);

  useEffect(() => {
    if (!owner) return;
    let active = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let failures = 0;
    let running = false;
    let requested = false;
    const wake = (delay = 0) => {
      if (running) { requested = true; return; }
      clearTimeout(timer);
      timer = setTimeout(async () => {
        if (document.visibilityState === "hidden" || !active) return;
        running = true;
        try {
          await synchronizeCatalogue(owner, undefined, entity);
          failures = 0;
        } catch {
          failures++;
        }
        running = false;
        if (active) {
          setRevision((value) => value + 1);
          const retry = requested;
          requested = false;
          wake(retry ? 120 : failures ? Math.min(60000, 2000 * 2 ** Math.min(failures, 5)) : 60000);
        }
      }, delay);
    };
    const refresh = () => wake();
    const unsubscribe = syncClient.subscribe((event) => {
      if (event.entity === entity.slice(0, -1) ||
          (event.entity === "agent_label" && (entity === "customers" || entity === "orders")) ||
          (event.entity === "order_customer_label" && entity === "orders")) wake(120);
      if (entity === "orders" && event.entity === "customer" && ["invalidated", "deleted"].includes(event.action)) {
        void wipeCatalogue(owner).then(refresh, refresh);
      }
    });
    const resync = syncClient.onResync(refresh);
    const channel = typeof BroadcastChannel === "undefined" ? null : new BroadcastChannel("stockflow-catalogue");
    if (channel) channel.onmessage = () => setRevision((value) => value + 1);
    window.addEventListener("online", refresh);
    document.addEventListener("visibilitychange", refresh);
    wake();
    return () => {
      active = false;
      clearTimeout(timer);
      unsubscribe();
      resync();
      channel?.close();
      window.removeEventListener("online", refresh);
      document.removeEventListener("visibilitychange", refresh);
    };
  }, [entity, owner, workspace]);

  return { owner, revision, workspace };
}

export function useCustomerDirectory(user: AuthUser | null) {
  const { owner, workspace, revision } = useDirectoryProjection(user, localDirectoryEnabled, "customers");

  const read = useCallback(async (search: string, page: number, size: number) => {
    const token = sessionIdentity();
    if (!owner || sessionExpiry(token) <= Date.now()) return null;
    const result = await readCustomerDirectory(owner, workspace, search, page, size).catch(() => null);
    if (token !== sessionIdentity() || workspace !== captureCommercialWorkspace()) return null;
    return result;
  }, [owner, workspace]);
  const retained = useCallback(async (id: number) => {
    const token = sessionIdentity();
    if (!owner || sessionExpiry(token) <= Date.now()) return null;
    // On a cold offline start the socket has not populated the live header.
    // The committed customer directory carries its own scoped, expiring lease.
    const scope = workspace ?? (await catalogueState(owner))?.workspace;
    if (!scope) return null;
    const saved = await readRetainedCustomer(owner, scope, id);
    const live = captureCommercialWorkspace();
    if (!saved || token !== sessionIdentity() || (live && live !== scope)) return null;
    const expiresAt = Math.min(sessionExpiry(token), saved.expiresAt);
    return expiresAt > Date.now() ? { ...saved, workspace: scope, expiresAt } : null;
  }, [owner, workspace]);
  return { read, retained, owner, revision, workspace, enabled: Boolean(owner) };
}

export function useOrderDirectory(user: AuthUser | null, statuses: readonly string[], enabled: boolean) {
  const { owner, workspace, revision } = useDirectoryProjection(user, localOrdersEnabled && enabled, "orders");
  const statusKey = statuses.join(",");
  const [saved, setSaved] = useState<{ owner: string; workspace: string | null; key: string;
    token: ReturnType<typeof sessionIdentity>; expiresAt: number;
    data: Awaited<ReturnType<typeof readRetainedOrders>> }>();
  useEffect(() => {
    if (!owner) return;
    const token = sessionIdentity();
    let active = true;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    const read = async () => {
      const data = await readRetainedOrders(owner, workspace, statusKey ? statusKey.split(",") : [], 50).catch(() => null);
      if (!active || workspace !== captureCommercialWorkspace() || token !== sessionIdentity()) return;
      const expiresAt = Math.min(data?.checkpoint.expiresAt ?? 0, sessionExpiry(token));
      setSaved({ owner, workspace, key: statusKey, data, token, expiresAt });
      if (expiresAt > Date.now()) expiry = setTimeout(() => setSaved(undefined), expiresAt - Date.now());
    };
    void read();
    return () => { active = false; clearTimeout(expiry); };
  }, [owner, revision, statusKey, workspace]);
  return owner && saved?.owner === owner && saved.workspace === workspace && saved.key === statusKey &&
    saved.token === sessionIdentity() && saved.expiresAt > Date.now() && sessionExpiry(saved.token) > Date.now()
    ? saved.data : null;
}

export function useNamedDirectory<T extends DirectoryAgent | DirectorySupplier>(
  user: AuthUser | null, entity: "agents" | "suppliers", enabled: boolean, search: string, page: number, size: number,
) {
  const { owner, workspace, revision } = useDirectoryProjection(user, localDirectoryEnabled && enabled && user?.role === "ADMIN", entity);
  const key = JSON.stringify([owner, workspace, search, page, size]);
  const [saved, setSaved] = useState<{ key: string; data: Awaited<ReturnType<typeof readDirectory<T>>> }>();
  useEffect(() => {
    if (!owner) return;
    let active = true;
    let expiry: ReturnType<typeof setTimeout> | undefined;
    const token = sessionIdentity();
    void readDirectory<T>(owner, workspace, search, page, size).catch(() => null).then((data) => {
      if (!active || token !== sessionIdentity() || workspace !== captureCommercialWorkspace()) return;
      const expiresAt = Math.min(data?.checkpoint.expiresAt ?? 0, sessionExpiry(token));
      setSaved({ key, data: expiresAt > Date.now() ? data : null });
      if (expiresAt > Date.now()) expiry = setTimeout(() => setSaved(undefined), expiresAt - Date.now());
    });
    return () => { active = false; clearTimeout(expiry); };
  }, [key, owner, page, revision, search, size, workspace]);
  return owner && saved?.key === key ? saved.data : null;
}

export function useRetainedOrderDetail(user: AuthUser | null, id: number) {
  const owner = localOrdersEnabled ? catalogueOwner(user) : undefined;
  const viewer = JSON.stringify([user?.brand_id, user?.id, user?.role, user?.business]);
  const workspace = useSyncExternalStore(syncClient.subscribeWorkspace, captureCommercialWorkspace, () => null);
  const [saved, setSaved] = useState<OrderDetailRecord>();
  const request = useRef(0);
  const forget = useCallback(() => setSaved(undefined), []);

  useEffect(() => {
    if (!owner || !Number.isSafeInteger(id) || id < 1) return;
    let active = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const token = sessionIdentity();
    const read = () => {
      const revision = orderDetailRevision();
      void readOrderDetail(owner, id, workspace).then((record) => {
        if (!active || orderDetailRevision() !== revision || token !== sessionIdentity() ||
            workspace !== captureCommercialWorkspace()) return;
        clearTimeout(timer);
        const deadline = Math.min(sessionExpiry(token), record?.expiresAt ?? 0);
        if (!record || deadline <= Date.now()) { forget(); return; }
        setSaved(record);
        timer = setTimeout(forget, deadline - Date.now());
      }).catch(() => {});
    };
    read();
    window.addEventListener("offline", read);
    return () => { active = false; clearTimeout(timer); window.removeEventListener("offline", read); };
  }, [forget, id, owner, viewer, workspace]);

  const load = useCallback(async (): Promise<OrderResponse> => {
    const serial = ++request.current;
    if (!owner || !workspace) return orderApi.getOne(id);
    const token = sessionIdentity();
    const revision = orderDetailRevision();
    const current = () => serial === request.current && token === sessionIdentity() && sessionExpiry(token) > Date.now() &&
      workspace === captureCommercialWorkspace() && revision === orderDetailRevision();
    try {
      const { data } = await api.get<OrderResponse & { retained_detail?: {
        workspace: string; server_time: string; authorized_until: string; order: RetainedDetail;
      } }>(`/api/orders/${id}/`, { ...commercialRequest(workspace), params: { retain: 1 } });
      const packet = data.retained_detail;
      if (current() && packet?.workspace === workspace && packet.order.id === id) {
        const now = Date.now();
        const duration = Date.parse(packet.authorized_until) - Date.parse(packet.server_time);
        if (duration > 0 && duration <= 1800000) {
          void writeOrderDetail({ owner, id, workspace, order: packet.order, savedAt: now,
            expiresAt: Math.min(sessionExpiry(token), now + duration) }, current).then(() => {
              if (current()) navigator.serviceWorker?.controller?.postMessage({
                type: "retained-order-shell", path: location.pathname,
              });
            }).catch(() => {});
        }
      }
      return data;
    } catch (error) {
      if (current() && axios.isAxiosError(error) && [401, 403, 404, 409].includes(error.response?.status ?? 0)) {
        forget();
        void invalidateOrderDetails(workspace, new Set([id])).catch(() => {});
      }
      throw error;
    }
  }, [forget, id, owner, workspace]);

  return { load, forget, workspace, viewer, enabled: Boolean(owner),
    saved: saved?.owner === owner && saved?.id === id && (!workspace || saved.workspace === workspace) ? saved : null };
}

export function warmCatalogue(user?: AuthUser | null) {
  const owner = catalogueOwner(user);
  if (localCatalogueEnabled && owner) void synchronizeCatalogue(owner).catch(() => {});
}

type Read = Awaited<ReturnType<typeof readCatalogue>>;

export function useCatalogue(user: AuthUser | null) {
  const owner = localCatalogueEnabled ? catalogueOwner(user) : undefined;
  const [result, setResult] = useState<{ owner: string; data: Read }>();
  const [failure, setFailure] = useState<{ owner: string; error: string; fallback: boolean }>();
  const [progress, setProgress] = useState<number | null>(null);
  const [query, setQuery] = useState(initialQuery);
  const lastQuery = useRef(query);
  const reload = useRef<() => void>(() => {});
  const queryCatalogue = useCallback((next: CatalogueQuery) => setQuery(next), []);

  useEffect(() => {
    if (!owner) return;
    let disposed = false;
    let serial = 0;
    let expires: ReturnType<typeof setTimeout> | undefined;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let failures = 0;
    let running = false;
    let requested = false;
    async function refresh() {
      const tag = ++serial;
      clearTimeout(expires);
      const data = sessionExpiry() > Date.now() ? await readCatalogue(owner as string, lastQuery.current).catch(() => null) : null;
      if (disposed || tag !== serial) return;
      if (data?.checkpoint.sizeOptions) {
        setSizeRanges(data.checkpoint.sizeOptions);
        if (navigator.onLine && navigator.serviceWorker?.controller) {
          const urls = performance.getEntriesByType("resource").map((entry) => entry.name)
            .filter((url) => url.startsWith(location.origin + "/_next/static/"));
          navigator.serviceWorker.controller.postMessage({ type: "catalogue-assets", urls });
        }
      }
      setResult({ owner: owner as string, data });
      if (data) expires = setTimeout(() => void refresh(), Math.max(1, data.checkpoint.expiresAt - Date.now()));
    }
    reload.current = () => void refresh();
    function queue(delay = 120) {
      if (running) { requested = true; return; }
      clearTimeout(timer);
      timer = setTimeout(async () => {
        if (disposed || document.visibilityState === "hidden") return;
        running = true;
        try {
          await synchronizeCatalogue(owner as string, (value) => { if (!disposed) setProgress(value); });
          failures = 0;
          if (!disposed) setFailure(undefined);
        } catch (error) {
          failures++;
          if (!disposed) {
            const status = axios.isAxiosError(error) ? error.response?.status : undefined;
            const storageUnavailable = error instanceof DOMException || error instanceof ReferenceError;
            setFailure({ owner: owner as string, fallback: storageUnavailable || status === 404,
              error: axios.isAxiosError(error) && !error.response ? "Offline" : "Catalogue refresh unavailable" });
          }
        }
        if (!disposed) await refresh();
        running = false;
        if (!disposed) {
          const followUp = requested;
          requested = false;
          queue(followUp ? 0 : failures ? Math.min(60000, 2000 * 2 ** Math.min(failures, 5)) : 60000);
        }
      }, delay);
    }
    const wake = () => queue(0);
    const channel = typeof BroadcastChannel === "undefined" ? null : new BroadcastChannel("stockflow-catalogue");
    if (channel) channel.onmessage = () => void refresh();
    const unsubscribe = syncClient.subscribe((event) => { if (relevant.has(event.entity)) queue(); });
    const resync = syncClient.onResync(wake);
    window.addEventListener("online", wake);
    window.addEventListener("focus", wake);
    document.addEventListener("visibilitychange", wake);
    wake();
    return () => {
      disposed = true;
      clearTimeout(timer);
      clearTimeout(expires);
      reload.current = () => {};
      unsubscribe();
      resync();
      channel?.close();
      window.removeEventListener("online", wake);
      window.removeEventListener("focus", wake);
      document.removeEventListener("visibilitychange", wake);
    };
  }, [owner]);

  useEffect(() => {
    const changed = lastQuery.current !== query;
    lastQuery.current = query;
    if (!changed) { reload.current(); return; }
    const timer = setTimeout(() => reload.current(), 80);
    return () => clearTimeout(timer);
  }, [owner, query]);

  return { enabled: Boolean(owner), data: result?.owner === owner ? result?.data : undefined,
    error: failure?.owner === owner ? failure?.error : undefined,
    fallback: failure?.owner === owner && failure?.fallback, progress, queryCatalogue };
}

self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(Promise.all([
    self.clients.claim(),
    offlineCatalogue ? Promise.resolve() : caches.delete(catalogueShellCache),
  ]));
});

const offlineOrders = self.location?.search === "?catalogue=1&directory=1&orders=1";
const offlineDirectory = offlineOrders || self.location?.search === "?catalogue=1&directory=1";
const offlineCatalogue = offlineDirectory || self.location?.search === "?catalogue=1";
const catalogueShellCache = "stockflow-catalogue-shell-v1";
const isOrderDetail = (pathname) => /^\/(admin|agent)\/order\/status\/[1-9]\d*\/?$/.test(pathname);

async function saveOrderShell(cache, url, response) {
  if (response.headers.get("X-StockFlow-Offline-Shell") !== "order-detail") return;
  await cache.put(url, response);
  const keys = (await cache.keys()).filter((key) => isOrderDetail(new URL(key.url).pathname));
  await Promise.all(keys.slice(0, Math.max(0, keys.length - 50)).map((key) => cache.delete(key)));
}

function catalogueAsset(url) {
  return url.origin === self.location.origin && url.pathname.startsWith("/_next/static/") &&
    /\.(js|css|woff2)$/.test(url.pathname) &&
    [...url.searchParams].every(([key, value]) => /^(v|dpl)$/.test(key) && /^[\w.-]{1,80}$/.test(value));
}

function navigationShell(path) {
  if (offlineOrders && path === "/") return "start";
  if (["/admin/items", "/agent/items"].includes(path)) return "catalogue";
  if (offlineDirectory && ["/admin/order/new", "/agent/order/new"].includes(path)) return "customer-picker";
  if (!offlineOrders) return false;
  if (["/admin", "/agent", "/agent/history"].includes(path)) return "order-list";
  if (path === "/admin/analytics") return "analytics-summary";
  return isOrderDetail(path) ? "order-detail" : false;
}

function approvedShell(response, shell) {
  return response.ok && !response.redirected && response.headers.get("X-StockFlow-Offline-Shell") === shell;
}

async function warmStandalone(role) {
  const home = role === "ADMIN" ? "/admin" : "/agent";
  const routes = ["/", home, `${home}/items`, `${home}/order/new`];
  if (role === "AGENT") routes.push("/agent/history");
  const cache = await caches.open(catalogueShellCache);
  for (const path of routes) {
    const url = new URL(path, self.location.origin);
    try {
      const response = await fetch(url.href, {
        headers: { Accept: "text/html" }, credentials: path === "/" ? "omit" : "same-origin", cache: "no-store",
      });
      if (!approvedShell(response, navigationShell(path))) continue;
      const html = await response.clone().text();
      const assets = new Set([...html.matchAll(/(?:src|href)="(\/_next\/static\/[^"]+)"/g)]
        .map((match) => new URL(match[1].replaceAll("&amp;", "&"), url))
        .filter(catalogueAsset).map((asset) => asset.href));
      for (const asset of assets) {
        if (await cache.match(asset)) continue;
        const result = await fetch(asset, { credentials: "omit" });
        if (!result.ok || result.redirected) throw new Error("Required application asset unavailable");
        await cache.put(asset, result);
      }
      await cache.put(url.href, response);
    } catch {
      // A failed warmup keeps the previously available shell.
    }
  }
}

const warming = new Map();
if (offlineCatalogue) self.addEventListener("message", (event) => {
  if (offlineOrders && event.data?.type === "standalone-start-shells" &&
      (event.data.role === "ADMIN" || event.data.role === "AGENT")) {
    const role = event.data.role;
    if (!warming.has(role)) {
      warming.set(role, warmStandalone(role).catch(() => {}).finally(() => warming.delete(role)));
    }
    event.waitUntil(warming.get(role));
    return;
  }
  if (offlineOrders && event.data?.type === "retained-order-shell" && typeof event.data.path === "string") {
    const url = new URL(event.data.path, self.location.origin);
    if (url.origin !== self.location.origin || url.search || !isOrderDetail(url.pathname)) return;
    event.waitUntil((async () => {
      const cache = await caches.open(catalogueShellCache);
      if (await cache.match(url.href)) return;
      const response = await fetch(url.href, { headers: { Accept: "text/html" }, credentials: "same-origin" });
      if (response.ok && !response.redirected) await saveOrderShell(cache, url.href, response);
    })().catch(() => {}));
    return;
  }
  if (event.data?.type !== "catalogue-assets" || !Array.isArray(event.data.urls)) return;
  event.waitUntil((async () => {
    const cache = await caches.open(catalogueShellCache);
    const urls = event.data.urls.slice(0, 100).map((value) => URL.canParse(value) ? new URL(value) : null);
    await Promise.allSettled(urls.filter((url) => url && catalogueAsset(url)).map(async (url) => {
      if (await cache.match(url.href)) return;
      const response = await fetch(url.href);
      if (response.ok && !response.redirected) await cache.put(url.href, response);
    }));
  })().catch(() => {}));
});

if (offlineCatalogue) self.addEventListener("fetch", (event) => {
  const request = event.request;
  const url = new URL(request.url);
  if (request.method !== "GET" || url.origin !== self.location.origin) return;

  const shell = request.mode === "navigate" && !url.search && navigationShell(url.pathname);
  const asset = catalogueAsset(url);
  if (!shell && !asset) return;

  event.respondWith((async () => {
    if (asset) {
      const cached = await caches.match(request, { cacheName: catalogueShellCache }).catch(() => undefined);
      if (cached) return cached;
    }
    try {
      const response = await fetch(request);
      if (shell === "start") return response; // Only the anonymous warmup may populate this entry.
      if (shell ? approvedShell(response, shell) : response.ok && !response.redirected) {
        try {
          const cache = await caches.open(catalogueShellCache);
          if (shell === "order-detail") await saveOrderShell(cache, url.href, response.clone());
          else await cache.put(request, response.clone());
          const keys = (await cache.keys()).filter((key) => key.url.includes("/_next/static/"));
          await Promise.all(keys.slice(0, Math.max(0, keys.length - 150)).map((key) => cache.delete(key)));
        } catch {
          // Browser storage limits never prevent a live navigation.
        }
      }
      return response;
    } catch (error) {
      const cached = await caches.match(request, { cacheName: catalogueShellCache });
      if (!cached) throw error;
      return cached;
    }
  })());
});

function targetForPush(data) {
  if (data.screen === "tally_incident") {
    const id = data.incident_id;
    if (typeof id !== "string" || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(id)) {
      return "/admin";
    }
    return `/admin/tally/incidents/${id}`;
  }
  if (typeof data.route === "string" && data.route.startsWith("/")) {
    return data.route;
  }
  const type = data.type ?? data.screen;
  const orderId = data.order_id ?? data.orderId;
  if ((type === "order" || type === "order_status") && orderId) {
    return `/admin/order/status/${orderId}`;
  }
  if (type === "item_assignment" || type === "item") {
    return "/admin/items";
  }
  return "/";
}

self.addEventListener("push", function (event) {
  const data = event.data.json();

  const tag = data.screen === "tally_incident" && targetForPush(data) !== "/admin" &&
    typeof data.notification_id === "string" && data.notification_id.startsWith(`${data.incident_id}:`)
    ? data.notification_id : undefined;
  event.waitUntil(self.registration.showNotification(data.title, {
    body: data.body,
    icon: "/web-app-manifest-192x192.png",
    data: data,
    tag,
  }));
});

self.addEventListener("notificationclick", function (event) {
  event.notification.close();
  const url = targetForPush(event.notification.data || {});

  event.waitUntil(
    clients
      .matchAll({ type: "window", includeUncontrolled: true })
      .then((windowClients) => {
        for (const client of windowClients) {
          if (client.url.startsWith(self.location.origin) && "navigate" in client) {
            return client.navigate(url).then(() => client.focus());
          }
        }
        return clients.openWindow(url);
      }),
  );
});

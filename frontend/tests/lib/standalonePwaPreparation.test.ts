import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { expect, test, vi } from "vitest";
import manifest from "@/app/manifest";

const origin = "https://stockflow-pwa.example.test";
const shellCache = "stockflow-catalogue-shell-v1";

function worker(search: string) {
  const listeners = new Map<string, (event: object) => void>();
  const entries = new Map<string, Response>();
  const url = (request: Request | string) => typeof request === "string" ? request : request.url;
  const cache = {
    put: async (request: Request | string, response: Response) => {
      entries.set(url(request), response);
    },
    match: async (request: Request | string) => entries.get(url(request))?.clone(),
    keys: async () => [...entries.keys()].map((url) => ({ url })),
    delete: async (request: Request | string) => entries.delete(url(request)),
  };
  const fetch = vi.fn<(request: Request | string) => Promise<Response>>();
  const claim = vi.fn(async () => {});
  const skipWaiting = vi.fn(async () => {});
  const remove = vi.fn(async (name: string) => {
    expect(name).toBe(shellCache);
    entries.clear();
  });
  runInNewContext(readFileSync("public/sw.js", "utf8"), {
    self: {
      location: { origin, search },
      addEventListener: (name: string, listener: (event: object) => void) => listeners.set(name, listener),
      clients: { claim },
      skipWaiting,
    },
    URL,
    fetch,
    caches: { open: async () => cache, match: cache.match, delete: remove },
  });
  return {
    entries, fetch, claim, remove, skipWaiting,
    navigate(path: string) {
      let promise: Promise<Response> | undefined;
      listeners.get("fetch")?.({
        request: { url: origin + path, method: "GET", mode: "navigate" },
        respondWith: (response: Promise<Response>) => { promise = response; },
      });
      return promise;
    },
    install() {
      listeners.get("install")?.({});
    },
    activate() {
      let promise: Promise<unknown> | undefined;
      listeners.get("activate")?.({ waitUntil: (work: Promise<unknown>) => { promise = work; } });
      return promise;
    },
    message(data: object) {
      let promise: Promise<unknown> | undefined;
      listeners.get("message")?.({ data, waitUntil: (work: Promise<unknown>) => { promise = work; } });
      return promise;
    },
  };
}

test("the standalone manifest references installed display modes and available icons", () => {
  const app = manifest();
  expect(new URL(app.start_url!, origin).origin).toBe(origin);
  expect(app.start_url?.startsWith(app.scope!)).toBe(true);
  expect(app.display).toBe("standalone");
  const sizes = [192, 512];
  for (const size of sizes) {
    const icon = app.icons?.find(({ sizes }) => sizes === `${size}x${size}`);
    expect(icon?.type).toBe("image/png");
    const data = readFileSync(`public${icon!.src}`);
    expect(data.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
    expect(data.readUInt32BE(16)).toBe(size);
    expect(data.readUInt32BE(20)).toBe(size);
  }
});

test("a warmed catalogue or order shell reloads offline only for an explicitly approved navigation", async () => {
  const sw = worker("?catalogue=1&directory=1&orders=1");
  for (const [path, shell] of [["/agent/items", "catalogue"], ["/agent/history", "order-list"],
    ["/agent/order/status/17", "order-detail"]]) {
    sw.fetch.mockResolvedValueOnce(new Response(shell, { headers: { "X-StockFlow-Offline-Shell": shell } }));
    expect(await (await sw.navigate(path))?.text()).toBe(shell);
    sw.fetch.mockRejectedValueOnce(new TypeError("Offline"));
    expect(await (await sw.navigate(path))?.text()).toBe(shell);
  }
  sw.fetch.mockResolvedValueOnce(new Response("not approved", { headers: { "X-StockFlow-Offline-Shell": "catalogue" } }));
  expect(await (await sw.navigate("/agent/history"))?.text()).toBe("not approved");
  sw.fetch.mockRejectedValueOnce(new TypeError("Offline"));
  expect(await (await sw.navigate("/agent/history"))?.text()).toBe("order-list");
  expect(sw.navigate("/agent/history?company=other")).toBeUndefined();
  expect(sw.navigate("/admin/tally")).toBeUndefined();
});

test("worker activation claims clients and cleanup is limited to the offline shell when disabled", async () => {
  const enabled = worker("?catalogue=1&directory=1&orders=1");
  enabled.install();
  await enabled.activate();
  expect(enabled.skipWaiting).toHaveBeenCalledOnce();
  expect(enabled.claim).toHaveBeenCalledOnce();
  expect(enabled.remove).not.toHaveBeenCalled();

  const disabled = worker("");
  disabled.entries.set(origin + "/agent/history", new Response("old cached shell"));
  await disabled.activate();
  expect(disabled.claim).toHaveBeenCalledOnce();
  expect(disabled.remove).toHaveBeenCalledExactlyOnceWith(shellCache);
  expect(disabled.entries.size).toBe(0);
  expect(disabled.navigate("/agent/history")).toBeUndefined();
});

test("the signed-in startup warms the manifest root and agent routes before their first navigation", async () => {
  const sw = worker("?catalogue=1&directory=1&orders=1");
  const routes = new Map([["/", "start"], ["/agent", "order-list"], ["/agent/items", "catalogue"],
    ["/agent/order/new", "customer-picker"], ["/agent/history", "order-list"]]);
  const asset = "/_next/static/chunks/start.js";
  sw.fetch.mockImplementation(async (request) => {
    const url = new URL(typeof request === "string" ? request : request.url);
    if (url.pathname === asset) return new Response("script");
    const shell = routes.get(url.pathname);
    if (!shell) throw new Error("Unexpected route");
    return new Response(`<script src="${asset}"></script>${shell}`, {
      headers: { "X-StockFlow-Offline-Shell": shell },
    });
  });
  await sw.message({ type: "standalone-start-shells", role: "AGENT", path: "/admin/tally" });
  expect(sw.fetch).toHaveBeenCalledWith(origin + "/", expect.objectContaining({ credentials: "omit" }));
  expect(sw.entries.has(origin + asset)).toBe(true);
  expect(sw.entries.has(origin + "/admin/tally")).toBe(false);
  expect(sw.entries.has(origin + "/admin")).toBe(false);
  sw.fetch.mockRejectedValue(new TypeError("Offline"));
  await sw.activate();
  for (const [path, shell] of routes) {
    expect(await (await sw.navigate(path))?.text()).toContain(shell);
  }
  expect(sw.navigate("/?account=other")).toBeUndefined();
});

test("startup never caches a personalized root, a redirected page or a shell missing its assets", async () => {
  const sw = worker("?catalogue=1&directory=1&orders=1");
  const root = new Response("live root", { headers: { "X-StockFlow-Offline-Shell": "start" } });
  sw.fetch.mockResolvedValueOnce(root);
  expect(await sw.navigate("/")).toBe(root);
  expect(sw.entries.has(origin + "/")).toBe(false);

  sw.fetch.mockImplementation(async (request) => {
    const url = new URL(typeof request === "string" ? request : request.url);
    if (url.pathname === "/") {
      return new Response('<script src="/_next/static/chunks/not-ready.js"></script>', {
        headers: { "X-StockFlow-Offline-Shell": "start" },
      });
    }
    if (url.pathname.startsWith("/_next/static/")) return new Response("", { status: 404 });
    return Response.redirect(origin + "/");
  });
  await sw.message({ type: "standalone-start-shells", role: "ADMIN" });
  expect(sw.entries.size).toBe(0);
  const calls = sw.fetch.mock.calls.length;
  expect(sw.message({ type: "standalone-start-shells", role: "/admin/tally" })).toBeUndefined();
  expect(sw.fetch).toHaveBeenCalledTimes(calls);
});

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

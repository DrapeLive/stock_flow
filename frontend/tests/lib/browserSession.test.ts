// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const cookies = vi.hoisted(() => ({ get: vi.fn() }));
vi.mock("js-cookie", () => ({ default: cookies }));

const family = "a".repeat(32);
let access: number;
let expires: number;
let cookie: string | undefined;

function updateCookie() {
  cookie = `${family}.${access}.${expires}`;
}

beforeEach(() => {
  vi.stubEnv("NEXT_PUBLIC_BROWSER_SESSION", "true");
  vi.stubGlobal("isSecureContext", true);
  localStorage.clear();
  const now = Math.floor(Date.now() / 1000);
  access = now - 1;
  expires = now + 3600;
  updateCookie();
  cookies.get.mockImplementation((name) => name === "__Host-sf-session" ? cookie : undefined);
  let previous = Promise.resolve<unknown>(undefined);
  vi.stubGlobal("navigator", {
    onLine: true,
    locks: { request: (_name: string, action: () => Promise<unknown>) => {
      const current = previous.then(action);
      previous = current.catch(() => {});
      return current;
    } },
  });
  vi.resetModules();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
});

describe("browser rotating sessions", () => {
  it("serializes competing renewals and keeps the same local account identity", async () => {
    const fetch = vi.fn(async (url: string) => {
      if (url.endsWith("browser-csrf/")) return { ok: true, json: async () => ({ csrf: "masked-csrf" }) };
      access += 600;
      updateCookie();
      return { ok: true };
    });
    vi.stubGlobal("fetch", fetch);
    const session = await import("@/lib/api/browserSession");
    await Promise.all([session.renewBrowserSession(family), session.renewBrowserSession(family)]);
    expect(fetch.mock.calls.filter(([url]) => url.endsWith("refresh/"))).toHaveLength(1);
    expect(session.sessionIdentity()).toBe(family);
    expect(session.sessionExpiry()).toBe(access * 1000);
  });

  it("stops using the session after an interrupted rotation without replaying refresh", async () => {
    const fetch = vi.fn(async (url: string) => {
      if (url.endsWith("browser-csrf/")) return { ok: true, json: async () => ({ csrf: "masked-csrf" }) };
      throw new Error("Connection lost");
    });
    vi.stubGlobal("fetch", fetch);
    const session = await import("@/lib/api/browserSession");
    await expect(session.renewBrowserSession(family)).rejects.toThrow("Connection lost");
    await expect(session.renewBrowserSession(family)).rejects.toThrow("session ended");
    expect(fetch.mock.calls.filter(([url]) => url.endsWith("refresh/"))).toHaveLength(1);
    expect(session.sessionIdentity()).toBeUndefined();
  });

  it("locally ends the shared session and clears its server cookies on reconnect", async () => {
    const fetch = vi.fn(async (url: string) => {
      if (url.endsWith("browser-csrf/")) return { ok: true, json: async () => ({ csrf: "masked-csrf" }) };
      cookie = undefined;
      return { ok: true };
    });
    vi.stubGlobal("fetch", fetch);
    Object.assign(navigator, { onLine: false });
    const session = await import("@/lib/api/browserSession");
    await session.disconnectBrowserSession();
    expect(session.sessionIdentity()).toBeUndefined();
    expect(fetch).not.toHaveBeenCalled();
    Object.assign(navigator, { onLine: true });
    await session.finishPendingBrowserLogout();
    expect(fetch.mock.calls.filter(([url]) => url.endsWith("browser-logout/"))).toHaveLength(1);
    expect(cookie).toBeUndefined();
  });

  it("expires an idle tab at the family deadline while leaving access renewal possible", async () => {
    vi.useFakeTimers();
    const session = await import("@/lib/api/browserSession");
    const ended = vi.fn();
    const stop = session.watchBrowserSession(family, ended);
    expect(session.sessionExpiry()).toBeLessThan(Date.now());
    expect(session.sessionIdentity()).toBe(family);
    expect(ended).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(expires * 1000 - Date.now());
    expect(ended).toHaveBeenCalledOnce();
    expect(session.sessionIdentity()).toBeUndefined();
    stop();
  });

  it("rechecks the marker on page restoration and keeps the new session independent", async () => {
    const session = await import("@/lib/api/browserSession");
    const ended = vi.fn();
    session.watchBrowserSession(family, ended);
    cookie = cookie?.replace(family, "b".repeat(32));
    window.dispatchEvent(new Event("pageshow"));
    window.dispatchEvent(new Event("focus"));
    expect(ended).toHaveBeenCalledOnce();
    expect(session.sessionIdentity()).toBe("b".repeat(32));
  });

  it("keeps the replacement CSRF request when a discarded request fails late", async () => {
    let rejectOld!: (error: Error) => void;
    const fetch = vi.fn()
      .mockImplementationOnce(() => new Promise((_, reject) => { rejectOld = reject; }))
      .mockResolvedValueOnce({ ok: true, json: async () => ({ csrf: "current-csrf" }) });
    vi.stubGlobal("fetch", fetch);
    const session = await import("@/lib/api/browserSession");
    const pending = expect(session.browserCsrf()).rejects.toThrow("Previous session ended");
    session.clearBrowserCsrf();
    await expect(session.browserCsrf()).resolves.toBe("current-csrf");
    rejectOld(new Error("Previous session ended"));
    await pending;
    await expect(session.browserCsrf()).resolves.toBe("current-csrf");
    expect(fetch).toHaveBeenCalledTimes(2);
  });

  it.each([200, 403])("cancels delayed HTTP %i results belonging to the retired session", async (status) => {
    access = Math.floor(Date.now() / 1000) + 600;
    updateCookie();
    const { api } = await import("@/lib/api/axios");
    const { AxiosError } = await import("axios");
    let respond!: () => void;
    let dispatched!: () => void;
    const sending = new Promise<void>(resolve => { dispatched = resolve; });
    api.defaults.adapter = config => new Promise((resolve, reject) => {
      respond = () => {
        const response = { status, statusText: "", data: { label: "old account" }, headers: {}, config };
        if (status === 200) resolve(response);
        else reject(new AxiosError("old response", undefined, config, undefined, response));
      };
      dispatched();
    });
    const result = api.get("/api/auth/profile/");
    await sending;
    cookie = cookie?.replace(family, "b".repeat(32));
    respond();
    const outcome = await result.catch((error: unknown) => error);
    expect(outcome).toMatchObject({ code: "ERR_CANCELED" });
    expect((outcome as { response?: unknown }).response).toBeUndefined();
  });

  it("uses the application origin for cookie-authenticated WebSocket tickets", async () => {
    access = Math.floor(Date.now() / 1000) + 600;
    updateCookie();
    vi.stubEnv("NEXT_PUBLIC_WS_BASE_URL", "https://api.example.test");
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue({ ok: true, json: async () => ({ csrf: "masked" }) }));
    const opened = vi.fn();
    vi.stubGlobal("WebSocket", class {
      constructor(url: string) { opened(url); }
      close() {}
    });
    const { api } = await import("@/lib/api/axios");
    api.defaults.adapter = async config => ({
      status: 200, statusText: "", headers: {}, config, data: { ticket: "isolated-ticket" },
    });
    const { SyncClient } = await import("@/lib/sync/syncClient");
    const client = new SyncClient();
    client.start();
    try {
      await vi.waitFor(() => expect(opened).toHaveBeenCalledOnce());
      const socket = new URL(String(opened.mock.calls[0][0]));
      expect(socket.origin.replace(/^ws/, "http")).toBe(window.location.origin);
      expect(socket.pathname).toBe("/ws/v1/sync/");
      expect(socket.searchParams.get("ticket")).toBe("isolated-ticket");
    } finally {
      client.stop();
    }
  });
});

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
});

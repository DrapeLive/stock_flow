import Cookies from "js-cookie";

export const browserSessions = process.env.NEXT_PUBLIC_BROWSER_SESSION === "true";
export const browserSessionEvent = "stockflow-browser-session";
export const browserSessionChangeKey = "stockflow.browser.session-change";
const sessionCookie = "__Host-sf-session";
const interruptedKey = "stockflow.browser.interrupted-refresh";
const logoutKey = "stockflow.browser.logged-out";

function marker() {
  const value = Cookies.get(sessionCookie);
  if (!value || !/^[a-f0-9]{32}\.\d+\.\d+$/.test(value)) return undefined;
  const [id, access, family] = value.split(".");
  const accessUntil = Number(access) * 1000;
  const familyUntil = Number(family) * 1000;
  if (!Number.isSafeInteger(accessUntil) || !Number.isSafeInteger(familyUntil) ||
      familyUntil <= Date.now() || accessUntil > familyUntil) return undefined;
  return { id, accessUntil, familyUntil };
}

export function sessionIdentity() {
  if (!browserSessions) return Cookies.get("token");
  const session = marker();
  if (!session || typeof window === "undefined") return undefined;
  try {
    if (localStorage.getItem(logoutKey) === session.id) return undefined;
    return session.id;
  } catch {
    return undefined;
  }
}

export function sessionExpiry(identity = sessionIdentity()) {
  if (browserSessions) {
    const session = marker();
    return identity && identity === session?.id && identity === sessionIdentity() ? session.accessUntil : 0;
  }
  try {
    const payload = identity?.split(".")[1]?.replace(/-/g, "+").replace(/_/g, "/");
    const exp = payload && JSON.parse(atob(payload)).exp;
    return typeof exp === "number" ? exp * 1000 : 0;
  } catch {
    return 0;
  }
}

export function notifyBrowserSession() {
  window.dispatchEvent(new Event(browserSessionEvent));
}

export function watchBrowserSession(id: string, onEnded: () => void) {
  let timer: ReturnType<typeof setTimeout>;
  let stopped = false;
  const events = ["storage", "focus", "online", "pageshow", browserSessionEvent] as const;
  function stop() {
    stopped = true;
    clearTimeout(timer);
    for (const event of events) window.removeEventListener(event, verify);
  }
  function verify() {
    if (stopped) return;
    clearTimeout(timer);
    const current = marker();
    if (!current || sessionIdentity() !== id) {
      stop();
      onEnded();
      return;
    }
    // A live session can outlast the maximum delay supported by browser timers.
    timer = setTimeout(verify, Math.min(2 ** 31 - 1, Math.max(1, current.familyUntil - Date.now())));
  }
  for (const event of events) window.addEventListener(event, verify);
  verify();
  return stop;
}

let csrfRequest: Promise<string> | undefined;
export function browserCsrf() {
  if (csrfRequest) return csrfRequest;
  const pending = fetch("/api/auth/browser-csrf/", { cache: "no-store", credentials: "same-origin" })
    .then(async (response) => {
      if (!response.ok) throw new Error("Secure browser sign-in is unavailable.");
      return (await response.json()).csrf as string;
    }).catch((error) => {
      if (csrfRequest === pending) csrfRequest = undefined;
      throw error;
    });
  csrfRequest = pending;
  return pending;
}

export function clearBrowserCsrf() {
  csrfRequest = undefined;
}

export async function coordinateBrowserSession<T>(action: () => Promise<T>): Promise<T> {
  if (!window.isSecureContext || !navigator.locks) {
    throw new Error("Secure sign-in requires HTTPS and browser support for shared session locking.");
  }
  return await navigator.locks.request("stockflow.browser.session", action);
}

async function sessionPost(path: string) {
  return fetch(`/api/auth/${path}/`, {
    method: "POST", credentials: "same-origin", cache: "no-store",
    headers: { "Content-Type": "application/json", "X-CSRFToken": await browserCsrf() },
    body: JSON.stringify({ session_mode: "browser" }),
    signal: AbortSignal.timeout(10000),
  });
}

export async function renewBrowserSession(id: string, minimumExpiry = Date.now() + 30000) {
  if (sessionExpiry(id) > minimumExpiry) return;
  await coordinateBrowserSession(async () => {
    const current = marker();
    if (current?.id !== id || sessionIdentity() !== id) throw new Error("The sign-in session ended.");
    if (current.accessUntil > minimumExpiry) return;
    if (localStorage.getItem(interruptedKey) === id) {
      localStorage.setItem(logoutKey, id);
      notifyBrowserSession();
      throw new Error("Sign in again to continue after an interrupted renewal.");
    }
    // Keep an interruption marker until the new HttpOnly cookie has been committed by the browser.
    // A tab that closes mid-request must never cause the next tab to replay the same refresh token.
    if (!navigator.onLine) throw new Error("Reconnect to renew the sign-in session.");
    clearBrowserCsrf();
    await browserCsrf();
    localStorage.setItem(interruptedKey, id);
    try {
      const response = await sessionPost("refresh");
      const next = marker();
      if (!response.ok || next?.id !== id || next.accessUntil <= current.accessUntil) {
        throw new Error("Sign in again to continue.");
      }
      localStorage.removeItem(interruptedKey);
    } catch (error) {
      localStorage.setItem(logoutKey, id);
      notifyBrowserSession();
      throw error;
    }
  });
}

export async function disconnectBrowserSession() {
  const id = marker()?.id;
  if (!id) return Promise.resolve();
  localStorage.setItem(logoutKey, id);
  notifyBrowserSession();
  return coordinateBrowserSession(async () => {
    if (marker()?.id !== id || !navigator.onLine) return;
    clearBrowserCsrf();
    const response = await sessionPost("browser-logout");
    if (!response.ok) throw new Error("Server session revocation is unavailable.");
  });
}

export function finishPendingBrowserLogout() {
  const id = marker()?.id;
  if (id && localStorage.getItem(logoutKey) === id) return disconnectBrowserSession();
  return Promise.resolve();
}

"use client";

import { AuthUser, LoginResponse, Business } from "@/types/auth";
import {
  createContext,
  useContext,
  useState,
  useEffect,
  useCallback,
} from "react";
import Cookies from "js-cookie";
import { usePathname, useRouter } from "next/navigation";
import { api } from "@/lib/api/axios";
import { browserSessions, browserSessionEvent, browserSessionChangeKey, disconnectBrowserSession,
  finishPendingBrowserLogout, sessionIdentity } from "@/lib/api/browserSession";
import { syncClient } from "@/lib/sync/syncClient";
import { wipeCatalogue } from "@/lib/sync/catalogueStore";
import { localCatalogueEnabled, warmCatalogue } from "@/lib/sync/useCatalogue";

type AuthContextType = {
  user: AuthUser | null;
  accessToken: string | null;
  role: string | null;
  business: Business | null;
  isSuperuser: boolean;
  isAuthenticated: boolean;

  login: (data: LoginResponse) => void;
  logout: () => void;
};

const AuthContext = createContext<AuthContextType | null>(null);

const COOKIE_KEYS = {
  user: "auth_user",
  access: "token",
  refresh: "auth_refresh",
  role: "role",
  business: "business",
  isSuperuser: "is_superuser",
  owner: "auth_owner",
};

function revokeSession(token?: string) {
  if (token) void api.post("/api/auth/logout/", null, {
    headers: { Authorization: `Bearer ${token}` }, timeout: 4000,
  }).catch(() => { /* Local logout also works when offline. */ });
}

function initializeAuth() {
  const identity = sessionIdentity();
  const hasAccount = !browserSessions || (identity && Cookies.get(COOKIE_KEYS.owner) === identity);
  const storedAccess = hasAccount && identity;
  let user: AuthUser | null = null;
  if (hasAccount) {
    try { user = JSON.parse(Cookies.get(COOKIE_KEYS.user) ?? "null") as AuthUser | null; }
    catch { /* Resume with an empty local profile. */ }
  }

  return {
    user,
    access: storedAccess || null,
    role: (hasAccount && Cookies.get(COOKIE_KEYS.role)) || null,
    business: (hasAccount && Cookies.get(COOKIE_KEYS.business) as Business) || null,
    isSuperuser: !!hasAccount && Cookies.get(COOKIE_KEYS.isSuperuser) === "true",
  };
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const router = useRouter();
  const initialAuth = initializeAuth();
  const [user, setUser] = useState<AuthUser | null>(initialAuth.user);
  const [accessToken, setAccessToken] = useState<string | null>(
    initialAuth.access,
  );
  const [role, setRole] = useState<string | null>(initialAuth.role);
  const [business, setBusiness] = useState<Business | null>(
    initialAuth.business,
  );
  const [isSuperuser, setIsSuperuser] = useState(initialAuth.isSuperuser);
  const [isReady, setIsReady] = useState(false);

  const pathname = usePathname();

  useEffect(() => {
    Cookies.remove(COOKIE_KEYS.refresh);
    if (browserSessions) Cookies.remove(COOKIE_KEYS.access);
    try {
      localStorage.removeItem("customers_cache");
      localStorage.removeItem("customers_cache_meta");
    } catch {
      // Storage can be disabled by the browser.
    }
    // eslint-disable-next-line
    setIsReady(true);
  }, []);

  useEffect(() => {
    if (!isReady) return;
    if (accessToken) {
      syncClient.start();
      return () => syncClient.stop();
    } else {
      syncClient.stop();
    }
  }, [accessToken, isReady]);

  useEffect(() => {
    if (!isReady || !accessToken || !user || !localCatalogueEnabled) return;
    warmCatalogue(user);
    const controller = new AbortController();
    const profile = () => void api.get<AuthUser>("/api/auth/profile/", { signal: controller.signal }).then(({ data }) => {
      if (controller.signal.aborted || sessionIdentity() !== accessToken) return;
      if (data.id === user.id && data.brand_id === user.brand_id && data.role === user.role && data.business === user.business) return;
      setUser(data);
      setRole(data.role);
      setBusiness(data.business ?? null);
      setIsSuperuser(data.is_superuser);
      const options = { secure: location.protocol === "https:", sameSite: "lax" as const };
      Cookies.set(COOKIE_KEYS.user, JSON.stringify(data), options);
      Cookies.set(COOKIE_KEYS.role, data.role, options);
      Cookies.set(COOKIE_KEYS.isSuperuser, String(data.is_superuser), options);
      if (data.business) Cookies.set(COOKIE_KEYS.business, data.business, options);
      else Cookies.remove(COOKIE_KEYS.business);
    }).catch(() => {});
    if (user.brand_id === undefined) profile();
    window.addEventListener("stockflow-catalogue-authorization", profile);
    return () => {
      controller.abort();
      window.removeEventListener("stockflow-catalogue-authorization", profile);
    };
  }, [accessToken, isReady, user]);

  const login = (data: LoginResponse) => {
    const previous = Cookies.get(COOKIE_KEYS.access);
    const identity = browserSessions ? data.browserSession : data.access;
    if (!identity || (browserSessions && sessionIdentity() !== identity)) return;
    if (localCatalogueEnabled && user && user.id !== data.user_id) {
      void wipeCatalogue().catch(() => {});
    }
    if (!browserSessions && previous !== data.access) revokeSession(previous);
    syncClient.stop();
    const authUser: AuthUser = {
      id: data.user_id,
      brand_id: data.brand_id,
      role: data.role,
      username: data.username,
      email: data.email,
      business: data.business || null,
      is_superuser: data.is_superuser,
    };

    setUser(authUser);
    setAccessToken(identity);
    setRole(data.role);
    setBusiness(data.business || null);
    setIsSuperuser(data.is_superuser);

    const options = { secure: window.location.protocol === "https:", sameSite: "lax" as const };
    Cookies.set(COOKIE_KEYS.user, JSON.stringify(authUser), options);
    if (browserSessions) {
      Cookies.set(COOKIE_KEYS.owner, identity, options);
    } else Cookies.set(COOKIE_KEYS.access, identity, options);
    Cookies.set(COOKIE_KEYS.role, data.role, options);
    if (data.business) {
      Cookies.set(COOKIE_KEYS.business, data.business, options);
    } else if (browserSessions) Cookies.remove(COOKIE_KEYS.business);
    Cookies.set(COOKIE_KEYS.isSuperuser, String(data.is_superuser), options);
    if (browserSessions) localStorage.setItem(browserSessionChangeKey, identity);
  };

  const logout = useCallback(() => {
    if (browserSessions) void disconnectBrowserSession().catch(() => {});
    else revokeSession(Cookies.get(COOKIE_KEYS.access));
    syncClient.stop();
    if (localCatalogueEnabled) void wipeCatalogue().catch(() => {});
    setUser(null);
    setAccessToken(null);
    setRole(null);
    setBusiness(null);
    setIsSuperuser(false);

    Cookies.remove(COOKIE_KEYS.user);
    Cookies.remove(COOKIE_KEYS.access);
    Cookies.remove(COOKIE_KEYS.refresh);
    Cookies.remove(COOKIE_KEYS.role);
    Cookies.remove(COOKIE_KEYS.business);
    Cookies.remove(COOKIE_KEYS.isSuperuser);
    Cookies.remove(COOKIE_KEYS.owner);

    router.push("/");
  }, [router]);

  useEffect(() => {
    if (!browserSessions) return;
    const verify = () => {
      if (accessToken && sessionIdentity() !== accessToken) {
        syncClient.stop();
        setUser(null);
        setAccessToken(null);
        setRole(null);
        setBusiness(null);
        setIsSuperuser(false);
        router.replace("/");
      }
    };
    const finish = () => void finishPendingBrowserLogout().catch(() => {});
    finish();
    window.addEventListener("storage", verify);
    window.addEventListener("focus", verify);
    window.addEventListener(browserSessionEvent, verify);
    window.addEventListener("online", finish);
    return () => {
      window.removeEventListener("storage", verify);
      window.removeEventListener("focus", verify);
      window.removeEventListener(browserSessionEvent, verify);
      window.removeEventListener("online", finish);
    };
  }, [accessToken, router]);

  useEffect(() => {
    if (browserSessions) return;
    const responseInterceptor = api.interceptors.response.use(
      (response) => response,
      (error) => {
        const current = Cookies.get(COOKIE_KEYS.access);
        if (error.response?.status === 401 && error.config?.url !== "/api/auth/logout/" &&
            current && error.config?.headers?.Authorization === `Bearer ${current}`) {
          logout();
        }
        return Promise.reject(error);
      },
    );

    return () => {
      api.interceptors.response.eject(responseInterceptor);
    };
  }, [logout]);

  useEffect(() => {
    if (!isReady) return;

    const openRoute = (route: string) => {
      if (localCatalogueEnabled && !navigator.onLine) window.location.replace(route);
      else router.replace(route);
    };
    const publicRoutes = ["/", "/forgot-password", "/reset-password"];

    const isPublicRoute = publicRoutes.some(
      (route) => pathname === route || pathname.startsWith(`${route}/`),
    );

    // Not logged in
    if (!accessToken) {
      if (!isPublicRoute) {
        openRoute("/");
      }
      return;
    }

    // Logged in
    if (pathname === "/") {
      if (role === "ADMIN") openRoute("/admin");
      if (role === "AGENT") openRoute("/agent");
      return;
    }

    // Prevent non-admin access
    if (pathname.startsWith("/admin") && role !== "ADMIN") {
      openRoute("/agent");
    }
  }, [accessToken, role, router, isReady, pathname]);
  return (
    <AuthContext.Provider
      value={{
        user,
        accessToken,
        role,
        business,
        isSuperuser,
        isAuthenticated: !!accessToken,
        login,
        logout,
      }}
    >
      {children}
    </AuthContext.Provider>
  );
}

export function useAuth() {
  const ctx = useContext(AuthContext);
  if (!ctx) {
    throw new Error("useAuth must be used inside AuthProvider");
  }
  return ctx;
}

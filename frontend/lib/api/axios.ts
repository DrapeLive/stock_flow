import axios from "axios";
import Cookies from "js-cookie";
import { browserCsrf, browserSessions, clearBrowserCsrf, disconnectBrowserSession,
  renewBrowserSession, sessionIdentity } from "./browserSession";

declare module "axios" {
  interface AxiosRequestConfig {
    stockflowBrowserSession?: string;
  }
}

// const API_BASE_URL =
//   process.env.NEXT_PUBLIC_API_BASE_URL ?? "https://stock-flow-tnwn.onrender.com";

const API_BASE_URL =
  process.env.NEXT_PUBLIC_API_BASE_URL ?? "http://localhost:8000";

export const api = axios.create({
  baseURL: browserSessions ? "" : API_BASE_URL,
  withCredentials: false,
  headers: {
    "Content-Type": "application/json",
    "ngrok-skip-browser-warning": "true",
  },
});

export function clearFormDataContentType(config: {
  data?: unknown;
  headers: { delete: (name: string) => void };
}): void {
  if (config.data instanceof FormData) {
    config.headers.delete("Content-Type");
  }
}

api.interceptors.request.use(async (config) => {
  clearFormDataContentType(config);

  if (typeof window !== "undefined") {
    if (browserSessions) {
      const url = new URL(api.getUri(config), window.location.origin);
      if (url.origin !== window.location.origin || !url.pathname.startsWith("/api/")) {
        throw new Error("Browser session requests require the same-origin API.");
      }
      const session = sessionIdentity();
      const publicRequest = ["/api/auth/login/", "/api/auth/forgot-password/", "/api/auth/reset-password/"].includes(url.pathname);
      if (!publicRequest) {
        if (!session) throw new axios.CanceledError("The browser session ended.");
        await renewBrowserSession(session);
        config.stockflowBrowserSession = session;
        config.headers.set("X-StockFlow-Browser-Session", session);
      }
      if (!["get", "head", "options"].includes(config.method ?? "get")) {
        config.headers.set("X-CSRFToken", await browserCsrf());
      }
      if (!publicRequest && session !== sessionIdentity()) {
        throw new axios.CanceledError("The browser session changed.");
      }
      return config;
    }
    const accessToken = Cookies.get("token");

    if (accessToken && !config.headers.has("Authorization")) {
      config.headers.Authorization = `Bearer ${accessToken}`;
    }
  }

  return config;
});

if (browserSessions) {
  api.interceptors.response.use((response) => {
    const session = response.config.stockflowBrowserSession;
    if (session && session !== sessionIdentity()) {
      throw new axios.CanceledError("The browser session changed.");
    }
    return response;
  }, async (error) => {
    const session = error.config?.stockflowBrowserSession;
    if (session && session !== sessionIdentity()) {
      throw new axios.CanceledError("The browser session changed.");
    }
    if (error.response?.status === 401 && session) {
      void disconnectBrowserSession().catch(() => {});
    }
    if (error.response?.status === 403) clearBrowserCsrf();
    return Promise.reject(error);
  });
}

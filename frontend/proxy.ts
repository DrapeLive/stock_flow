import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";

function isTokenExpired(token: string) {
  try {
    const base64Url = token.split(".")[1];
    const base64 = base64Url.replace(/-/g, "+").replace(/_/g, "/");
    const jsonPayload = decodeURIComponent(
      atob(base64)
        .split("")
        .map(function (c) {
          return "%" + ("00" + c.charCodeAt(0).toString(16)).slice(-2);
        })
        .join(""),
    );

    const payload = JSON.parse(jsonPayload);
    // Add 5 seconds buffer
    if (payload.exp && payload.exp * 1000 <= Date.now() + 5000) {
      return true;
    }
    return false;
  } catch {
    return true; // invalid token
  }
}

export function proxy(request: NextRequest) {
  const { pathname } = request.nextUrl;

  const browserSessions = process.env.NEXT_PUBLIC_BROWSER_SESSION === "true";
  const token = request.cookies.get(browserSessions ? "__Host-sf-session" : "token")?.value;
  const role = request.cookies.get("role")?.value;

  // Expired token cleanup
  if (!browserSessions && token && isTokenExpired(token)) {
    const response = NextResponse.redirect(new URL("/", request.url));
    response.cookies.delete("token");
    response.cookies.delete("role");
    response.cookies.delete("auth_user");
    response.cookies.delete("auth_refresh");
    return response;
  }

  if (pathname.startsWith("/admin") && role !== "ADMIN") {
    return NextResponse.redirect(new URL("/agent", request.url));
  }

  const response = NextResponse.next();
  if (pathname === "/" && !request.nextUrl.search && request.headers.get("accept")?.includes("text/html") &&
      process.env.NEXT_PUBLIC_LOCAL_CATALOGUE === "true" && process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true" &&
      process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true") {
    response.headers.set("X-StockFlow-Offline-Shell", "start");
  }
  if (process.env.NEXT_PUBLIC_LOCAL_CATALOGUE === "true" &&
      token && !request.nextUrl.search && request.headers.get("accept")?.includes("text/html")) {
    if (pathname === "/admin/items" || pathname === "/agent/items") {
      response.headers.set("X-StockFlow-Offline-Shell", "catalogue");
    } else if (process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true" &&
        (pathname === "/admin/order/new" || pathname === "/agent/order/new")) {
      response.headers.set("X-StockFlow-Offline-Shell", "customer-picker");
    } else if (process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true" && process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true" &&
        role === "ADMIN" && pathname === "/admin/analytics") {
      response.headers.set("X-StockFlow-Offline-Shell", "analytics-summary");
    } else if (process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true" && process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true" &&
        ["/admin", "/agent", "/agent/history"].includes(pathname)) {
      response.headers.set("X-StockFlow-Offline-Shell", "order-list");
    } else if (process.env.NEXT_PUBLIC_LOCAL_DIRECTORY === "true" && process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true" &&
        /^\/(admin|agent)\/order\/status\/[1-9]\d*\/?$/.test(pathname)) {
      response.headers.set("X-StockFlow-Offline-Shell", "order-detail");
    }
  }
  return response;
}

export const config = {
  matcher: [
    "/((?!api|_next/static|_next/image|favicon.ico|sw.js|manifest.webmanifest|forgot-password|reset-password|robots.txt|sitemap.xml|.*\\.(?:png|jpg|jpeg|svg|webp|ico)$).*)",
  ],
};

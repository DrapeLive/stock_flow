import type { NextConfig } from "next";
import { PHASE_PRODUCTION_BUILD } from "next/constants";

const nextConfig: NextConfig = {
  // Cached pages must be able to hydrate without the dev server's debug socket.
  ...(process.env.NODE_ENV === "development" && process.env.NEXT_PUBLIC_LOCAL_CATALOGUE === "true"
    ? { experimental: { reactDebugChannel: false } }
    : {}),
  allowedDevOrigins: [
    "192.168.0.107",
    "10.118.213.30",
    "localhost",
    "local-frontend.justfahad.me",
  ],
  images: {
    remotePatterns: [
      ...(process.env.NEXT_PUBLIC_MEDIA_DOMAIN
        ? [
            {
              protocol: "https" as const,
              hostname: process.env.NEXT_PUBLIC_MEDIA_DOMAIN,
              pathname: "/media/**",
            },
          ]
        : []),
    ],
  },
};
export default function configureNext(phase: string): NextConfig {
  if (phase === PHASE_PRODUCTION_BUILD) {
    if (process.env.NEXT_PUBLIC_BROWSER_SESSION !== "true") {
      throw new Error("StockFlow web builds require NEXT_PUBLIC_BROWSER_SESSION=true. Use the isolated development server for legacy compatibility tests.");
    }
    if (process.env.NEXT_PUBLIC_WS_BASE_URL) {
      throw new Error("StockFlow browser sessions require a same-origin /ws/ route. Remove NEXT_PUBLIC_WS_BASE_URL from the web build.");
    }
  }
  return nextConfig;
}

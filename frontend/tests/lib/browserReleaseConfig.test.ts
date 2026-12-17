import { afterEach, expect, it, vi } from "vitest";
import { PHASE_DEVELOPMENT_SERVER, PHASE_PRODUCTION_BUILD } from "next/constants";
import configureNext from "@/next.config";

afterEach(() => vi.unstubAllEnvs());

it("prevents a production build using legacy browser bearer credentials", () => {
  vi.stubEnv("NEXT_PUBLIC_BROWSER_SESSION", undefined);
  expect(() => configureNext(PHASE_PRODUCTION_BUILD)).toThrow("NEXT_PUBLIC_BROWSER_SESSION=true");
  expect(() => configureNext(PHASE_DEVELOPMENT_SERVER)).not.toThrow();
});

it("accepts the rotating browser profile and rejects a separate WebSocket origin", () => {
  vi.stubEnv("NEXT_PUBLIC_BROWSER_SESSION", "true");
  vi.stubEnv("NEXT_PUBLIC_WS_BASE_URL", undefined);
  expect(() => configureNext(PHASE_PRODUCTION_BUILD)).not.toThrow();
  vi.stubEnv("NEXT_PUBLIC_WS_BASE_URL", "https://api.example.test");
  expect(() => configureNext(PHASE_PRODUCTION_BUILD)).toThrow("same-origin /ws/");
});

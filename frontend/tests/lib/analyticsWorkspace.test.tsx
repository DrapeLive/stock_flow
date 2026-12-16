import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { AxiosError, AxiosHeaders } from "axios";
import { NextRequest } from "next/server";
import { afterEach, beforeEach, expect, test, vi } from "vitest";

import AdminAnalyticsPage from "@/app/(admin)/admin/analytics/page";
import type { AnalyticsResponse } from "@/types/dashboard";
import { proxy } from "@/proxy";

const api = vi.hoisted(() => ({
  read: vi.fn(),
  retained: vi.fn(),
  workspace: "11:dataset:15@15",
  session: "fixture-session",
  expiresAt: Number.MAX_SAFE_INTEGER,
  online: true,
  workspaceListeners: new Set<() => void>(),
  listeners: new Set<(event: { entity: string }) => void>(),
}));

vi.mock("@/context/AuthContext", () => ({
  useAuth: () => ({ user: { id: 1, brand_id: 11, role: "ADMIN" }, accessToken: api.session }),
}));
vi.mock("@/lib/api/browserSession", async (original) => ({
  ...await original<typeof import("@/lib/api/browserSession")>(),
  sessionIdentity: () => api.session, sessionExpiry: () => api.expiresAt,
}));
vi.mock("@/lib/api/commercialWorkspace", () => ({ captureCommercialWorkspace: () => api.workspace }));
vi.mock("@/lib/api/dashboard", async (original) => ({
  ...await original<typeof import("@/lib/api/dashboard")>(),
  dashboardApi: { getAnalytics: api.read },
}));
vi.mock("@/lib/sync/syncClient", () => ({
  syncClient: {
    subscribeWorkspace: (listener: () => void) => {
      api.workspaceListeners.add(listener);
      return () => api.workspaceListeners.delete(listener);
    },
    subscribe: (listener: (event: { entity: string }) => void) => {
      api.listeners.add(listener);
      return () => api.listeners.delete(listener);
    },
    onResync: () => () => {},
  },
}));
vi.mock("@/lib/sync/useCatalogue", () => ({ useOrderDirectory: api.retained }));
vi.mock("@/components/pages/admin/analytics/RangePresets", () => ({
  default: ({ onRangeChange }: { onRangeChange: (from: string, to: string) => void }) =>
    <button onClick={() => onRangeChange("2026-04-01", "2026-04-30")}>April</button>,
}));
vi.mock("@/components/pages/admin/analytics/StatusDonutChart", () => ({
  default: ({ kpis }: { kpis: { total: number } }) => <p>Order count {kpis.total}</p>,
}));
vi.mock("@/components/pages/admin/analytics/TrendSparkline", () => ({
  default: ({ from, to }: { from: string; to: string }) => <p>Live trend {from}–{to}</p>,
}));
vi.mock("@/components/pages/admin/analytics/TimeMetricsRow", () => ({ default: () => null }));
vi.mock("@/components/pages/admin/analytics/CustomerBarChart", () => ({ default: () => null }));
vi.mock("@/components/pages/admin/analytics/AgentHorizontalBarChart", () => ({ default: () => null }));
vi.mock("@/components/pages/admin/analytics/ItemBarChart", () => ({ default: () => null }));

function report(total: number): AnalyticsResponse {
  return {
    kpis: { total, total_value: 6500, draft: 0, pending: total, editing: 0, packed: 0, dispatched: 0 },
    trend: [], top_customers: [], top_agents: [], top_items: [],
    time_metrics: { avg_dispatch_hours: null, median_dispatch_hours: null, dispatched_within_24h_pct: null },
  };
}

function deferred<T>() {
  let resolve: (value: T) => void = () => {};
  const promise = new Promise<T>((returned) => { resolve = returned; });
  return { promise, resolve };
}

beforeEach(() => {
  api.workspace = "11:dataset:15@15";
  api.session = "fixture-session";
  api.expiresAt = Date.now() + 60_000;
  api.online = true;
  api.retained.mockReturnValue(null);
  vi.spyOn(window.navigator, "onLine", "get").mockImplementation(() => api.online);
});

afterEach(() => {
  cleanup();
  vi.resetAllMocks();
  vi.restoreAllMocks();
});

test("removes an old range immediately and ignores its delayed response", async () => {
  const prior = deferred<AnalyticsResponse>();
  api.read.mockReturnValueOnce(prior.promise).mockRejectedValueOnce(new AxiosError("Network unavailable"));
  render(<AdminAnalyticsPage />);
  const oldSignal = api.read.mock.calls[0][3] as AbortSignal;
  fireEvent.click(screen.getByRole("button", { name: "April" }));
  expect(oldSignal.aborted).toBe(true);
  expect(screen.queryByText(/Live trend/)).toBeNull();
  expect(await screen.findByText(/unavailable for this date range/)).toBeTruthy();
  await act(async () => prior.resolve(report(20)));
  expect(screen.queryByText("Order count 20")).toBeNull();
});

test("shows only matching saved order counts offline and refreshes on reconnect", async () => {
  const today = new Date().toISOString();
  api.retained.mockReturnValue({
    orders: [{ created_at: today, status: "DISPATCHED" }, { created_at: "2020-04-15", status: "PENDING" }],
    checkpoint: { workspace: api.workspace, savedAt: Date.now() },
  });
  api.read.mockResolvedValueOnce(report(4)).mockResolvedValueOnce(report(6));
  render(<AdminAnalyticsPage />);
  expect(await screen.findByText("Order count 4")).toBeTruthy();
  expect(screen.getByText(/Total Order Value/i)).toBeTruthy();
  fireEvent(window, new Event("offline"));
  expect(screen.getByText("Order count 1")).toBeTruthy();
  expect(screen.queryByText(/Total Order Value/i)).toBeNull();
  expect(screen.getByText(/Totals cover only retained orders/)).toBeTruthy();
  fireEvent(window, new Event("online"));
  expect(await screen.findByText("Order count 6")).toBeTruthy();
});

test("a session longer than the browser timer limit keeps live Analytics visible", async () => {
  api.expiresAt = Date.now() + 30 * 24 * 60 * 60 * 1000;
  api.read.mockResolvedValueOnce(report(5));
  render(<AdminAnalyticsPage />);
  expect(await screen.findByText("Order count 5")).toBeTruthy();
  await act(async () => { await new Promise(resolve => setTimeout(resolve, 25)); });
  expect(screen.getByText("Order count 5")).toBeTruthy();
});

test("clears a prior workspace and refuses to display its retained rows", async () => {
  const oldWorkspace = api.workspace;
  api.retained.mockReturnValue({
    orders: [{ created_at: new Date().toISOString(), status: "PENDING" }],
    checkpoint: { workspace: oldWorkspace, savedAt: Date.now() },
  });
  api.read.mockResolvedValueOnce(report(4)).mockRejectedValueOnce(new AxiosError("Network unavailable"));
  render(<AdminAnalyticsPage />);
  expect(await screen.findByText("Order count 4")).toBeTruthy();
  act(() => {
    api.workspace = "11:dataset:16@16";
    for (const listener of api.workspaceListeners) listener();
  });
  expect(screen.queryByText("Order count 4")).toBeNull();
  expect(screen.queryByText("Order count 1")).toBeNull();
  expect(await screen.findByText(/unavailable for this date range/)).toBeTruthy();
});

test("does not reopen saved counts when an authorized report request is rejected", async () => {
  api.retained.mockReturnValue({
    orders: [{ created_at: new Date().toISOString(), status: "PENDING" }],
    checkpoint: { workspace: api.workspace, savedAt: Date.now() },
  });
  api.read.mockRejectedValueOnce(new AxiosError("Forbidden", undefined, undefined, undefined, {
    data: {}, status: 403, statusText: "Forbidden", headers: {}, config: { headers: new AxiosHeaders() },
  }));
  render(<AdminAnalyticsPage />);
  expect(await screen.findByText(/access is unavailable/)).toBeTruthy();
  expect(screen.queryByText("Order count 1")).toBeNull();
  fireEvent(window, new Event("offline"));
  expect(screen.queryByText("Order count 1")).toBeNull();
});

test("coalesces related durable events into one refresh of the selected range", async () => {
  api.read.mockResolvedValueOnce(report(4)).mockResolvedValueOnce(report(6));
  render(<AdminAnalyticsPage />);
  expect(await screen.findByText("Order count 4")).toBeTruthy();
  const range = api.read.mock.calls[0].slice(0, 2);
  act(() => {
    for (const listener of api.listeners) {
      listener({ entity: "order_read" });
      listener({ entity: "agent_label" });
      listener({ entity: "order" });
    }
  });
  expect(await screen.findByText("Order count 6")).toBeTruthy();
  expect(api.read.mock.calls).toHaveLength(2);
  expect(api.read.mock.calls[1].slice(0, 2)).toEqual(range);
});

test("uses the reporting time zone and split order date for saved range boundaries", async () => {
  api.online = false;
  api.retained.mockReturnValue({
    orders: [
      { created_at: "2026-03-30T10:00:00Z", sort_at: "2026-03-31T18:30:00Z", status: "DISPATCHED" },
      { created_at: "2026-04-30T18:30:00Z", status: "PENDING" },
    ],
    checkpoint: { workspace: api.workspace, savedAt: Date.now() },
  });
  render(<AdminAnalyticsPage />);
  fireEvent.click(screen.getByRole("button", { name: "April" }));
  expect(screen.getByText("Order count 1")).toBeTruthy();
  expect(screen.getByText(/Saved orders for 2026-04-01 to 2026-04-30/)).toBeTruthy();
  expect(api.read).not.toHaveBeenCalled();
});

test("only admits the authorized unfiltered Analytics shell to offline caching", () => {
  vi.stubEnv("NEXT_PUBLIC_LOCAL_CATALOGUE", "true");
  vi.stubEnv("NEXT_PUBLIC_LOCAL_DIRECTORY", "true");
  vi.stubEnv("NEXT_PUBLIC_LOCAL_ORDERS", "true");
  vi.stubEnv("NEXT_PUBLIC_BROWSER_SESSION", "false");
  try {
    const token = `fixture.${Buffer.from(JSON.stringify({ exp: Date.now() / 1000 + 60 })).toString("base64url")}.fixture`;
    const header = "X-StockFlow-Offline-Shell";
    const visit = (path: string, cookie?: string) => proxy(new NextRequest(`http://localhost${path}`, {
      headers: { accept: "text/html", ...(cookie && { cookie }) },
    }));
    expect(visit("/admin/analytics", `token=${token}; role=ADMIN`).headers.get(header)).toBe("analytics-summary");
    expect(visit("/admin/analytics?from=2026-04-01", `token=${token}; role=ADMIN`).headers.has(header)).toBe(false);
    expect(visit("/admin/analytics", `token=${token}; role=AGENT`).headers.has(header)).toBe(false);
    expect(visit("/admin/analytics").headers.has(header)).toBe(false);
    expect(visit("/admin/tally", `token=${token}; role=ADMIN`).headers.has(header)).toBe(false);
  } finally {
    vi.unstubAllEnvs();
  }
});

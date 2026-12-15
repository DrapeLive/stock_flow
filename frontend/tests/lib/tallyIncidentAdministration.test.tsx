import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import TallyHealthPage from "../../app/(admin)/admin/tally/page";
import HistoricalWorkspace from "../../app/(admin)/admin/tally/HistoricalWorkspace";
import IncidentPage from "../../app/(admin)/admin/tally/incidents/[incidentId]/page";

const fixture = vi.hoisted(() => ({
  id: "76915ad3-3b31-4299-bc2d-b0dc70fd8459",
  scope: "8:dataset:10@1",
  token: "session",
  role: "ADMIN",
  history: false,
  listeners: new Set<() => void>(),
  get: vi.fn(),
  post: vi.fn(),
  push: vi.fn(),
}));

vi.mock("next/navigation", () => ({
  useParams: () => ({ incidentId: fixture.id }),
  useSearchParams: () => new URLSearchParams(fixture.history ? "history=true" : ""),
  useRouter: () => ({ push: fixture.push }),
}));
vi.mock("@/context/AuthContext", () => ({
  useAuth: () => ({ user: { role: fixture.role, id: 7 }, accessToken: fixture.token }),
}));
vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get, post: fixture.post } }));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.scope,
  commercialRequest: (scope: string) => ({ headers: { "X-StockFlow-Workspace": scope } }),
}));
vi.mock("@/lib/sync/syncClient", () => ({
  syncClient: {
    subscribe: () => () => {},
    onResync: () => () => {},
    subscribeWorkspace: (callback: () => void) => {
      fixture.listeners.add(callback);
      return () => fixture.listeners.delete(callback);
    },
  },
}));

function detail(ack = false, workspace = "dataset:10@1") {
  return { data: {
    workspace: { company_id: 8, workspace },
    incident: { id: fixture.id, state: "OPEN", severity: "blocking", reason: "HSN", revision: 2, occurrence: 1 },
    finding: { problem: "Exact HSN proof needed", evidence: { verification: "UNVERIFIED" } },
    can_acknowledge: true,
    acknowledgment: ack ? { acknowledged_at: "10:00" } : null,
    notices: [], results: [], delivery_status: [
      { state: "ACCEPTED", channel: "FCM", count: 2, ambiguous: true },
    ],
  } };
}

beforeEach(() => {
  fixture.get.mockReset();
  fixture.post.mockReset();
  fixture.push.mockReset();
  fixture.scope = "8:dataset:10@1";
  fixture.token = "session";
  fixture.role = "ADMIN";
  fixture.history = false;
});
afterEach(cleanup);

it("opens archived orders using the current workspace and issues only read requests", async () => {
  const page = (results: unknown[]) => ({ data: { workspace: fixture.scope, results, next: null, previous: null } });
  fixture.get.mockResolvedValueOnce(page([{ connection_id: 12, name: "Previous company" }]))
    .mockResolvedValueOnce(page([]))
    .mockResolvedValueOnce(page([{ id: 52, customer: "Prior customer", status: "DISPATCHED",
      invoices: [{ invoice_number: "INV-52-01", total: "500.00" }] }]));
  const view = render(<HistoricalWorkspace dataset={11} />);
  const details = view.container.querySelector("details")!;
  details.open = true;
  fireEvent(details, new Event("toggle", { bubbles: true }));
  fireEvent.click(await screen.findByRole("button", { name: "Previous company" }));
  await screen.findByText("No verified records are available for this selection.");
  fireEvent.click(screen.getByRole("button", { name: "Orders, dispatches and invoices" }));
  await screen.findByText("Order #52 · Prior customer · DISPATCHED");
  expect(screen.getByText("INV-52-01 · ₹500.00")).toBeTruthy();
  expect(fixture.get).toHaveBeenLastCalledWith("/api/tally/outstanding/summary/", expect.objectContaining({
    headers: { "X-StockFlow-Workspace": fixture.scope },
    params: expect.objectContaining({ part: "orders", dataset: "11", connection: "12" }),
  }));
  expect(fixture.post).not.toHaveBeenCalled();
});

it("uses the authenticated revision and keeps transport acceptance distinct from acknowledgment", async () => {
  fixture.get.mockResolvedValueOnce(detail()).mockResolvedValueOnce(detail(true));
  fixture.post.mockResolvedValueOnce({});
  render(<IncidentPage />);
  await screen.findByText(/Accepted by notification service.*Earlier outcome uncertain/);
  fireEvent.click(screen.getByRole("button", { name: "Acknowledge this revision" }));
  await screen.findByText("Acknowledged by you · 10:00");
  expect(fixture.post).toHaveBeenCalledWith(
    `/api/tally/incidents/${fixture.id}/acknowledgment/`, { revision: 2 },
    { headers: { "X-StockFlow-Workspace": "8:dataset:10@1" }, params: { company: "8" } },
  );
  expect(screen.getByText(/OPEN · blocking/)).toBeTruthy();
});

it("discards a late response after workspace change and hides detail on logout", async () => {
  let complete = (_value: unknown) => {};
  fixture.get.mockImplementationOnce(() => new Promise((resolve) => { complete = resolve; }))
    .mockRejectedValueOnce(new Error("unavailable"));
  const rendered = render(<IncidentPage />);
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(1));
  await act(async () => {
    fixture.scope = "8:dataset:20@2";
    for (const listener of fixture.listeners) listener();
    complete(detail());
  });
  await screen.findByText("Incident unavailable in your authorized workspace.");
  expect(screen.queryByText("Exact HSN proof needed")).toBeNull();
  fixture.token = "";
  rendered.rerender(<IncidentPage />);
  expect(screen.queryByRole("button", { name: "Acknowledge this revision" })).toBeNull();
});

it("shows scoped synchronization evidence independently of the most recent failure", async () => {
  const lines = ["Synthetic ledgers · Verified native increment · checkpoint 42", "Independent financial balance coverage unavailable."];
  fixture.get.mockImplementation((path: string) => Promise.resolve({ data: {
    workspace: { company_id: 8, workspace: "dataset:10@1" }, results: [],
    ...(path.includes("diagnostics") ? {
      summary: {}, coverage: { truncated_entity_types: [] },
      scheduling: { master: { last_attempt: "failed attempt" }, last_verified_master_publication: "previous success",
        synchronization_status: lines },
      integration_health: { incident_totals: {}, delivery_totals: {}, discovery: { unavailable_lanes: [] } },
    } : {}),
  } }));
  render(<TallyHealthPage />);
  await screen.findByText(lines[0]);
  expect(screen.getByText(lines[1])).toBeTruthy();
  expect(screen.getByText(/Last verified master publication · previous success/)).toBeTruthy();
});

it("holds history read-only and rejects a direct link for a former administrator", async () => {
  fixture.history = true;
  fixture.get.mockResolvedValueOnce(detail());
  const rendered = render(<IncidentPage />);
  await screen.findByText("Historical review · read only");
  expect(screen.queryByRole("button", { name: "Acknowledge this revision" })).toBeNull();
  fixture.role = "AGENT";
  rendered.rerender(<IncidentPage />);
  expect(screen.queryByText("Exact HSN proof needed")).toBeNull();
  expect(fixture.get).toHaveBeenCalledTimes(1);
});

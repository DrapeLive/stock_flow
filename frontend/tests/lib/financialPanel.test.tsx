import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const fixture = vi.hoisted(() => ({
  accessToken: "fixture-session",
  role: "AGENT",
  workspace: "8:dataset:10@1",
  listeners: new Set<() => void>(),
  get: vi.fn(),
}));

vi.mock("@/context/AuthContext", () => ({
  useAuth: () => ({ user: fixture.accessToken ? { id: 1, role: fixture.role } : null, accessToken: fixture.accessToken }),
}));
vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get } }));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.workspace,
  commercialRequest: (value: string) => ({ headers: { "X-StockFlow-Workspace": value } }),
}));
vi.mock("@/lib/sync/syncClient", () => ({
  syncClient: {
    subscribeWorkspace: (callback: () => void) => {
      fixture.listeners.add(callback);
      return () => fixture.listeners.delete(callback);
    },
    subscribe: () => () => {},
    onResync: () => () => {},
  },
}));

import FinancialPanel from "@/components/pages/agent/FinancialPanel";

beforeEach(() => {
  fixture.get.mockReset();
  fixture.accessToken = "fixture-session";
  fixture.role = "AGENT";
  fixture.workspace = "8:dataset:10@1";
});

afterEach(cleanup);

function response(workspace: string, amount: string, mode = "TALLY") {
  return { data: { workspace, mode, currencies: [{ currency: "INR", receivable: amount }] } };
}

it("uses the scoped administrator report and links to the administrator customer page", async () => {
  fixture.role = "ADMIN";
  fixture.get.mockResolvedValueOnce(response(fixture.workspace, "120.00"))
    .mockResolvedValueOnce({ data: { workspace: fixture.workspace, mode: "TALLY", results: [{ id: 18, name: "Buyer" }] } });
  const panel = render(<FinancialPanel administrator />);
  fireEvent.click(screen.getByRole("button", { name: "Company financial overview" }));
  expect(await screen.findByText("INR 120.00")).toBeTruthy();
  expect(fixture.get.mock.calls[0][0]).toBe("/api/tally/outstanding/summary/");
  fireEvent.click(screen.getByRole("button", { name: "customers" }));
  expect((await screen.findByRole("link", { name: "Buyer" })).getAttribute("href")).toBe("/admin/users/customers/18");
  fixture.role = "AGENT";
  panel.rerender(<FinancialPanel administrator />);
  expect(screen.queryByRole("link", { name: "Buyer" })).toBeNull();
});

it("discards late customer and workspace responses and clears finance on logout", async () => {
  let first: (value: unknown) => void = () => {};
  let second: (value: unknown) => void = () => {};
  fixture.get.mockImplementationOnce(() => new Promise((resolve) => { first = resolve; }))
    .mockImplementationOnce(() => new Promise((resolve) => { second = resolve; }))
    .mockResolvedValueOnce(response("8:dataset:20@2", "33.00"));
  const view = render(<FinancialPanel customerId={101} />);
  fireEvent.click(screen.getByRole("button", { name: "Customer finances" }));
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(1));
  view.rerender(<FinancialPanel customerId={102} />);
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(2));
  expect(fixture.get.mock.calls[0][1].signal.aborted).toBe(true);
  await act(async () => first(response("8:dataset:10@1", "11.00")));
  expect(screen.queryByText("INR 11.00")).toBeNull();
  act(() => {
    fixture.workspace = "8:dataset:20@2";
    for (const listener of fixture.listeners) listener();
  });
  expect(await screen.findByText("INR 33.00")).toBeTruthy();
  await act(async () => second(response("8:dataset:10@1", "22.00")));
  expect(screen.queryByText("INR 22.00")).toBeNull();
  expect(fixture.get.mock.calls[2][0]).toBe("/api/tally/customers/102/outstanding/");
  expect(fixture.get.mock.calls[2][1].headers["X-StockFlow-Workspace"]).toBe("8:dataset:20@2");
  fixture.accessToken = "";
  view.rerender(<FinancialPanel customerId={102} />);
  expect(screen.queryByText("INR 33.00")).toBeNull();
  console.log("PHASE9C_BROWSER " + JSON.stringify({
    firstRequestAborted: fixture.get.mock.calls[0][1].signal.aborted,
    newWorkspace: fixture.get.mock.calls[2][1].headers["X-StockFlow-Workspace"],
    oldCustomerVisible: Boolean(screen.queryByText("INR 11.00")),
    previousWorkspaceVisible: Boolean(screen.queryByText("INR 22.00")),
    loggedOutBalanceVisible: Boolean(screen.queryByText("INR 33.00")),
  }));
});

it("shows verified zero and clears stored display when the workspace becomes standalone", async () => {
  fixture.get.mockResolvedValueOnce(response("8:dataset:10@1", "0.00"))
    .mockResolvedValueOnce(response("8:dataset:20@2", "99999.00", "STANDALONE"));
  render(<FinancialPanel />);
  fireEvent.click(screen.getByRole("button", { name: "Customer financial overview" }));
  expect(await screen.findByText("INR 0.00")).toBeTruthy();
  act(() => {
    fixture.workspace = "8:dataset:20@2";
    for (const listener of fixture.listeners) listener();
  });
  expect(await screen.findByText("Financial data unavailable in this workspace.")).toBeTruthy();
  expect(screen.queryByText("INR 0.00")).toBeNull();
  expect(screen.queryByText("INR 99999.00")).toBeNull();
});

it("keeps an agent report unavailable until the restored generation publishes", async () => {
  fixture.get.mockResolvedValueOnce(response("8:dataset:10@1", "75000.00"))
    .mockResolvedValueOnce({ data: { workspace: "8:dataset:10@5", mode: "TALLY", availability: "UNAVAILABLE", currencies: [] } })
    .mockResolvedValueOnce(response("8:dataset:10@5", "60000.00"));
  render(<FinancialPanel />);
  fireEvent.click(screen.getByRole("button", { name: "Customer financial overview" }));
  expect(await screen.findByText("INR 75000.00")).toBeTruthy();
  act(() => {
    fixture.workspace = "8:dataset:10@5";
    for (const listener of fixture.listeners) listener();
  });
  expect(await screen.findByText("No verified amounts are available.")).toBeTruthy();
  const oldVisible = Boolean(screen.queryByText("INR 75000.00"));
  expect(oldVisible).toBe(false);
  expect(screen.queryByRole("button", { name: "Archive" })).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Refresh" }));
  expect(await screen.findByText("INR 60000.00")).toBeTruthy();
  console.log("PHASE9D_BROWSER " + JSON.stringify({ restoredWorkspace: fixture.workspace, oldAmountVisible: oldVisible,
    freshAmountVisible: Boolean(screen.queryByText("INR 60000.00")), archiveLinkVisible: Boolean(screen.queryByRole("button", { name: "Archive" })) }));
});

it("shows carried bills with snapshot identities and distinguishes an explicitly verified zero", async () => {
  const scope = { workspace: fixture.workspace, mode: "TALLY", availability: "VERIFIED" };
  const source = { capture_id: "fixture-capture", report: "OUTSTANDING", freshness: "FRESH",
    source_as_of: "2026-04-01", accounting_as_of: "2026-04-01" };
  fixture.get.mockResolvedValueOnce({ data: scope })
    .mockResolvedValueOnce({ data: { ...scope, coverage: "COVERED_SUBTOTAL", results: [{
      snapshot_row_id: "carried-bill", bill_guid: null, bill_reference: "FY-A-01", bill_date: "2026-03-31",
      due_date: "2026-04-05", status: "PENDING", currency: "INR", pending_amount: "75.00", source,
    }] } })
    .mockResolvedValueOnce({ data: { ...scope, coverage: "COMPLETE", results: [], verified_zero_bills: source } });
  render(<FinancialPanel customerId={101} />);
  fireEvent.click(screen.getByRole("button", { name: "Customer finances" }));
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(1));
  fireEvent.click(screen.getByRole("button", { name: "bills" }));
  expect(await screen.findByText("FY-A-01 · PENDING · INR 75.00")).toBeTruthy();
  expect(screen.getByText("Bill date 2026-03-31 · Due 2026-04-05")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Refresh" }));
  expect(await screen.findByText("No outstanding bills or bill credits in this Tally snapshot.")).toBeTruthy();
  expect(screen.queryByText("No verified amounts are available.")).toBeNull();
});

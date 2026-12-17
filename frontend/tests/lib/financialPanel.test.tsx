import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";

const fixture = vi.hoisted(() => ({
  accessToken: "fixture-session",
  role: "AGENT",
  workspace: "8:dataset:10@1",
  listeners: new Set<() => void>(),
  get: vi.fn(),
}));
let online: boolean;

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
import SupplierPayables from "@/app/(admin)/admin/tally/SupplierPayables";
import HistoricalWorkspace from "@/app/(admin)/admin/tally/HistoricalWorkspace";

beforeEach(() => {
  fixture.get.mockReset();
  fixture.accessToken = "fixture-session";
  fixture.role = "AGENT";
  fixture.workspace = "8:dataset:10@1";
  online = true;
  vi.spyOn(window.navigator, "onLine", "get").mockImplementation(() => online);
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function changeConnection(connected: boolean) {
  online = connected;
  window.dispatchEvent(new Event(connected ? "online" : "offline"));
}

function response(workspace: string, amount: string, mode = "TALLY") {
  return { data: { workspace, mode, currencies: [{ currency: "INR", receivable: amount }] } };
}

it("shows scoped supplier bills by report row without implying company totals or settlement history", async () => {
  fixture.role = "ADMIN";
  const scoped = { workspace: { company_id: 8, workspace: "dataset:10@1" }, availability: "COVERED_SUBTOTAL" };
  const supplier = { id: 7, name: "Fixture supplier", currency: "INR", gross_payable: "90.00",
    gross_debit: "0.00", on_account_payable: "10.00", on_account_debit: "0.00" };
  fixture.get.mockResolvedValueOnce({ data: { ...scoped, observed_ledgers: 1 } })
    .mockResolvedValueOnce({ data: { ...scoped, results: [supplier] } })
    .mockResolvedValueOnce({ data: { ...scoped, accounting_as_of: "2026-12-12", ledger: supplier } })
    .mockResolvedValueOnce({ data: { ...scoped, accounting_as_of: "2026-12-12", results: [{
      snapshot_row_id: "scoped-bill-row", bill_reference: "Supply bill", status: "PAYABLE", pending_amount: "-80.00",
      currency: "INR", due_date: "2026-12-05", aging_bucket: "OVERDUE_1_30",
    }] } });
  render(<SupplierPayables />);
  fireEvent.click(screen.getByRole("button", { name: "Supplier payables" }));
  expect(await screen.findByText(/Company totals are unavailable/)).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Supplier ledgers" }));
  fireEvent.click(await screen.findByRole("button", { name: "Fixture supplier" }));
  expect(await screen.findByText("INR 90.00")).toBeTruthy();
  expect(screen.queryByText(/Opening INR/)).toBeNull();
  expect(screen.queryByRole("button", { name: "Payments and adjustments" })).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "Bills and aging" }));
  expect(await screen.findByText("Supply bill · PAYABLE · INR -80.00")).toBeTruthy();
  expect(screen.getByText(/Due date 2026-12-05/)).toBeTruthy();
});

it("opens the exact imported invoice with its items and collapsed accounting", async () => {
  fixture.get.mockResolvedValueOnce(response(fixture.workspace, "120.00"))
    .mockResolvedValueOnce({ data: { workspace: fixture.workspace, mode: "TALLY", results: [{
      voucher_guid: "invoice-guid", voucher_number: "FY2627INT019", category: "SALES",
      document_ref: { ledger: 18, voucher: 20, version: 30 },
    }] } })
    .mockResolvedValueOnce({ data: { voucher_number: "FY2627INT019", currency: "INR", total_quantity: "297 pcs",
      item_lines: [{ tally_stock_item_name: "Junior Shirt", quantity_pieces: "189", unit: "pcs",
        source_rate: "330.00/pcs", source_amount: "62370.00" }],
      taxes: [{ ledger: "IGST 5%", amount: "4999.50" }], rounding: [{ ledger: "Rounding", amount: "0.50" }],
      totals: { total: "104990.00" }, postings: [{ ledger_name: "Sales", credit: "99990.00" }],
    } });
  render(<FinancialPanel customerId={101} />);
  fireEvent.click(screen.getByRole("button", { name: "Customer finances" }));
  await screen.findByText("INR 120.00");
  fireEvent.click(screen.getByRole("button", { name: "Receipts and payments" }));
  const details = (await screen.findByText("View voucher")).closest("details")!;
  details.open = true;
  fireEvent(details, new Event("toggle"));
  expect(await screen.findByText("Junior Shirt")).toBeTruthy();
  expect(screen.getByText("IGST 5% · INR 4999.50")).toBeTruthy();
  expect(screen.getByText("Rounding · INR 0.50")).toBeTruthy();
  expect(screen.getByText("Grand total · INR 104990.00")).toBeTruthy();
  expect(screen.getByText("Accounting Details").closest("details")!.open).toBe(false);
  expect(fixture.get.mock.calls[2][0]).toBe("/api/tally/ledgers/18/vouchers/20/");
  expect(fixture.get.mock.calls[2][1].params).toEqual({ customer: 101, kind: "capture", version: 30 });
});

it("hides supplier figures offline and applies only the post-reconnect read", async () => {
  fixture.role = "ADMIN";
  const scope = { workspace: { company_id: 8, workspace: "dataset:10@1" }, availability: "VERIFIED" };
  const amount = (gross_payable: string) => ({ data: { ...scope, currencies: [{ currency: "INR", gross_payable }] } });
  let abandoned: (value: unknown) => void = () => {};
  let fresh: (value: unknown) => void = () => {};
  fixture.get.mockResolvedValueOnce(amount("120.00"))
    .mockImplementationOnce(() => new Promise((resolve) => { abandoned = resolve; }))
    .mockImplementationOnce(() => new Promise((resolve) => { fresh = resolve; }));
  render(<SupplierPayables />);
  fireEvent.click(screen.getByRole("button", { name: "Supplier payables" }));
  expect(await screen.findByText("INR 120.00")).toBeTruthy();
  act(() => changeConnection(false));
  expect(screen.queryByText("INR 120.00")).toBeNull();
  expect(screen.getByText("Verified outstanding amounts are unavailable.")).toBeTruthy();
  expect(fixture.get).toHaveBeenCalledTimes(1);
  act(() => changeConnection(true));
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(2));
  act(() => {
    changeConnection(false);
    changeConnection(true);
  });
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(3));
  expect(fixture.get.mock.calls[1][1].signal.aborted).toBe(true);
  await act(async () => abandoned(amount("120.01")));
  expect(screen.queryByText("INR 120.00")).toBeNull();
  expect(screen.queryByText("INR 120.01")).toBeNull();
  await act(async () => fresh(amount("121.00")));
  expect(screen.getByText("INR 121.00")).toBeTruthy();
});

it("opens an archived invoice from the chosen source and capture", async () => {
  fixture.role = "ADMIN";
  const data = { workspace: fixture.workspace };
  fixture.get.mockResolvedValueOnce({ data: { ...data, results: [{ connection_id: 7, name: "Previous company" }] } })
    .mockResolvedValueOnce({ data: { ...data, results: [] } })
    .mockResolvedValueOnce({ data: { ...data, results: [{ capture_id: "year-end", accounting_as_of: "2026-03-31" }] } })
    .mockResolvedValueOnce({ data: { ...data, results: [{ voucher_number: "S-1", voucher_type: "Sales",
      voucher_date: "2026-03-28", state: "REGULAR", postings: [], version_id: 19 }] } })
    .mockResolvedValueOnce({ data: { ...data, document: { business: { name: "Previous company" }, voucher_number: "S-1",
      item_lines: [{ tally_stock_item_name: "Archived item", quantity_pieces: "2", unit: "Nos",
        source_rate: "600.00/Nos", source_amount: "1200.00" }] } } });
  render(<HistoricalWorkspace dataset={4} />);
  const archive = screen.getByText("Historical records").closest("details")!;
  archive.open = true;
  fireEvent(archive, new Event("toggle"));
  fireEvent.click(await screen.findByRole("button", { name: "Previous company" }));
  await screen.findByText("No verified records are available for this selection.");
  fireEvent.change(screen.getByRole("combobox", { name: "Financial report" }), { target: { value: "VOUCHER_HISTORY" } });
  fireEvent.click(await screen.findByRole("button", { name: "2026-03-31" }));
  fireEvent.click(await screen.findByRole("button", { name: /S-1 · Sales/ }));
  expect(await screen.findByText("Archived item")).toBeTruthy();
  expect(fixture.get.mock.lastCall?.[1].params).toMatchObject({ part: "voucher_document", connection: "7",
    dataset: "4", capture: "year-end", version: "19" });

  let restored: (value: unknown) => void = () => {};
  fixture.get.mockImplementationOnce(() => new Promise((resolve) => { restored = resolve; }));
  act(() => window.dispatchEvent(new PageTransitionEvent("pagehide", { persisted: true })));
  expect(screen.queryByText("Archived item")).toBeNull();
  act(() => window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })));
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(6));
  expect(screen.queryByText("Archived item")).toBeNull();
  await act(async () => restored({ data: { ...data, document: { voucher_number: "S-1 confirmed" } } }));
  expect(screen.getByText(/S-1 confirmed/)).toBeTruthy();
});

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
    source_as_of: "2026-04-01", accounting_as_of: "2026-04-01", currency: "INR" };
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
  expect(await screen.findByText("Verified outstanding ₹0.00")).toBeTruthy();
  expect(screen.queryByText("No verified amounts are available.")).toBeNull();
});

import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { AccountingPreferences, MasterChoice } from "@/app/(admin)/admin/tally/AccountingPreferences";

const fixture = vi.hoisted(() => ({ get: vi.fn(), patch: vi.fn(), workspace: "5:dataset:11@3" }));
vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get, patch: fixture.patch } }));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.workspace,
  commercialRequest: (workspace: string) => ({ headers: { "X-StockFlow-Workspace": workspace } }),
}));

it("saves imported company settings through the existing scoped setup endpoint", async () => {
  fixture.get.mockResolvedValue({ data: { results: [{ id: 27, name: "Imported master" }] } });
  fixture.patch.mockResolvedValue({ data: { ready: true } });
  render(<AccountingPreferences workspace={fixture.workspace} book={{ id: 12, name: "Fixture books",
    accounting_config: { invoice_representation: "INVENTORY", invoice_stock_master_id: 51, sales_ledger_id: 92 } }}
    onSaved={() => {}} />);
  const registration = screen.getByLabelText("GST registration");
  await within(registration).findByRole("option", { name: "Imported master" }, { timeout: 5000 });
  fireEvent.change(registration, { target: { value: "27" } });
  fireEvent.click(screen.getByRole("button", { name: "Save accounting preferences" }));
  expect(await screen.findByText("Accounting preferences saved.")).toBeTruthy();
  expect(fixture.patch).toHaveBeenCalledWith("/api/tally/connections/12/", expect.objectContaining({
    invoice_representation: "INVENTORY", invoice_stock_master_id: 51, gst_registration_id: 27, sales_ledger_id: 92,
  }), { headers: { "X-StockFlow-Workspace": fixture.workspace } });
  fixture.workspace = "5:dataset:12@5";
  fireEvent.click(screen.getByRole("button", { name: "Save accounting preferences" }));
  expect(fixture.patch).toHaveBeenCalledTimes(1);
});

it("discards choices returned after the workspace has changed", async () => {
  let respond: (value: unknown) => void = () => {};
  fixture.get.mockReset().mockImplementationOnce(() => new Promise((resolve) => { respond = resolve; }));
  const old = fixture.workspace;
  render(<MasterChoice workspace={old} connection={12} collection="ledgers" label="Sales ledger" onChange={() => {}} />);
  await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(1));
  fixture.workspace = "5:dataset:18@9";
  respond({ data: { results: [{ id: 2, name: "Retired book ledger" }] } });
  expect(screen.queryByRole("option", { name: "Retired book ledger" })).toBeNull();
});

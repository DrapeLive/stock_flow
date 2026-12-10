import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import InvoiceSetup from "@/app/(admin)/admin/tally/InvoiceSetup";

const fixture = vi.hoisted(() => ({ get: vi.fn(), patch: vi.fn(), workspace: "6:dataset:8@2" }));
vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get, patch: fixture.patch } }));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.workspace,
  commercialRequest: (workspace: string) => ({ headers: { "X-StockFlow-Workspace": workspace } }),
}));

it("pages imported catalog items and saves only the configured format and item in the active workspace", async () => {
  const selected = "8c3026da-4b27-40b2-8f13-6f7a49668a63";
  const legacyRequests = vi.fn()
    .mockResolvedValueOnce({ data: [{ id: 17, name: "Active books", is_enabled: true, accounting_config: {} }] })
    .mockResolvedValueOnce({ data: { results: [], next: null, previous: null } })
    .mockResolvedValueOnce({ data: { results: [
      { external_id: "first", name: "First item", catalog_only: true },
    ], next: "page2", previous: null } })
    .mockResolvedValueOnce({ data: { results: [
      { external_id: selected, name: "Selected item", catalog_only: true },
    ], next: null, previous: "page1" } });
  fixture.get.mockImplementation((path, options) => path.endsWith("/sales-rules/")
    ? Promise.resolve({ data: { rules: [], default_registration_id: null, automatic: false,
        catalog: { sales_ledgers: [], voucher_types: [], tax_ledgers: [], registrations: [] } } })
    : legacyRequests(path, options));
  fixture.patch.mockResolvedValueOnce({ data: { ready: false, blocking: [{ action: "Verify the selected stock item." }] } });
  render(<InvoiceSetup workspace={fixture.workspace} />);
  fireEvent.click(screen.getByText("Invoice setup"));
  fireEvent.change(await screen.findByLabelText("Invoice format"), { target: { value: "INVENTORY" } });
  fireEvent.click(await screen.findByRole("button", { name: "Next items" }));
  await screen.findByRole("option", { name: "Selected item" });
  expect(legacyRequests.mock.calls[3][1].params).toMatchObject({ connection: 17, catalog: "true", page: 2 });
  fireEvent.change(screen.getByLabelText("Stock item"), { target: { value: selected } });
  fireEvent.click(screen.getByRole("button", { name: "Save invoice setup" }));
  expect(await screen.findByText("Verify the selected stock item.")).toBeTruthy();
  expect(fixture.patch).toHaveBeenCalledWith("/api/tally/connections/17/", {
    invoice_representation: "INVENTORY", invoice_stock_master_id: null, invoice_stock_catalog_id: selected,
  }, { headers: { "X-StockFlow-Workspace": fixture.workspace } });
  fixture.workspace = "6:dataset:9@4";
  fireEvent.click(screen.getByRole("button", { name: "Save invoice setup" }));
  await waitFor(() => expect(fixture.patch).toHaveBeenCalledTimes(1));
});

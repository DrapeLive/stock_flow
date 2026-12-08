import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, test, vi } from "vitest";
import TallyInvoiceReview from "@/components/pages/admin/order-item/TallyInvoiceReview";

const { get, post } = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn() }));
vi.mock("@/lib/api/axios", () => ({ api: { get, post, defaults: { headers: { common: { "X-StockFlow-Workspace": "1:dataset:2@3" } } } } }));

afterEach(() => { cleanup(); vi.resetAllMocks(); });

test("prepares the reviewed invoice and shows when the connector is approved to send it", async () => {
  const invoice = {
    invoice_number: "SF-21", customer_name: "Fixture Buyer", review_status: "APPROVED", operating_mode: "TALLY",
    total: "80.00", grouped_lines: [{ rate: "80.00", quantity_pieces: 1, amount: "80.00", tally_stock_item_name: "Example Shirt" }],
    tally_mapping: { ledger_name: "Fixture Buyer", invoice_representation: "INVENTORY", status: "NOT_QUEUED", can_prepare: true, prepared: false },
  };
  get.mockResolvedValueOnce({ data: invoice }).mockResolvedValue({ data: {
    ...invoice, tally_mapping: { ...invoice.tally_mapping, status: "VALIDATION_ONLY", can_prepare: false,
      prepared: true, optional_execution_approved: true },
  } });
  post.mockResolvedValue({ data: {} });

  render(<TallyInvoiceReview invoiceId={21} />);
  expect(await screen.findByText("Tally format · Item Invoice")).toBeTruthy();
  expect(screen.getByRole("cell", { name: "Example Shirt" })).toBeTruthy();
  fireEvent.click(await screen.findByRole("button", { name: "Prepare Optional Sales" }));
  await waitFor(() => expect(post).toHaveBeenCalledWith("/api/tally/invoice-sync/", { invoice: 21 },
    { headers: { "X-StockFlow-Workspace": "1:dataset:2@3", "X-StockFlow-Commercial-Protocol": "2" } }));
  expect(await screen.findByText("Ready to send from the Windows connector.")).toBeTruthy();
});

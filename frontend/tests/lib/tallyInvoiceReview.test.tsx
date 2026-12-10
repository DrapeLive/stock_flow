import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, test, vi } from "vitest";
import TallyInvoiceReview from "@/components/pages/admin/order-item/TallyInvoiceReview";
import TallyInvoicePreparation from "@/components/pages/admin/order-item/TallyInvoicePreparation";
import { CompanyOperations } from "@/app/(admin)/admin/tally/CompanyOperations";

const { get, post } = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn() }));
vi.mock("@/lib/api/axios", () => ({ api: { get, post, defaults: { headers: { common: { "X-StockFlow-Workspace": "1:dataset:2@3" } } } } }));

afterEach(() => { cleanup(); vi.resetAllMocks(); });

test("verifies the selected class and prepares the displayed shipment once", async () => {
  const preview = {
    ready: false, customer: "Fixture Buyer", company: "Fixture Company", invoice_format: "INVENTORY",
    options: { default_ledger_id: 4, default_voucher_type_id: 7, configured_voucher_class: "5%", voucher_classes_ready: true,
      ledgers: [{ id: 4, name: "Sales 5%" }], voucher_types: [{ id: 7, name: "GST Sale", classes: [{ name: "5%" }] }] },
    blockers: [], subtotal: "200.00", shipment_items: [],
  };
  get.mockResolvedValueOnce({ data: preview })
    .mockResolvedValueOnce({ data: { ...preview, class_check: { status: "REQUIRED", can_refresh: true } } })
    .mockResolvedValueOnce({ data: { ...preview, ready: true, preview_digest: "approved-preview",
      invoice: { total: "210.00", lines: [], taxes: [{ ledger: "CGST", amount: "5.00" }, { ledger: "SGST", amount: "5.00" }] } } });
  const open = vi.fn();
  post.mockResolvedValueOnce({ data: { status: "VERIFIED" } }).mockResolvedValueOnce({ data: { invoice_id: 81 } });
  render(<TallyInvoicePreparation orderId={7} onPrepared={open} />);
  expect(await screen.findByText("Grand total ₹210.00")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Prepare Tally Invoice" }));
  await waitFor(() => expect(open).toHaveBeenCalledWith(81));
  expect(post.mock.calls.map(([path, data]) => [path, data])).toEqual([
    ["/api/orders/7/verify-tally-invoice-setup/", { sales_ledger_id: 4, voucher_type_id: 7, voucher_class: "5%" }],
    ["/api/orders/7/prepare-dispatch-invoice/", { sales_ledger_id: 4, voucher_type_id: 7, voucher_class: "5%",
      preview_digest: "approved-preview" }],
  ]);
});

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

test("shows a prepared shipment invoice without accounting actions before execution approval", async () => {
  get.mockResolvedValue({ data: {
    invoice_number: "INV-6-01", customer_name: "Fixture Buyer", review_status: "AWAITING_REVIEW",
    operating_mode: "TALLY", tax: "100.00", total: "2100.00",
    grouped_lines: [{ rate: "200.00", quantity_pieces: 10, amount: "2000.00", tally_stock_item_name: "Example Shirt" }],
    tally_mapping: { ledger_name: "Fixture Buyer", invoice_representation: "INVENTORY", status: "NOT_QUEUED",
      voucher_type_name: "GST SALE", voucher_class: "5%", can_prepare: false, can_send_optional: false, prepared: true },
  } });

  render(<TallyInvoiceReview invoiceId={1} />);
  expect(await screen.findByText("Prepared. Waiting for execution approval.")).toBeTruthy();
  expect(screen.getByRole("cell", { name: "Example Shirt" })).toBeTruthy();
  expect(screen.queryByRole("button", { name: "Approve invoice" })).toBeNull();
  expect(screen.queryByRole("button", { name: "Send Optional Invoice to Tally" })).toBeNull();
});

test("lists an awaiting-review invoice separately from connector jobs", async () => {
  get.mockResolvedValue({ data: { results: [{ id: 1, invoice_number: "INV-6-01", customer_name: "Fixture Buyer",
    order: 6, review_status: "AWAITING_REVIEW", total: "2100.00" }] } });
  render(<CompanyOperations workspace="1:dataset:2@3" connection={41} />);
  fireEvent.click(screen.getByRole("button", { name: "Pending invoices" }));
  const invoice = await screen.findByRole("link", { name: "INV-6-01" });
  expect(invoice.getAttribute("href")).toBe("/admin/order/status/6");
  expect(screen.getByText("Fixture Buyer · Awaiting review · ₹2100.00")).toBeTruthy();
  expect(get).toHaveBeenCalledWith("/api/tally/invoice-sync/", expect.objectContaining({
    params: { view: "pending", page: 1, page_size: 25 },
  }));
});

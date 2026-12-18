import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { AxiosError } from "axios";
import { afterEach, expect, test, vi } from "vitest";
import TallyInvoiceReview from "@/components/pages/admin/order-item/TallyInvoiceReview";
import TallyInvoicePreparation from "@/components/pages/admin/order-item/TallyInvoicePreparation";
import { CompanyOperations } from "@/app/(admin)/admin/tally/CompanyOperations";
import { syncClient, type SyncEvent } from "@/lib/sync/syncClient";

const { get, post, auth } = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn(),
  auth: { accessToken: "fixture-session", user: { id: 1, role: "ADMIN" } },
}));
vi.mock("@/context/AuthContext", () => ({ useAuth: () => auth }));
vi.mock("@/lib/api/axios", () => ({ api: { get, post, defaults: { headers: { common: { "X-StockFlow-Workspace": "1:dataset:2@3" } } } } }));

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
  vi.resetAllMocks();
  auth.user.role = "ADMIN";
  auth.accessToken = "fixture-session";
});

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

test("edits and saves partial pieces during fleet drain without a live check", async () => {
  const view = {
    ready: true, connection_hold: "PAUSED", customer: "Fixture Buyer", company: "Fixture Company",
    options: { default_ledger_id: 4, default_voucher_type_id: 7, ledgers: [], voucher_types: [] },
    class_check: { status: "REQUIRED", can_refresh: true }, blockers: [], subtotal: "300.00", shipment_items: [],
  };
  get.mockImplementation(async (_path, config) => {
    const pieces = config.params.quantities ? JSON.parse(config.params.quantities)[12] : 3;
    return { data: { ...view, preview_digest: `preview-${pieces}`,
      invoiceable_items: [{ order_item_id: 12, item_name: "Shirt", quantity_pieces: pieces, remaining_quantity: 3 }],
      invoice: { total: `${105 * pieces}.00`, lines: [], taxes: [] } } };
  });
  post.mockResolvedValue({ data: { invoice_id: 81 } });
  const open = vi.fn();
  render(<TallyInvoicePreparation orderId={7} onPrepared={open} />);
  expect(await screen.findByRole("link", { name: "View Connection Status" })).toBeTruthy();
  fireEvent.change(screen.getByRole("spinbutton", { name: /shirt quantity/i }), { target: { value: "2" } });
  expect(await screen.findByText("Grand total ₹210.00")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Prepare Tally Invoice" }));
  await waitFor(() => expect(open).toHaveBeenCalledWith(81));
  expect(post).toHaveBeenCalledTimes(1);
  expect(post.mock.calls[0][1]).toMatchObject({ quantities: { 12: 2 }, preview_digest: "preview-2" });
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

test("revalidates an open dispatch invoice after reconnect without displaying a previous response", async () => {
  let online = true;
  vi.spyOn(window.navigator, "onLine", "get").mockImplementation(() => online);
  const view = render(<TallyInvoiceReview invoiceId={7} />);
  const invoice = (total: string) => ({ data: {
    invoice_number: "INV-7", customer_name: "Fixture Buyer", operating_mode: "TALLY", grouped_lines: [], total,
    tally_mapping: { ledger_name: "Fixture Buyer", status: "NOT_QUEUED" },
  } });
  get.mockResolvedValueOnce(invoice("81.00")).mockResolvedValueOnce(invoice("82.00"));
  expect(await screen.findByText("81.00")).toBeTruthy();
  act(() => { online = false; window.dispatchEvent(new Event("offline")); });
  expect(screen.queryByText("81.00")).toBeNull();
  expect(screen.getByText("Reconnect to view this dispatch invoice.")).toBeTruthy();
  act(() => { online = true; window.dispatchEvent(new Event("online")); });
  expect(screen.queryByText("81.00")).toBeNull();
  expect(await screen.findByText("82.00")).toBeTruthy();
  auth.user.role = "AGENT";
  view.rerender(<TallyInvoiceReview invoiceId={7} />);
  expect(screen.queryByText("82.00")).toBeNull();
});

test("refreshes a checking invoice from its own durable job event", async () => {
  const base = {
    invoice_number: "INV-30-01", customer_name: "Fixture Buyer", review_status: "APPROVED", operating_mode: "TALLY",
    tax: "30.00", total: "630.00", grouped_lines: [],
    tally_mapping: { ledger_name: "Fixture Buyer", prepared: true, status: "CHECKING_INVOICE" },
  };
  let notify: ((event: SyncEvent) => void) | undefined;
  const unsubscribe = vi.fn();
  vi.spyOn(syncClient, "subscribe").mockImplementation((listener) => { notify = listener; return unsubscribe; });
  get.mockResolvedValueOnce({ data: base }).mockResolvedValue({ data: { ...base,
    tally_mapping: { ...base.tally_mapping, status: "OPTIONAL_PENDING", optional_verified: true,
      tally_voucher_number: "FY26TEST019" },
  } });
  const view = render(<TallyInvoiceReview invoiceId={21} />);
  expect(await screen.findByText("The connector is checking this invoice.")).toBeTruthy();
  act(() => notify?.({ entity: "invoice", entity_id: "21" } as SyncEvent));
  expect(await screen.findByText("Optional Sales verified in Tally · FY26TEST019")).toBeTruthy();
  view.unmount();
  expect(unsubscribe).toHaveBeenCalled();
});

test.each([503, 403])("handles a pending invoice status response of %i without exposing the previous payload", async (status) => {
  const pending = {
    invoice_number: "INV-30-01", customer_name: "Fixture Buyer", review_status: "APPROVED", operating_mode: "TALLY",
    tax: "30.00", total: "630.00", grouped_lines: [],
    tally_mapping: { ledger_name: "Fixture Buyer", prepared: true, status: "PROCESSING" },
  };
  const failure = new AxiosError("Status unavailable");
  failure.status = status;
  get.mockResolvedValueOnce({ data: pending }).mockRejectedValueOnce(failure)
    .mockResolvedValueOnce({ data: { ...pending, tally_mapping: {
      ...pending.tally_mapping, status: "OPTIONAL_PENDING", optional_verified: true, tally_voucher_number: "FY26TEST019",
    } } });

  vi.useFakeTimers();
  try {
    render(<TallyInvoiceReview invoiceId={21} />);
    await act(async () => { await Promise.resolve(); });
    expect(screen.getByText("Sending and verifying this invoice in Tally.")).toBeTruthy();
    await act(async () => { await vi.advanceTimersByTimeAsync(5000); });
    expect(screen.queryByText("630.00")).toBeNull();
    expect(screen.getByRole("button", { name: "Reload dispatch invoice" })).toBeTruthy();
    await act(async () => { await vi.advanceTimersByTimeAsync(5000); });

    if (status === 503) {
      expect(get).toHaveBeenCalledTimes(3);
      expect(screen.getByText("Optional Sales verified in Tally · FY26TEST019")).toBeTruthy();
    } else {
      expect(get).toHaveBeenCalledTimes(2);
      expect(screen.queryByText("630.00")).toBeNull();
    }
    expect(post).not.toHaveBeenCalled();
  } finally {
    vi.useRealTimers();
  }
});

test("an invoice action cannot refresh a replaced session's view", async () => {
  const invoice = {
    invoice_number: "INV-9", customer_name: "Fixture Buyer", operating_mode: "TALLY", grouped_lines: [],
    tally_mapping: { ledger_name: "Fixture Buyer", status: "NOT_QUEUED", can_prepare: true },
  };
  let finish: (value: unknown) => void = () => {};
  const oldAction = new Promise((resolve) => { finish = resolve; });
  post.mockReturnValueOnce(oldAction);
  get.mockResolvedValueOnce({ data: { ...invoice, total: "91.00" } })
    .mockResolvedValueOnce({ data: { ...invoice, total: "92.00" } });
  const view = render(<TallyInvoiceReview invoiceId={9} />);
  expect(await screen.findByText("91.00")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Prepare Optional Sales" }));
  expect(post).toHaveBeenCalledTimes(1);
  auth.accessToken = "replacement-fixture-session";
  view.rerender(<TallyInvoiceReview invoiceId={9} />);
  expect(await screen.findByText("92.00")).toBeTruthy();
  await act(async () => finish({ data: {} }));
  expect(get).toHaveBeenCalledTimes(2);
  expect(screen.getByText("92.00")).toBeTruthy();
  expect(screen.queryByText("91.00")).toBeNull();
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

test("uses a new saved preference without resubmitting or pinning the automatic selection", async () => {
  const rules = [
    { id: "old", name: "Former rule", rate: "5", tax_ledgers: [] },
    { id: "new", name: "Reviewed rule", rate: "5", tax_ledgers: [] },
  ];
  let preferred = rules[0];
  let notify: ((event: SyncEvent) => void) | undefined;
  vi.spyOn(syncClient, "subscribe").mockImplementation(listener => { notify = listener; return () => {}; });
  get.mockImplementation(async () => ({ data: {
    ready: true, preview_digest: preferred.id, customer: "Buyer", subtotal: "100.00",
    options: { company_sales_rules: true, sales_rules: rules, sales_rule: preferred, preferred_sales_rule_id: preferred.id },
    shipment_items: [], blockers: [], invoice: { total: "105.00", lines: [], taxes: [] },
  } }));
  render(<TallyInvoicePreparation orderId={7} onPrepared={vi.fn()} />);
  const select = await screen.findByRole("combobox", { name: "Sales Rule" }) as HTMLSelectElement;
  expect(select.value).toBe("old");
  expect(get).toHaveBeenCalledTimes(1);
  preferred = rules[1];
  act(() => notify?.({ entity: "tally_configuration", entity_id: "41" } as SyncEvent));
  await waitFor(() => expect(select.value).toBe("new"));
  expect(get.mock.lastCall?.[1].params).not.toHaveProperty("sales_rule_id");
  expect(post).not.toHaveBeenCalled();
});

test("selects the customer preference and posts an overridden Sales Rule rather than individual masters", async () => {
  const choices = [
    { id: "gst-local", name: "Kerala GST", rate: "5", treatment: "TAXABLE", voucher_type: "GST SALE",
      voucher_class: "5%", sales_ledger: "Local Sales", tax_ledgers: [{ ledger: "CGST", rate: "2.5" }, { ledger: "SGST", rate: "2.5" }] },
    { id: "gst-alternate", name: "Alternate GST", rate: "5", treatment: "TAXABLE", voucher_type: "GST SALE 2",
      voucher_class: "5%", sales_ledger: "Alternate Sales", tax_ledgers: [{ ledger: "CGST 2", rate: "2.5" }, { ledger: "SGST 2", rate: "2.5" }] },
  ];
  get.mockImplementation(async (_url, request) => {
    const selected = choices.find((choice) => choice.id === (request.params.sales_rule_id ?? "gst-local"));
    return { data: { ready: !!selected, customer: "Buyer", company: "Company", invoice_format: "INVENTORY",
      options: { company_sales_rules: true, sales_rules: choices, sales_rule: selected, preferred_sales_rule_id: "gst-local" },
      blockers: [], subtotal: "100.00", shipment_items: [], preview_digest: selected?.id,
      invoice: { total: "105.00", lines: [], taxes: [] } } };
  });
  post.mockResolvedValue({ data: { invoice_id: 98 } });
  const open = vi.fn();
  render(<TallyInvoicePreparation orderId={7} onPrepared={open} />);
  const dropdown = await screen.findByRole("combobox", { name: "Sales Rule" }) as HTMLSelectElement;
  await waitFor(() => expect(dropdown.value).toBe("gst-local"));
  expect(screen.getByText("Customer preference")).toBeTruthy();
  expect((screen.getByRole("button", { name: "Prepare Tally Invoice" }) as HTMLButtonElement).disabled).toBe(false);
  fireEvent.change(dropdown, { target: { value: "gst-alternate" } });
  await waitFor(() => expect((screen.getByRole("button", { name: "Prepare Tally Invoice" }) as HTMLButtonElement).disabled).toBe(false));
  expect(screen.getByText("Sales ledger: Alternate Sales")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Prepare Tally Invoice" }));
  await waitFor(() => expect(open).toHaveBeenCalledWith(98));
  expect(post.mock.calls[0][1]).toEqual({ sales_rule_id: "gst-alternate", preview_digest: "gst-alternate" });
});

test("a blocked remembered rule can be replaced and a failed refresh cannot reuse the old preview", async () => {
  const choices = [
    { id: "retired", name: "Previously used", rate: "5", treatment: "TAXABLE", voucher_class: "", selectable: false },
    { id: "taxable", name: "Taxable", rate: "5", treatment: "TAXABLE", voucher_class: "" },
    { id: "exempt", name: "Exempt", rate: "0", treatment: "EXEMPT", voucher_class: "" },
  ];
  const base = {
    customer: "Buyer", company: "Company", invoice_format: "ACCOUNTING", subtotal: "100.00", shipment_items: [],
  };
  function response(rule?: typeof choices[number]) {
    return { data: { ...base, ready: !!rule, preview_digest: rule?.id, options: {
      company_sales_rules: true, sales_rules: choices, preferred_sales_rule_id: "retired", sales_rule: rule,
    }, blockers: rule ? [] : [{ message: "Select another Sales rule." }],
    ...(rule && { invoice: { total: rule.id === "exempt" ? "100.00" : "105.00", lines: [], taxes: [] } }) } };
  }
  get.mockResolvedValueOnce(response()).mockResolvedValueOnce(response(choices[1]))
    .mockRejectedValueOnce(new Error("No preview")).mockResolvedValueOnce(response(choices[2]));
  const open = vi.fn();
  post.mockResolvedValue({ data: { invoice_id: 99 } });
  render(<TallyInvoicePreparation orderId={7} onPrepared={open} />);
  const select = await screen.findByRole("combobox", { name: "Sales Rule" });
  expect(await screen.findByText("Select another Sales rule.")).toBeTruthy();
  fireEvent.change(select, { target: { value: "taxable" } });
  expect(await screen.findByText("Grand total ₹105.00")).toBeTruthy();
  fireEvent.change(select, { target: { value: "exempt" } });
  expect(await screen.findByText(/preview could not be refreshed/)).toBeTruthy();
  const prepare = screen.getByRole("button", { name: "Prepare Tally Invoice" }) as HTMLButtonElement;
  expect(prepare.disabled).toBe(true);
  fireEvent.click(prepare);
  expect(post).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Refresh invoice evidence" }));
  expect(await screen.findByText("Grand total ₹100.00")).toBeTruthy();
  fireEvent.click(prepare);
  await waitFor(() => expect(open).toHaveBeenCalledWith(99));
  expect(post.mock.calls[0][1]).toEqual({ sales_rule_id: "exempt", preview_digest: "exempt" });
});

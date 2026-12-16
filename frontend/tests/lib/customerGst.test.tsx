import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import AdminNewCustomer from "@/app/(admin)/admin/users/customers/new/page";
import AgentNewCustomer from "@/app/(agent)/agent/customers/new/page";
import AdminCustomer from "@/app/(admin)/admin/users/customers/[id]/page";
import AgentCustomer from "@/app/(agent)/agent/customers/[id]/page";
import type { Customer } from "@/types/customer";

const fixture = vi.hoisted(() => ({
  create: vi.fn(), update: vi.fn(), getOne: vi.fn(), getAll: vi.fn(), getProfile: vi.fn(), getOrders: vi.fn(),
  push: vi.fn(), back: vi.fn(), refresh: vi.fn(),
  auth: { isAuthenticated: true, isSuperuser: false, user: { id: 10 } },
  workspace: "6:dataset:8@2",
}));
const router = { push: fixture.push, back: fixture.back, refresh: fixture.refresh };
vi.mock("next/navigation", () => ({ useRouter: () => router, useParams: () => ({ id: "42" }) }));
vi.mock("@/context/AuthContext", () => ({ useAuth: () => fixture.auth }));
vi.mock("@/lib/api/commercialWorkspace", () => ({ captureCommercialWorkspace: () => fixture.workspace }));
vi.mock("@/lib/api/customer", () => ({ customerApi: { create: fixture.create, update: fixture.update, getOne: fixture.getOne } }));
vi.mock("@/lib/api/agents", () => ({ agentApi: { getAll: fixture.getAll, getProfile: fixture.getProfile } }));
vi.mock("@/lib/api/order", () => ({ orderApi: { getByCustomer: fixture.getOrders } }));
vi.mock("@/lib/sync/useActiveTransports", () => ({ useActiveTransports: () => ({ options: [], loading: false }) }));
vi.mock("@/lib/toast", () => ({ toastSuccess: vi.fn(), toastError: vi.fn() }));
vi.mock("@/components/pages/agent/FinancialPanel", () => ({ default: () => null }));
vi.mock("@/app/(admin)/admin/tally/CompanyOperations", () => ({ CustomerSalesPreference: () => null }));
vi.mock("@/components/ui/deleteWithTransferDialog", () => ({ default: () => null }));
vi.mock("@/components/ui/Pagination", () => ({ default: () => null }));
vi.mock("@/components/ui/custom/stockFlowSelect", () => ({
  default: ({ value, options, onChange, disabled }: {
    value: string; options: { value: string; label: string }[]; onChange: (value: string) => void; disabled?: boolean;
  }) => <select aria-label={options.some((row) => row.label === "Sales agent") ? "Assigned agent" : "Preferred transport"}
    value={value} disabled={disabled} onChange={(event) => onChange(event.target.value)}>
    <option value="">Select</option>
    {options.map((row) => <option key={row.value} value={row.value}>{row.label}</option>)}
  </select>,
}));

const customer: Customer = {
  id: 42, name: "Retail Shop", address: "Kochi", contact: "9876543210", agent: 7, agent_name: "Sales agent",
  gst: "", gst_registration_type: "UNREGISTERED", state: "Kerala", state_code: "32",
  preferred_transport: null, total_orders: "0", source: "LEGACY", tally_ledger: null,
};

beforeEach(() => {
  vi.clearAllMocks();
  fixture.workspace = "6:dataset:8@2";
  fixture.create.mockResolvedValue({ ...customer });
  fixture.update.mockResolvedValue({ ...customer });
  fixture.getOne.mockResolvedValue({ ...customer });
  fixture.getAll.mockResolvedValue([{ id: 7, user: { username: "Sales agent" } }]);
  fixture.getProfile.mockResolvedValue({ id: 7 });
  fixture.getOrders.mockResolvedValue({ results: [], count: 0 });
});

async function fillNewCustomer(admin: boolean) {
  fireEvent.change(screen.getByPlaceholderText("e.g. Fashion Hub"), { target: { value: "Retail Shop" } });
  fireEvent.change(screen.getByPlaceholderText("Full mailing address..."), { target: { value: "Kochi" } });
  fireEvent.change(screen.getByPlaceholderText("+91 98765 43210"), { target: { value: "9876543210" } });
  if (admin) {
    const agents = await screen.findByRole("combobox", { name: "Assigned agent" });
    fireEvent.change(agents, { target: { value: "7" } });
  } else {
    await waitFor(() => expect(fixture.getProfile).toHaveBeenCalled());
  }
}

for (const [name, Page, admin] of [
  ["admin", AdminNewCustomer, true], ["agent", AgentNewCustomer, false],
] as const) {
  describe(`${name} customer creation`, () => {
    for (const registration of ["UNREGISTERED", "CONSUMER"]) {
      it(`submits ${registration} with blank GSTIN and an explicit state in the captured workspace`, async () => {
        render(<Page />);
        await fillNewCustomer(admin);
        fireEvent.change(screen.getByLabelText("GST registration type"), { target: { value: registration } });
        fireEvent.change(screen.getByLabelText("Customer state"), { target: { value: "32" } });
        expect(screen.getByText(/Applicable GST can still be charged/)).toBeTruthy();
        expect((screen.getByLabelText("GSTIN (optional)") as HTMLInputElement).value).toBe("");
        fixture.workspace = "6:dataset:9@3";
        fireEvent.click(screen.getByRole("button", { name: "Add Customer" }));
        await waitFor(() => expect(fixture.create).toHaveBeenCalledTimes(1));
        expect(fixture.create).toHaveBeenCalledWith({
          name: "Retail Shop", address: "Kochi", contact: "9876543210", agent: 7,
          gst: "", gst_registration_type: registration, state: "Kerala", state_code: "32", preferred_transport: null,
        }, "6:dataset:8@2");
        // Creating a customer without GSTIN must not request a tax-exempt invoice mode.
        expect(fixture.create.mock.calls[0][0]).not.toHaveProperty("invoice_tax_mode");
        expect(fixture.create.mock.calls[0][0]).not.toHaveProperty("gst_treatment");
      });
    }
  });
}

for (const [name, Page] of [["admin", AdminCustomer], ["agent", AgentCustomer]] as const) {
  it(`${name} can update an existing unregistered customer without adding a GSTIN`, async () => {
    const { container } = render(<Page />);
    await screen.findByText("Retail Shop");
    const edit = container.querySelector("svg.lucide-pencil")?.closest("button");
    expect(edit).toBeTruthy();
    fireEvent.click(edit!);
    expect((screen.getByLabelText("GSTIN (optional)") as HTMLInputElement).value).toBe("");
    fireEvent.click(screen.getByRole("button", { name: "Save Changes" }));
    await waitFor(() => expect(fixture.update).toHaveBeenCalledTimes(1));
    expect(fixture.update).toHaveBeenCalledWith(42, expect.objectContaining({
      gst: "", gst_registration_type: "UNREGISTERED", state: "Kerala", state_code: "32",
    }), "6:dataset:8@2");
  });
}

it("preserves Tally-owned GST details while allowing non-accounting changes", async () => {
  fixture.getOne.mockResolvedValue({ ...customer, source: "TALLY", tally_ledger: 81,
    tally_synced_at: "2026-12-16T08:00:00Z", state: "", state_code: "" });
  const { container } = render(<AdminCustomer />);
  await screen.findByText("Retail Shop");
  fireEvent.click(container.querySelector("svg.lucide-pencil")!.closest("button")!);
  for (const label of ["GST registration type", "GSTIN (optional)", "Customer state"]) {
    expect((screen.getByLabelText(label) as HTMLInputElement).disabled).toBe(true);
  }
  fireEvent.click(screen.getByRole("button", { name: "Save Changes" }));
  await waitFor(() => expect(fixture.update).toHaveBeenCalledTimes(1));
  const payload = fixture.update.mock.calls[0][1];
  for (const field of ["gst", "gst_registration_type", "state", "state_code"]) expect(payload).not.toHaveProperty(field);
});

it.each(["REGULAR", "COMPOSITION"])("requires GSTIN for an explicitly registered %s customer", async (registration) => {
  render(<AdminNewCustomer />);
  await fillNewCustomer(true);
  fireEvent.change(screen.getByLabelText("GST registration type"), { target: { value: registration } });
  fireEvent.change(screen.getByLabelText("Customer state"), { target: { value: "32" } });
  fireEvent.click(screen.getByRole("button", { name: "Add Customer" }));
  expect(screen.getByRole("alert").textContent).toContain("Enter GSTIN");
  expect(fixture.create).not.toHaveBeenCalled();
});

it("requires a known state for an unregistered customer", async () => {
  render(<AdminNewCustomer />);
  await fillNewCustomer(true);
  fireEvent.change(screen.getByLabelText("GST registration type"), { target: { value: "UNREGISTERED" } });
  fireEvent.click(screen.getByRole("button", { name: "Add Customer" }));
  expect(screen.getByRole("alert").textContent).toContain("Choose the customer's state");
  expect(fixture.create).not.toHaveBeenCalled();
});

it.each([
  ["invalid", "Invalid GST format"],
  ["29ABCDE1234F1Z5", "GSTIN state must match"],
])("still rejects supplied invalid or mismatched GSTIN %s", async (gst, message) => {
  render(<AdminNewCustomer />);
  await fillNewCustomer(true);
  fireEvent.change(screen.getByLabelText("GST registration type"), { target: { value: "CONSUMER" } });
  fireEvent.change(screen.getByLabelText("Customer state"), { target: { value: "32" } });
  fireEvent.change(screen.getByLabelText("GSTIN (optional)"), { target: { value: gst } });
  fireEvent.click(screen.getByRole("button", { name: "Add Customer" }));
  expect(screen.getByRole("alert").textContent).toContain(message);
  expect(fixture.create).not.toHaveBeenCalled();
});

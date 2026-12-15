import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import SupplierPayables from "@/app/(admin)/admin/tally/SupplierPayables";

vi.mock("@/context/AuthContext", () => ({ useAuth: () => ({ user: { role: "ADMIN" } }) }));
const directory = vi.hoisted(() => ({ available: false }));
vi.mock("@/lib/sync/useCatalogue", () => ({
  useNamedDirectory: () => directory.available ? {
    count: 1, rows: [{ id: 12, name: "Supplier A" }], checkpoint: { savedAt: 0 },
  } : null,
}));
vi.mock("@/app/(admin)/admin/tally/health", () => ({
  useTallyRead: (path: string | null, query: string) => ({
    pending: false,
    data: directory.available ? null : path?.endsWith("/12/")
      ? { availability: "UNAVAILABLE", ledger_balance: { name: "Supplier A", currency: "INR",
        closing: "0.00", closing_side: "ZERO", source: { accounting_as_of: "2026-12-13" } } }
      : query.includes("part=ledgers") ? { results: [{ id: 12, name: "Supplier A" }] } : {},
  }),
}));

it("shows the verified ledger closing independently of unavailable outstanding", () => {
  render(<SupplierPayables />);
  fireEvent.click(screen.getByRole("button", { name: "Supplier payables" }));
  fireEvent.click(screen.getByRole("button", { name: "Supplier ledgers" }));
  fireEvent.click(screen.getByRole("button", { name: "Supplier A" }));
  expect(screen.getByText("Verified ledger closing · INR 0.00 · As of 2026-12-13")).toBeTruthy();
  expect(screen.getByText("Verified outstanding amounts are unavailable.")).toBeTruthy();
  expect(screen.queryByText("Gross payable")).toBeNull();
});

it("shows saved supplier names without treating unavailable amounts as zero", () => {
  directory.available = true;
  try {
    render(<SupplierPayables />);
    fireEvent.click(screen.getByRole("button", { name: "Supplier payables" }));
    fireEvent.click(screen.getByRole("button", { name: "Supplier ledgers" }));
    expect(screen.getByText(/Last synced supplier names/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Supplier A" })).toBeTruthy();
    expect(screen.getByText("Verified outstanding amounts are unavailable.")).toBeTruthy();
    expect(screen.queryByText(/0\.00/)).toBeNull();
  } finally {
    directory.available = false;
  }
});

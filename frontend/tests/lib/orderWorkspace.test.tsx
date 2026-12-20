import { act, render, screen, waitFor } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import AdminOrderList from "@/components/pages/admin/order_components/OrderList";
import AgentOrderList from "@/components/pages/agent/orderList/OrderList";

const { getAll, listeners, events, router } = vi.hoisted(() => ({
  getAll: vi.fn(),
  listeners: new Set<() => void>(),
  events: new Set<(event: { entity: string }) => void>(),
  router: { push: vi.fn() },
}));

vi.mock("next/navigation", () => ({ useRouter: () => router }));
vi.mock("@/context/AuthContext", () => ({ useAuth: () => ({ isAuthenticated: true }) }));
vi.mock("@/lib/api/order", () => ({
  orderApi: { getAll, getViewedIds: async () => [] },
}));
vi.mock("@/lib/sync/syncClient", () => ({
  syncClient: {
    subscribeWorkspace: () => () => {},
    subscribe: (listener: (event: { entity: string }) => void) => {
      events.add(listener);
      return () => events.delete(listener);
    },
    onResync: (listener: () => void) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
  },
}));
vi.mock("@/components/ui/FilterBar", () => ({ default: () => null }));
vi.mock("@/components/order", () => ({
  OrderCard: ({ order }: { order: { id: number } }) => <p>Order {order.id}</p>,
}));
vi.mock("@/components/pages/agent/order/OrderCard", () => ({
  default: ({ order }: { order: { id: number } }) => <p>Order {order.id}</p>,
}));

function orders(id: number) {
  return { results: [{ id, status: "PENDING", items: [], created_at: "2026-11-29" }], count: 1 };
}

it("changes the admin unread filter and count without requesting the same page again", async () => {
  const count = vi.fn();
  getAll.mockReset().mockResolvedValue(orders(1));
  const page = render(<AdminOrderList status="ALL" onTotalCountChange={count} />);
  await screen.findByText("Order 1");
  expect(getAll).toHaveBeenCalledTimes(1);
  page.rerender(<AdminOrderList status="ALL" showUnreadOnly onTotalCountChange={count} />);
  await waitFor(() => expect(count).toHaveBeenLastCalledWith(1));
  expect(getAll).toHaveBeenCalledTimes(1);
});

for (const [role, list] of [
  ["admin", <AdminOrderList status="ALL" />],
  ["agent", <AgentOrderList />],
] as const) {
  it(`refreshes ${role} orders and rejects an older response after workspace resync`, async () => {
    getAll.mockReset().mockResolvedValue(orders(1));
    render(list);
    await screen.findByText("Order 1");

    let finishOldRequest!: (value: ReturnType<typeof orders>) => void;
    getAll.mockImplementation(() => new Promise((resolve) => { finishOldRequest = resolve; }));
    act(() => { for (const listener of listeners) listener(); });
    expect(screen.queryByText("Order 1")).toBeNull();
    await waitFor(() => expect(finishOldRequest).toBeTypeOf("function"));

    getAll.mockResolvedValue(orders(2));
    act(() => { for (const listener of listeners) listener(); });
    await screen.findByText("Order 2");
    await act(async () => finishOldRequest(orders(1)));
    expect(screen.queryByText("Order 1")).toBeNull();
    expect(screen.getByText("Order 2")).toBeTruthy();
  });

  it(`coalesces ordinary committed order events in the ${role} order list`, async () => {
    getAll.mockReset().mockResolvedValue(orders(1));
    render(list);
    await screen.findByText("Order 1");
    const initial = getAll.mock.calls.length;
    getAll.mockResolvedValue(orders(2));
    act(() => {
      for (const listener of events) {
        listener({ entity: "order" });
        listener({ entity: "order" });
      }
    });
    await screen.findByText("Order 2");
    expect(getAll).toHaveBeenCalledTimes(initial + 1);
  });
}

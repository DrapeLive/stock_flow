import type { Order } from "@/types/order";
import type { RetainedOrder } from "@/lib/sync/catalogueStore";

export type OrderCardData = Pick<Order,
  "id" | "status" | "created_at" | "total_sets" | "total_pieces" | "has_partial_dispatch_remainder"> & {
  customer_details: Pick<Order["customer_details"], "id" | "name">;
  agent_details: Pick<Order["agent_details"], "id" | "username">;
  items?: Order["items"];
  unpacked_lines?: number;
};

export function retainedOrderCard(order: RetainedOrder): OrderCardData {
  return {
    ...order,
    status: order.status as Order["status"],
    customer_details: { id: order.customer_id, name: order.name },
    agent_details: { id: order.agent_id ?? 0, username: order.agent_name ?? "" },
  };
}

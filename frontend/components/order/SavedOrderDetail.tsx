import type { OrderDetailRecord } from "@/lib/sync/catalogueStore";
import OrderDetailHeader from "@/components/pages/admin/order-item/OrderDetailHeader";
import OrderSummary from "@/components/pages/order/OrderSummary";
import OrderItem from "@/components/pages/admin/order-item/OrderItem";

export default function SavedOrderDetail({ record, backHref }: { record: OrderDetailRecord; backHref: string }) {
  const { order } = record;
  return <div className="min-h-screen bg-white pb-20">
    <OrderDetailHeader orderId={String(order.id)} backHref={backHref} />
    <main className="mx-auto max-w-4xl space-y-4 p-4">
    <p role="status">Last synced order · {new Date(record.savedAt).toLocaleString()}. Reconnect to make changes.</p>
    <OrderSummary
      customer={{ ...order.customer_details, address: "", contact: "", gst: "" }}
      agent={{ id: order.agent_details?.id ?? 0, username: order.agent_details?.username ?? "", contact: "" }}
      orderDate={order.created_at.slice(0, 10)}
      status={order.status ?? ""}
      expectedDeliveryDate={order.expected_delivery_date ?? ""}
      preferredTransport={order.preferred_transport_name}
      dispatchTransport={order.transport_company_name}
      lrNumber={order.lr_number}
      dispatchHistory={order.dispatch_history}
    />
    {order.dispatch_invoices?.length
      ? order.dispatch_invoices.map((invoice) => <p key={invoice.id}>Invoice {invoice.invoice_number}</p>)
      : order.dispatch_invoice_number && <p>Invoice {order.dispatch_invoice_number}</p>}
    <OrderItem items={order.items} />
    {!!order.history.length && <section className="rounded-xl border p-4">
      <h2 className="font-semibold">Recent history</h2>
      {order.history.map((event, index) => <p key={index}>{event.action.replaceAll("_", " ")} · {new Date(event.created_at).toLocaleString()}</p>)}
    </section>}
    </main>
  </div>;
}

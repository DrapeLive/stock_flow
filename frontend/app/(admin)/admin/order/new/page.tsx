"use client";

import { Suspense } from "react";
import AdminCustomerSelect from "@/components/pages/admin/AdminCustomerSelect";
import { PageLoading } from "@/components/ui/Loading";
import OrderDraftFlow from "@/components/order/OrderDraftFlow";

export default function AdminNewOrderPage() {
  return (
    <Suspense fallback={<PageLoading />}>
      <OrderDraftFlow><AdminCustomerSelect /></OrderDraftFlow>
    </Suspense>
  );
}

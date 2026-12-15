"use client";

import ScannerPage from "@/components/pages/ScannerPage";
import { useBackButton } from "@/util/useBackButton";
import { ArrowLeft } from "lucide-react";
import { useParams, useRouter } from "next/navigation";
import { useEffect, useState } from "react";
import { useOrderFlow } from "@/context/OrderFlowContext";

import { useAuth } from "@/context/AuthContext";
import { useCatalogue } from "@/lib/sync/useCatalogue";
import type { LocalOrder } from "@/lib/sync/localOrderDraft";

export default function OrderScannerPage({ local }: { local?: LocalOrder }) {
  const params = useParams();
  const id = local ? String(local.customer.id) : params.id as string;
  const router = useRouter();
  const { basePath } = useOrderFlow();

  const [orderId] = useState<number | null>(() => {
    if (typeof window === "undefined") return null;

    const stored = localStorage.getItem("orderKey");

    return stored ? Number(stored) : null;
  });

  const { user } = useAuth();
  const [search, setSearch] = useState("");
  const { data, queryCatalogue } = useCatalogue(local ? user : null);
  useEffect(() => queryCatalogue({ search, qr: "", limit: 25 }), [search, queryCatalogue]);
  const back = () => {
    if (local) local.show();
    else router.push(`${basePath}/${id}`);
  };
  useBackButton({
    preventNavigation: !local,
    onBack: back,
  });

  return (
    <div className="min-h-screen bg-gray-50/50 flex flex-col">
      {/* Header */}
      <div className="bg-white border-b border-gray-100 px-6 py-6 sticky top-0 z-10">
        <div className="max-w-md mx-auto flex items-center justify-between">
          <div className="flex items-center gap-4">
            <button
              onClick={back}
              className="p-2 rounded-xl hover:bg-gray-50 text-gray-400 transition-colors"
            >
              <ArrowLeft size={20} />
            </button>
            <div className="flex flex-col">
              <h1 className="text-xl font-black text-gray-900 leading-tight">
                Scan Item
              </h1>
              <p className="text-[10px] text-gray-400 font-bold uppercase tracking-wider">
                Step 3: QR Scanner
              </p>
            </div>
          </div>
        </div>
      </div>

      <div className="flex-1 max-w-md mx-auto w-full px-6 py-10 flex flex-col items-center justify-center">
        <ScannerPage id={id} orderId={orderId} basePath={basePath} onScan={local?.show} />
        {local && <div className="w-full max-w-sm mt-6">
          <input aria-label="Search items" placeholder="Search items" value={search} onChange={(e) => setSearch(e.target.value)}
            className="w-full px-4 py-3 bg-white border border-gray-100 rounded-xl text-sm" />
          {search.trim() && data?.items.map((item) => {
            const qr = item.variants.find((variant) => variant.qr_code)?.qr_code;
            return qr && <button type="button" key={item.id} onClick={() => local.show(qr)}
              className="block w-full p-3 text-left text-sm border-b border-gray-100">{item.name}</button>;
          })}
        </div>}
      </div>
    </div>
  );
}

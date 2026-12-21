"use client";

import { customerApi } from "@/lib/api/customer";
import { CustomerAllResponse } from "@/types/customer";
import { ArrowRight, MapPin, Search, User } from "lucide-react";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useRef, useState } from "react";
import { PageLoading } from "../ui/Loading";
import { useAuth } from "@/context/AuthContext";
import { agentApi } from "@/lib/api/agents";
import { orderApi } from "@/lib/api/order";
import { captureCommercialWorkspace } from "@/lib/api/commercialWorkspace";
import { syncClient } from "@/lib/sync/syncClient";
import { localOrdersEnabled, useCustomerDirectory } from "@/lib/sync/useCatalogue";
import { hasSavedLocalOrder, openLocalOrder } from "@/lib/sync/localOrderDraft";
import { toastError } from "@/lib/toast";
import Pagination from "../ui/Pagination";
import { PaginatedResponse } from "@/types/global";
import StockflowAvatar from "../ui/custom/stockflowAvatar";

const ListCustomer: React.FC = () => {
  const { user } = useAuth();
  const userId = user?.id;
  const viewer = user ? `${user.brand_id}:${userId}:${user.role}:${user.business}` : undefined;
  const { read: readDirectory, retained: retainedCustomer, revision: directoryRevision, workspace: directoryWorkspace, enabled: directoryEnabled } = useCustomerDirectory(user);
  const [data, setData] = useState<(Pick<CustomerAllResponse[number], "id" | "name"> & { address?: string; state?: string })[]>([]);
  const [loading, setLoading] = useState(true);
  const [search, setSearch] = useState("");
  const [debouncedSearch, setDebouncedSearch] = useState("");
  const [currentPage, setCurrentPage] = useState(1);
  const [totalCount, setTotalCount] = useState(0);
  const [totalPages, setTotalPages] = useState(1);
  const [pageSize, setPageSize] = useState(50);
  const [lastSync, setLastSync] = useState<Date | null>(null);
  const [loaded, setLoaded] = useState<{ viewer?: string; workspace: string | null }>();
  const requestNumber = useRef(0);
  const creating = useRef(false);
  const lease = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const [expired, setExpired] = useState(0);

  const router = useRouter();

  const fetchCustomers = useCallback(async (page: number, query: string) => {
    const request = ++requestNumber.current;
    const workspace = captureCommercialWorkspace();

    try {
      const retained = await readDirectory(query, page, pageSize);
      if (request !== requestNumber.current || workspace !== captureCommercialWorkspace()) return;
      clearTimeout(lease.current);
      if (retained) {
        setLoaded({ viewer, workspace: retained.checkpoint.workspace ?? null });
        setData(retained.customers);
        setTotalCount(retained.count);
        setTotalPages(Math.ceil(retained.count / pageSize));
        setLastSync(new Date(retained.checkpoint.savedAt));
        lease.current = setTimeout(() => { setData([]); setExpired((value) => value + 1); },
          Math.max(0, retained.checkpoint.expiresAt - Date.now()));
        return;
      }
      const response: PaginatedResponse<CustomerAllResponse[number]> =
        await customerApi.getAll({
          page,
          page_size: pageSize,
          search: query,
        });

      if (request !== requestNumber.current || workspace !== captureCommercialWorkspace()) return;
      setLoaded({ viewer, workspace });
      setData(response.results);
      setTotalCount(response.count);
      setTotalPages(Math.ceil(response.count / pageSize));
      setLastSync(new Date());
    } catch {
      if (request === requestNumber.current && workspace === captureCommercialWorkspace()) {
        setData([]);
        setLastSync(null);
        toastError("Could not load customers. Check your connection and try again.");
      }
    } finally {
      if (request === requestNumber.current && workspace === captureCommercialWorkspace()) setLoading(false);
    }
  }, [pageSize, readDirectory, viewer]);

  useEffect(() => {
    if (search === debouncedSearch) return;
    const timer = setTimeout(() => {
      setLoading(true);
      setDebouncedSearch(search);
      setCurrentPage(1);
    }, 400);
    return () => clearTimeout(timer);
  }, [search, debouncedSearch]);

  useEffect(() => {
    if (!user?.id) return;
    const load = window.setTimeout(() => void fetchCustomers(currentPage, debouncedSearch), 0);
    return () => window.clearTimeout(load);
  }, [user?.id, currentPage, debouncedSearch, fetchCustomers, directoryRevision, expired]);

  useEffect(() => () => clearTimeout(lease.current), []);

  useEffect(() => syncClient.onResync(() => {
    setData([]);
    setLastSync(null);
    setLoading(true);
    void fetchCustomers(currentPage, debouncedSearch);
  }), [currentPage, debouncedSearch, fetchCustomers]);

  const handlePageChange = (page: number) => {
    if (page === currentPage) return;
    setLoading(true);
    setCurrentPage(page);
    window.scrollTo({ top: 0, behavior: "smooth" });
  };

  const handlePageSizeChange = (size: number) => {
    if (size === pageSize) return;
    setLoading(true);
    setPageSize(size);
    setCurrentPage(1);
  };

  const handleSubmit = async (id: number) => {
    if (creating.current) return;
    creating.current = true;
    try {
      const retained = localOrdersEnabled ? await retainedCustomer(id).catch(() => null) : null;
      if (retained && (!navigator.onLine ||
          await hasSavedLocalOrder(user, id, retained.workspace).catch(() => false))) {
        openLocalOrder(id);
        return;
      }
      if (localOrdersEnabled && !navigator.onLine) {
        toastError("Reconnect to refresh access to this customer.");
        return;
      }
      setLoading(true);
      const workspace = loaded?.workspace ?? null;
      if (workspace !== captureCommercialWorkspace()) throw new Error("The workspace changed.");
      const res = await agentApi.getProfile(user!.id);
      if (workspace !== captureCommercialWorkspace()) throw new Error("The workspace changed.");
      const res1 = await orderApi.create({
        customer: id,
        status: "DRAFT",
        agent: res.id,
      }, workspace);
      if (res1.id) localStorage.setItem("orderKey", String(res1.id));
      router.push(`/agent/order/new/${id}`);
    } catch {
      toastError("Could not create order. Refresh the customer list and review your selection before retrying.");
      setLoading(false);
    } finally {
      creating.current = false;
    }
  };

  const visibleData = !viewer || loaded?.viewer !== viewer ||
    (directoryEnabled && directoryWorkspace && loaded?.workspace !== directoryWorkspace) ? [] : data;

  return (
    <div className="py-6 px-6">

      {/* Search Bar */}
      <div className="relative mb-4">
        <div className="absolute inset-y-0 left-4 flex items-center pointer-events-none text-gray-400">
          <Search size={18} />
        </div>
        <input
          type="text"
          placeholder="Search customer..."
          className="w-full bg-white border border-gray-100 rounded-2xl py-3 pl-12 pr-4 text-sm font-medium focus:outline-none focus:ring-2 focus:ring-primary/20 focus:border-primary/30 transition-all shadow-sm"
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
      </div>

      {lastSync && (
        <p className="text-[10px] text-gray-300 font-medium mb-3 px-1">
          Last synced {lastSync.toLocaleTimeString()}
        </p>
      )}

      {loading ? (
        <PageLoading />
      ) : visibleData.length == 0 ? (
        <div className="flex flex-col items-center justify-center py-20 text-gray-300">
          <User size={40} className="mb-4 opacity-20" />
          <h2 className="text-xl font-bold">No Customers Found</h2>
        </div>
      ) : (
        <div className="space-y-3">
          {visibleData.map((customer) => (
            <button
              onClick={() => handleSubmit(customer.id)}
              key={customer.id}
              className="flex w-full items-center gap-4 bg-white border border-gray-100 p-4 hover:border-primary/30 hover:shadow-md transition-all rounded-3xl group text-left active:scale-[0.98]"
            >
              <StockflowAvatar user={customer} />

              <div className="flex-1 min-w-0">
                <h6 className="font-semibold text-gray-900 text-sm ">
                  {customer.name}
                </h6>
                {(customer.address || customer.state) && (
                  <div className="flex items-center gap-1 mt-1">
                    <MapPin size={10} className="text-gray-300" />
                    <p className="text-xs text-gray-400 truncate leading-tight font-medium">
                    {customer.address || customer.state}
                    </p>
                  </div>
                )}
              </div>

              <div className="text-gray-200 group-hover:text-primary/40 transition-colors">
                <ArrowRight size={20} />
              </div>
            </button>
          ))}

          <Pagination
            currentPage={currentPage}
            totalPages={totalPages}
            totalCount={totalCount}
            pageSize={pageSize}
            onPageChange={handlePageChange}
            onPageSizeChange={handlePageSizeChange}
          />
        </div>
      )}
    </div>
  );
};

export default ListCustomer;

"use client";

import axios from "axios";
import { useEffect, useRef, useState } from "react";
import type { AuthUser } from "@/types/auth";
import type { ItemQRResponse } from "@/types/item";
import type { OrderItem } from "@/types/order";
import { getPiecesForGroup } from "@/components/pages/admin/order-item/orderItemUtils";
import { api } from "@/lib/api/axios";
import { sessionExpiry, sessionIdentity } from "@/lib/api/browserSession";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { extractErrorMessage } from "@/lib/orderFlow";
import {
  localDraftWorkspace, readCatalogue, readCompanyLocalDraft, readQueuedLocalDrafts, saveLocalDraft, subscribeLocalDraftChanges,
  type DirectoryCustomer, type DraftDelivery, type LocalDraft, type LocalDraftLine,
} from "./catalogueStore";
import { catalogueOwner, localOrdersEnabled, useCustomerDirectory } from "./useCatalogue";

export function openLocalOrder(customer: number) {
  window.location.hash = `order/${customer}`;
}

export async function hasSavedLocalOrder(
  user: AuthUser | null, customer: number, workspace: string,
) {
  const identity = catalogueOwner(user);
  if (!identity) return false;
  const owner = JSON.stringify([...JSON.parse(identity), user?.brand_id]);
  return Boolean(await readCompanyLocalDraft(owner, workspace, customer));
}

export type LocalOrder = {
  customer: DirectoryCustomer;
  draft: LocalDraft;
  online: boolean;
  qr?: string;
  show: (screen?: string) => void;
  findProduct: (qr: string) => Promise<ItemQRResponse | null>;
  saveLine: (line: LocalDraftLine) => Promise<void>;
  removeLine: (id: number) => Promise<void>;
  saveFields: (fields: Partial<DraftDelivery>) => Promise<void>;
  queueOffline: () => Promise<void>;
  submit: () => Promise<number>;
};

export function draftOrderItems(draft: LocalDraft): OrderItem[] {
  return draft.items.map((line, i) => ({
    id: i + 1,
    item: { id: line.item_id ?? 0, name: line.name, price: line.expected_price, type: line.type, variants: [] },
    item_name: line.name,
    variant: line.variant_id ?? null,
    variant_qr_code: line.qr_code,
    variant_image: line.image,
    variant_display_order: line.variant ?? "",
    size_group: line.size_group,
    quantity: line.quantity,
    item_price: Number(line.expected_price),
    piece_count: getPiecesForGroup(line.size_group) || 1,
    order: 0,
  }));
}

function retainedSessionIsCurrent(session: ReturnType<typeof sessionIdentity>, expiresAt: number) {
  return session === sessionIdentity() && Math.min(expiresAt, sessionExpiry(session)) > Date.now();
}

const policyPath = "/api/orders/offline-submission-policy/";
type SubmissionPolicy = { stock_policy: string; revision: number; automatic_submission: boolean };

function submissionBody(draft: LocalDraft) {
  return {
    operation: draft.operation, customer: draft.customer, ...draft.fields,
    items: draft.items.map(({ qr_code, size_group, quantity, expected_price }) =>
      ({ qr_code, size_group, quantity, expected_price })),
  };
}

export function useQueuedLocalOrders(user: AuthUser | null) {
  const { owner, workspace, retained, revision } = useCustomerDirectory(localOrdersEnabled ? user : null);
  useEffect(() => {
    if (!owner || !workspace) return;
    const scope = workspace;
    const account = owner;
    const session = sessionIdentity();
    const abort = new AbortController();
    let running = false;
    function current() {
      return !abort.signal.aborted && navigator.onLine && document.visibilityState !== "hidden" &&
        captureCommercialWorkspace() === scope && retainedSessionIsCurrent(session, Infinity);
    }
    async function drain() {
      if (!current() || running) return;
      running = true;
      let ready = false;
      try {
        const due = (await readQueuedLocalDrafts(account, scope))
          .filter(draft => draft.automatic!.retryAt <= Date.now()).slice(0, 8);
        for (const draft of due) {
          if (!current()) return;
          const authorization = await retained(draft.customer);
          if (!current()) return;
          if (authorization?.workspace !== scope) continue;
          if (!ready) {
            const { data } = await api.get<SubmissionPolicy>(policyPath,
              { ...commercialRequest(scope), signal: abort.signal });
            if (!current() || data.stock_policy !== "adjust-stock-v1") return;
            ready = true;
          }
          const policy = draft.automatic!;
          try {
            const { data } = await api.post<{ order_id: number }>("/api/orders/submit-local-draft/", {
              ...submissionBody(draft), stock_policy: "adjust-stock-v1",
              ...(policy.policyRevision > 0 ? { stock_policy_revision: policy.policyRevision } : {}),
            }, { ...commercialRequest(scope), signal: abort.signal });
            if (current() && Number.isInteger(data.order_id)) {
              await saveLocalDraft(draft, draft.revision, true);
              continue;
            }
            if (!current()) return;
          } catch (error) {
            if (!current()) return;
            const response = axios.isAxiosError(error) ? error.response : undefined;
            const code = response?.data?.code;
            if (response?.status === 409 && ["order_stock_insufficient", "order_price_changed",
              "order_all_stock_unavailable", "order_policy_changed"].includes(code)) {
              await saveLocalDraft({ ...draft, revision: draft.revision + 1, pending: false, automatic: undefined,
                submissionWorkspace: undefined,
                submissionIssue: extractErrorMessage(response.data, "Review the saved draft.") }, draft.revision);
              continue;
            }
            if (response && [401, 403, 404].includes(response.status)) return;
          }
          const failures = Math.min(policy.failures + 1, 6);
          await saveLocalDraft({ ...draft, revision: draft.revision + 1, automatic: {
            ...policy, failures, retryAt: Date.now() + Math.min(300000, 5000 * 2 ** failures),
          } }, draft.revision);
        }
      } catch {
        // Preserve exact pending operations across reconnect and browser restart.
      } finally {
        running = false;
      }
    }
    const wake = () => void drain();
    const unsubscribe = subscribeLocalDraftChanges(wake);
    const retry = setInterval(wake, 30000);
    window.addEventListener("online", wake);
    document.addEventListener("visibilitychange", wake);
    wake();
    return () => {
      abort.abort();
      unsubscribe();
      clearInterval(retry);
      window.removeEventListener("online", wake);
      document.removeEventListener("visibilitychange", wake);
    };
  }, [owner, workspace, revision, retained]);
}

export function useLocalOrderDraft(user: AuthUser | null, customerId: number, qr: string | undefined,
  show: LocalOrder["show"]) {
  const { owner, workspace, revision, retained } = useCustomerDirectory(localOrdersEnabled && customerId ? user : null);
  const [record, setRecord] = useState<{
    draft: LocalDraft; customer: DirectoryCustomer; workspace: string; catalogueOwner: string;
    session: ReturnType<typeof sessionIdentity>; expiresAt: number;
  }>();
  const [online, setOnline] = useState(true);
  const [loading, setLoading] = useState(true);
  const [refresh, setRefresh] = useState(0);
  const session = sessionIdentity();
  const selected = record && retainedSessionIsCurrent(record.session, record.expiresAt) &&
    record.catalogueOwner === owner &&
    (!workspace || workspace === record.workspace) && record.draft.customer === customerId ? record : undefined;
  const latest = useRef(selected?.draft);
  const policy = useRef<{ workspace: string; owner: string; data: SubmissionPolicy } | undefined>(undefined);
  const queue = useRef(Promise.resolve());

  useEffect(() => {
    const changed = () => setOnline(navigator.onLine);
    changed();
    window.addEventListener("online", changed);
    window.addEventListener("offline", changed);
    return () => {
      window.removeEventListener("online", changed);
      window.removeEventListener("offline", changed);
    };
  }, []);

  useEffect(() => {
    if (!owner || !customerId) return;
    const changed = () => setRefresh((n) => n + 1);
    const unsubscribe = subscribeLocalDraftChanges(changed);
    window.addEventListener("focus", changed);
    return () => {
      unsubscribe();
      window.removeEventListener("focus", changed);
    };
  }, [owner, customerId]);

  useEffect(() => {
    if (!owner || !workspace || !online) return;
    const abort = new AbortController();
    void api.get<SubmissionPolicy>(policyPath, { ...commercialRequest(workspace), signal: abort.signal })
      .then(({ data }) => {
        if (!abort.signal.aborted && data.stock_policy === "adjust-stock-v1" && Number.isInteger(data.revision)) {
          policy.current = { owner, workspace, data };
        }
      }).catch(() => {});
    return () => abort.abort();
  }, [owner, online, workspace]);

  useEffect(() => {
    let active = true;
    let expiry: ReturnType<typeof setTimeout>;
    async function read() {
      if (!active || !owner || !customerId) return;
      const authorized = await retained(customerId);
      if (!authorized) return;
      const draftOwner = JSON.stringify([owner, authorized.workspace]);
      const saved = await readCompanyLocalDraft(owner, authorized.workspace, customerId);
      const live = captureCommercialWorkspace();
      if (!active || !retainedSessionIsCurrent(session, authorized.expiresAt) || (live && live !== authorized.workspace)) return;
      const draft = saved ?? (latest.current?.revision === 0 && latest.current.owner === draftOwner && latest.current.customer === customerId
        ? latest.current : { owner: draftOwner, customer: customerId,
          operation: crypto.randomUUID(), revision: 0, pending: false, items: [] });
      latest.current = draft;
      setRecord({ customer: authorized.customer, workspace: authorized.workspace, catalogueOwner: owner,
        draft, session, expiresAt: authorized.expiresAt });
      expiry = setTimeout(() => { setRecord(undefined); setRefresh((n) => n + 1); }, authorized.expiresAt - Date.now());
      return true;
    }
    const loadingDraft = queue.current.then(read).catch(() => false).then((ok) => {
      if (!active) return;
      if (!ok) setRecord(undefined);
      setLoading(false);
    });
    queue.current = loadingDraft;
    return () => { active = false; clearTimeout(expiry); };
  }, [customerId, owner, refresh, retained, revision, session, workspace]);

  async function requireAccess() {
    const authorized = await retained(customerId);
    if (!selected || authorized?.workspace !== selected.workspace || !retainedSessionIsCurrent(session, authorized.expiresAt)) {
      throw new Error("Reconnect to refresh access to this customer.");
    }
  }

  const defaultDelivery: DraftDelivery = {
    expected_delivery_date: null, preferred_transport: selected?.customer.preferred_transport_id ?? null, notes: null,
  };

  function update(build: (draft: LocalDraft) => Partial<LocalDraft> | null, allowPending = false): Promise<LocalDraft> {
    const write = queue.current.then(async () => {
      await requireAccess();
      const draft = latest.current;
      if (!draft || draft.owner !== selected?.draft.owner || draft.customer !== customerId ||
          draft.operation !== selected.draft.operation) throw new Error("The draft changed. Review the saved version.");
      if (draft.pending && !allowPending) throw new Error("Confirm the previous submission before editing.");
      const fields = build(draft);
      if (!fields) return draft;
      const next = { ...draft, ...fields, revision: draft.revision + 1 };
      if (!await saveLocalDraft(next, draft.revision)) {
        setRefresh((n) => n + 1);
        throw new Error("The draft changed in another tab. Review the saved version.");
      }
      latest.current = next;
      setRecord((current) => current?.draft.owner === next.owner && current.customer.id === next.customer &&
        current.draft.operation === next.operation && current.session === sessionIdentity()
        ? { ...current, draft: next } : current);
      return next;
    });
    queue.current = write.then(() => {}, () => {});
    return write;
  }

  const local: LocalOrder | undefined = selected && {
    ...selected, online: online && workspace === selected.workspace, qr, show,
    async findProduct(code) {
      await requireAccess();
      const identity = catalogueOwner(user);
      if (!identity) return null;
      const saved = (await readCatalogue(identity, { qr: code, search: "", limit: 1 }))?.items[0];
      await requireAccess();
      if (!saved) return null;
      const variants = saved.variants.filter(v => v.qr_code).map(v => ({
        ...v, qr_code: v.qr_code!, image: v.image ?? null,
        sizes: v.sizes.map((size, index) => ({ ...size, id: index })),
      }));
      return { ...saved, variants, matched_variant_id: variants.find(v => v.qr_code.toLowerCase() === code.toLowerCase())?.id };
    },
    async saveLine(line) {
      await update((draft) => {
        const items = [...draft.items];
        const index = items.findIndex((row) => row.qr_code === line.qr_code && row.size_group === line.size_group);
        if (index >= 0) items[index] = line;
        else {
          if (items.length >= 50) throw new Error("An order can contain up to 50 lines.");
          items.push(line);
        }
        return { items };
      });
    },
    async removeLine(id) {
      const line = selected.draft.items[id - 1];
      if (!line) return;
      await update((draft) => ({ items: draft.items.filter((item) =>
        item.qr_code !== line.qr_code || item.size_group !== line.size_group) }));
    },
    async saveFields(fields) {
      await update((draft) => ({ fields: { ...(draft.fields ?? defaultDelivery), ...fields } }));
    },
    async queueOffline() {
      const verified = policy.current;
      const policyData = verified?.owner === selected.catalogueOwner && verified.workspace === selected.workspace
        ? verified.data : undefined;
      if (policyData?.automatic_submission === false) throw new Error("Automatic submission is disabled. Your draft is saved.");
      await update(draft => {
        if (!draft.items.length) throw new Error("Add items before queuing the order.");
        if (draft.owner !== JSON.stringify([selected.catalogueOwner, selected.workspace])) {
          throw new Error("Review this draft in its current workspace before queuing.");
        }
        return { pending: true, submissionWorkspace: selected.workspace, fields: draft.fields ?? defaultDelivery,
          submissionIssue: undefined, automatic: { policyRevision: policyData?.revision ?? 0, retryAt: 0, failures: 0 } };
      });
    },
    async submit() {
      if (!navigator.onLine || captureCommercialWorkspace() !== selected.workspace) {
        throw new Error("Reconnect to place the order.");
      }
      const pending = await update((draft) => {
        if (draft.automatic) throw new Error("This order is queued for automatic submission.");
        if (draft.pending &&
            (draft.submissionWorkspace ?? localDraftWorkspace(draft.owner)) !== selected.workspace) {
          throw new Error("This draft has an unconfirmed submission from an earlier workspace revision.");
        }
        // Every retry keeps the exact version that an outstanding response can confirm.
        return draft.pending ? null : { pending: true, submissionWorkspace: selected.workspace,
          fields: draft.fields ?? defaultDelivery };
      }, true);
      await requireAccess();
      if (!navigator.onLine || captureCommercialWorkspace() !== selected.workspace) {
        throw new Error("Reconnect to confirm the same order submission.");
      }
      let orderId: number;
      try {
        const { data } = await api.post<{ order_id: number }>("/api/orders/submit-local-draft/", {
          ...submissionBody(pending),
        }, commercialRequest(selected.workspace));
        if (!Number.isInteger(data.order_id)) throw new Error("Unconfirmed order.");
        orderId = data.order_id;
      } catch (error) {
        const response = axios.isAxiosError(error) ? error.response : undefined;
        const details = response?.data;
        const canRevise = response?.status === 400 && !details?.workspace &&
            (details?.items !== undefined || details?.customer !== undefined) ||
          response?.status === 409 &&
            (["order_price_changed", "order_stock_insufficient"].includes(details?.code) ||
              details?.current_price != null || Array.isArray(details?.out_of_stock_items));
        if (canRevise) {
          await update((draft) => draft.pending && draft.revision === pending.revision
            ? { pending: false, submissionWorkspace: undefined } : null, true);
          throw new Error([
            extractErrorMessage(details, "Review the draft and retry."),
            details?.line && `Line ${details.line}.`,
            details?.current_price && `Current price ₹${details.current_price}. Open the item and save it at the current price.`,
          ].filter(Boolean).join(" "));
        }
        throw new Error("Submission is unconfirmed. Use Place Order to check the same submission.");
      }
      try {
        await saveLocalDraft(pending, pending.revision, true);
      } finally {
        // Re-read even when a peer already cleared the confirmed version.
        setRefresh((n) => n + 1);
      }
      await requireAccess();
      if (captureCommercialWorkspace() !== selected.workspace) {
        throw new Error("The order was confirmed in the previous workspace.");
      }
      return orderId;
    },
  };
  return { local, loading };
}

"use client";

import axios from "axios";
import { useEffect, useRef, useState } from "react";
import type { AuthUser } from "@/types/auth";
import type { ItemQRResponse } from "@/types/item";
import type { OrderItem } from "@/types/order";
import { getPiecesForGroup } from "@/components/pages/admin/order-item/orderItemUtils";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { extractErrorMessage } from "@/lib/orderFlow";
import {
  localDraftWorkspace, readCatalogue, readCompanyLocalDraft, saveLocalDraft,
  type DirectoryCustomer, type DraftDelivery, type LocalDraft, type LocalDraftLine,
} from "./catalogueStore";
import { catalogueOwner, localOrdersEnabled, useCustomerDirectory } from "./useCatalogue";

export function openLocalOrder(customer: number) {
  window.location.hash = `order/${customer}`;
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
  saveFields: (fields: DraftDelivery) => Promise<void>;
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

export function useLocalOrderDraft(user: AuthUser | null, customerId: number, qr: string | undefined,
  show: LocalOrder["show"]) {
  const { owner, workspace, revision, retained } = useCustomerDirectory(localOrdersEnabled && customerId ? user : null);
  const [record, setRecord] = useState<{
    draft: LocalDraft; customer: DirectoryCustomer; workspace: string; catalogueOwner: string;
  }>();
  const [online, setOnline] = useState(true);
  const [loading, setLoading] = useState(true);
  const [refresh, setRefresh] = useState(0);
  const selected = record && record.catalogueOwner === owner &&
    (!workspace || workspace === record.workspace) && record.draft.customer === customerId ? record : undefined;
  const latest = useRef(selected?.draft);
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
    let active = true;
    let expiry: ReturnType<typeof setTimeout>;
    async function read() {
      if (!owner || !customerId) return;
      const authorized = await retained(customerId);
      if (!authorized) return;
      const draftOwner = JSON.stringify([owner, authorized.workspace]);
      const saved = await readCompanyLocalDraft(owner, authorized.workspace, customerId);
      const live = captureCommercialWorkspace();
      if (!active || (live && live !== authorized.workspace) || authorized.expiresAt <= Date.now()) return;
      const draft = saved ?? (latest.current?.owner === draftOwner && latest.current.customer === customerId
        ? latest.current : { owner: draftOwner, customer: customerId,
          operation: crypto.randomUUID(), revision: 0, pending: false, items: [] });
      latest.current = draft;
      setRecord({ customer: authorized.customer, workspace: authorized.workspace, catalogueOwner: owner, draft });
      expiry = setTimeout(() => { setRecord(undefined); setRefresh((n) => n + 1); }, authorized.expiresAt - Date.now());
      return true;
    }
    void read().catch(() => false).then((ok) => {
      if (!active) return;
      if (!ok) setRecord(undefined);
      setLoading(false);
    });
    return () => { active = false; clearTimeout(expiry); };
  }, [customerId, owner, refresh, retained, revision]);

  async function requireAccess() {
    const authorized = await retained(customerId);
    if (!selected || authorized?.workspace !== selected.workspace) {
      throw new Error("Reconnect to refresh access to this customer.");
    }
  }

  function update(build: (draft: LocalDraft) => Partial<LocalDraft>, allowPending = false): Promise<LocalDraft> {
    const write = queue.current.then(async () => {
      await requireAccess();
      const draft = latest.current;
      if (!draft || draft.owner !== selected?.draft.owner || draft.customer !== customerId) throw new Error("Draft unavailable.");
      if (draft.pending && !allowPending) throw new Error("Confirm the previous submission before editing.");
      const next = { ...draft, ...build(draft), revision: draft.revision + 1 };
      if (!await saveLocalDraft(next, draft.revision)) {
        setRefresh((n) => n + 1);
        throw new Error("The draft changed in another tab. Review the saved version.");
      }
      latest.current = next;
      setRecord((current) => current?.draft.owner === next.owner && current.customer.id === next.customer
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
      await update((draft) => ({ items: draft.items.filter((_, index) => index + 1 !== id) }));
    },
    async saveFields(fields) {
      await update(() => ({ fields }));
    },
    async submit() {
      if (!navigator.onLine || captureCommercialWorkspace() !== selected.workspace) {
        throw new Error("Reconnect to place the order.");
      }
      const pending = await update((draft) => {
        if (draft.pending &&
            (draft.submissionWorkspace ?? localDraftWorkspace(draft.owner)) !== selected.workspace) {
          throw new Error("This draft has an unconfirmed submission from an earlier workspace revision.");
        }
        return { pending: true, submissionWorkspace: selected.workspace };
      }, true);
      try {
        const { data } = await api.post<{ order_id: number }>("/api/orders/submit-local-draft/", {
          operation: pending.operation, customer: pending.customer, ...pending.fields,
          items: pending.items.map(({ qr_code, size_group, quantity, expected_price }) =>
            ({ qr_code, size_group, quantity, expected_price })),
        }, commercialRequest(selected.workspace));
        if (!Number.isInteger(data.order_id)) throw new Error("Unconfirmed order.");
        await saveLocalDraft(pending, pending.revision, true);
        latest.current = undefined;
        return data.order_id;
      } catch (error) {
        const response = axios.isAxiosError(error) ? error.response : undefined;
        const details = response?.data;
        if (response && [400, 403, 409].includes(response.status) &&
            details?.error !== "This submission reference has already been used.") {
          await update(() => ({ pending: false }), true);
          throw new Error([
            extractErrorMessage(details, "Review the draft and retry."),
            details?.line && `Line ${details.line}.`,
            details?.current_price && `Current price ₹${details.current_price}. Open the item and save it at the current price.`,
          ].filter(Boolean).join(" "));
        }
        throw new Error("Submission is unconfirmed. Use Place Order to check the same submission.");
      }
    },
  };
  return { local, loading };
}

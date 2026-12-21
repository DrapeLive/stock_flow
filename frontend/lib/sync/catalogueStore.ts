import type { ItemType, UIItem, setSizeRanges } from "@/types/item";
import type { OrderResponse } from "@/types/order";

export type CatalogueItem = {
  id: number; name: string; type: ItemType; price: string;
  variants: { id: number; image: string | null; qr_code: string | null;
    display_order?: string; sizes: { id: number; size: string; stock: number }[] }[];
};

export type DirectoryCustomer = {
  id: number; name: string; state: string; is_active: boolean;
  agent_id: number | null; agent_name: string | null; group_id: number | null; tally_ledger_id: number | null;
  preferred_transport_id: number | null;
};
export type RetainedOrder = {
  id: number; name: string; status: string; created_at: string; dispatched_at: string | null;
  sort_at?: string;
  customer_id: number; agent_id: number | null; agent_name: string | null;
  total_sets: number; total_pieces: number; unpacked_lines: number; line_count: number;
};
export type DirectoryAgent = { id: number; user_id: number; name: string; username: string };
export type DirectorySupplier = { id: number; name: string; parent_group_id: number; parent_group_path: string };
type ProjectionRow = CatalogueItem | DirectoryCustomer | RetainedOrder | DirectoryAgent | DirectorySupplier;
type StoredItem<T extends ProjectionRow = CatalogueItem> = {
  owner: string; generation: string; id: number; name: string; qrKeys: string[]; item: T;
};
export type CatalogueCheckpoint = { owner: string; kind: "active"; generation: string; scope: string;
  cursor: string; savedAt: number; expiresAt: number; workspace?: string;
  sizeOptions?: Parameters<typeof setSizeRanges>[0] };
export type SnapshotPosition = {
  scope: string; cursor: string; next: string | null; count: number; last: number;
  workspace?: string;
  sizeOptions?: CatalogueCheckpoint["sizeOptions"];
};
type Stage = { owner: string; kind: "stage"; generation: string; writer?: string; position?: SnapshotPosition };

let opening: Promise<IDBDatabase> | undefined;
let accessGeneration = 0;
export const catalogueAccessGeneration = () => accessGeneration;
let detailRevision = 0;
export const orderDetailRevision = () => detailRevision;

export type RetainedDetail = Pick<OrderResponse,
  "id" | "status" | "created_at" | "expected_delivery_date" | "preferred_transport_name" |
  "transport_company_name" | "lr_number" | "items" | "total_sets" | "total_pieces" |
  "dispatch_history" | "dispatch_invoices"> & {
    customer_details: { id: number; name: string };
    agent_details?: { id: number; username: string };
    dispatch_invoice_number?: string;
    history: { action: string; created_at: string }[];
  };
export type OrderDetailRecord = {
  owner: string; id: number; workspace: string; savedAt: number; expiresAt: number; order: RetainedDetail;
};

export type LocalDraftLine = {
  name: string; qr_code: string; size_group: string; quantity: number; expected_price: string;
  item_id?: number; variant_id?: number; image?: string | null; variant?: string; type?: ItemType;
};
export type DraftDelivery = { expected_delivery_date: string | null; preferred_transport: number | null; notes: string | null };
export type LocalDraft = {
  owner: string; customer: number; operation: string; revision: number; pending: boolean;
  submissionWorkspace?: string;
  items: LocalDraftLine[]; fields?: DraftDelivery;
  automatic?: { policyRevision: number; retryAt: number; failures: number };
  submissionIssue?: string;
};

function database(): Promise<IDBDatabase> {
  if (opening) return opening;
  opening = new Promise<IDBDatabase>((resolve, reject) => {
    const request = indexedDB.open("stockflow-catalogue", 4);
    request.onupgradeneeded = (event) => {
      if (event.oldVersion < 1) {
        request.result.createObjectStore("meta", { keyPath: ["owner", "kind"] });
        const rows = request.result.createObjectStore("rows", { keyPath: ["owner", "generation", "id"] });
        rows.createIndex("qr", "qrKeys", { multiEntry: true });
      }
      if (event.oldVersion < 2) {
        request.transaction!.objectStore("rows").createIndex("name", ["owner", "generation", "name", "id"]);
      }
      if (event.oldVersion < 3) {
        request.result.createObjectStore("orderDetails", { keyPath: ["owner", "id"] });
      }
      request.result.createObjectStore("localOrderDrafts", { keyPath: ["owner", "customer"] });
    };
    request.onsuccess = () => {
      request.result.onversionchange = () => { request.result.close(); opening = undefined; };
      resolve(request.result);
    };
    request.onerror = () => reject(request.error);
    request.onblocked = () => reject(new Error("Catalogue database is in use by an older tab."));
  }).catch((error) => { opening = undefined; throw error; });
  return opening;
}

function result<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function withTransaction<T>(stores: string[], mode: IDBTransactionMode,
  execute: (tx: IDBTransaction) => Promise<T> | T): Promise<T> {
  const tx = (await database()).transaction(stores, mode);
  const done = new Promise<void>((resolve, reject) => {
    tx.oncomplete = () => resolve();
    tx.onabort = () => reject(tx.error ?? new Error("Catalogue transaction was interrupted."));
    tx.onerror = () => reject(tx.error ?? new Error("Catalogue storage is unavailable."));
  });
  // Observe aborts while an individual request in this transaction is pending.
  void done.catch(() => {});
  try {
    const value = await execute(tx);
    await done;
    return value;
  } catch (error) {
    try { tx.abort(); } catch { /* The transaction has already finished. */ }
    throw error;
  }
}

function transaction<T>(mode: IDBTransactionMode,
  execute: (meta: IDBObjectStore, rows: IDBObjectStore, details: IDBObjectStore) => Promise<T> | T) {
  return withTransaction(["meta", "rows", "orderDetails"], mode,
    tx => execute(tx.objectStore("meta"), tx.objectStore("rows"), tx.objectStore("orderDetails")));
}

function rowRange(owner: string, generation: string) {
  return IDBKeyRange.bound([owner, generation, 0], [owner, generation, Number.MAX_SAFE_INTEGER]);
}

function qrKey(owner: string, generation: string, qr: string) {
  return JSON.stringify([owner, generation, qr.toLowerCase()]);
}

function active(meta: IDBObjectStore, owner: string): Promise<CatalogueCheckpoint | undefined> {
  return result(meta.get([owner, "active"]));
}

export function catalogueState(owner: string) {
  return transaction("readonly", (meta) => active(meta, owner));
}

export function readLocalDraft(owner: string, customer: number) {
  return withTransaction(["localOrderDrafts"], "readonly",
    tx => result<LocalDraft | undefined>(tx.objectStore("localOrderDrafts").get([owner, customer])));
}

export function readQueuedLocalDrafts(owner: string, workspace: string) {
  const key = JSON.stringify([owner, workspace]);
  const range = IDBKeyRange.bound([key], [key, []]);
  return withTransaction(["localOrderDrafts"], "readonly", async tx => {
    const rows = await result<LocalDraft[]>(tx.objectStore("localOrderDrafts").getAll(range));
    return rows.filter(row => row.pending && row.automatic && row.submissionWorkspace === workspace);
  });
}

export function localDraftWorkspace(key: string): string {
  return (JSON.parse(key) as [string, string])[1];
}

export function readCompanyLocalDraft(owner: string, workspace: string, customer: number) {
  return withTransaction(["localOrderDrafts"], "readonly", async tx => {
    const drafts = tx.objectStore("localOrderDrafts");
    const current = await result<LocalDraft | undefined>(drafts.get([JSON.stringify([owner, workspace]), customer]));
    if (current) return current;
    const match = /^(\d+:dataset:\d+@)(\d+)$/.exec(workspace);
    if (!match) return undefined;

    const prefix = JSON.stringify([owner, match[1]]).slice(0, -2);
    const range = IDBKeyRange.bound([prefix], [prefix + "\uffff"]);
    const earlier = await result<LocalDraft[]>(drafts.getAll(range));
    return earlier
      .filter(draft => draft.customer === customer && /^\d+$/.test(localDraftWorkspace(draft.owner).slice(match[1].length))
        && BigInt(localDraftWorkspace(draft.owner).slice(match[1].length)) < BigInt(match[2]))
      .sort((first, second) => {
        const former = BigInt(localDraftWorkspace(first.owner).slice(match[1].length));
        const latter = BigInt(localDraftWorkspace(second.owner).slice(match[1].length));
        return former < latter ? 1 : former > latter ? -1 : 0;
      })[0];
  });
}

const draftChannelName = "stockflow-local-order-drafts";

export function subscribeLocalDraftChanges(listener: () => void) {
  if (typeof BroadcastChannel === "undefined") return () => {};
  const channel = new BroadcastChannel(draftChannelName);
  channel.onmessage = ({ data }) => { if (data === "changed") listener(); };
  return () => channel.close();
}

export function saveLocalDraft(draft: LocalDraft, previous: number, confirmed = false) {
  return withTransaction(["localOrderDrafts"], "readwrite", async tx => {
    const drafts = tx.objectStore("localOrderDrafts");
    const key = [draft.owner, draft.customer];
    const current = await result<LocalDraft | undefined>(drafts.get(key));
    // Revisions restart for a new order. An old tab or late confirmation must
    // not overwrite or delete that replacement draft for the same customer.
    if ((current?.revision ?? 0) !== previous || (current && current.operation !== draft.operation)) return false;
    await (confirmed ? result(drafts.delete(key)) : result(drafts.put(draft)));
    return true;
  }).then((saved) => {
    if (saved && typeof BroadcastChannel !== "undefined") {
      try {
        const channel = new BroadcastChannel(draftChannelName);
        try { channel.postMessage("changed"); } finally { channel.close(); }
      } catch {
        // The committed draft remains available even if the notification fails.
      }
    }
    return saved;
  });
}

export function readRetainedCustomer(owner: string, workspace: string, customer: number) {
  return transaction("readonly", async (meta, rows) => {
    const checkpoint = await active(meta, owner);
    if (!checkpoint || workspace !== checkpoint.workspace ||
        Date.now() < checkpoint.savedAt || Date.now() >= checkpoint.expiresAt) return null;
    const row = await result<StoredItem<DirectoryCustomer> | undefined>(rows.get([owner, checkpoint.generation, customer]));
    return row ? { customer: row.item, expiresAt: checkpoint.expiresAt } : null;
  });
}

export function wipeCatalogue(owner?: string) {
  if (!owner) { accessGeneration++; detailRevision++; }
  return transaction("readwrite", async (meta, rows, details) => {
    if (!owner) {
      meta.clear();
      rows.clear();
      details.clear();
      return;
    }
    for (const kind of ["active", "stage"]) {
      const checkpoint: CatalogueCheckpoint | Stage | undefined = await result(meta.get([owner, kind]));
      if (checkpoint) rows.delete(rowRange(owner, checkpoint.generation));
      meta.delete([owner, kind]);
    }
  }).finally(() => {
    if (typeof BroadcastChannel === "undefined") return;
    const channel = new BroadcastChannel("stockflow-catalogue");
    channel.postMessage("cleared");
    channel.close();
  });
}

export function readOrderDetail(owner: string, id: number, workspace: string | null) {
  return transaction("readonly", async (_meta, _rows, details) => {
    const saved: OrderDetailRecord | undefined = await result(details.get([owner, id]));
    const now = Date.now();
    return saved && (!workspace || saved.workspace === workspace) &&
      saved.savedAt <= now && saved.expiresAt > now ? saved : null;
  });
}

export function writeOrderDetail(record: OrderDetailRecord, current: () => boolean) {
  if (new TextEncoder().encode(JSON.stringify(record.order)).byteLength > 200 * 1024) return Promise.resolve();
  return transaction("readwrite", async (_meta, _rows, details) => {
    const existing: OrderDetailRecord[] = await result(details.getAll());
    if (!current()) return;
    const recent = existing.filter((old) => old.owner !== record.owner || old.id !== record.id)
      .sort((left, right) => right.savedAt - left.savedAt);
    recent.forEach((old, index) => {
      if (index >= 49) details.delete([old.owner, old.id]);
    });
    details.put(record);
  });
}

export function invalidateOrderDetails(workspace?: string, ids?: ReadonlySet<number>) {
  detailRevision++;
  return transaction("readwrite", async (_meta, _rows, details) => {
    if (!workspace && !ids) {
      details.clear();
      return;
    }
    const existing: OrderDetailRecord[] = await result(details.getAll());
    existing.forEach((old) => {
      if ((!workspace || old.workspace === workspace) && (!ids || ids.has(old.id))) {
        details.delete([old.owner, old.id]);
      }
    });
  });
}

export function claimCatalogueStage(owner: string, current: () => boolean, resume = true) {
  return transaction("readwrite", async (meta, rows) => {
    const previous: Stage | undefined = await result(meta.get([owner, "stage"]));
    if (!current()) throw new Error("Catalogue session changed.");
    const reuse = resume && previous?.position;
    if (previous && !reuse) rows.delete(rowRange(owner, previous.generation));
    const stage: Stage = { owner, kind: "stage", generation: reuse ? previous.generation : crypto.randomUUID(),
      writer: crypto.randomUUID(), position: reuse || undefined };
    meta.put(stage);
    return stage;
  });
}

export async function beginCatalogue(owner: string, current: () => boolean) {
  return (await claimCatalogueStage(owner, current, false)).generation;
}

export function discardCatalogueStage(stage: Stage, current: () => boolean) {
  return transaction("readwrite", async (meta, rows) => {
    const saved: Stage | undefined = await result(meta.get([stage.owner, "stage"]));
    if (!current() || saved?.generation !== stage.generation || saved.writer !== stage.writer) return;
    rows.delete(rowRange(stage.owner, saved.generation));
    meta.delete([stage.owner, "stage"]);
  });
}

export function writeCatalogue(owner: string, generation: string, current: () => boolean,
  items: ProjectionRow[], removed: number[], checkpoint?: CatalogueCheckpoint, previous?: string,
  staging?: { writer: string | undefined; position?: SnapshotPosition }) {
  return transaction("readwrite", async (meta, rows) => {
    const ready = await active(meta, owner);
    const target: CatalogueCheckpoint | Stage | undefined = previous === undefined
      ? await result(meta.get([owner, "stage"])) : ready;
    if (!current() || target?.generation !== generation || (previous !== undefined && ready?.cursor !== previous) ||
        (staging && (target.kind !== "stage" || target.writer !== staging.writer))) {
      throw new Error("Catalogue checkpoint changed in another session or tab.");
    }
    for (const id of removed) rows.delete([owner, generation, id]);
    for (const item of items) {
      rows.put({ owner, generation, id: item.id, name: item.name.toLowerCase(), item,
        qrKeys: "variants" in item ? item.variants.flatMap((variant) => variant.qr_code ? [qrKey(owner, generation, variant.qr_code)] : []) : [],
      } satisfies StoredItem<ProjectionRow>);
    }
    if (staging?.position) meta.put({ ...target, position: staging.position });
    if (checkpoint) {
      meta.put(checkpoint);
      if (previous === undefined) {
        if (ready) rows.delete(rowRange(owner, ready.generation));
        meta.delete([owner, "stage"]);
      }
    }
  });
}

export function readDirectory<T extends ProjectionRow>(owner: string, workspace: string | null, search: string, page: number, size: number) {
  return transaction("readonly", async (meta, rows) => {
    const checkpoint = await active(meta, owner);
    const now = Date.now();
    if (!checkpoint?.workspace || (workspace && checkpoint.workspace !== workspace) ||
        now < checkpoint.savedAt || now >= checkpoint.expiresAt) return null;
    const needle = search.trim().toLowerCase();
    const index = rows.index("name");
    const range = IDBKeyRange.bound([owner, checkpoint.generation, needle, 0],
      [owner, checkpoint.generation, `${needle}\uffff`, Number.MAX_SAFE_INTEGER]);
    const count = await result(index.count(range));
    const request = index.openCursor(range);
    const offset = Math.max(0, page - 1) * size;
    const entries = await new Promise<T[]>((resolve, reject) => {
      let skipped = offset === 0;
      const data: T[] = [];
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor || data.length === size) { resolve(data); return; }
        if (!skipped) { skipped = true; cursor.advance(offset); return; }
        data.push((cursor.value as StoredItem<T>).item);
        cursor.continue();
      };
    });
    return { rows: entries, count, checkpoint };
  });
}

export async function readCustomerDirectory(owner: string, workspace: string | null, search: string, page: number, size: number) {
  const result = await readDirectory<DirectoryCustomer>(owner, workspace, search, page, size);
  return result && { customers: result.rows, count: result.count, checkpoint: result.checkpoint };
}

export type CatalogueQuery = { search: string; qr: string; limit: number };

export function readRetainedOrders(owner: string, workspace: string | null, statuses: readonly string[], limit: number) {
  return transaction("readonly", async (meta, rows) => {
    const checkpoint = await active(meta, owner);
    const now = Date.now();
    if (!checkpoint?.workspace || (workspace && workspace !== checkpoint.workspace) ||
        now < checkpoint.savedAt || now >= checkpoint.expiresAt) return null;
    const cutoff = now - 30 * 86400000;
    const request = rows.openCursor(rowRange(owner, checkpoint.generation), "prev");
    const orders = await new Promise<RetainedOrder[]>((resolve, reject) => {
      const page: RetainedOrder[] = [];
      let scanned = 0;
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor || page.length >= limit || scanned++ >= 1000) { resolve(page); return; }
        const { item } = cursor.value as StoredItem<RetainedOrder>;
        if ((!statuses.length || statuses.includes(item.status)) &&
            (item.status !== "DISPATCHED" || !item.dispatched_at || Date.parse(item.dispatched_at) > cutoff)) {
          page.push(item);
        }
        cursor.continue();
      };
    });
    return { orders, checkpoint };
  });
}

export function readCatalogue(owner: string, { search, qr, limit }: CatalogueQuery) {
  return transaction("readonly", async (meta, rows) => {
    const checkpoint = await active(meta, owner);
    const now = Date.now();
    if (!checkpoint || now < checkpoint.savedAt || now >= checkpoint.expiresAt) return null;
    const request = qr ? rows.index("qr").openCursor(qrKey(owner, checkpoint.generation, qr))
      : rows.openCursor(rowRange(owner, checkpoint.generation), "prev");
    const needle = search.trim().toLowerCase();
    const items = await new Promise<UIItem[]>((resolve, reject) => {
      const page: UIItem[] = [];
      request.onerror = () => reject(request.error);
      request.onsuccess = () => {
        const cursor = request.result;
        if (!cursor || page.length > limit) { resolve(page); return; }
        const row: StoredItem = cursor.value;
        if (row.name.includes(needle)) {
          const item = row.item;
          page.push({ id: item.id, name: item.name, type: item.type, price: item.price,
            variants: item.variants.map((variant) => ({
              id: variant.id, image: variant.image, qr_code: variant.qr_code, display_order: variant.display_order,
              sizes: variant.sizes.map((size) => ({ size_range: size.size, stock: size.stock })),
            })),
          });
        }
        cursor.continue();
      };
    });
    return { items: items.slice(0, limit), hasMore: items.length > limit, checkpoint };
  });
}

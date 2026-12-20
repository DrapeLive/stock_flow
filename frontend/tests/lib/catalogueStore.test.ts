import "fake-indexeddb/auto";
import { IDBFactory } from "fake-indexeddb";
import { beforeEach, expect, it, vi } from "vitest";
import { beginCatalogue, claimCatalogueStage, discardCatalogueStage, catalogueState, readCatalogue, readCompanyLocalDraft, readCustomerDirectory, readLocalDraft, readRetainedCustomer, readRetainedOrders, saveLocalDraft, wipeCatalogue, writeCatalogue,
  invalidateOrderDetails, orderDetailRevision, readOrderDetail, writeOrderDetail, type OrderDetailRecord,
  type CatalogueCheckpoint, type CatalogueItem, type DirectoryCustomer, type RetainedOrder } from "@/lib/sync/catalogueStore";

const owner = "fixture-admin";
const current = () => true;
const query = { search: "", qr: "", limit: 1 };

function item(id: number, name: string): CatalogueItem {
  return { id, name, type: "kids", price: "3.00", variants: [{ id, image: null, qr_code: `QR-${id}`,
    sizes: [{ id, size: "20-24", stock: 8 }] }] };
}

function checkpoint(generation: string, cursor: string): CatalogueCheckpoint {
  return { owner, kind: "active", generation, scope: "fixture", cursor, savedAt: Date.now(), expiresAt: Date.now() + 120000 };
}

beforeEach(async () => { await wipeCatalogue(); });

it("preserves unsent scoped drafts across rebaseline and rejects stale tab writes", async () => {
  const owner = "brand-7:user-6:dataset-21@3";
  const draft = { owner, customer: 700, operation: "operation", revision: 1, pending: false, items: [] };
  expect(await saveLocalDraft(draft, 0)).toBe(true);
  await wipeCatalogue();
  expect(await readLocalDraft(owner, 700)).toEqual(draft);
  expect(await readLocalDraft("brand-7:user-6:dataset-22@4", 700)).toBeUndefined();
  expect(await saveLocalDraft({ ...draft, pending: true }, 0)).toBe(false);
  expect(await saveLocalDraft(draft, 1, true)).toBe(true);
  expect(await readLocalDraft(owner, 700)).toBeUndefined();
});

it("restores the original draft only for the same owner and financial company", async () => {
  const owner = JSON.stringify(["https://fixture.invalid", 7, 6, "ADMIN"]);
  const original = "7:dataset:21@9";
  const returned = "7:dataset:21@11";
  const draft = { owner: JSON.stringify([owner, original]), customer: 710,
    operation: "existing-draft-operation", revision: 1, pending: false, items: [] };
  expect(await saveLocalDraft(draft, 0)).toBe(true);
  expect(await readCompanyLocalDraft(owner, returned, 710)).toEqual(draft);
  expect(await readCompanyLocalDraft(owner, "7:dataset:211@11", 710)).toBeUndefined();
  expect(await readCompanyLocalDraft(owner, "7:dataset:21@3", 710)).toBeUndefined();
  expect(await readCompanyLocalDraft(owner + "different-user", returned, 710)).toBeUndefined();
  expect(await readCompanyLocalDraft(owner, returned, 711)).toBeUndefined();

  const pending = { ...draft, revision: 2, pending: true, submissionWorkspace: returned };
  expect(await saveLocalDraft(pending, 1)).toBe(true);
  expect(await readCompanyLocalDraft(owner, returned, 710)).toEqual(pending);
  expect(await readCompanyLocalDraft(owner, "7:dataset:21@13", 710)).toEqual(pending);
});

it("does not let an old tab overwrite a new draft with the same customer and revision", async () => {
  const owner = "draft-replacement-editor";
  const previous = { owner, customer: 701, operation: "submitted-operation", revision: 1, pending: false, items: [] };
  expect(await saveLocalDraft(previous, 0)).toBe(true);
  const submission = { ...previous, revision: 2, pending: true };
  expect(await saveLocalDraft(submission, 1)).toBe(true);
  expect(await saveLocalDraft(submission, 2, true)).toBe(true);

  const replacement = { ...previous, operation: "new-operation" };
  expect(await saveLocalDraft(replacement, 0)).toBe(true);
  expect(await saveLocalDraft({ ...previous, revision: 2, pending: true }, 1)).toBe(false);
  expect(await readLocalDraft(owner, 701)).toEqual(replacement);
});

it("does not delete a new draft when an earlier submission is confirmed late", async () => {
  const owner = "draft-replacement-confirmation";
  const previous = { owner, customer: 702, operation: "submitted-operation", revision: 1, pending: false, items: [] };
  expect(await saveLocalDraft(previous, 0)).toBe(true);
  const submission = { ...previous, revision: 2, pending: true };
  expect(await saveLocalDraft(submission, 1)).toBe(true);
  expect(await saveLocalDraft(submission, 2, true)).toBe(true);

  const replacement = { ...previous, operation: "new-operation" };
  expect(await saveLocalDraft(replacement, 0)).toBe(true);
  const edited = { ...replacement, revision: 2 };
  expect(await saveLocalDraft(edited, 1)).toBe(true);
  expect(await saveLocalDraft(submission, 2, true)).toBe(false);
  expect(await readLocalDraft(owner, 702)).toEqual(edited);
  expect(await saveLocalDraft({ ...edited, revision: 3 }, 2)).toBe(true);
});

it("publishes staged rows and the cursor together, and reads the indexed QR", async () => {
  const stage = await beginCatalogue(owner, current);
  await writeCatalogue(owner, stage, current, [item(1, "Unpublished")], []);
  expect(await readCatalogue(owner, query)).toBeNull();

  await writeCatalogue(owner, stage, current, [item(2, "Available")], [1], checkpoint(stage, "4"));
  expect((await readCatalogue(owner, { ...query, qr: "qr-2" }))?.items[0]?.name).toBe("Available");
  expect(await readCatalogue("fixture-agent", query)).toBeNull();

  const abandoned = await beginCatalogue(owner, current);
  await writeCatalogue(owner, abandoned, current, [item(3, "Abandoned")], []);
  const reopened = await beginCatalogue(owner, current);
  await expect(writeCatalogue(owner, abandoned, current, [item(4, "Late page")], [], checkpoint(abandoned, "5")))
    .rejects.toThrow("checkpoint changed");
  expect((await readCatalogue(owner, query))?.items[0]?.id).toBe(2);
  await writeCatalogue(owner, reopened, current, [], [], checkpoint(reopened, "5"));
  expect((await readCatalogue(owner, query))?.items).toEqual([]);
});

it("keeps the staged page private and rejects writes from a replaced tab", async () => {
  const initial = await claimCatalogueStage(owner, current);
  const position = { scope: "fixture", cursor: "5", next: "page-2", count: 1, last: 1 };
  await writeCatalogue(owner, initial.generation, current, [item(1, "First page")], [],
    undefined, undefined, { writer: initial.writer, position });
  expect(await readCatalogue(owner, query)).toBeNull();

  const resumed = await claimCatalogueStage(owner, current);
  expect(resumed).toMatchObject({ generation: initial.generation, position });
  await discardCatalogueStage(initial, current);
  await expect(writeCatalogue(owner, initial.generation, current, [item(3, "Late page")], [],
    checkpoint(initial.generation, "6"), undefined, { writer: initial.writer })).rejects.toThrow("checkpoint changed");
  await writeCatalogue(owner, resumed.generation, current, [item(2, "Second page")], [],
    checkpoint(resumed.generation, "6"), undefined, { writer: resumed.writer });
  expect((await readCatalogue(owner, { ...query, limit: 5 }))?.items.map(({ id }) => id).sort()).toEqual([1, 2]);
});

it("handles deletions, duplicate or late batches, expiration and storage loss", async () => {
  const stage = await beginCatalogue(owner, current);
  await writeCatalogue(owner, stage, current, [item(1, "First"), item(2, "Second")], [], checkpoint(stage, "10"));
  expect((await readCatalogue(owner, query))?.hasMore).toBe(true);
  await writeCatalogue(owner, stage, current, [item(2, "Changed")], [1], checkpoint(stage, "11"), "10");
  await expect(writeCatalogue(owner, stage, current, [item(1, "Late")], [], checkpoint(stage, "10"), "10"))
    .rejects.toThrow("checkpoint changed");
  expect((await catalogueState(owner))?.cursor).toBe("11");
  expect((await readCatalogue(owner, query))?.items[0]?.name).toBe("Changed");
  expect((await readCatalogue(owner, { ...query, qr: "qr-1" }))?.items).toEqual([]);

  await writeCatalogue(owner, stage, current, [], [], { ...checkpoint(stage, "11"), expiresAt: 0 }, "11");
  expect(await readCatalogue(owner, query)).toBeNull();
  await wipeCatalogue(owner);
  expect(await catalogueState(owner)).toBeUndefined();
});

it("uses the directory index within the authorized owner and workspace", async () => {
  const generation = await beginCatalogue(owner, current);
  const workspace = "6:dataset:21@2";
  const saved = { ...checkpoint(generation, "5"), workspace };
  const customer = (id: number, name: string): DirectoryCustomer => ({
    id, name, state: "Maharashtra", is_active: true, agent_id: 70, agent_name: "Fixture agent",
    group_id: null, tally_ledger_id: null, preferred_transport_id: null,
  });
  await writeCatalogue(owner, generation, current, [customer(2, "Amber Two"), customer(3, "Amber One")], []);
  expect(await readCustomerDirectory(owner, workspace, "amber", 1, 1)).toBeNull();
  await writeCatalogue(owner, generation, current, [], [], saved);
  const first = await readCustomerDirectory(owner, workspace, "amber", 1, 1);
  expect(first?.count).toBe(2);
  expect(first?.customers[0]?.id).toBe(3);
  expect((await readCustomerDirectory(owner, workspace, "amber", 2, 1))?.customers[0]?.id).toBe(2);
  expect(await readCustomerDirectory(owner, "6:dataset:21@3", "amber", 1, 1)).toBeNull();
  expect(await readCustomerDirectory("other agent", workspace, "amber", 1, 1)).toBeNull();
  expect(await readRetainedCustomer(owner, workspace, 3)).toMatchObject({
    customer: { id: 3, name: "Amber One" },
    expiresAt: saved.expiresAt,
  });
  expect(await readRetainedCustomer(owner, "6:dataset:21@3", 3)).toBeNull();
  await writeCatalogue(owner, generation, current, [], [3], { ...saved, cursor: "6" }, "5");
  expect(await readRetainedCustomer(owner, workspace, 3)).toBeNull();
  expect((await readCustomerDirectory(owner, workspace, "amber", 1, 2))?.customers.map((row) => row.id)).toEqual([2]);
});

it("upgrades the version-one store without discarding existing catalogue or QR rows", async () => {
  const fixture = new IDBFactory();
  vi.stubGlobal("indexedDB", fixture);
  try {
    await new Promise<void>((resolve, reject) => {
      const old = fixture.open("stockflow-catalogue", 1);
      old.onupgradeneeded = () => {
        const meta = old.result.createObjectStore("meta", { keyPath: ["owner", "kind"] });
        const rows = old.result.createObjectStore("rows", { keyPath: ["owner", "generation", "id"] });
        rows.createIndex("qr", "qrKeys", { multiEntry: true });
        meta.put(checkpoint("v1", "15"));
        rows.put({ owner, generation: "v1", id: 4, name: "saved", item: item(4, "Saved"),
          qrKeys: [JSON.stringify([owner, "v1", "qr-4"])] });
      };
      old.onsuccess = () => { old.result.close(); resolve(); };
      old.onerror = () => reject(old.error);
    });
    vi.resetModules();
    const upgraded = await import("@/lib/sync/catalogueStore");
    const result = await upgraded.readCatalogue(owner, { ...query, qr: "qr-4" });
    expect(result?.checkpoint.cursor).toBe("15");
    expect(result?.items[0]?.name).toBe("Saved");
  } finally {
    vi.unstubAllGlobals();
  }
});

it("keeps only compatible recent order summaries and atomically removes a retired order", async () => {
  const generation = await beginCatalogue(owner, current);
  const workspace = "6:dataset:21@2";
  const saved = { ...checkpoint(generation, "5"), workspace };
  const active: RetainedOrder = { id: 8, name: "Buyer", agent_id: 4, agent_name: "Agent", customer_id: 9,
    status: "PACKED", created_at: new Date().toISOString(), dispatched_at: null,
    total_sets: 2, total_pieces: 8, unpacked_lines: 0, line_count: 1 };
  const archive = { ...active, id: 9, status: "DISPATCHED", dispatched_at: new Date(Date.now() - 31 * 86400000).toISOString() };
  await writeCatalogue(owner, generation, current, [active, archive], [], saved);
  expect((await readRetainedOrders(owner, workspace, [], 50))?.orders).toEqual([active]);
  expect(await readRetainedOrders(owner, "6:dataset:21@3", [], 50)).toBeNull();
  await writeCatalogue(owner, generation, current, [], [8], { ...saved, cursor: "6" }, "5");
  expect(await readRetainedOrders(owner, workspace, ["PACKED"], 50)).toMatchObject({ orders: [], checkpoint: { cursor: "6" } });
});

it("retains exact order details, rejects other scopes, and prevents replay after invalidation", async () => {
  const savedAt = Date.now();
  const record: OrderDetailRecord = {
    owner, id: 19, workspace: "6:dataset:21@2", savedAt, expiresAt: savedAt + 30000,
    order: { id: 19, created_at: "2026-12-14", total_sets: 2, total_pieces: 6, expected_delivery_date: null,
      lr_number: "", customer_details: { id: 10, name: "Buyer" }, history: [], items: [] },
  };
  await writeOrderDetail(record, current);
  expect((await readOrderDetail(owner, 19, record.workspace))?.order).toEqual(record.order);
  expect(await readOrderDetail(owner, 19, "6:dataset:21@3")).toBeNull();
  expect(await readOrderDetail("other", 19, record.workspace)).toBeNull();
  const revision = orderDetailRevision();
  await invalidateOrderDetails(record.workspace, new Set([19]));
  await writeOrderDetail(record, () => orderDetailRevision() === revision);
  expect(await readOrderDetail(owner, 19, null)).toBeNull();
  await writeOrderDetail({ ...record, expiresAt: savedAt }, current);
  expect(await readOrderDetail(owner, 19, null)).toBeNull();
});

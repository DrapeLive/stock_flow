import "fake-indexeddb/auto";
import { act, cleanup, renderHook, waitFor } from "@testing-library/react";
import { AxiosError } from "axios";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { readLocalDraft, type DirectoryCustomer } from "@/lib/sync/catalogueStore";
import { useLocalOrderDraft, useQueuedLocalOrders } from "@/lib/sync/localOrderDraft";

const fixture = vi.hoisted(() => ({
  owner: "fixture-draft-owner", workspace: "7:dataset:21@1", live: true, session: "session", validUntil: 0,
  get: vi.fn(), post: vi.fn(), retained: vi.fn(),
}));
vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get, post: fixture.post } }));
vi.mock("@/lib/api/browserSession", () => ({
  sessionIdentity: () => fixture.session, sessionExpiry: () => fixture.validUntil,
}));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.live ? fixture.workspace : null,
  commercialRequest: (workspace: string) => ({ headers: { "X-StockFlow-Workspace": workspace } }),
}));
vi.mock("@/lib/sync/useCatalogue", () => ({
  localOrdersEnabled: true,
  useCustomerDirectory: () => ({ owner: fixture.owner, workspace: fixture.live ? fixture.workspace : null, retained: fixture.retained }),
}));

class TestBroadcastChannel {
  static readonly listeners = new Set<TestBroadcastChannel>();
  onmessage?: (event: { data: string }) => void;

  constructor(readonly name: string) { TestBroadcastChannel.listeners.add(this); }

  postMessage(data: string) {
    for (const channel of TestBroadcastChannel.listeners) {
      if (channel !== this && channel.name === this.name) {
        queueMicrotask(() => {
          if (TestBroadcastChannel.listeners.has(channel)) channel.onmessage?.({ data });
        });
      }
    }
  }

  close() { TestBroadcastChannel.listeners.delete(this); }
}

const customer = (id: number): DirectoryCustomer => ({ id, name: "Fixture customer", state: "Kerala",
  is_active: true, agent_id: 17, agent_name: "Fixture agent", group_id: null, tally_ledger_id: null,
  preferred_transport_id: 9 });
const line = { name: "Fixture item", qr_code: "fixture", size_group: "20-24", quantity: 2, expected_price: "30.00" };
const show = () => {};
const setup = (customerId: number) => renderHook(() => useLocalOrderDraft(null, customerId, undefined, show));
const draftOwner = () => JSON.stringify([fixture.owner, fixture.workspace]);

beforeEach(() => {
  fixture.workspace = "7:dataset:21@1";
  fixture.live = true;
  fixture.session = "session";
  fixture.validUntil = Date.now() + 30_000;
  fixture.post.mockReset();
  fixture.get.mockReset().mockResolvedValue({
    data: { stock_policy: "adjust-stock-v1", revision: 5, automatic_submission: true },
  });
  fixture.retained.mockImplementation(async (id) => ({
    workspace: fixture.workspace, customer: customer(id), expiresAt: fixture.validUntil,
  }));
  vi.stubGlobal("BroadcastChannel", TestBroadcastChannel);
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); vi.restoreAllMocks(); });

it("reopens a queued order and submits the same operation only in the original workspace", async () => {
  const customerId = 821;
  let online = true;
  vi.spyOn(navigator, "onLine", "get").mockImplementation(() => online);
  const original = fixture.workspace;
  const editor = setup(customerId);
  await waitFor(() => expect(editor.result.current.local).toBeDefined());
  await act(async () => { await editor.result.current.local!.saveLine(line); });
  online = false;
  act(() => window.dispatchEvent(new Event("offline")));
  await act(async () => { await editor.result.current.local!.queueOffline(); });
  const savedOwner = draftOwner();
  const queued = await readLocalDraft(savedOwner, customerId);
  expect(queued?.automatic?.policyRevision).toBe(5);
  editor.unmount();
  online = true;
  fixture.workspace = "7:dataset:22@2";
  const worker = renderHook(() => useQueuedLocalOrders(null));
  await act(async () => { window.dispatchEvent(new Event("online")); });
  expect(fixture.post).not.toHaveBeenCalled();
  expect(await readLocalDraft(savedOwner, customerId)).toEqual(queued);
  fixture.workspace = original;
  fixture.post.mockResolvedValue({ data: { order_id: 505 } });
  worker.rerender();
  await waitFor(async () => expect(await readLocalDraft(savedOwner, customerId)).toBeUndefined());
  expect(fixture.post).toHaveBeenCalledTimes(1);
  expect(fixture.post.mock.calls[0][1]).toMatchObject({
    customer: customerId, operation: queued?.operation, stock_policy: "adjust-stock-v1",
    stock_policy_revision: 5, items: [{ qr_code: line.qr_code, quantity: line.quantity }],
  });
});

it("refreshes a peer draft and clears it even if that peer retries before the first confirmation", async () => {
  const customerId = 801;
  const first = setup(customerId);
  const peer = setup(customerId);
  await waitFor(() => expect([first.result.current.local, peer.result.current.local]).not.toContain(undefined));
  await act(async () => { await first.result.current.local!.saveLine(line); });
  await waitFor(() => expect(peer.result.current.local?.draft.items).toEqual([line]));
  await act(async () => { await peer.result.current.local!.saveFields({ notes: "Keep this note" }); });
  await waitFor(() => expect(first.result.current.local?.draft.fields?.notes).toBe("Keep this note"));

  const transfers: ((value: { data: { order_id: number } }) => void)[] = [];
  fixture.post.mockImplementation(() => new Promise((resolve) => { transfers.push(resolve); }));
  let firstSubmit!: Promise<number>;
  act(() => { firstSubmit = first.result.current.local!.submit(); });
  await waitFor(() => expect(peer.result.current.local?.draft.pending).toBe(true));
  const pending = await readLocalDraft(draftOwner(), customerId);
  let retry!: Promise<number>;
  act(() => { retry = peer.result.current.local!.submit(); });
  await waitFor(() => expect(transfers).toHaveLength(2));
  expect(fixture.post.mock.calls[1]).toEqual(fixture.post.mock.calls[0]);
  expect(fixture.post.mock.calls[0][1]).toMatchObject({ notes: "Keep this note", preferred_transport: 9 });
  expect(await readLocalDraft(draftOwner(), customerId)).toEqual(pending);

  await act(async () => {
    transfers[0]({ data: { order_id: 500 } });
    await expect(firstSubmit).resolves.toBe(500);
  });
  await waitFor(() => expect(peer.result.current.local?.draft.revision).toBe(0));
  expect(await readLocalDraft(draftOwner(), customerId)).toBeUndefined();

  await act(async () => { await peer.result.current.local!.saveLine({ ...line, quantity: 4 }); });
  const replacement = await readLocalDraft(draftOwner(), customerId);
  expect(replacement?.operation).not.toBe(pending?.operation);
  await act(async () => {
    transfers[1]({ data: { order_id: 500 } });
    await expect(retry).resolves.toBe(500);
  });
  expect(await readLocalDraft(draftOwner(), customerId)).toEqual(replacement);
});

it("keeps the exact draft after lost responses, access denial and stale workspace rejection", async () => {
  const customerId = 802;
  const draft = setup(customerId);
  await waitFor(() => expect(draft.result.current.local).toBeDefined());
  await act(async () => { await draft.result.current.local!.saveLine(line); });
  fixture.post.mockRejectedValueOnce(new Error("Lost response"));
  await act(async () => { await expect(draft.result.current.local!.submit()).rejects.toThrow("unconfirmed"); });
  const denied = new AxiosError("The customer is no longer accessible");
  denied.response = { status: 403, data: { detail: "Permission denied." } } as AxiosError["response"];
  fixture.post.mockRejectedValueOnce(denied);
  await act(async () => { await expect(draft.result.current.local!.submit()).rejects.toThrow("unconfirmed"); });
  const pending = await readLocalDraft(draftOwner(), customerId);
  expect(pending?.pending).toBe(true);

  const rejected = new AxiosError("Wrong workspace");
  rejected.response = { status: 400, data: { workspace: "Refresh the order workspace before submitting." } } as AxiosError["response"];
  fixture.post.mockRejectedValueOnce(rejected);
  await act(async () => { await expect(draft.result.current.local!.submit()).rejects.toThrow("unconfirmed"); });
  await act(async () => {
    await expect(draft.result.current.local!.saveLine({ ...line, quantity: 3 })).rejects.toThrow("Confirm the previous submission");
  });
  expect(fixture.post.mock.calls[1]).toEqual(fixture.post.mock.calls[0]);
  expect(fixture.post.mock.calls[2]).toEqual(fixture.post.mock.calls[0]);
  expect(await readLocalDraft(draftOwner(), customerId)).toEqual(pending);

  const stockChanged = new AxiosError("Stock changed");
  stockChanged.response = { status: 409, data: { code: "order_stock_insufficient", error: "There is insufficient stock.", line: 1 } } as AxiosError["response"];
  fixture.post.mockRejectedValueOnce(stockChanged);
  await act(async () => { await expect(draft.result.current.local!.submit()).rejects.toThrow("There is insufficient stock."); });
  expect((await readLocalDraft(draftOwner(), customerId))?.pending).toBe(false);
});

it("keeps a delayed confirmation scoped to its original company", async () => {
  const customerId = 803;
  const draft = setup(customerId);
  await waitFor(() => expect(draft.result.current.local).toBeDefined());
  await act(async () => { await draft.result.current.local!.saveLine(line); });
  const originalOwner = draftOwner();
  let confirm!: (value: { data: { order_id: number } }) => void;
  fixture.post.mockImplementation(() => new Promise((resolve) => { confirm = resolve; }));
  let pending!: Promise<number>;
  act(() => { pending = draft.result.current.local!.submit(); });
  await waitFor(() => expect(confirm).toBeTypeOf("function"));

  fixture.workspace = "7:dataset:22@2";
  draft.rerender();
  await waitFor(() => expect(draft.result.current.local?.draft.owner).toBe(draftOwner()));
  await act(async () => { await draft.result.current.local!.saveLine({ ...line, quantity: 5 }); });
  const otherCompany = await readLocalDraft(draftOwner(), customerId);
  await act(async () => {
    confirm({ data: { order_id: 500 } });
    await expect(pending).rejects.toThrow();
  });
  expect(await readLocalDraft(originalOwner, customerId)).toBeUndefined();
  expect(await readLocalDraft(draftOwner(), customerId)).toEqual(otherCompany);
});

it("reopens an offline draft before a live workspace is available and hides it after authorization expires", async () => {
  const customerId = 804;
  const draft = setup(customerId);
  await waitFor(() => expect(draft.result.current.local).toBeDefined());
  await act(async () => {
    await draft.result.current.local!.saveLine(line);
    await draft.result.current.local!.saveFields({ notes: "Retained delivery", expected_delivery_date: "2026-12-19" });
  });
  const saved = await readLocalDraft(draftOwner(), customerId);
  draft.unmount();

  fixture.live = false;
  vi.spyOn(navigator, "onLine", "get").mockReturnValue(false);
  const reopened = setup(customerId);
  await waitFor(() => expect(reopened.result.current.local).toMatchObject({ draft: saved, online: false }));
  const staleAction = reopened.result.current.local!;
  await expect(staleAction.submit()).rejects.toThrow("Reconnect to place the order");
  expect(fixture.post).not.toHaveBeenCalled();

  fixture.validUntil = Date.now() - 1;
  reopened.rerender();
  expect(reopened.result.current.local).toBeUndefined();
  await expect(staleAction.saveFields({ notes: "Not authorized" })).rejects.toThrow("Reconnect to refresh access");
  expect(await readLocalDraft(draftOwner(), customerId)).toEqual(saved);
});

it("removes the intended draft item after a peer removes an earlier row", async () => {
  const customerId = 805;
  const first = setup(customerId);
  const peer = setup(customerId);
  await waitFor(() => expect([first.result.current.local, peer.result.current.local]).not.toContain(undefined));
  const middle = { ...line, qr_code: "middle" };
  const last = { ...line, qr_code: "last" };
  await act(async () => {
    const local = first.result.current.local!;
    await local.saveLine(line);
    await local.saveLine(middle);
    await local.saveLine(last);
  });
  await waitFor(() => expect(peer.result.current.local?.draft.items).toEqual([line, middle, last]));
  const priorView = peer.result.current.local!;
  await act(async () => { await first.result.current.local!.removeLine(1); });
  await waitFor(() => expect(peer.result.current.local?.draft.items).toEqual([middle, last]));
  await act(async () => { await priorView.removeLine(2); });
  expect((await readLocalDraft(draftOwner(), customerId))?.items).toEqual([last]);
});

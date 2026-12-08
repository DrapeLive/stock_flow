import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/lib/api/axios", () => ({
  api: { post: vi.fn(), get: vi.fn(), defaults: { headers: { common: {} } } },
}));

import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest, draftRequest, rememberDraftWorkspace } from "@/lib/api/commercialWorkspace";
import { SyncClient, SyncEvent } from "@/lib/sync/syncClient";

class FakeSocket {
  static instances: FakeSocket[] = [];
  url: string;
  onopen: (() => void) | null = null;
  onmessage: ((event: MessageEvent) => void) | null = null;
  onclose: (() => void) | null = null;
  onerror: (() => void) | null = null;
  sent: string[] = [];

  constructor(url: string) {
    this.url = url;
    FakeSocket.instances.push(this);
  }

  send(data: string): void {
    this.sent.push(data);
  }

  close(): void {
    this.onclose?.();
  }

  open(): void {
    this.onopen?.();
  }

  emit(type: string, extra: object = {}): void {
    this.onmessage?.({
      data: JSON.stringify({ type, ...extra }),
    } as MessageEvent);
  }
}

const post = vi.mocked(api.post);
const get = vi.mocked(api.get);

function event(sequence: number): SyncEvent {
  return {
    schema: 1,
    event_id: `e${sequence}`,
    company_id: 1,
    sequence,
    cursor: sequence,
    entity: "customer",
    entity_id: String(sequence),
    action: "created",
    version: sequence,
    scope: "company",
    occurred_at: "2026-01-01T00:00:00Z",
  };
}

function emptyChanges(cursor: number) {
  return {
    data: {
      changes: [],
      next_cursor: cursor,
      has_more: false,
      resync_required: false,
    },
  };
}

async function connect(client: SyncClient): Promise<FakeSocket> {
  client.start();
  await vi.waitFor(() => expect(FakeSocket.instances).toHaveLength(1));
  const socket = FakeSocket.instances[0];
  socket.open();
  return socket;
}

beforeEach(() => {
  FakeSocket.instances = [];
  vi.stubGlobal("WebSocket", FakeSocket);
  post.mockReset();
  get.mockReset();
  post.mockResolvedValue({ data: { ticket: "ticket-1", cursor: 0 } } as never);
  get.mockResolvedValue(emptyChanges(0) as never);
});

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("SyncClient", () => {
  it("opens a ticket-authenticated websocket", async () => {
    post.mockResolvedValue({ data: { ticket: "abc", cursor: 5 } } as never);
    const client = new SyncClient();
    const socket = await connect(client);

    expect(post).toHaveBeenCalledWith("/api/sync/ws-ticket/");
    expect(socket.url).toContain("/ws/v1/sync/?ticket=abc");
    client.stop();
  });

  it("dispatches each event exactly once", async () => {
    const client = new SyncClient();
    const seen: SyncEvent[] = [];
    client.subscribe((item) => seen.push(item));
    const socket = await connect(client);

    socket.emit("sync.ready", { cursor: 0 });
    socket.emit("sync.event", event(1));
    socket.emit("sync.event", event(1));

    expect(seen).toHaveLength(1);
    client.stop();
  });

  it("answers server heartbeats", async () => {
    const client = new SyncClient();
    const socket = await connect(client);

    socket.emit("ping", { ts: 1 });

    expect(socket.sent).toContain(JSON.stringify({ type: "pong" }));
    client.stop();
  });

  it("resets the replay cursor when the authorized workspace changes", async () => {
    post.mockResolvedValue({ data: { ticket: "abc", cursor: 8, company_id: 2, workspace: "legacy" } } as never);
    const client = new SyncClient();
    const resync = vi.fn();
    client.onResync(resync);
    const socket = await connect(client);
    socket.emit("sync.ready", { cursor: 10, company_id: 2, workspace: "dataset:7" });
    expect(resync).toHaveBeenCalledTimes(1);
    await vi.waitFor(() => expect(get).toHaveBeenCalledWith("/api/sync/changes/", {
      params: { cursor: 10, limit: 200, workspace: "dataset:7" },
    }));
    client.stop();
  });

  it("keeps unsent form and draft provenance when the same dataset advances", async () => {
    post.mockResolvedValue({ data: { ticket: "abc", cursor: 8, company_id: 2, workspace: "dataset:7@1" } } as never);
    const client = new SyncClient();
    const resync = vi.fn();
    client.onResync(resync);
    const socket = await connect(client);
    const captured = captureCommercialWorkspace();
    rememberDraftWorkspace(42, captured);
    socket.emit("sync.ready", { cursor: 10, company_id: 2, workspace: "dataset:7@2" });
    expect(captureCommercialWorkspace()).toBe("2:dataset:7@2");
    expect(resync).toHaveBeenCalledTimes(1);
    expect(commercialRequest(captured).headers).toEqual({
      "X-StockFlow-Workspace": "2:dataset:7@1",
      "X-StockFlow-Commercial-Protocol": "2",
    });
    expect(draftRequest(42)).toEqual(commercialRequest(captured));
    expect(commercialRequest(null).headers["X-StockFlow-Workspace"]).toBe(false);
    client.stop();
    expect(captureCommercialWorkspace()).toBeNull();
  });

  it("drops the old session cursor on logout even when the next user shares a tenant", async () => {
    post.mockResolvedValue({ data: { ticket: "abc", cursor: 15, company_id: 1, workspace: "legacy" } } as never);
    const client = new SyncClient();
    await connect(client);
    client.stop();
    post.mockResolvedValue({ data: { ticket: "new", cursor: 3, company_id: 1, workspace: "legacy" } } as never);
    client.start();
    await vi.waitFor(() => expect(FakeSocket.instances).toHaveLength(2));
    FakeSocket.instances[1].emit("sync.ready", { cursor: 3, company_id: 1, workspace: "legacy" });
    await vi.waitFor(() => expect(get).toHaveBeenCalledWith("/api/sync/changes/", {
      params: { cursor: 3, limit: 200, workspace: "legacy" },
    }));
    client.stop();
  });

  it("recovers the missed event when a sequence gap appears", async () => {
    get.mockImplementation(((url: string, config?: { params?: { cursor?: number } }) => {
      const cursor = config?.params?.cursor ?? 0;
      return Promise.resolve(
        cursor >= 1
          ? {
              data: {
                changes: [event(2)],
                next_cursor: 2,
                has_more: false,
                resync_required: false,
              },
            }
          : emptyChanges(0),
      );
    }) as never);

    const client = new SyncClient();
    const seen: number[] = [];
    client.subscribe((item) => seen.push(item.sequence));
    const socket = await connect(client);

    socket.emit("sync.ready", { cursor: 0 });
    await vi.waitFor(() => expect(get).toHaveBeenCalled());
    await new Promise((resolve) => setTimeout(resolve, 0));

    socket.emit("sync.event", event(1));
    socket.emit("sync.event", event(3));

    await vi.waitFor(() => expect(seen).toContain(2));
    expect(
      get.mock.calls.some(
        (call) =>
          (call[1] as { params?: { cursor?: number } } | undefined)?.params
            ?.cursor === 1,
      ),
    ).toBe(true);
    client.stop();
  });
});

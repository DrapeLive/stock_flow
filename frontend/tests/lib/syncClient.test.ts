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
    get.mockResolvedValue({ data: { changes: [event(1)], next_cursor: 1 } } as never);
    const client = new SyncClient();
    const seen: SyncEvent[] = [];
    client.subscribe((item) => seen.push(item));
    const socket = await connect(client);

    socket.emit("sync.ready", { cursor: 0 });
    socket.emit("sync.event", event(1));
    socket.emit("sync.event", event(1));

    await vi.waitFor(() => expect(seen).toHaveLength(1));
    client.stop();
  });

  it("answers server heartbeats", async () => {
    const client = new SyncClient();
    const socket = await connect(client);

    socket.emit("ping", { ts: 1 });

    expect(socket.sent).toContain(JSON.stringify({ type: "pong" }));
    client.stop();
  });

  it("reconnects immediately on network restoration without parallel ticket requests", async () => {
    const client = new SyncClient();
    post.mockResolvedValue({ data: { ticket: "ticket", company_id: 1, workspace: "dataset:7@1", cursor: 4 } } as never);
    const socket = await connect(client);
    socket.emit("sync.ready", { cursor: 4, company_id: 1, workspace: "dataset:7@1" });
    socket.close();
    window.dispatchEvent(new Event("online"));
    window.dispatchEvent(new Event("online"));
    await vi.waitFor(() => expect(FakeSocket.instances).toHaveLength(2));
    FakeSocket.instances[1].emit("sync.ready", { cursor: 4, company_id: 1, workspace: "dataset:7@1" });
    expect(post).toHaveBeenCalledTimes(2);
    expect(get).not.toHaveBeenCalled();
    client.stop();
  });

  it("waits for the new workspace before recovering missed changes", async () => {
    const client = new SyncClient();
    post.mockResolvedValueOnce({ data: { ticket: "a", company_id: 1, workspace: "dataset:7@1", cursor: 12 } } as never);
    let verify: () => void = () => {};
    post.mockImplementationOnce(() => new Promise((resolve) => {
      verify = () => resolve({ data: { ticket: "b", company_id: 1, workspace: "dataset:8@2", cursor: 4 } } as never);
    }));
    const seen: number[] = [];
    client.subscribe((item) => seen.push(item.sequence));
    try {
      const socket = await connect(client);
      socket.close();
      window.dispatchEvent(new Event("online"));
      window.dispatchEvent(new Event("online"));
      expect(post).toHaveBeenCalledTimes(2);
      expect(get).not.toHaveBeenCalled();

      verify();
      await vi.waitFor(() => expect(FakeSocket.instances).toHaveLength(2));
      expect(captureCommercialWorkspace()).toBe("1:dataset:8@2");
      get.mockResolvedValueOnce({ data: { changes: [event(5)], next_cursor: 5 } } as never);
      FakeSocket.instances[1].emit("sync.ready", { cursor: 5, company_id: 1, workspace: "dataset:8@2" });
      await vi.waitFor(() => expect(seen).toEqual([5]));
      expect(get).toHaveBeenCalledExactlyOnceWith("/api/sync/changes/", {
        params: { cursor: 4, limit: 200, workspace: "dataset:8@2" },
      });
    } finally {
      client.stop();
    }
  });

  it("checks a lower advertised cursor through the authorized HTTP feed", async () => {
    const client = new SyncClient();
    const workspace = "dataset:7@1";
    post.mockResolvedValueOnce({ data: { ticket: "a", company_id: 1, workspace, cursor: 12 } } as never);
    get.mockResolvedValueOnce({ data: { cursor: 4, resync_required: true, workspace } } as never);
    const resync = vi.fn();
    client.onResync(resync);
    try {
      const socket = await connect(client);
      socket.emit("sync.ready", { cursor: 4, company_id: 1, workspace });
      await vi.waitFor(() => expect(resync).toHaveBeenCalledTimes(1));
      expect(get).toHaveBeenCalledExactlyOnceWith("/api/sync/changes/", {
        params: { cursor: 12, limit: 200, workspace },
      });
    } finally {
      client.stop();
    }
  });

  it("replays the new workspace after a delayed old workspace read", async () => {
    const client = new SyncClient();
    post.mockResolvedValueOnce({ data: { ticket: "a", company_id: 1, workspace: "dataset:7@1", cursor: 12 } } as never)
      .mockResolvedValueOnce({ data: { ticket: "b", company_id: 1, workspace: "dataset:8@2", cursor: 4 } } as never);
    let finishRetiredRead: () => void = () => {};
    get.mockImplementationOnce(() => new Promise((resolve) => {
      finishRetiredRead = () => resolve({ data: { changes: [event(120)], next_cursor: 120 } } as never);
    })).mockResolvedValueOnce({ data: { changes: [event(5)], next_cursor: 5 } } as never);
    const seen: number[] = [];
    client.subscribe((item) => seen.push(item.sequence));
    try {
      const socket = await connect(client);
      socket.emit("sync.ready", { cursor: 120, company_id: 1, workspace: "dataset:7@1" });
      await vi.waitFor(() => expect(get).toHaveBeenCalledTimes(1));
      socket.close();
      window.dispatchEvent(new Event("online"));
      await vi.waitFor(() => expect(FakeSocket.instances).toHaveLength(2));
      FakeSocket.instances[1].emit("sync.ready", { cursor: 5, company_id: 1, workspace: "dataset:8@2" });
      finishRetiredRead();
      await vi.waitFor(() => expect(seen).toEqual([5]));
      expect(get).toHaveBeenLastCalledWith("/api/sync/changes/", {
        params: { cursor: 4, limit: 200, workspace: "dataset:8@2" },
      });
    } finally {
      finishRetiredRead();
      client.stop();
    }
  });

  it("recovers through HTTP when ticket requests work but socket handshakes keep failing", async () => {
    vi.useFakeTimers();
    const client = new SyncClient();
    try {
      const workspace = "dataset:7@1";
      post.mockResolvedValueOnce({ data: { ticket: "first", cursor: 4, company_id: 1, workspace } } as never)
        .mockResolvedValue({ data: { ticket: "reconnect", cursor: 6, company_id: 1, workspace } } as never);
      get.mockResolvedValue({ data: { changes: [event(5), event(6)], next_cursor: 6 } } as never);
      const seen: number[] = [];
      client.subscribe((item) => seen.push(item.sequence));
      const socket = await connect(client);
      // No sync.ready or heartbeat is delivered when the proxy rejects the upgrade.
      socket.close();

      await vi.advanceTimersByTimeAsync(1600);

      expect(FakeSocket.instances).toHaveLength(2);
      expect(seen).toEqual([5, 6]);
      expect(get).toHaveBeenCalledWith("/api/sync/changes/", {
        params: { cursor: 4, limit: 200, workspace },
      });
    } finally {
      client.stop();
      vi.useRealTimers();
    }
  });

  it("keeps HTTP recovery running with bounded retries when realtime tickets return 503", async () => {
    vi.useFakeTimers();
    const client = new SyncClient();
    try {
      const workspace = "dataset:7@1";
      let stateReads = 0;
      post.mockRejectedValue({ response: { status: 503 } });
      get.mockImplementation(async (url) => {
        if (url === "/api/sync/state/") {
          return { data: { cursor: ++stateReads === 1 ? 4 : 6, company_id: 1, workspace } } as never;
        }
        return { data: { changes: [event(5), event(6)], next_cursor: 6 } } as never;
      });
      const seen: number[] = [];
      client.subscribe((item) => seen.push(item.sequence));
      client.start();

      await vi.advanceTimersByTimeAsync(1600);

      expect(post).toHaveBeenCalledTimes(2);
      expect(stateReads).toBe(2);
      expect(FakeSocket.instances).toHaveLength(0);
      expect(seen).toEqual([5, 6]);
      expect(get).toHaveBeenCalledWith("/api/sync/changes/", {
        params: { cursor: 4, limit: 200, workspace },
      });
    } finally {
      client.stop();
      vi.useRealTimers();
    }
  });

  it("resets the replay cursor when the authorized workspace changes", async () => {
    post.mockResolvedValue({ data: { ticket: "abc", cursor: 8, company_id: 2, workspace: "legacy" } } as never);
    const client = new SyncClient();
    const resync = vi.fn();
    client.onResync(resync);
    const socket = await connect(client);
    socket.emit("sync.ready", { cursor: 10, company_id: 2, workspace: "dataset:7" });
    expect(resync).toHaveBeenCalledTimes(1);
    expect(get).not.toHaveBeenCalled();
    socket.emit("sync.hint", { cursor: 11 });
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
    FakeSocket.instances[1].emit("sync.ready", { cursor: 4, company_id: 1, workspace: "legacy" });
    await vi.waitFor(() => expect(get).toHaveBeenCalledWith("/api/sync/changes/", {
      params: { cursor: 3, limit: 200, workspace: "legacy" },
    }));
    client.stop();
  });

  it("recovers a dropped final notification using only the heartbeat tail", async () => {
    let initialDelivered = false;
    get.mockImplementation(async () => {
      if (!initialDelivered) {
        initialDelivered = true;
        return emptyChanges(1) as never;
      }
      return { data: { changes: [event(2), event(3)], next_cursor: 3 } } as never;
    });
    const client = new SyncClient();
    const seen: number[] = [];
    client.subscribe((item) => seen.push(item.sequence));
    const socket = await connect(client);

    socket.emit("sync.ready", { cursor: 1 });
    await vi.waitFor(() => expect(get).toHaveBeenCalled());
    socket.emit("ping", { cursor: 3 });
    socket.emit("sync.hint", { cursor: 2 });
    await vi.waitFor(() => expect(seen).toEqual([2, 3]));
    expect(get).toHaveBeenLastCalledWith("/api/sync/changes/", { params: { cursor: 1, limit: 200 } });
    expect(get).toHaveBeenCalledTimes(2);
    client.stop();
  });
});

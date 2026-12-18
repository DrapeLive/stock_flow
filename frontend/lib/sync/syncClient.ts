import { api } from "@/lib/api/axios";
import { browserSessions } from "@/lib/api/browserSession";
import { invalidateOrderDetails } from "./catalogueStore";

const retainOrderDetails = process.env.NEXT_PUBLIC_LOCAL_ORDERS === "true";

export interface SyncEvent {
  schema: number;
  event_id: string;
  company_id: number;
  sequence: number;
  cursor: number;
  entity: string;
  entity_id: string;
  action: string;
  version: number;
  scope: string;
  occurred_at: string;
}

type EventListener = (event: SyncEvent) => void;
type ResyncListener = () => void;

const WS_PATH = "/ws/v1/sync/";
const SEEN_LIMIT = 500;

function websocketUrl(ticket: string): string {
  const base = (
    browserSessions ? window.location.origin :
    (process.env.NEXT_PUBLIC_WS_BASE_URL ?? process.env.NEXT_PUBLIC_API_BASE_URL ?? "http://localhost:8000")
  )
    .replace(/\/$/, "")
    .replace(/^http/i, "ws");
  return `${base}${WS_PATH}?ticket=${encodeURIComponent(ticket)}&mode=hint`;
}

interface TicketResponse {
  ticket: string;
  cursor: number;
  company_id?: number;
  workspace?: string;
}

interface ChangesResponse {
  changes?: SyncEvent[];
  next_cursor?: number;
  has_more?: boolean;
  resync_required?: boolean;
  cursor?: number;
  workspace?: string;
}

/// Browser WebSocket client for the realtime sync feed.
///
/// Reconnects with backoff, answers heartbeats, de-duplicates events by
/// `event_id` and applies changes from the durable HTTP feed.
export class SyncClient {
  private ws: WebSocket | null = null;
  private listeners = new Set<EventListener>();
  private resyncListeners = new Set<ResyncListener>();
  private workspaceListeners = new Set<() => void>();
  private seen = new Set<string>();
  private seenOrder: string[] = [];
  private cursor = 0;
  private workspace?: string;
  private companyId?: number;
  private hasCursor = false;
  private retry = 0;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private started = false;
  private connecting = false;
  private catchingUp = false;
  private catchUpTimer: ReturnType<typeof setTimeout> | null = null;
  private pendingTail = 0;
  private sessionGeneration = 0;

  get running(): boolean {
    return this.started;
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    document.addEventListener("visibilitychange", this.onVisibility);
    window.addEventListener("online", this.onOnline);
    void this.connect();
  }

  stop(): void {
    this.started = false;
    this.connecting = false;
    this.sessionGeneration++;
    this.hasCursor = false;
    this.cursor = 0;
    this.workspace = undefined;
    this.companyId = undefined;
    this.catchingUp = false;
    this.pendingTail = 0;
    if (this.catchUpTimer) clearTimeout(this.catchUpTimer);
    this.catchUpTimer = null;
    document.removeEventListener("visibilitychange", this.onVisibility);
    window.removeEventListener("online", this.onOnline);
    this.seen.clear();
    this.seenOrder = [];
    delete api.defaults?.headers.common["X-StockFlow-Workspace"];
    delete api.defaults?.headers.common["X-StockFlow-Commercial-Protocol"];
    for (const listener of this.workspaceListeners) listener();
    if (this.reconnectTimer) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = null;
    }
    const ws = this.ws;
    this.ws = null;
    ws?.close();
  }

  subscribe(listener: EventListener): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  onResync(listener: ResyncListener): () => void {
    this.resyncListeners.add(listener);
    return () => {
      this.resyncListeners.delete(listener);
    };
  }

  subscribeWorkspace = (listener: () => void): (() => void) => {
    this.workspaceListeners.add(listener);
    return () => this.workspaceListeners.delete(listener);
  };

  private async connect(): Promise<void> {
    if (!this.started || this.connecting || this.ws) return;
    const generation = this.sessionGeneration;
    this.connecting = true;
    try {
      await this.openSocket(generation);
    } finally {
      if (generation === this.sessionGeneration) this.connecting = false;
    }
  }

  private async openSocket(generation: number): Promise<void> {
    let ticket: string;
    try {
      const res = await api.post<TicketResponse>("/api/sync/ws-ticket/");
      if (!this.started || generation !== this.sessionGeneration) return;
      ticket = res.data.ticket;
      this.adoptWorkspace(res.data.workspace, res.data.company_id, res.data.cursor);
      if (!this.hasCursor) {
        this.cursor = res.data.cursor ?? 0;
        this.hasCursor = true;
      } else {
        // The HTTP API can remain available while a proxy rejects WebSockets.
        // Recover from the last applied cursor without waiting for sync.ready.
        this.catchUpTo(res.data.cursor);
      }
    } catch {
      // Workspace discovery also works when the server has realtime disabled.
      try {
        const { data } = await api.get<Pick<TicketResponse, "workspace" | "company_id" | "cursor">>("/api/sync/state/");
        if (this.started && generation === this.sessionGeneration) {
          this.adoptWorkspace(data.workspace, data.company_id, data.cursor);
          if (this.hasCursor) this.catchUpTo(data.cursor);
          else {
            this.cursor = data.cursor ?? 0;
            this.hasCursor = true;
          }
        }
      } catch {
        // Retry discovery without accepting write provenance from local storage.
      }
      if (!this.started || generation !== this.sessionGeneration) return;
      this.scheduleReconnect();
      return;
    }
    if (!this.started) return;

    const ws = new WebSocket(websocketUrl(ticket));
    this.ws = ws;
    ws.onmessage = (message: MessageEvent) => {
      if (this.ws === ws) this.handle(message);
    };
    ws.onclose = () => {
      if (this.ws === ws) {
        this.ws = null;
        this.scheduleReconnect();
      }
    };
    ws.onerror = () => ws.close();
  }

  private handle(message: MessageEvent): void {
    let payload: unknown;
    try {
      payload = JSON.parse(String(message.data));
    } catch {
      return;
    }
    if (!payload || typeof payload !== "object") return;
    const data = payload as Record<string, unknown>;

    if (data.type === "ping") {
      this.ws?.send(JSON.stringify({ type: "pong" }));
      this.requestCatchUp(data.cursor);
      return;
    }
    if (data.type === "sync.ready") {
      // The group subscription is active now; recover anything missed since
      // the ticket cursor (including the ticket -> subscribe window).
      this.retry = 0;
      this.adoptWorkspace(
        typeof data.workspace === "string" ? data.workspace : undefined,
        typeof data.company_id === "number" ? data.company_id : undefined,
        typeof data.cursor === "number" ? data.cursor : undefined,
      );
      this.catchUpTo(data.cursor);
      return;
    }
    if (data.type === "sync.hint" || data.type === "sync.event") {
      this.requestCatchUp(data.cursor ?? data.sequence);
    }
  }

  private onVisibility = () => {
    if (document.visibilityState === "visible" && navigator.onLine && this.hasCursor) this.onOnline();
  };

  private onOnline = () => {
    if (this.ws) {
      if (this.hasCursor) void this.catchUp();
      return;
    }
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    this.reconnectTimer = null;
    void this.connect();
  };

  private catchUpTo(tail: unknown): void {
    if (typeof tail !== "number" || tail < this.cursor) {
      // The HTTP feed can confirm a reset or handle an older server's ticket.
      void this.catchUp();
    } else if (tail > this.cursor) {
      this.pendingTail = Math.max(this.pendingTail, tail);
      void this.catchUp();
    }
  }

  private requestCatchUp(tail: unknown): void {
    if (typeof tail !== "number" || tail <= this.cursor || !this.started) return;
    this.pendingTail = Math.max(this.pendingTail, tail);
    if (this.catchingUp || this.catchUpTimer) return;
    this.catchUpTimer = setTimeout(() => {
      this.catchUpTimer = null;
      void this.catchUp();
    }, 75);
  }

  private remember(eventId: string): void {
    this.seen.add(eventId);
    this.seenOrder.push(eventId);
    if (this.seenOrder.length > SEEN_LIMIT) {
      const oldest = this.seenOrder.shift();
      if (oldest) this.seen.delete(oldest);
    }
  }

  private adoptWorkspace(workspace?: string, companyId?: number, cursor?: number): void {
    if (workspace === undefined) return;
    const changed = this.workspace !== undefined &&
      (workspace !== this.workspace || (companyId !== undefined && companyId !== this.companyId));
    const first = this.workspace === undefined;
    this.workspace = workspace;
    this.companyId = companyId ?? this.companyId;
    if (this.companyId && api.defaults) {
      api.defaults.headers.common["X-StockFlow-Workspace"] = `${this.companyId}:${workspace}`;
      api.defaults.headers.common["X-StockFlow-Commercial-Protocol"] = "2";
    }
    if (changed) {
      if (retainOrderDetails) void invalidateOrderDetails().catch(() => {});
      this.seen.clear();
      this.seenOrder = [];
      this.cursor = cursor ?? 0;
      this.pendingTail = 0;
      for (const listener of this.resyncListeners) listener();
    }
    if (first || changed) for (const listener of this.workspaceListeners) listener();
  }

  private scheduleReconnect(): void {
    if (!this.started || this.reconnectTimer) return;
    const delay =
      Math.min(30000, 1000 * 2 ** this.retry) + Math.floor(Math.random() * 500);
    this.retry = Math.min(this.retry + 1, 5);
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      void this.connect();
    }, delay);
  }

  private async catchUp(): Promise<void> {
    if (!this.started || this.catchingUp) return;
    if (this.catchUpTimer) clearTimeout(this.catchUpTimer);
    this.catchUpTimer = null;
    this.catchingUp = true;
    const generation = this.sessionGeneration;
    const workspace = this.workspace;
    const company = this.companyId;
    const isCurrent = () => this.started && generation === this.sessionGeneration &&
      workspace === this.workspace && company === this.companyId;
    const requestedTail = this.pendingTail;
    this.pendingTail = 0;
    try {
      let cursor = this.cursor;
      for (;;) {
        const res = await api.get<ChangesResponse>("/api/sync/changes/", {
          params: { cursor, limit: 200, ...(workspace ? { workspace } : {}) },
        });
        if (!isCurrent()) return;
        const data = res.data;
        if (data.resync_required) {
          if (retainOrderDetails) await invalidateOrderDetails().catch(() => {});
          if (!isCurrent()) return;
          if (data.workspace && data.workspace !== workspace) {
            this.adoptWorkspace(data.workspace, company, data.cursor);
          } else {
            this.cursor = data.cursor ?? 0;
            for (const listener of this.resyncListeners) listener();
          }
          return;
        }
        const changes = data.changes ?? [];
        if (retainOrderDetails && company && workspace) {
          const scope = `${company}:${workspace}`;
          const invalidateAll = changes.some((event) => event.entity === "order_customer_label" ||
            event.entity === "agent_label" ||
            (event.entity === "customer" && ["invalidated", "deleted"].includes(event.action)));
          const orders = new Set(changes.filter((event) => event.entity === "order").map((event) => Number(event.entity_id)));
          if (invalidateAll || orders.size) await invalidateOrderDetails(scope, invalidateAll ? undefined : orders).catch(() => {});
          if (!isCurrent()) return;
        }
        for (const change of changes) {
          if (this.seen.has(change.event_id)) continue;
          for (const listener of this.listeners) listener(change);
          this.remember(change.event_id);
        }
        const next = data.next_cursor ?? cursor;
        if (data.has_more && next <= cursor) break;
        cursor = next;
        this.cursor = cursor;
        if (!data.has_more) break;
      }
    } catch {
      // Heartbeat or reconnect retries without advancing an unapplied cursor.
    } finally {
      if (generation === this.sessionGeneration) {
        this.catchingUp = false;
        // Only an event that arrived during this read can trigger an immediate retry.
        if (this.pendingTail > requestedTail || workspace !== this.workspace || company !== this.companyId) {
          this.requestCatchUp(this.pendingTail);
        }
      }
    }
  }
}

export const syncClient = new SyncClient();

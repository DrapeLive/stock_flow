import { api } from "@/lib/api/axios";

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
    process.env.NEXT_PUBLIC_WS_BASE_URL ??
    process.env.NEXT_PUBLIC_API_BASE_URL ??
    "http://localhost:8000"
  )
    .replace(/\/$/, "")
    .replace(/^http/i, "ws");
  return `${base}${WS_PATH}?ticket=${encodeURIComponent(ticket)}`;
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
/// `event_id`, and recovers missed events from `/api/sync/changes/` whenever a
/// sequence gap appears.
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
  private catchingUp = false;
  private pendingCatchUpFrom: number | null = null;
  private sessionGeneration = 0;

  get running(): boolean {
    return this.started;
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    void this.connect();
  }

  stop(): void {
    this.started = false;
    this.sessionGeneration++;
    this.hasCursor = false;
    this.cursor = 0;
    this.workspace = undefined;
    this.companyId = undefined;
    this.catchingUp = false;
    this.pendingCatchUpFrom = null;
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
    if (!this.started) return;
    const generation = this.sessionGeneration;
    let ticket: string;
    try {
      const res = await api.post<TicketResponse>("/api/sync/ws-ticket/");
      if (!this.started || generation !== this.sessionGeneration) return;
      ticket = res.data.ticket;
      this.adoptWorkspace(res.data.workspace, res.data.company_id, res.data.cursor);
      if (!this.hasCursor) {
        this.cursor = res.data.cursor ?? 0;
        this.hasCursor = true;
      }
    } catch {
      // Workspace discovery also works when the server has realtime disabled.
      try {
        const { data } = await api.get<Pick<TicketResponse, "workspace" | "company_id" | "cursor">>("/api/sync/state/");
        if (this.started && generation === this.sessionGeneration) {
          this.adoptWorkspace(data.workspace, data.company_id, data.cursor);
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
      void this.catchUp(this.cursor);
      return;
    }
    if (data.type !== "sync.event") return;

    const event = data as unknown as SyncEvent;
    if (!event.event_id || typeof event.sequence !== "number") return;
    if (this.seen.has(event.event_id)) return;

    const previous = this.cursor;
    const gap = previous > 0 && event.sequence > previous + 1;
    this.remember(event.event_id);
    this.cursor = Math.max(this.cursor, event.sequence);
    for (const listener of this.listeners) listener(event);
    if (gap) void this.catchUp(previous);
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
      this.seen.clear();
      this.seenOrder = [];
      this.cursor = cursor ?? 0;
      this.pendingCatchUpFrom = null;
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

  private async catchUp(from: number): Promise<void> {
    if (this.catchingUp) {
      this.pendingCatchUpFrom =
        this.pendingCatchUpFrom === null
          ? from
          : Math.min(this.pendingCatchUpFrom, from);
      return;
    }
    this.catchingUp = true;
    const generation = this.sessionGeneration;
    try {
      let cursor = from;
      const workspace = this.workspace;
      const company = this.companyId;
      for (;;) {
        const res = await api.get<ChangesResponse>("/api/sync/changes/", {
          params: { cursor, limit: 200, ...(workspace ? { workspace } : {}) },
        });
        if (!this.started || generation !== this.sessionGeneration ||
            workspace !== this.workspace || company !== this.companyId) return;
        const data = res.data;
        if (data.resync_required) {
          if (data.workspace && data.workspace !== workspace) {
            this.adoptWorkspace(data.workspace, company, data.cursor);
          } else {
            this.cursor = data.cursor ?? 0;
            for (const listener of this.resyncListeners) listener();
          }
          return;
        }
        for (const change of data.changes ?? []) {
          if (this.seen.has(change.event_id)) continue;
          this.remember(change.event_id);
          this.cursor = Math.max(this.cursor, change.sequence);
          for (const listener of this.listeners) listener(change);
        }
        cursor = data.next_cursor ?? cursor;
        if (!data.has_more) break;
      }
      this.cursor = Math.max(this.cursor, cursor);
    } catch {
      // The next reconnect or event gap retries the catch-up.
    } finally {
      if (generation === this.sessionGeneration) this.catchingUp = false;
      if (generation === this.sessionGeneration && this.pendingCatchUpFrom !== null) {
        const pending = this.pendingCatchUpFrom;
        this.pendingCatchUpFrom = null;
        void this.catchUp(pending);
      }
    }
  }
}

export const syncClient = new SyncClient();

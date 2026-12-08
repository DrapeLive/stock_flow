# Realtime sync deployment

The backend publishes a durable change log and exposes it over HTTP plus a
WebSocket. Clients can poll `/api/sync/changes/` or subscribe for instant
pushes. The mobile app keeps the WebSocket behind a build flag.

## Backend

- Install dependencies (`uv sync` or `pip install -r requirements.txt`).
- Run the ASGI server, not WSGI. The Docker image already uses:
  `daphne -b 0.0.0.0 -p 8000 config.asgi:application`.
- Redis is required for `CHANNEL_LAYERS` (the Celery broker is reused by
  default; override with `CHANNEL_REDIS_URL`).
- Run Celery beat; it schedules the retention prune task daily at 02:00.
- Keep exactly one beat instance.

Environment:

| Variable | Default | Purpose |
| --- | --- | --- |
| `SYNC_REALTIME_ENABLED` | `true` | Global WebSocket kill switch (`503` on ticket) |
| `SYNC_WS_TICKET_SECONDS` | `120` | One-time ticket lifetime |
| `SYNC_HEARTBEAT_SECONDS` / `SYNC_HEARTBEAT_TIMEOUT_SECONDS` | `25` / `75` | Server ping cadence and dead-peer timeout |
| `SYNC_RETENTION_EVENTS` | `5000` | Events kept per company; clients behind the pruned cursor get `resync_required` |
| `CHANNEL_REDIS_URL` | `CELERY_BROKER_URL` | Channels Redis URL |
| `SYNC_ALLOWED_ORIGINS` | `CORS_ALLOWED_ORIGINS` | Optional WebSocket `Origin` allowlist |
| `SYNC_CHANNEL_CAPACITY` | `500` | Per-channel buffer; bursts beyond it drop pushes (clients self-heal from the durable log, see Scaling) |

## Nginx

WebSockets need HTTP/1.1 upgrade headers. Keep the proxy read timeout above the
heartbeat timeout.

```nginx
location /ws/ {
    proxy_pass http://backend:8000;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_read_timeout 120s;
}
```

## Mobile

Realtime is compiled in but off by default:

```bash
flutter build apk --dart-define=REALTIME_SYNC=true
```

When off, existing REST + Hive caching is unchanged. When on, the app
exchanges the JWT for a short-lived ticket, connects to `ws/v1/sync/`, catches
up through `/api/sync/changes/`, mirrors customers/orders locally, refreshes
images through the existing persistent cache, and triggers the item sync on
inventory events. Logout clears the cursor and mirrors.

## Next.js

The web app (`lib/sync/syncClient.ts`) connects automatically once a session
cookie exists and disconnects on logout. It uses the same ticket, heartbeat and
gap-recovery protocol as mobile. Set `NEXT_PUBLIC_WS_BASE_URL` only when the
WebSocket lives on a different origin than `NEXT_PUBLIC_API_BASE_URL`;
otherwise the `wss://` URL is derived from the API base.

## Operations

- Health: `GET /api/sync/state/` returns the company's tail cursor and
  retention watermark.
- A client that reconnects with a pruned cursor receives `resync_required` and
  pulls fresh snapshots automatically.
- To disable realtime without a deploy, set `SYNC_REALTIME_ENABLED=false` and
  reload the ASGI workers. REST delta sync keeps working.

## Scaling

Load tests on a single dev-machine Daphne process (Redis layer, 200-byte
events): 50 clients at 20 writes/s and 100 clients at 10 writes/s delivered
100% of events under 700 ms. At 20 writes/s x 100 clients delivery fell to
71%; at 40 writes/s it fell to 25% and writes slowed to ~2 s (fan-out runs
inside the request path). One Daphne process therefore handles roughly
1,000 fan-out messages/s.

- Dropped pushes are not lost updates: every client detects sequence gaps and
  re-fetches from `/api/sync/changes/`, so overload shows up as latency, not
  corruption. Watch for `over capacity` lines in the ASGI log.
- Past ~1,000 messages/s, run multiple Daphne workers behind Nginx (the Redis
  layer fans out across processes; connections are per-worker). No sticky
  sessions are required — tickets live in Redis.
- Raise `SYNC_CHANNEL_CAPACITY` for burstier traffic; it buffers drops at the
  cost of memory (~200 bytes/event/connection).

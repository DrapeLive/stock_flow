import { act, renderHook, waitFor } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import type { AuthUser } from "@/types/auth";

const fixture = vi.hoisted(() => ({
  get: vi.fn(), read: vi.fn(), event: (_: { entity: string }) => {},
}));
vi.mock("@/lib/api/axios", () => ({ api: { defaults: { baseURL: "https://fixture.invalid" }, get: fixture.get } }));
vi.mock("@/lib/api/browserSession", () => ({
  sessionIdentity: () => "session", sessionExpiry: () => Date.now() + 60000,
}));
vi.mock("@/lib/sync/catalogueStore", () => ({
  catalogueAccessGeneration: () => 0, readCatalogue: fixture.read,
  catalogueState: async () => ({ scope: "1:2:ADMIN::scope", cursor: "1", generation: "g", sizeOptions: {} }),
  writeCatalogue: async () => {},
}));
vi.mock("@/lib/sync/syncClient", () => ({
  syncClient: { subscribe: (cb: typeof fixture.event) => { fixture.event = cb; return () => {}; }, onResync: () => () => {} },
}));

it("reads retained stock before the network returns and catches up an event received in flight", async () => {
  vi.stubEnv("NEXT_PUBLIC_LOCAL_CATALOGUE", "true");
  const { useCatalogue } = await import("@/lib/sync/useCatalogue");
  const cached = { checkpoint: { expiresAt: Date.now() + 60000 }, items: [{ id: 1 }] };
  fixture.read.mockResolvedValue(cached);
  let finish!: () => void;
  const response = { data: { schema: 2, mode: "delta", scope: "1:2:ADMIN::scope", cursor: "2",
    server_time: "2026-12-15T10:00:00Z", authorized_until: "2026-12-15T10:15:00Z", items: [] } };
  fixture.get.mockImplementationOnce(() => new Promise((resolve) => { finish = () => resolve(response); }))
    .mockResolvedValue(response);
  const user = { brand_id: 1, id: 2, role: "ADMIN" } as AuthUser;
  const hook = renderHook(() => useCatalogue(user));
  try {
    await waitFor(() => { expect(fixture.get).toHaveBeenCalledTimes(1); expect(hook.result.current.data).toEqual(cached); });
    act(() => { fixture.event({ entity: "inventory" }); fixture.event({ entity: "item" }); });
    // Let the normal event debounce elapse while the first request is still pending.
    await act(async () => { await new Promise((resolve) => setTimeout(resolve, 160)); });
    expect(fixture.get).toHaveBeenCalledTimes(1);
    await act(async () => finish());
    await waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(2));
  } finally {
    hook.unmount();
    vi.unstubAllEnvs();
  }
});

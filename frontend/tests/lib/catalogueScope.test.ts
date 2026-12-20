import { beforeEach, describe, expect, it, vi } from "vitest";

const fixture = vi.hoisted(() => ({
  workspace: null as string | null,
  get: vi.fn(),
  begin: vi.fn(),
  state: vi.fn(),
  save: vi.fn(),
  wipe: vi.fn(),
}));

vi.mock("@/lib/api/axios", () => ({ api: { get: fixture.get } }));
vi.mock("@/lib/api/browserSession", () => ({
  sessionIdentity: () => "fixture-session",
  sessionExpiry: () => Date.now() + 60000,
}));
vi.mock("@/lib/api/commercialWorkspace", () => ({
  captureCommercialWorkspace: () => fixture.workspace,
  commercialRequest: () => ({}),
}));
vi.mock("@/lib/sync/catalogueStore", () => ({
  catalogueAccessGeneration: () => 0,
  catalogueState: fixture.state,
  claimCatalogueStage: fixture.begin,
  writeCatalogue: fixture.save,
  wipeCatalogue: fixture.wipe,
}));

import { synchronizeCatalogue } from "@/lib/sync/useCatalogue";

const owner = JSON.stringify(["https://test.invalid", "1:2:ADMIN::", 1]);
const dates = { server_time: "2026-12-15T10:00:00Z", authorized_until: "2026-12-15T10:15:00Z" };
const page = {
  ...dates, schema: 2, scope: "1:2:ADMIN::directory", workspace: "dataset:2@3",
  cursor: "5", rows: [{ id: 2, name: "Current customer" }],
};

beforeEach(() => {
  fixture.workspace = null;
  fixture.get.mockReset();
  fixture.begin.mockReset().mockResolvedValue({ generation: "generation", writer: "writer" });
  fixture.state.mockReset().mockResolvedValue(undefined);
  fixture.save.mockReset().mockResolvedValue(undefined);
  fixture.wipe.mockReset().mockResolvedValue(undefined);
});

describe("directory refresh scope", () => {
  it("resumes interrupted snapshot and delta pages from their durable positions", async () => {
    fixture.workspace = "1:dataset:2@3";
    let position: unknown;
    let writer = 0;
    fixture.begin.mockImplementation(async () => ({ position, generation: "generation", writer: String(++writer) }));
    fixture.save.mockImplementation(async (...args) => {
      position = args[7]?.position;
    });
    fixture.get
      .mockResolvedValueOnce({ data: { ...page, mode: "snapshot", next_snapshot: "page-2" } })
      .mockRejectedValueOnce(new Error("interrupted snapshot"))
      .mockResolvedValueOnce({ data: { ...page, rows: [{ id: 3 }], mode: "snapshot" } })
      .mockResolvedValueOnce({ data: { ...page, rows: [], mode: "delta", cursor: "6", has_more: true } })
      .mockRejectedValueOnce(new Error("interrupted delta"))
      .mockResolvedValueOnce({ data: { ...page, rows: [], mode: "delta", cursor: "7", has_more: false } });

    await expect(synchronizeCatalogue(owner, undefined, "customers")).rejects.toThrow("interrupted snapshot");
    await expect(synchronizeCatalogue(owner, undefined, "customers")).rejects.toThrow("interrupted delta");
    expect(fixture.save.mock.calls.every((call) => !call[5])).toBe(true);
    await synchronizeCatalogue(owner, undefined, "customers");
    expect(fixture.get.mock.calls.map(([, { params }]) => params.snapshot ?? params.since)).toEqual([
      undefined, "page-2", "page-2", "5", "6", "6",
    ]);
    expect(fixture.save.mock.lastCall?.[5]).toMatchObject({ cursor: "7", generation: "generation" });
  });

  it("finishes a long snapshot catch-up before publishing or requesting another snapshot", async () => {
    fixture.workspace = "1:dataset:2@3";
    fixture.get.mockImplementation(async (_path, { params }) => {
      if (params.since === undefined) return { data: { ...page, mode: "snapshot" } };
      const cursor = Number(params.since) + 1;
      return { data: { ...page, rows: [], mode: "delta", cursor: String(cursor), has_more: cursor < 108 } };
    });
    await synchronizeCatalogue(owner, undefined, "customers");
    expect(fixture.begin).toHaveBeenCalledTimes(1);
    expect(fixture.save.mock.calls.slice(0, -1).every((call) => !call[5])).toBe(true);
    expect(fixture.save.mock.lastCall?.[5]).toMatchObject({ cursor: "108", generation: "generation" });
  });

  it("renews an expired directory incrementally and publishes access only after the last delta", async () => {
    const savedAt = Date.now() - 300000;
    fixture.workspace = "1:dataset:2@3";
    fixture.state.mockResolvedValue({
      scope: page.scope, cursor: "5", generation: "retained", savedAt, expiresAt: savedAt,
    });
    fixture.get
      .mockResolvedValueOnce({ data: { ...page, mode: "delta", cursor: "6", has_more: true,
        rows: [], removed_ids: [17] } })
      .mockResolvedValueOnce({ data: { ...page, mode: "delta", cursor: "7", has_more: false, rows: [] } });
    await synchronizeCatalogue(owner, undefined, "customers");

    expect(fixture.get.mock.calls.map(([, request]) => request.params.since)).toEqual(["5", "6"]);
    expect(fixture.save.mock.calls[0]?.slice(3, 7)).toEqual([
      [], [17], expect.objectContaining({ cursor: "6", expiresAt: 0 }), "5",
    ]);
    expect(fixture.save.mock.calls[1]?.slice(3, 7)).toEqual([
      [], [], expect.objectContaining({ cursor: "7", expiresAt: expect.any(Number) }), "6",
    ]);
    expect(fixture.save.mock.calls[1]?.[5].expiresAt).toBeGreaterThan(Date.now());
    expect(fixture.save.mock.calls[1]?.[5].savedAt).toBe(fixture.save.mock.calls[0]?.[5].savedAt);
    expect(fixture.begin).not.toHaveBeenCalled();
    expect(fixture.wipe).not.toHaveBeenCalled();
  });

  it("shares identical refresh work and discards the bootstrap reply after workspace confirmation", async () => {
    let reply: (value: unknown) => void = () => {};
    fixture.get.mockImplementationOnce(() => new Promise((resolve) => { reply = resolve; }))
      .mockResolvedValueOnce({ data: { ...page, mode: "snapshot" } })
      .mockResolvedValueOnce({ data: { ...page, mode: "delta", has_more: false } });
    const previous = synchronizeCatalogue(owner, undefined, "customers");
    const stale = expect(previous).rejects.toThrow("Catalogue session changed");
    await vi.waitFor(() => expect(fixture.get).toHaveBeenCalledTimes(1));

    fixture.workspace = "1:dataset:2@3";
    const current = synchronizeCatalogue(owner, undefined, "customers");
    expect(synchronizeCatalogue(owner, undefined, "customers")).toBe(current);
    await current;
    reply({ data: { ...page, mode: "snapshot", workspace: "dataset:1@2" } });
    await stale;

    expect(fixture.get).toHaveBeenCalledTimes(3);
    expect(fixture.save).toHaveBeenCalledTimes(2);
    expect(fixture.wipe).not.toHaveBeenCalled();
  });
});

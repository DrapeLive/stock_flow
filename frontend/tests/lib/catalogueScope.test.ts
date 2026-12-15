import { beforeEach, describe, expect, it, vi } from "vitest";

const fixture = vi.hoisted(() => ({
  workspace: null as string | null,
  get: vi.fn(),
  begin: vi.fn(),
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
  catalogueState: () => Promise.resolve(undefined),
  beginCatalogue: fixture.begin,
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
  fixture.begin.mockReset().mockResolvedValue("generation");
  fixture.save.mockReset().mockResolvedValue(undefined);
  fixture.wipe.mockReset().mockResolvedValue(undefined);
});

describe("directory refresh scope", () => {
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

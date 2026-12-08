import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { runInNewContext } from "node:vm";
import { describe, expect, it } from "vitest";

const worker = readFileSync(resolve(process.cwd(), "public/sw.js"), "utf8");

function destination(notice: Record<string, string>) {
  return runInNewContext(worker + "\ntargetForPush(notice);", {
    self: { addEventListener: () => {} },
    notice,
  });
}

describe("opaque Tally incident notification links", () => {
  const id = "76915ad3-3b31-4299-bc2d-b0dc70fd8459";
  it("uses the authenticated incident destination and ignores supplied routes", () => {
    expect(destination({ screen: "tally_incident", incident_id: id, route: "/admin/order/status/1" }))
      .toBe(`/admin/tally/incidents/${id}`);
  });
  it("rejects malformed identities and preserves existing order navigation", () => {
    expect(destination({ screen: "tally_incident", incident_id: "../foreign", route: "/admin/order/status/1" }))
      .toBe("/admin");
    expect(destination({ screen: "order", order_id: "1" })).toBe("/admin/order/status/1");
  });
});

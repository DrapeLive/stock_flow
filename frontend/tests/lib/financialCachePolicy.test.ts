import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import { expect, test, vi } from "vitest";

test("the offline worker leaves financial requests outside its shell and prefetch cache", () => {
  const origin = "https://stockflow.example.test";
  const handlers = new Map<string, (event: unknown) => void>();
  const open = vi.fn();
  runInNewContext(readFileSync("public/sw.js", "utf8"), {
    self: {
      location: { origin, search: "?catalogue=1&directory=1&orders=1" },
      addEventListener: (type: string, handler: (event: unknown) => void) => handlers.set(type, handler),
    },
    URL,
    caches: { open },
  });
  const fetchHandler = handlers.get("fetch")!;
  const messageHandler = handlers.get("message")!;
  const respondWith = vi.fn();
  const waitUntil = vi.fn();
  const paths = [
    "/api/tally/outstanding/summary/?report=archive&part=voucher_document",
    "/api/tally/supplier-payables/7/?part=bills",
    "/api/tally/ledgers/18/vouchers/20/?version=30",
    "/api/orders/invoices/1/",
    "/api/orders/1/invoice/",
    "/admin/tally",
  ];
  for (const path of paths) {
    fetchHandler({ request: { method: "GET", url: origin + path, mode: "navigate" }, respondWith });
    messageHandler({ data: { type: "retained-order-shell", path }, waitUntil });
  }
  expect(respondWith).not.toHaveBeenCalled();
  expect(waitUntil).not.toHaveBeenCalled();
  expect(open).not.toHaveBeenCalled();
});

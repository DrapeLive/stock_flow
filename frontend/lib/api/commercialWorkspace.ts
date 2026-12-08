import { api } from "./axios";

const WORKSPACE = "X-StockFlow-Workspace";
const PROTOCOL = "X-StockFlow-Commercial-Protocol";

export function captureCommercialWorkspace(): string | null {
  const workspace = api.defaults?.headers.common[WORKSPACE];
  return typeof workspace === "string" ? workspace : null;
}

export function commercialRequest(workspace: string | null) {
  return { headers: { [WORKSPACE]: workspace ?? false, [PROTOCOL]: workspace ? "2" : false } };
}

const draftKey = (id: number) => "stockflow.draft.workspace." + id;

export function rememberDraftWorkspace(id: number, workspace: string | null) {
  try {
    localStorage.setItem(draftKey(id), workspace ?? "");
  } catch {
    // Server-side draft provenance still applies when storage is unavailable.
  }
}

export function draftRequest(id: number) {
  try {
    const workspace = localStorage.getItem(draftKey(id));
    if (workspace !== null) return commercialRequest(workspace || null);
  } catch {
    // Drafts from other devices are checked against server-side provenance.
  }
}

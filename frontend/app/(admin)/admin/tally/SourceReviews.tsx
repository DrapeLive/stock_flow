"use client";

import { useState } from "react";
import type { FormEvent } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";

const purposes = {
  successor: "Prepare a successor company",
  recovery: "Recover a company from backup",
  duplicate: "Identify a duplicate copy",
  uncertain: "Review an ambiguous source",
};
const findings = {
  split_verified: "Split lineage verified",
  restore_verified: "Backup restoration verified",
  duplicate_verified: "Duplicate copy verified",
  unresolved: "Evidence inconclusive",
};

export type SourceReview = {
  id: number;
  candidate: { name: string; data_directory: string; books_from: string; purpose: keyof typeof purposes };
  finding: keyof typeof findings | null;
  note: string | null;
  can_review: boolean;
  successor_enrollment: boolean;
};

export default function SourceReviews({ url, workspace, companyGuid, reviews, refresh }: {
  url: string;
  workspace: string;
  companyGuid: string;
  reviews: SourceReview[];
  refresh: () => void;
}) {
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function submit(event: FormEvent<HTMLFormElement>, reviewId?: number) {
    event.preventDefault();
    if (busy || captureCommercialWorkspace() !== workspace) return;
    const form = new FormData(event.currentTarget);
    setBusy(true);
    setMessage("");
    try {
      const draft = Object.fromEntries(form);
      if (reviewId !== undefined) {
        const evidence = form.get("evidence");
        if (!(evidence instanceof File) || !evidence.size || evidence.size > 64 * 1024 * 1024) {
          setMessage("Select the independent evidence file. Maximum size is 64 MiB.");
          return;
        }
        const bytes = new Uint8Array(await crypto.subtle.digest("SHA-256", await evidence.arrayBuffer()));
        const evidenceDigest = Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
        if (captureCommercialWorkspace() !== workspace) return;
        await api.post(url, {
          action: "record_source_review", request: reviewId, finding: draft.finding, note: draft.note,
          evidence_digest: evidenceDigest,
          ...(draft.finding === "split_verified" && draft.starting_from && draft.predecessor_books_from ? {
            successor: {starting_from: draft.starting_from, predecessor_books_from: draft.predecessor_books_from,
              ...(draft.predecessor_starting_from ? {predecessor_starting_from: draft.predecessor_starting_from} : {})},
          } : {}),
        }, commercialRequest(workspace));
      } else {
        await api.post(url, {action: "request_source_review", company_guid: companyGuid, ...draft},
          commercialRequest(workspace));
      }
      setMessage(reviewId === undefined ? "Source review requested." : "Independent finding saved.");
      refresh();
    } catch {
      setMessage("Source review could not be saved. Check the current workspace and required evidence.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <details className="space-y-3 rounded border p-3">
      <summary className="cursor-pointer font-semibold">Review a split, restore or copy</summary>
      <p className="text-sm">Use this when Tally reports the same company GUID for two data folders. Sync access requires separate approval.</p>
      <form className="grid gap-2" onSubmit={(event) => void submit(event)}>
        <label>Purpose <select name="purpose" className="rounded border p-1">
          {Object.entries(purposes).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select></label>
        <label>Exact Tally name <input name="name" required maxLength={200} className="block w-full rounded border px-2 py-1" /></label>
        <label>Local company data folder <input name="data_directory" required maxLength={500}
          className="block w-full rounded border px-2 py-1" /></label>
        <label>Books From <input name="books_from" type="date" required className="rounded border px-2 py-1" /></label>
        <button type="submit" disabled={busy} className="justify-self-start rounded border px-3 py-2">Request source review</button>
      </form>
      {reviews.length > 0 && <ul className="divide-y">
        {reviews.map((review) => <li key={review.id} className="space-y-2 py-2">
          <p className="font-medium">{review.candidate.name} · {purposes[review.candidate.purpose]}</p>
          <p className="break-all text-sm">{review.candidate.data_directory} · Books From {review.candidate.books_from}</p>
          <p>{review.finding ? findings[review.finding] : "Awaiting independent review"}</p>
          {review.successor_enrollment && <p>Enroll this company from the Windows connector using administrator sign-in.</p>}
          {review.note && <p className="text-sm">{review.note}</p>}
          {review.can_review && <form className="grid gap-2" onSubmit={(event) => void submit(event, review.id)}>
            <label>Finding <select name="finding" defaultValue="unresolved" className="rounded border p-1">
              {Object.entries(findings).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
            </select></label>
            <label>Independent evidence file <input type="file" name="evidence" required className="block" /></label>
            <p className="text-sm">The file stays on this device. StockFlow records its SHA-256.</p>
            <label>Review notes <textarea name="note" maxLength={500} required className="block w-full rounded border p-2" /></label>
            {review.candidate.purpose === "successor" && <fieldset className="grid gap-2">
              <legend>Enroll a verified split on a qualified Tally release</legend>
              <label>Predecessor Books From <input name="predecessor_books_from" type="date" className="rounded border px-2 py-1" /></label>
              <label>Predecessor financial year beginning <input name="predecessor_starting_from" type="date" className="rounded border px-2 py-1" /></label>
              <label>Successor financial year beginning <input name="starting_from" type="date" className="rounded border px-2 py-1" /></label>
            </fieldset>}
            <button type="submit" disabled={busy} className="justify-self-start rounded border px-3 py-2">Save finding</button>
          </form>}
        </li>)}
      </ul>}
      {message && <p role="status">{message}</p>}
    </details>
  );
}

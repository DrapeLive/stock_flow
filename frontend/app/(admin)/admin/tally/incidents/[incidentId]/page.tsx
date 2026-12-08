"use client";

import Link from "next/link";
import { useParams, useRouter, useSearchParams } from "next/navigation";
import { Suspense, useLayoutEffect, useRef, useState } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import { deliveryDescription, opaqueIncidentId, useTallyRead } from "../../health";
import type { Delivery } from "../../health";

type Ack = { revision: number; operation: string; acknowledged_at: string };
type Notice = { stage: string; sequence: number; state: string; ready_at: string; policy_version: string };
type Finding = { problem: string; guidance: string; operational_effect: string | null; destination: string | null;
  entity_id: number | string; entity_type: string;
  evidence: { verification: string; as_of: string | null; reference?: Record<string, unknown> };
  source_assessment?: { problem: string; verification: string } };
type Detail = {
  incident: { id: string; state: string; reason: string; severity: string; entity_type: string; entity_id: string;
    first_detected_at: string; last_observed_at: string; historical: boolean; occurrence: number; revision: number };
  workspace: { company_id: number; workspace: string };
  finding: Finding;
  acknowledgment: Ack | null;
  can_acknowledge: boolean;
  resolution: { outcome?: string; evaluated_at?: string; source?: Record<string, string | number>; settlement_audit_id?: number } | null;
  notices: Notice[];
  delivery_status: Delivery[];
  endpoint_outcomes?: { previous: string | null; next: string | null; results: (Delivery & { pk: number; attempts: number })[] };
  results: { number: number; transition: string; observed_at: string; acknowledgment: Ack | null;
    notices: Notice[]; delivery_status: Delivery[] }[];
  next: string | null;
  previous: string | null;
};

function correctivePath(finding: Finding) {
  const id = finding.entity_id;
  if (typeof id !== "number" || !Number.isSafeInteger(id) || id < 1) return null;
  if (finding.destination === "orders" && finding.entity_type === "order") return `/admin/order/status/${id}`;
  if (finding.destination === "customers" && finding.entity_type === "customer") return `/admin/users/customers/${id}`;
  return null;
}

function DeliveryRows({ rows }: { rows: Delivery[] }) {
  return <ul className="space-y-1">{rows.map((row) => (
    <li key={JSON.stringify([row.notice__stage, row.notice__sequence, row.channel, row.state, row.failure, row.ambiguous])}>
      {deliveryDescription(row)}
    </li>
  ))}</ul>;
}

function IncidentDetail() {
  const { incidentId } = useParams<{ incidentId: string }>();
  const history = useSearchParams().get("history") === "true";
  const router = useRouter();
  const path = opaqueIncidentId.test(incidentId) ? `/api/tally/incidents/${incidentId}/` : null;
  const [page, setPage] = useState(1);
  const [endpointPage, setEndpointPage] = useState(1);
  const [refresh, setRefresh] = useState(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<{ key: string; message: string }>();
  const request = useTallyRead<Detail>(path, `page=${page}&endpoint_page=${endpointPage}${history ? "&history=true" : ""}`, refresh);
  const latestKey = useRef(request.key);
  useLayoutEffect(() => {
    latestKey.current = request.key;
    return () => { latestKey.current = ""; };
  }, [request.key]);
  const data = request.data?.incident.id === incidentId ? request.data : null;
  const readOnly = history || data?.incident.historical;

  async function act(action: "acknowledge" | "corrective") {
    if (!path || !request.scope || !request.company || !data || busy || readOnly) return;
    const current = () => latestKey.current === request.key && captureCommercialWorkspace() === request.scope;
    if (!current()) return;
    setBusy(true);
    setError(undefined);
    try {
      const options = { ...commercialRequest(request.scope), params: { company: request.company } };
      if (action === "acknowledge") {
        await api.post(`${path}acknowledgment/`, { revision: data.incident.revision }, options);
        if (current()) setRefresh((version) => version + 1);
      } else {
        const { data: fresh } = await api.get<Detail>(path, options);
        if (!current() || fresh.incident.id !== incidentId || fresh.incident.state !== "OPEN" || fresh.incident.historical
          || `${fresh.workspace.company_id}:${fresh.workspace.workspace}` !== request.scope) return;
        const target = correctivePath(fresh.finding);
        if (target) router.push(target);
      }
    } catch {
      if (current()) setError({ key: request.key, message: "The incident or your access changed. Refresh to verify the current revision." });
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="mx-auto max-w-3xl space-y-4 p-6">
      <Link className="underline" href="/admin/tally">Tally integration health</Link>
      <header className="flex items-center justify-between gap-3">
        <h1 className="text-2xl font-semibold">Tally incident</h1>
        <button type="button" onClick={() => setRefresh(refresh + 1)}>Refresh</button>
      </header>
      {error?.key === request.key && <p role="alert">{error.message}</p>}
      {data ? (
        <>
          <section className="space-y-2 rounded border p-4">
            {readOnly && <p>Historical review · read only</p>}
            <p className="font-semibold">{data.finding.problem}</p>
            <p>{data.incident.state} · {data.incident.severity} · {data.incident.reason}</p>
            <p>{data.incident.entity_type} {data.incident.entity_id} · Occurrence {data.incident.occurrence} · Revision {data.incident.revision}</p>
            {data.finding.operational_effect && <p>Operational effect · {data.finding.operational_effect}</p>}
            <p>First detected · {data.incident.first_detected_at}</p>
            <p>Last observed · {data.incident.last_observed_at}</p>
            <p>{data.incident.state === "OPEN" && !readOnly ? "Source evidence" : "Original finding evidence"} · {data.finding.evidence.verification} · {data.finding.evidence.as_of ?? "Unknown date"}</p>
            {["run_id", "mapping_id", "stock_master_id", "job_id", "audit_id", "attempt_id", "pause", "observation_audit_id"]
              .filter((name) => data.finding.evidence.reference?.[name] != null)
              .map((name) => <p key={name}>{name.replaceAll("_", " ")} · {String(data.finding.evidence.reference?.[name])}</p>)}
            {data.finding.source_assessment && <p>{data.finding.source_assessment.problem} · {data.finding.source_assessment.verification}</p>}
            {data.resolution && <div>
              <p>{data.resolution.outcome === "CLEARED" ? `Positive resolution · ${data.resolution.evaluated_at}` : "Retained resolution record · current-source proof unavailable"}</p>
              {data.resolution.settlement_audit_id && <p>Authorized settlement audit {data.resolution.settlement_audit_id}</p>}
              {data.resolution.source && <dl>{Object.entries(data.resolution.source).filter(([name]) => !name.includes("fingerprint")).map(([name, value]) => (
                <div key={name} className="flex gap-2"><dt>{name.replaceAll("_", " ")}</dt><dd>{String(value ?? "Unavailable")}</dd></div>
              ))}</dl>}
            </div>}
            <p>{data.acknowledgment ? `Acknowledged by you · ${data.acknowledgment.acknowledged_at}` : "You have not acknowledged this revision."}</p>
            {data.can_acknowledge && !readOnly && !data.acknowledgment && (
              <button className="rounded border px-3 py-2" type="button" disabled={busy} onClick={() => void act("acknowledge")}>
                Acknowledge this revision
              </button>
            )}
            {!readOnly && data.incident.state === "OPEN" && <p>{data.finding.guidance}</p>}
            {!readOnly && correctivePath(data.finding) && <button type="button" className="underline" disabled={busy} onClick={() => void act("corrective")}>Open corrective workflow</button>}
          </section>
          <section className="space-y-2 rounded border p-4">
            <h2 className="font-semibold">Notification service and scheduled notices</h2>
            {!data.delivery_status.length && <p>No endpoint outcomes for this revision.</p>}
            <DeliveryRows rows={data.delivery_status} />
            {!!data.endpoint_outcomes?.results.length && <details>
              <summary>Individual endpoint outcomes</summary>
              <ul>{data.endpoint_outcomes.results.map((row) => (
                <li key={row.pk}>{deliveryDescription({ ...row, count: 1 })} · Attempts {row.attempts}</li>
              ))}</ul>
              <div className="flex gap-4">
                <button type="button" disabled={!data.endpoint_outcomes.previous} onClick={() => setEndpointPage(endpointPage - 1)}>Previous endpoints</button>
                <button type="button" disabled={!data.endpoint_outcomes.next} onClick={() => setEndpointPage(endpointPage + 1)}>Next endpoints</button>
              </div>
            </details>}
            {data.notices.map((row) => <p key={`${row.stage}:${row.sequence}`}>{row.stage} {row.sequence} · {row.state} · {row.ready_at}</p>)}
          </section>
          <section className="space-y-2 rounded border p-4">
            <h2 className="font-semibold">Retained revisions</h2>
            {data.results.map((row) => <details key={row.number}>
              <summary>Revision {row.number} · {row.transition} · {row.observed_at}</summary>
              {row.acknowledgment && <p>Acknowledged by you · {row.acknowledgment.acknowledged_at}</p>}
              <DeliveryRows rows={row.delivery_status} />
              {row.notices.map((notice) => <p key={`${notice.stage}:${notice.sequence}`}>{notice.stage} {notice.sequence} · {notice.state}</p>)}
            </details>)}
            <div className="flex gap-4">
              <button type="button" disabled={!data.previous} onClick={() => setPage(page - 1)}>Previous</button>
              <button type="button" disabled={!data.next} onClick={() => setPage(page + 1)}>Next</button>
            </div>
          </section>
        </>
      ) : <p role="status">{request.pending ? "Verifying current workspace…" : "Incident unavailable in your authorized workspace."}</p>}
    </main>
  );
}

export default function IncidentPage() {
  return <Suspense fallback={<p role="status">Loading incident…</p>}><IncidentDetail /></Suspense>;
}

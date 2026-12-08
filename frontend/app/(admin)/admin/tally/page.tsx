"use client";

import Link from "next/link";
import { useState } from "react";
import { opaqueIncidentId, useTallyRead } from "./health";
import DevicePairing from "./DevicePairing";

type Workspace = { workspace: { company_id: number; workspace: string } };
type Overview = Workspace & {
  summary: Record<string, number>;
  coverage: { limit_per_source: number; truncated_entity_types: string[] };
  scheduling: { synchronization_status?: string[]; enrollment: string; last_authorized_contact: string; last_verified_master_publication: string;
    master: { last_attempt: string; next_due_at: string; request_state: string; retry_count: number; blocked_reason: string } } | null;
  results: { id: string; feature: string; severity: string; problem: string; guidance: string }[];
  integration_health: {
    incident_totals: Record<string, number>;
    delivery_totals: Record<string, number>;
    processing: string; notice_policy: string;
    discovery: { pending: number; lane: string | null; last_complete: string | null;
      last_evaluation: string | null; last_failure_at: string | null; unavailable_lanes: string[] };
  };
};
type Incidents = Workspace & {
  previous: string | null;
  next: string | null;
  results: { id: string; reason: string; severity: string; state: string; entity_type: string; entity_id: string;
    acknowledged: boolean }[];
};

export default function TallyHealthPage() {
  const [history, setHistory] = useState(false);
  const [severity, setSeverity] = useState("");
  const [feature, setFeature] = useState("");
  const [state, setState] = useState("");
  const [page, setPage] = useState(1);
  const [refresh, setRefresh] = useState(0);
  const filters = new URLSearchParams({ page: String(page) });
  if (history) filters.set("history", "true");
  if (severity) filters.set("severity", severity);
  if (feature) filters.set("feature", feature);
  if (state) filters.set("state", state);
  const overview = useTallyRead<Overview>("/api/tally/diagnostics/", "overview=true", refresh);
  const incidents = useTallyRead<Incidents>("/api/tally/incidents/", filters.toString(), refresh);
  const data = overview.data;
  const health = data?.integration_health;
  const schedule = data?.scheduling;
  const discovery = health?.discovery;

  return (
    <main className="mx-auto max-w-5xl space-y-6 p-6">
      <header className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="text-2xl font-semibold">Tally integration health</h1>
        <button type="button" className="rounded border px-3 py-2" onClick={() => setRefresh(refresh + 1)}>Refresh</button>
      </header>
      {overview.scope && <DevicePairing key={overview.scope} scope={overview.scope}/>}
      {data && health && discovery ? (
        <>
          <section className="grid gap-5 rounded border p-4 md:grid-cols-2">
            <div className="space-y-2">
              <h2 className="text-lg font-semibold">Persistent incidents</h2>
              <p>{health.incident_totals.blocking} blocking · {health.incident_totals.warning} warnings · {health.incident_totals.info} informational</p>
              <p>{health.incident_totals.unacknowledged_open} awaiting your acknowledgment · {health.incident_totals.acknowledged_open} acknowledged and open</p>
              <p>{health.incident_totals.resolved} resolved · {health.incident_totals.superseded_history} superseded in history</p>
              {!health.incident_totals.acknowledged_open && !health.incident_totals.unacknowledged_open && <p>No open incidents. Source evidence may still be unavailable.</p>}
              <p>Notification service · {health.delivery_totals.outstanding} waiting · {health.delivery_totals.failures} failed · {health.delivery_totals.uncertain} uncertain</p>
              {health.delivery_totals.failures > 0 && <p>Review failed endpoints and authorization in incident detail.</p>}
            </div>
            <div className="space-y-2">
              <h2 className="text-lg font-semibold">Discovery and delivery policy</h2>
              <p>Processing · {health.processing} · Reminder and escalation policy · {health.notice_policy}</p>
              <p>{discovery.pending} pending evaluations{discovery.lane && ` · Current lane ${discovery.lane}`}</p>
              <p>{discovery.last_complete ? `Last completed traversal · ${discovery.last_complete}` : "Discovery incomplete"}</p>
              {discovery.last_evaluation && <p>Latest evaluation · {discovery.last_evaluation}</p>}
              {discovery.last_failure_at && <p>Last failed evaluation · {discovery.last_failure_at}</p>}
              {!!discovery.unavailable_lanes.length && <p>Unavailable or partial evidence · {discovery.unavailable_lanes.join(", ")}</p>}
            </div>
          </section>
          <section className="space-y-2 rounded border p-4">
            <h2 className="text-lg font-semibold">Connector and scheduling</h2>
            <p>Enrollment · {schedule?.enrollment ?? "Unavailable"}</p>
            <p>Last authorized contact · {schedule?.last_authorized_contact ?? "Unknown"}</p>
            <p>Last master attempt · {schedule?.master.last_attempt ?? "Unavailable"}</p>
            <p>Last verified master publication · {schedule?.last_verified_master_publication ?? "Unavailable"}</p>
            <p>Refresh state · {schedule?.master.request_state ?? "Unavailable"} · Next eligible · {schedule?.master.next_due_at ?? "Unavailable"}</p>
            {schedule?.synchronization_status?.map(line => <p key={line}>{line}</p>)}
            {schedule?.master.blocked_reason && <p>Refresh issue · {schedule.master.blocked_reason}</p>}
            {schedule?.master.retry_count != null && <p>Retry count · {schedule.master.retry_count}</p>}
          </section>
          <details className="rounded border p-4">
            <summary className="cursor-pointer font-semibold">Live diagnostic sample · {data.summary.blocking} blocking · {data.summary.warning} warnings · {data.summary.info} informational</summary>
            <p className="mt-2">The sample evaluates up to {data.coverage.limit_per_source} candidates per source type.</p>
            {!!data.coverage.truncated_entity_types.length && <p>Limited coverage · {data.coverage.truncated_entity_types.join(", ")}</p>}
            {data.results.length ? <ul className="mt-2 space-y-2">{data.results.map((row) => (
              <li key={row.id}><strong>{row.feature} · {row.severity}</strong><p>{row.problem}</p><p>{row.guidance}</p></li>
            ))}</ul> : <p>No evaluated findings in this sample.</p>}
          </details>
        </>
      ) : <p role="status">{overview.pending ? "Loading integration health…" : "Integration health is unavailable in your authorized workspace."}</p>}
      <section className="space-y-3 rounded border p-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <h2 className="text-lg font-semibold">{history ? "Incident history" : "Current incidents"}</h2>
          <button type="button" className="underline" onClick={() => { setHistory(!history); setPage(1); }}>
            {history ? "Current incidents" : "Review incident history"}
          </button>
        </div>
        <div className="flex flex-wrap gap-3">
          {([
            ["State", state, setState, ["OPEN", "RESOLVED", "SUPERSEDED"]],
            ["Severity", severity, setSeverity, ["blocking", "warning", "info"]],
            ["Feature", feature, setFeature, ["connector", "accounting", "invoice", "financial", "fleet", "switching"]],
          ] as const).map(([label, value, update, choices]) => (
            <label key={label} className="flex items-center gap-2">{label}
              <select className="rounded border p-1" value={value}
                onChange={(event) => { update(event.target.value); setPage(1); }}>
                <option value="">All</option>
                {choices.map((choice) => <option key={choice}>{choice}</option>)}
              </select>
            </label>
          ))}
        </div>
        {incidents.data ? (
          <>
            {incidents.data.results.length ? <ul className="divide-y">
              {incidents.data.results.filter((row) => opaqueIncidentId.test(row.id)).map((row) => (
                <li className="py-3" key={row.id}>
                  <Link className="font-medium underline" href={`/admin/tally/incidents/${row.id}${history ? "?history=true" : ""}`}>{row.reason}</Link>
                  <p>{row.state} · {row.severity} · {row.entity_type} {row.entity_id}{row.acknowledged ? " · Acknowledged by you" : ""}</p>
                </li>
              ))}
            </ul> : <p>No incidents in this selection.</p>}
            <div className="flex gap-4">
              <button type="button" disabled={!incidents.data.previous} onClick={() => setPage(page - 1)}>Previous</button>
              <button type="button" disabled={!incidents.data.next} onClick={() => setPage(page + 1)}>Next</button>
            </div>
          </>
        ) : <p role="status">{incidents.pending ? "Loading incidents…" : "Incidents are unavailable in your authorized workspace."}</p>}
      </section>
    </main>
  );
}

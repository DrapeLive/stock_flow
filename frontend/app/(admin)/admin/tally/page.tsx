"use client";

import Link from "next/link";
import { useState } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";
import FinancialPanel from "@/components/pages/agent/FinancialPanel";
import PinDeleteDialog from "@/components/ui/pinDeleteDialog";
import { opaqueIncidentId, useTallyRead } from "./health";
import DevicePairing from "./DevicePairing";
import InvoiceSetup from "./InvoiceSetup";
import SupplierPayables from "./SupplierPayables";
import SourceReviews, { type SourceReview } from "./SourceReviews";
import HistoricalWorkspace from "./HistoricalWorkspace";

type Workspace = { workspace: { company_id: number; workspace: string } };
type Dataset = { id: number; name: string; mode: string; status: string; source_kind?: string;
  fiscal_year_start?: string; fiscal_year_end?: string; books_from?: string;
  connection_removed?: boolean; removable_connection_id?: number;
  financial_coverage?: { from: string; to: string } | null };
type Workspaces = Workspace & { datasets: Dataset[]; switch_enabled: boolean; onboarding_enabled?: boolean };
type Onboarding = Workspace & {
  requested: boolean;
  automatic?: boolean;
  automatic_pending?: boolean;
  initial_sync?: {status: string; error: string; received_batches: number; expected_batches: number} | null;
  prepared: boolean;
  activation_approved: boolean;
  can_request: boolean;
  reviewer: boolean;
  revocable: boolean;
  device_enrolled?: boolean;
  sync_pause?: string | null;
  last_successful_sync?: string | null;
  masters?: { groups: number; ledgers: number; customer_ledgers: number; customers: number; suppliers?: number } | null;
  financial_coverage?: { from: string; to: string } | null;
  company_guid: string;
  connection: number;
  source_reviews: SourceReview[];
  successor?: {epoch: string; data_directory: string; books_from: string} | null;
};
const pollOnboarding = (data: Onboarding) => data.initial_sync?.status === "QUEUED"
  || data.initial_sync?.status === "CLAIMED" || (data.requested && !data.prepared)
  || (Boolean(data.automatic_pending || data.automatic)
    && !data.activation_approved && data.initial_sync?.status !== "FAILED");
type SwitchPreview = Workspace & {
  current: Dataset;
  destination: Dataset;
  archive: { customers: number; orders: number; open_orders: number; reserved_orders?: number; pending_dispatches?: number; pending_invoices?: number };
  destination_customers: number;
  destination_suppliers?: number | null;
  pending_sync?: number;
  stoppable_sync_requests?: number[];
  invoice_configuration?: string;
  fleet?: { state: string; guidance: string[] } | null;
  blockers: { code: string; count: number }[];
  blocker_guidance?: Record<string, string>;
  confirmation?: string;
  pin_required?: boolean;
  can_pause_for_switch?: boolean;
  switch_pause?: string;
  accounting_suggestions?: { matches: { field: string; name: string; status: string }[] };
};
const switchBlockers: Record<string, string> = {
  VERIFIED_LEDGER_SYNC_REQUIRED: "Run an approved ledger sync for this company before switching.",
  DESTINATION_CUSTOMER_REVIEW_REQUIRED: "Resolve customer matches before switching.",
  MANAGED_FLEET_LIFECYCLE_REQUIRED: "Complete the approved fleet handover before switching.",
  CURRENT_TALLY_LIFECYCLE_REQUIRED: "Complete the current Tally company’s handover before switching.",
  FLEET_DRAIN_REQUIRED: "Pause the current fleet and acknowledge the pause in the Windows connector after its work finishes.",
  SOURCE_FLEET_ENROLLMENT_REQUIRED: "Verify the current company’s connector enrollment before switching.",
  SOURCE_VERIFIED_MASTER_REQUIRED: "Complete the approved master sync for the current company before switching.",
  DESTINATION_FLEET_ENROLLMENT_REQUIRED: "Verify the next company’s saved connector enrollment and resolve its previous work.",
  DESTINATION_COMPANY_IDENTITY_REQUIRED: "Verify the next company’s exact Tally identity and restore its approved setup.",
  FINANCIAL_YEAR_APPROVAL_REQUIRED: "The next company needs an approved synchronization profile for this activation.",
  UNRESOLVED_INVOICE_JOB: "Review pending or uncertain Tally invoices in the current company.",
  SYNC_IN_PROGRESS: "Wait for the current sync to finish.",
  LEGACY_ARCHIVE_REQUIRED: "The existing StockFlow data needs an approved archive.",
};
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
const affectsTallyOverview = (entity: string) => ["tally_status", "financial", "invoice"].includes(entity);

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
  const [selection, setSelection] = useState<{ id: number; scope: string }>();
  const [switching, setSwitching] = useState(false);
  const [switchError, setSwitchError] = useState("");
  const [pinSwitch, setPinSwitch] = useState<{ id: number; scope: string; confirmation: string; name: string }>();
  const [pinDelete, setPinDelete] = useState<{ id: number; scope: string; name: string }>();
  const [manifest, setManifest] = useState<File>();
  const filters = new URLSearchParams({ page: String(page) });
  if (history) filters.set("history", "true");
  if (severity) filters.set("severity", severity);
  if (feature) filters.set("feature", feature);
  if (state) filters.set("state", state);
  const overview = useTallyRead<Overview>("/api/tally/diagnostics/", "overview=true", refresh, undefined, affectsTallyOverview);
  const incidents = useTallyRead<Incidents>("/api/tally/incidents/", filters.toString(), refresh);
  const workspaces = useTallyRead<Workspaces>("/api/tally/workspaces/", "", refresh);
  const selectedId = selection?.scope === workspaces.scope ? selection?.id : undefined;
  const selectedCompany = workspaces.data?.datasets?.find((dataset) => dataset.id === selectedId);
  const onboardingUrl = selectedId && workspaces.data?.onboarding_enabled && !selectedCompany?.connection_removed
    && selectedCompany?.mode === "TALLY"
    ? `/api/tally/workspaces/${selectedId}/onboarding/` : null;
  const onboarding = useTallyRead<Onboarding>(onboardingUrl, "", refresh, pollOnboarding);
  const companyReview = onboarding.data;
  const preview = useTallyRead<SwitchPreview>(
    selectedId && workspaces.data?.switch_enabled && !selectedCompany?.connection_removed ? `/api/tally/workspaces/${selectedId}/` : null,
    "", 2 * refresh + Number(Boolean(companyReview?.activation_approved)),
  );
  const data = overview.data;
  const health = data?.integration_health;
  const schedule = data?.scheduling;
  const discovery = health?.discovery;
  const switchPause = preview.data?.switch_pause;
  const stoppableSyncRequests = preview.data?.stoppable_sync_requests ?? [];

  async function switchCompany(pause = false, pin?: string) {
    const approval = pin === undefined ? undefined : pinSwitch;
    const scope = approval?.scope ?? workspaces.scope;
    const id = approval?.id ?? selectedId;
    const confirmation = approval?.confirmation ?? preview.data?.confirmation;
    if (!id || !scope || captureCommercialWorkspace() !== scope ||
        (pause ? !preview.data?.can_pause_for_switch : !confirmation)) {
      if (approval) throw new Error("The workspace changed. Review it again.");
      return;
    }
    if (!pause && !approval && preview.data?.pin_required && confirmation) {
      setPinSwitch({ id, scope, confirmation, name: preview.data.destination.name });
      return;
    }
    setSwitching(true);
    setSwitchError("");
    try {
      await api.post(`/api/tally/workspaces/${id}/`, pause ? {action: "pause_for_switch"} : {
        confirmation, archive_current: true, ...(approval ? {pin} : {}),
      }, commercialRequest(scope));
      if (pause) setRefresh((value) => value + 1);
      else window.location.reload();
    } catch (error) {
      if (approval) throw error;
      setSwitchError(pause ? "The connector fleet could not be paused. Check the latest workspace status."
        : "The company could not be switched. Review the latest workspace status and try again.");
      setRefresh((value) => value + 1);
    } finally {
      setSwitching(false);
    }
  }

  async function manageSwitch(action: { action: "resume_after_switch_pause"; pause: string }
    | { action: "stop_queued_sync"; request_ids: number[] }) {
    const scope = workspaces.scope;
    if (!selectedId || !scope || switching || captureCommercialWorkspace() !== scope) return;
    setSwitching(true);
    setSwitchError("");
    try {
      await api.post(`/api/tally/workspaces/${selectedId}/`, action, commercialRequest(scope));
    } catch {
      setSwitchError(action.action === "stop_queued_sync"
        ? "The queued sync could not be stopped. A running sync must finish before switching."
        : "The current company could not be resumed. Check the latest workspace status.");
    } finally {
      setRefresh((value) => value + 1);
      setSwitching(false);
    }
  }

  async function reviewCompany(action: "request" | "prepare" | "activate" | "revoke" | "sync") {
    const scope = workspaces.scope;
    if (!onboardingUrl || !scope || !companyReview || captureCommercialWorkspace() !== scope) return;
    setSwitching(true);
    setSwitchError("");
    try {
      const config = commercialRequest(scope);
      if (action === "sync") {
        await api.post("/api/tally/sync-requests/", { connection: companyReview.connection }, config);
      } else {
        const evidence = action === "prepare" && manifest ? JSON.parse(await manifest.text()) : {};
        await api.post(onboardingUrl, { ...evidence, action }, config);
      }
    } catch {
      setSwitchError("The company review could not be saved. Check the workspace, approval and evidence.");
    } finally {
      setSwitching(false);
      setRefresh((value) => value + 1);
    }
  }

  return (
    <main className="mx-auto max-w-5xl space-y-6 p-6">
      <PinDeleteDialog open={Boolean(pinDelete)} onClose={() => setPinDelete(undefined)}
        onConfirm={async (pin) => {
          if (!pinDelete || captureCommercialWorkspace() !== pinDelete.scope) {
            throw new Error("The active workspace changed. Open the company list again.");
          }
          await api.delete(`/api/tally/connections/${pinDelete.id}/`, {
            ...commercialRequest(pinDelete.scope), data: { pin },
          });
          setSelection(undefined);
          setRefresh((value) => value + 1);
        }} title={`Delete ${pinDelete?.name ?? "this Tally company"}?`}
        description="Remove the company from switching and stop its synchronization. Accounting history is retained."
        confirmLabel="Delete company" />
      <PinDeleteDialog open={Boolean(pinSwitch)} onClose={() => {
        setPinSwitch(undefined);
        setRefresh((value) => value + 1);
      }} onConfirm={(pin) => switchCompany(false, pin)}
        title={`Make ${pinSwitch?.name ?? "this company"} active?`}
        description="Customers and orders in your current workspace will move out of the active view. Items, stock and agents are shared."
        confirmLabel="Set as active" />
      <header className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="text-2xl font-semibold">Tally integration health</h1>
        <button type="button" className="rounded border px-3 py-2" onClick={() => setRefresh(refresh + 1)}>Refresh</button>
      </header>
      <FinancialPanel administrator />
      {workspaces.scope && <SupplierPayables key={workspaces.scope} />}
      {workspaces.data && workspaces.scope && <InvoiceSetup key={workspaces.scope} workspace={workspaces.scope} />}
      {!!workspaces.data?.datasets?.length && (
        <section className="space-y-3 rounded border p-4">
          <h2 className="text-lg font-semibold">Company workspaces</h2>
          <ul className="divide-y">
            {workspaces.data.datasets.map((dataset) => (
              <li key={dataset.id} className="flex flex-wrap items-center justify-between gap-3 py-2">
                <span>{dataset.name} · {dataset.connection_removed ? "Removed" : dataset.status === "ACTIVE" ? "Active" : dataset.status === "PREPARING" ? "Preparing" : "Historical"}
                  {dataset.fiscal_year_start && ` · ${dataset.fiscal_year_start} to ${dataset.fiscal_year_end}`}
                  {dataset.source_kind === "IN_YEAR_SPLIT" && ` · In-year cutover ${dataset.books_from}`}</span>
                {((workspaces.data?.switch_enabled && dataset.status !== "ACTIVE")
                  || dataset.connection_removed
                  || (dataset.mode === "TALLY" && workspaces.data?.onboarding_enabled)) && workspaces.scope && (
                  <button type="button" className="rounded border px-3 py-2" disabled={switching} onClick={() => {
                    setSelection({ id: dataset.id, scope: workspaces.scope! });
                    setSwitchError("");
                    setManifest(undefined);
                  }}>{dataset.connection_removed ? "Historical records" : dataset.mode === "TALLY" && workspaces.data?.onboarding_enabled
                    ? "Review company" : "Review switch"}</button>
                )}
                {dataset.removable_connection_id !== undefined && workspaces.scope && (
                  <button type="button" className="rounded border px-3 py-2 text-red-700" disabled={switching} onClick={() => {
                    if (dataset.removable_connection_id !== undefined && workspaces.scope) {
                      setPinDelete({ id: dataset.removable_connection_id, scope: workspaces.scope, name: dataset.name });
                    }
                  }}>Delete company</button>
                )}
              </li>
            ))}
          </ul>
          {!workspaces.data.switch_enabled && <p>Switching is unavailable for this workspace.</p>}
          {onboardingUrl && onboarding.pending && <p role="status">Checking company verification…</p>}
          {onboardingUrl && !onboarding.pending && !companyReview && <p role="status">
            Company verification status is unavailable. Check the Windows connector and refresh.
          </p>}
          {companyReview && (
            <div className="space-y-2 rounded border p-3" key={selectedId}>
              <h3 className="font-semibold">{selectedCompany?.name} · Company status</h3>
              {companyReview.reviewer && <p>Tally company GUID {companyReview.company_guid}</p>}
              {companyReview.successor && <p>Verified split · Books From {companyReview.successor.books_from}</p>}
              <p>Windows device · {companyReview.device_enrolled ? "Enrolled" : "Check connector setup"}</p>
              <p>{companyReview.sync_pause === "RETIREMENT" ? "Synchronization paused for company switch"
                : companyReview.sync_pause === "CREDENTIAL_REPLACEMENT" ? "Synchronization paused for connector setup"
                : companyReview.sync_pause ? "Synchronization paused for maintenance"
                : companyReview.activation_approved ? (selectedCompany?.status === "ACTIVE" ? "Ready to use" : "Ready to activate")
                : companyReview.initial_sync?.status === "COMPLETED" ? "Initial synchronization complete"
                : companyReview.automatic ? "Automatic verification approved"
                : companyReview.prepared ? "Approved for customer and ledger synchronization"
                : companyReview.automatic_pending ? "Verifying company"
                : companyReview.requested ? "Waiting for independent review" : "Company verification required"}</p>
              {companyReview.last_successful_sync && <p>Last successful sync · {new Date(companyReview.last_successful_sync).toLocaleString()}</p>}
              {companyReview.masters && <p>
                {companyReview.masters.groups} groups · {companyReview.masters.ledgers} ledgers · {selectedCompany?.status === "ACTIVE"
                  ? `${companyReview.masters.customers} linked customers`
                  : `${companyReview.masters.customer_ledgers} customer ledgers`}
                {companyReview.masters.suppliers != null && ` · ${companyReview.masters.suppliers} suppliers`}
              </p>}
              {companyReview.financial_coverage && <p>Verified financial coverage · {companyReview.financial_coverage.from} to {companyReview.financial_coverage.to}</p>}
              {companyReview.initial_sync?.status === "CLAIMED" && <p>
                Importing masters · {companyReview.initial_sync.received_batches} of {companyReview.initial_sync.expected_batches} batches
              </p>}
              {companyReview.initial_sync?.status === "FAILED" && <p role="status">{companyReview.initial_sync.error}</p>}
              {companyReview.can_request && !companyReview.requested && !companyReview.automatic_pending &&
                <button type="button" className="rounded border px-3 py-2" disabled={switching}
                  onClick={() => void reviewCompany("request")}>Request verification</button>}
              {companyReview.reviewer && companyReview.requested && !companyReview.prepared && (
                <div className="space-y-2">
                  <label className="block">Independent master manifest
                    <input type="file" className="block" accept=".json,application/json"
                      onChange={(event) => setManifest(event.target.files?.[0])} />
                  </label>
                  <button type="button" className="rounded border px-3 py-2" disabled={switching || !manifest}
                    onClick={() => void reviewCompany("prepare")}>Approve master preparation</button>
                </div>
              )}
              {companyReview.prepared && (
                <div className="flex flex-wrap gap-2">
                  {selectedCompany?.status !== "ARCHIVED" &&
                    <button type="button" className="rounded border px-3 py-2" disabled={switching}
                      onClick={() => void reviewCompany("sync")}>Request master sync</button>}
                  {companyReview.reviewer && companyReview.requested && !companyReview.activation_approved
                    && (selectedCompany?.status === "ACTIVE" || companyReview.initial_sync?.status === "COMPLETED") &&
                    <button type="button" className="rounded border px-3 py-2" disabled={switching}
                      onClick={() => void reviewCompany("activate")}>Approve activation</button>}
                </div>
              )}
              {companyReview.reviewer && companyReview.revocable &&
                <button type="button" className="rounded border px-3 py-2" disabled={switching}
                  onClick={() => void reviewCompany("revoke")}>Revoke company approval</button>}
              {onboardingUrl && workspaces.scope &&
                <SourceReviews url={onboardingUrl} workspace={workspaces.scope} companyGuid={companyReview.company_guid}
                  reviews={companyReview.source_reviews} refresh={() => setRefresh((value) => value + 1)} />}
            </div>
          )}
          {selectedCompany?.status === "ARCHIVED" && selectedCompany.mode === "TALLY" && (
            <HistoricalWorkspace key={`${workspaces.scope}:${selectedCompany.id}`} dataset={selectedCompany.id} />
          )}
          {preview.pending && <p role="status">Checking company readiness…</p>}
          {preview.data && preview.data.destination.status !== "ACTIVE" && (
            <div className="space-y-2 rounded border p-3">
              <h3 className="font-semibold">Switch to {preview.data.destination.name}</h3>
              <p>Current company · {preview.data.current.name}
                {preview.data.current.fiscal_year_start && ` · ${preview.data.current.fiscal_year_start} to ${preview.data.current.fiscal_year_end}`}</p>
              {preview.data.destination.fiscal_year_start && <p>Destination financial year · {preview.data.destination.fiscal_year_start} to {preview.data.destination.fiscal_year_end}</p>}
              <p>{preview.data.archive.customers} customers and {preview.data.archive.orders} orders remain in the current workspace.</p>
              <p>{preview.data.archive.open_orders} open orders and drafts · {preview.data.pending_sync ?? 0} pending synchronization requests</p>
              {stoppableSyncRequests.length > 0 && <button type="button" className="rounded border px-3 py-2"
                disabled={switching}
                onClick={() => void manageSwitch({ action: "stop_queued_sync", request_ids: stoppableSyncRequests })}>
                {stoppableSyncRequests.length === 1 ? "Stop queued sync" : `Stop ${stoppableSyncRequests.length} queued syncs`}
              </button>}
              {preview.data.archive.reserved_orders !== undefined && <p>
                {preview.data.archive.reserved_orders} orders with stock reserved · {preview.data.archive.pending_dispatches} awaiting dispatch · {preview.data.archive.pending_invoices} pending Tally invoices
              </p>}
              <p>{preview.data.destination_customers} customers{preview.data.destination_suppliers != null &&
                ` and ${preview.data.destination_suppliers} suppliers`} in the selected workspace.</p>
              {preview.data.destination.financial_coverage && <p>Verified financial coverage · {preview.data.destination.financial_coverage.from} to {preview.data.destination.financial_coverage.to}</p>}
              {preview.data.invoice_configuration && <p>Invoice configuration · {preview.data.invoice_configuration === "VERIFIED" ? "Verified setup" : "Review Invoice Setup"}</p>}
              {preview.data.fleet && <p>Outgoing fleet · {preview.data.fleet.state === "DRAINED" ? "Drained" : preview.data.fleet.state === "DRAIN_BLOCKED" ? "Waiting for drain" : "Active"}
                {preview.data.fleet.guidance.length ? ` · ${preview.data.fleet.guidance.join(" ")}` : ""}</p>}
              {preview.data.destination.mode === "TALLY" && <p>Physical stock and agent accounts stay shared. Review customer group assignments in the destination company.</p>}
              {!!preview.data.accounting_suggestions?.matches.length && (
                <div>
                  <h4 className="font-semibold">Accounting setup suggestions</h4>
                  <p>Review these in Invoice Setup after switching.</p>
                  <ul>{preview.data.accounting_suggestions.matches.map(({ field, name, status }, index) =>
                    <li key={`${field}-${name}-${index}`}>{field} · {name} · {status === "MATCH" ? "Matching name" :
                      status === "REVIEW" ? "Multiple matches" : "Missing in this company"}</li>)}</ul>
                </div>
              )}
              {preview.data.blockers.map(({ code }) => (
                <p key={code}>{preview.data?.blocker_guidance?.[code] ?? switchBlockers[code] ?? code.replaceAll("_", " ").toLowerCase()}</p>
              ))}
              {preview.data.can_pause_for_switch && <button type="button" className="rounded border px-3 py-2"
                disabled={switching} onClick={() => void switchCompany(true)}>Pause connector fleet</button>}
              {switchPause && <>
                <p>Resume the current company to finish pending work or return to normal operations.</p>
                <button type="button" className="rounded border px-3 py-2" disabled={switching}
                  onClick={() => void manageSwitch({ action: "resume_after_switch_pause", pause: switchPause })}>
                  Resume current company
                </button>
              </>}
              {preview.data.confirmation && (
                <button type="button" className="rounded border px-3 py-2"
                  disabled={switching} onClick={() => void switchCompany()}>{switching ? "Switching…" : "Confirm switch"}</button>
              )}
            </div>
          )}
          {switchError && <p role="alert">{switchError}</p>}
        </section>
      )}
      {overview.scope && (
        <section className="space-y-2">
          <p>To connect a device, open XL Apparals Tally Connector on Windows and sign in as an administrator.</p>
          <DevicePairing key={overview.scope} scope={overview.scope}/>
        </section>
      )}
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
          <section id="connection-status" className="space-y-2 rounded border p-4">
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

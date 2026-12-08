"use client";

import { useState } from "react";
import { api } from "@/lib/api/axios";
import { captureCommercialWorkspace, commercialRequest } from "@/lib/api/commercialWorkspace";

type Pairing = { code: string; invitation: string; expires_at: string };

export default function DevicePairing({ scope }: { scope: string }) {
  const [device, setDevice] = useState("");
  const [pairing, setPairing] = useState<Pairing | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState("");

  async function change(action: "issue" | "revoke") {
    if (captureCommercialWorkspace() !== scope) {
      setMessage("Refresh the current workspace and try again.");
      return;
    }
    setBusy(true);
    setMessage("");
    try {
      const { data } = await api.post<Pairing>("/api/tally/device-pairing/",
        { action, device: device.trim(), invitation: pairing?.invitation },
        { ...commercialRequest(scope), params: { company: scope.split(":")[0] } });
      if (captureCommercialWorkspace() === scope) setPairing(action === "issue" ? data : null);
    } catch {
      setMessage("StockFlow could not complete pairing. Check the device ID and the approved company’s fleet setup.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <details className="space-y-3 rounded border p-4">
      <summary className="cursor-pointer text-lg font-semibold">Connect Tally Device</summary>
      <label className="block text-sm font-medium">
        Device ID from the Windows connector
        <input className="mt-1 block w-full max-w-sm rounded border px-3 py-2" value={device}
          onChange={event => { setDevice(event.target.value); }} autoComplete="off" spellCheck={false} />
      </label>
      <button type="button" className="rounded border px-3 py-2" disabled={busy || device.trim().length === 0}
        onClick={() => void change("issue")}>Generate pairing code</button>
      {pairing && <div className="space-y-2">
        <p>This one-time code expires at {new Date(pairing.expires_at).toLocaleTimeString()}.</p>
        <output className="block break-all rounded bg-slate-100 p-2 font-mono text-slate-900">{pairing.code}</output>
        <button type="button" className="rounded border px-3 py-2" disabled={busy}
          onClick={() => void change("revoke")}>Revoke code or unstarted setup</button>
      </div>}
      {message && <p role="status">{message}</p>}
    </details>
  );
}

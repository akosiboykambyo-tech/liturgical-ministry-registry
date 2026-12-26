"use client";
import { useCallback, useEffect, useState } from "react";
import { registryV2Rpc } from "@/lib/registry-v2-client";
import { IDENTITY_PROOFS } from "@/lib/registry-v2-investigation";
import { todayInManila } from "@/lib/registration-validity";

type Decided = { case_id: string; decided_at: string; first_name: string; last_name: string; parish: string; decision: string;
  decided_own_submission: boolean | null; from_parish: string | null; to_parish: string | null; transferred_on: string | null; parish_contacts: { parish: string; contact: string; contacted_on: string }[] | null;
  identity_proof: keyof typeof IDENTITY_PROOFS | null; priest_name: string | null; priest_recommended_on: string | null;
  approval_reference: string | null; approved_on: string | null; reason: string | null; uid: string | null };
const PAGE = 50;
const decisions: Record<string, string> = { same_person: "Same person", different_person: "Different person",
  approve_identity_change: "Correction approved", approve_transfer: "Parish transfer", discard: "Discarded entry", reviewed: "Decided by a separate reviewer" };

/** Monthly check of decided cases. Read-only. */
export function RegistryV2Decided() {
  const [month, setMonth] = useState(() => todayInManila().slice(0, 7));
  const [offset, setOffset] = useState(0);
  const [rows, setRows] = useState<Decided[] | null>(null);
  const [error, setError] = useState("");
  const load = useCallback(async () => {
    setRows(null); setError("");
    if (!/^\d{4}-\d{2}$/.test(month)) { setRows([]); return; }
    const data = await registryV2Rpc<Decided[]>("registry_list_decided_cases_v2", { p_month: month + "-01", p_limit: PAGE, p_offset: offset });
    if (!Array.isArray(data)) throw new Error("Unexpected decided-case list.");
    setRows(data);
  }, [month, offset]);
  useEffect(() => { load().catch(e => setError(e instanceof Error ? e.message : "Decided cases unavailable.")); }, [load]);
  return <div className="space-y-3">
    <label className="block text-sm">Month<input type="month" className="mt-1 block min-h-[44px] border p-2" value={month} onChange={e => { setMonth(e.target.value); setOffset(0); }} /></label>
    {error && <p role="alert" className="border-l-2 border-red-700 bg-red-50 p-3 text-sm">{error}</p>}
    {!rows && !error && <p role="status" className="text-sm text-muted-foreground">Loading decided cases…</p>}
    {rows?.length === 0 && <p className="text-sm text-muted-foreground">No cases were decided in this month.</p>}
    <ul className="space-y-3">{rows?.map(r => <li key={r.case_id} className="space-y-1 border p-3 text-sm">
      <p className="font-semibold">{r.first_name} {r.last_name} · {r.parish}</p>
      <p>{decisions[r.decision] ?? r.decision}{r.uid ? ` · ${r.uid}` : ""} · {new Date(r.decided_at).toLocaleDateString("en-PH", { timeZone: "Asia/Manila", dateStyle: "medium" })}</p>
      {r.from_parish && <p>Parish: {r.from_parish} → {r.to_parish}{r.transferred_on ? `, moved ${r.transferred_on}` : ""}</p>}
      {r.approval_reference && <p>Commission approval: {r.approval_reference}, {r.approved_on}</p>}
      {r.priest_name && <p>Recommended by: {r.priest_name}, {r.priest_recommended_on}</p>}
      {r.identity_proof && <p>Proof: {IDENTITY_PROOFS[r.identity_proof]}</p>}
      {r.parish_contacts?.map(c => <p key={c.parish}>Contacted {c.parish}: {c.contact}, {c.contacted_on}</p>)}
      {r.reason && <p className="break-words">Reason: {r.reason}</p>}
      {r.decided_own_submission !== null && <p className="text-muted-foreground">{r.decided_own_submission ? "Submitted and decided by the same administrator" : "Submitted and decided by different administrators"}</p>}
    </li>)}</ul>
    <div className="flex gap-2">
      {offset > 0 && <button type="button" className="min-h-[44px] border border-[#890022] px-4 text-sm text-[#890022]" onClick={() => setOffset(offset - PAGE)}>Previous</button>}
      {rows?.length === PAGE && <button type="button" className="min-h-[44px] border border-[#890022] px-4 text-sm text-[#890022]" onClick={() => setOffset(offset + PAGE)}>Next</button>}
    </div>
  </div>;
}

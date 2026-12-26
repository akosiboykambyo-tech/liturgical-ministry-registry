"use client";
import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { RegistryV2Decided } from "@/components/registry-v2-decided";
import { RegistryV2Exceptions } from "@/components/registry-v2-exceptions";
import { registryV2Rpc, RegistryV2Error } from "@/lib/registry-v2-client";
import { emptyInvestigation, IDENTITY_PROOFS, investigationGaps, investigationPayload, type InvestigationDraft } from "@/lib/registry-v2-investigation";
import { todayInManila } from "@/lib/registration-validity";

type QueueItem = { case_id: string; status: string; version: number; first_name: string; last_name: string; parish: string };
type Identity = { member_id: string; first_name: string; last_name: string; parish: string; uid?: string };
type Case = { case_id: string; status: string; version: number; source: string; operation: string; submitted_at: string; submitted_by_you: boolean;
  incoming: { first_name: string; last_name: string; parish: string; ministries?: string[] }; candidates: Identity[]; subject?: Identity | null;
  required_parishes: string[]; history: { action: string; at: string; reason: string | null }[] };
type Decision = "hold" | "same_person" | "different_person" | "approve_identity_change" | "approve_transfer" | "refer_transfer" | "discard" | "escalate_legacy";
const label = (value: string) => value.replaceAll("_", " ");
const button = "min-h-[44px] border border-[#890022] px-4 py-2 text-sm font-medium text-[#890022] disabled:opacity-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]";
const field = "mt-1 block min-h-[44px] w-full border p-2";
const investigated = (d: Decision) => d === "same_person" || d === "different_person" || d === "approve_identity_change" || d === "approve_transfer";

export function RegistryV2Review({ onBusy }: { onBusy: (busy: boolean) => void }) {
  const [view, setView] = useState<"queue" | "decided" | "exceptions">("queue");
  const [queue, setQueue] = useState<QueueItem[]>([]);
  const [detail, setDetail] = useState<Case | null>(null);
  const [decision, setDecision] = useState<Decision>("hold");
  const [target, setTarget] = useState("");
  const [reason, setReason] = useState("");
  const [movedOn, setMovedOn] = useState("");
  const [draft, setDraft] = useState<InvestigationDraft>(emptyInvestigation);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const flight = useRef(false);
  const key = useRef<{ body: string; id: string } | null>(null);
  const refresh = useCallback(async (after: string | null = null) => {
    const q = await registryV2Rpc<QueueItem[]>("registry_list_identity_reviews_v2", { p_limit: 50, p_after: after });
    if (!Array.isArray(q)) throw new Error("Unexpected review queue.");
    setQueue(q);
  }, []);
  useEffect(() => { refresh().catch(e => setError(e.message)); }, [refresh]);
  async function run(work: () => Promise<void>) {
    if (flight.current) return;
    flight.current = true; setBusy(true); onBusy(true); setError(""); setNotice("");
    try { await work(); }
    catch (e) {
      setError(e instanceof RegistryV2Error && e.code === "22023" ? "Not recorded. A step is missing or no longer valid. Reopen the case and check each step."
        : e instanceof Error ? e.message : "Operation not confirmed.");
    }
    finally { flight.current = false; setBusy(false); onBusy(false); }
  }
  async function open(id: string) {
    setDetail(null); setDecision("hold"); setTarget(""); setReason(""); setMovedOn(""); setDraft(emptyInvestigation()); key.current = null;
    const c = await registryV2Rpc<Case>("registry_get_identity_review_v2", { p_case_id: id });
    if (c.status === "not_found" || !c.incoming || !Array.isArray(c.candidates) || !Array.isArray(c.required_parishes)) throw new Error("Review case unavailable.");
    setDetail(c);
  }
  const update = (change: Partial<InvestigationDraft>) => setDraft(old => ({ ...old, ...change }));
  const legacy = detail?.source === "legacy";
  const referred = detail?.status === "referred";
  const openCase = detail?.status === "pending" || referred;
  const memberIds = detail?.candidates.map(p => p.member_id) ?? [];
  const today = todayInManila();
  const gaps = detail && investigated(decision)
    ? investigationGaps(draft, detail.required_parishes, memberIds, todayInManila(new Date(detail.submitted_at)), today) : [];
  const newRegistration = detail?.operation === "create";
  const needsTarget = decision === "same_person" || (decision === "approve_transfer" && newRegistration);
  if (needsTarget && !target) gaps.unshift("Choose the existing member");
  if (decision === "approve_transfer" && !(/^\d{4}-\d{2}-\d{2}$/.test(movedOn) && movedOn <= today)) gaps.push("The date the member moved to the new parish");
  if (reason.trim().length < 12) gaps.push("A short reason (at least 12 characters)");
  const parishKey = (value: string) => value.trim().replace(/\s+/g, " ").toLowerCase();
  const sameParish = detail?.candidates.filter(p => parishKey(p.parish) === parishKey(detail.incoming.parish)) ?? [];
  const otherParish = detail?.candidates.filter(p => !sameParish.includes(p)) ?? [];
  const targets = decision === "approve_transfer" ? otherParish : sameParish;
  const parishChange = !!detail?.subject && parishKey(detail.subject.parish) !== parishKey(detail.incoming.parish);
  async function submit() {
    if (!detail || !openCase || gaps.length) return;
    const base = { p_case_id: detail.case_id, p_expected_version: detail.version, p_reason: reason.trim() };
    const [rpc, args] = decision === "escalate_legacy" ? ["registry_escalate_legacy_case_v2", base] as const
      : legacy ? ["registry_resolve_identity_review_with_evidence_v2", { ...base, p_decision: decision, p_target_candidate_id: null, p_evidence: null }] as const
      : ["registry_decide_identity_case_v2", { ...base, p_decision: decision, p_target_candidate_id: needsTarget ? target : null,
          p_investigation: investigated(decision) ? { ...investigationPayload(draft, detail.required_parishes, memberIds),
            ...(decision === "approve_transfer" ? { transferred_on: movedOn } : {}) } : null }] as const;
    const serialized = JSON.stringify([rpc, args]);
    if (key.current?.body !== serialized) key.current = { body: serialized, id: crypto.randomUUID() };
    const requestId = key.current.id;
    await run(async () => {
      const result = await registryV2Rpc<{ status: string; uid?: string }>(rpc, { p_request_id: requestId, ...args });
      await refresh();
      if (["resolved", "discarded", "awaiting_supervisor"].includes(result.status)) setDetail(null);
      else await open(detail.case_id);
      setNotice(result.status === "stale" || result.status === "stale_subject"
        ? "Not decided yet. A possible match changed, so please check the case again."
        : "Recorded: " + label(result.status) + (result.uid ? ". Registry ID: " + result.uid : "") + ".");
    });
  }
  if (view === "exceptions") return <div className="space-y-3"><button className={button} type="button" disabled={busy} onClick={() => { setView("queue"); void run(async () => { await refresh(); }); }}>Back to Identity Review</button><RegistryV2Exceptions onBusy={value => { setBusy(value); onBusy(value); }} onCase={id => { setView("queue"); void run(() => open(id)); }} /></div>;
  return <section className="space-y-4 border border-[#E3D7DA] border-t-2 border-t-[#890022] bg-white p-4 sm:p-5">
    <h2 className="text-lg font-semibold">{view === "decided" ? "Decided cases" : "Identity Review"}</h2>
    <div className="flex flex-wrap gap-2">
      <button type="button" className={button} disabled={busy} onClick={() => { setDetail(null); setView(view === "decided" ? "queue" : "decided"); }}>{view === "decided" ? "Back to open cases" : "Decided cases"}</button>
      {view === "queue" && <button type="button" className={button} disabled={busy} onClick={() => setView("exceptions")}>Legacy and import exceptions</button>}
    </div>
    {view === "decided" ? <RegistryV2Decided /> : <>
    <p className="text-sm text-muted-foreground">These registrations are on hold because a similar name is already recorded. Investigate before deciding. A matching name alone is never enough.</p>
    {error && <p role="alert" className="border-l-2 border-red-700 bg-red-50 p-3 text-sm">{error}</p>}
    {notice && <p role="status" className="border-l-2 border-[#0B7069] bg-[#EAF5F1] p-3 text-sm">{notice}</p>}
    <div className="flex flex-wrap gap-2"><button type="button" className={button} disabled={busy} onClick={() => run(async () => { await refresh(); })}>Refresh queue</button>{queue.length === 50 && <button type="button" className={button} disabled={busy} onClick={() => run(async () => { await refresh(queue[queue.length - 1].case_id); })}>Next 50 cases</button>}</div>
    {queue.length === 0 && <p className="text-sm text-muted-foreground">No open cases.</p>}
    <ul className="max-h-64 divide-y overflow-auto border">{queue.map(q => <li key={q.case_id}><button type="button" disabled={busy} data-case={q.case_id} aria-pressed={detail?.case_id === q.case_id} onClick={() => run(() => open(q.case_id))} className="flex min-h-[44px] w-full flex-wrap justify-between gap-2 p-3 text-left text-sm hover:bg-[#FBF4F5] aria-pressed:bg-[#F8F1F3]"><span>{q.first_name} {q.last_name} · {q.parish}</span><span>{q.status === "referred" ? "Transfer pending" : "On hold"}</span></button></li>)}</ul>
    {detail && <div className="space-y-4 border-t pt-4">
      <div><h3 className="font-semibold">{detail.incoming.first_name} {detail.incoming.last_name}</h3>
        <p className="text-sm">{detail.incoming.parish} · {detail.operation === "create" ? "New registration" : parishChange ? "Parish change requested" : "Correction to an existing record"}{detail.submitted_by_you ? " · Submitted by you" : ""}</p>
        <p className="break-all text-xs text-muted-foreground">Case {detail.case_id}</p></div>
      {detail.subject && <p className="text-sm">Current record: {detail.subject.first_name} {detail.subject.last_name} · {detail.subject.parish}</p>}
      <div className="space-y-2"><p className="text-sm font-medium">Possible matches</p>
        {detail.candidates.length === 0 && <p className="text-sm text-muted-foreground">No existing member matches. Another open case has a similar name.</p>}
        {detail.candidates.map(p => <div key={p.member_id} className="border p-3 text-sm">
          <Link href={"/admin/members/" + encodeURIComponent(p.member_id)} target="_blank" rel="noopener noreferrer" className="font-semibold text-[#890022] underline">{p.first_name} {p.last_name} · {p.parish} (opens record)</Link>
          {investigated(decision) && <label className="mt-2 flex min-h-[44px] items-center gap-2"><input type="checkbox" disabled={busy} checked={draft.compared.includes(p.member_id)} onChange={e => update({ compared: e.target.checked ? [...draft.compared, p.member_id] : draft.compared.filter(x => x !== p.member_id) })} />I compared this record</label>}
        </div>)}</div>
      {openCase && <>
        <label className="block text-sm">Decision<select aria-label="Decision" className={field} value={decision} disabled={busy} onChange={e => { setDecision(e.target.value as Decision); setTarget(""); }}>
          <option value="hold">Keep on hold — not enough proof yet</option>
          {legacy && <option value="escalate_legacy">Escalate to independent supervisor</option>}
          {!legacy && !referred && detail.operation === "create" && <><option value="different_person">Different person — register with a new ID</option><option value="same_person" disabled={sameParish.length === 0}>Same person, same parish — keep the existing ID</option></>}
          {!legacy && newRegistration && otherParish.length > 0 && <option value="approve_transfer">Same person, moved parish — complete the transfer</option>}
          {!legacy && !newRegistration && parishChange && <option value="approve_transfer">Moved parish — complete the transfer</option>}
          {!legacy && !newRegistration && <option value="approve_identity_change">{parishChange ? "Parish was entered wrongly — correct it" : "Approve this correction"}</option>}
          {!referred && newRegistration && <option value="refer_transfer">Possible transfer — waiting for confirmation</option>}
          {!legacy && <option value="discard">Discard — entered by mistake</option>}
        </select></label>
        {decision === "approve_transfer" && <><p className="border-l-2 border-[#0B7069] bg-[#EAF5F1] p-3 text-sm">The member keeps the same Registry ID, ministries and validity dates. {detail.incoming.parish} becomes the main parish. If they still serve in both parishes, keep the case on hold: a second parish cannot be recorded yet.</p>
          <label className="block text-sm">Date the member moved<input type="date" max={today} className={field} value={movedOn} disabled={busy} onChange={e => setMovedOn(e.target.value)} /></label></>}
        {needsTarget && <label className="block text-sm">Existing member<select aria-label="Existing member" className={field} value={target} disabled={busy} onChange={e => setTarget(e.target.value)}><option value="">Select the member</option>{targets.map(p => <option key={p.member_id} value={p.member_id}>{p.first_name} {p.last_name} · {p.parish}{p.uid ? " · " + p.uid : ""}</option>)}</select></label>}
        {investigated(decision) && <fieldset disabled={busy} className="space-y-4 border p-3 sm:p-4"><legend className="px-1 text-sm font-semibold">Investigation record</legend>
          <p className="text-sm text-muted-foreground">Record what you checked. Do not enter ID numbers, or legal or private matters.</p>
          {detail.required_parishes.map(parish => { const c = draft.contacts[parish] ?? { contact: "", contacted_on: "" }; const set = (change: Partial<typeof c>) => update({ contacts: { ...draft.contacts, [parish]: { ...c, ...change } } }); return <div key={parish} className="grid gap-3 sm:grid-cols-2">
            <label className="text-sm">Person contacted in {parish}<input className={field} maxLength={160} value={c.contact} onChange={e => set({ contact: e.target.value })} /></label>
            <label className="text-sm">Date contacted, {parish}<input type="date" max={today} className={field} value={c.contacted_on} onChange={e => set({ contacted_on: e.target.value })} /></label></div>; })}
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="text-sm">Proof of identity<select aria-label="Proof of identity" className={field} value={draft.identity_proof} onChange={e => update({ identity_proof: e.target.value })}><option value="">Select what you checked</option>{Object.entries(IDENTITY_PROOFS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
            <label className="text-sm">Date identity was confirmed<input type="date" max={today} className={field} value={draft.identity_confirmed_on} onChange={e => update({ identity_confirmed_on: e.target.value })} /></label>
            <label className="text-sm">Recommending parish priest<input className={field} maxLength={160} value={draft.priest_name} onChange={e => update({ priest_name: e.target.value })} /></label>
            <label className="text-sm">Date of recommendation<input type="date" max={today} className={field} value={draft.priest_recommended_on} onChange={e => update({ priest_recommended_on: e.target.value })} /></label>
            <label className="text-sm">Commission approval reference<input className={field} maxLength={160} value={draft.approval_reference} onChange={e => update({ approval_reference: e.target.value })} /></label>
            <label className="text-sm">Date of Commission approval<input type="date" max={today} className={field} value={draft.approved_on} onChange={e => update({ approved_on: e.target.value })} /></label>
          </div></fieldset>}
        <label className="block text-sm">Reason<textarea className="mt-1 block w-full border p-2" rows={3} maxLength={500} value={reason} disabled={busy} onChange={e => setReason(e.target.value)} /></label>
        {gaps.length > 0 && <div className="border-l-2 border-[#890022] bg-[#FBF4F5] p-3 text-sm"><p className="font-medium">Still needed</p><ul className="list-disc pl-5">{gaps.map(g => <li key={g}>{g}</li>)}</ul></div>}
        <button className={button} type="button" disabled={busy || gaps.length > 0} onClick={submit}>Record decision</button>
      </>}
      {detail.history?.length > 0 && <details className="text-sm"><summary className="cursor-pointer py-2 font-medium">Case history</summary><ul className="space-y-1">{detail.history.map((h, i) => <li key={i} className="break-words">{new Date(h.at).toLocaleDateString("en-PH", { timeZone: "Asia/Manila", dateStyle: "medium" })} · {label(h.action)}{h.reason ? ": " + h.reason : ""}</li>)}</ul></details>}
    </div>}</>}
  </section>;
}

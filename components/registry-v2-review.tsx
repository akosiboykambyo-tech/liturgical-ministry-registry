"use client";
import Link from "next/link";
import { useCallback, useEffect, useRef, useState } from "react";
import { RegistryV2Exceptions } from "@/components/registry-v2-exceptions";
import { registryV2Rpc } from "@/lib/registry-v2-client";

type QueueItem = { case_id: string; status: string; version: number };
type Identity = { member_id: string; first_name: string; last_name: string; parish: string; uid?: string };
type Case = QueueItem & { source: string; operation: string; incoming: {first_name: string; last_name: string; parish: string; ministries?: string[]}; candidates?: Identity[]; subject?: Identity; target_member_id?: string };
type Option = { member_id: string; assignment_id: string; fingerprint: string; source: string };
type Decision = "escalate_legacy" | "hold" | "refer_transfer" | "same_person" | "approve_identity_change" | "discard";
type Selection = { assignment_id: string; disposition: string };
const label = (value: string) => value.replaceAll("_", " ");
const button = "border border-[#890022] px-4 py-2 text-sm font-medium text-[#890022] disabled:opacity-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]";

export function RegistryV2Review({onBusy}: {onBusy: (busy:boolean)=>void}) {
  const [exceptions,setExceptions]=useState(false);
  const [incomingRefs,setIncomingRefs]=useState<{receipt_id:string;source_kind:string;expires_at:string}[]>([]);
  const [queue,setQueue]=useState<QueueItem[]>([]);
  const [detail,setDetail]=useState<Case|null>(null);
  const [options,setOptions]=useState<Option[]>([]);
  const [decision,setDecision]=useState<Decision>("hold");
  const [target,setTarget]=useState("");
  const [reason,setReason]=useState("");
  const [selected,setSelected]=useState<Record<string,Selection>>({});
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [notice,setNotice]=useState("");
  const flight=useRef(false);
  const key=useRef<{body:string;id:string}|null>(null);
  const refresh=useCallback(async(after: string|null=null)=>{
    const q=await registryV2Rpc<QueueItem[]>("registry_list_identity_reviews_v2",{p_limit:50,p_after:after});
    if(!Array.isArray(q)) throw new Error("Unexpected review queue.");
    setQueue(q);
  },[]);
  useEffect(()=>{refresh().catch(e=>setError(e.message));},[refresh]);
  async function run(work:()=>Promise<void>) {
    if(flight.current)return;
    flight.current=true;setBusy(true);onBusy(true);setError("");setNotice("");
    try{await work();}catch(e){setError(e instanceof Error?e.message:"Operation not confirmed.");}
    finally{flight.current=false;setBusy(false);onBusy(false);}
  }
  async function open(id:string) {
    setDetail(null);setIncomingRefs([]);setOptions([]);setSelected({});setDecision("hold");setTarget("");setReason("");key.current=null;
    const c=await registryV2Rpc<Case>("registry_get_identity_review_v2",{p_case_id:id});
    if(c.status==="not_found" || !c.incoming)throw new Error("Review case unavailable.");
    setDetail(c);
    if(c.candidates) {
      const e=await registryV2Rpc<{status:string;options:Option[]}>("registry_get_review_evidence_options_v2",{p_case_id:id,p_expected_version:c.version});
      if(e.status==="found" && Array.isArray(e.options))setOptions(e.options);
      else setNotice("Review evidence is stale. Reopen the case.");
      if(c.source!=="legacy" && c.operation==="create" && c.status==="pending") {
        const refs=await registryV2Rpc<{status:string;references?:{receipt_id:string;source_kind:string;expires_at:string}[]}>("registry_get_incoming_evidence_references_v2",{p_case_id:id,p_expected_version:c.version});
        if(refs.status==="found" && Array.isArray(refs.references))setIncomingRefs(refs.references);
      }
    }
  }
  const terminal=decision!=="hold"&&decision!=="refer_transfer"&&decision!=="escalate_legacy";
  const people=detail ? [...(detail.candidates??[]),...(detail.subject?[detail.subject]:[])] : [];
  const required=(id:string)=>decision==="discard"?"discard_incoming":
    decision==="approve_identity_change"&&detail?.target_member_id===id?"correct_subject":
    decision==="same_person"&&target===id?"same_person":"distinct_candidate";
  const evidence=people.map(p=>{
    const chosen=selected[p.member_id];
    const opt=options.find(o=>o.member_id===p.member_id&&o.assignment_id===chosen?.assignment_id);
    return opt&&chosen?.disposition===required(p.member_id)?{member_id:opt.member_id,assignment_id:opt.assignment_id,fingerprint:opt.fingerprint,disposition:chosen.disposition}:null;
  });
  const canDecide=!!detail?.candidates && (detail.status==="pending"||detail.status==="referred");
  const ready=canDecide && reason.trim().length>=12 && reason.trim().length<=500 &&
    (!terminal || (detail?.source!=="legacy" && people.length>0 && evidence.every(Boolean) && (decision!=="same_person"||!!target)));
  async function submit(){
    if(!detail||!ready)return;
    const body=decision==="escalate_legacy"?{p_case_id:detail.case_id,p_expected_version:detail.version,p_reason:reason.trim()}:{p_case_id:detail.case_id,p_expected_version:detail.version,p_decision:decision,p_target_candidate_id:decision==="same_person"?target:null,p_reason:reason.trim(),p_evidence:terminal?evidence:null};
    const serialized=JSON.stringify(body);
    if(key.current?.body!==serialized)key.current={body:serialized,id:crypto.randomUUID()};
    const requestId=key.current.id;
    await run(async()=>{
      const result=await registryV2Rpc<{status:string}>(decision==="escalate_legacy"?"registry_escalate_legacy_case_v2":"registry_resolve_identity_review_with_evidence_v2",{p_request_id:requestId,...body});
      await refresh();
      if(result.status==="resolved"||result.status==="awaiting_supervisor")setDetail(null);
      else await open(detail.case_id);
      setNotice("Recorded result: "+label(result.status)+".");
    });
  }
  if(exceptions)return <div className="space-y-3"><button className={button} type="button" disabled={busy} onClick={()=>{setExceptions(false);void run(async()=>{await refresh();});}}>Back to Identity Review</button><RegistryV2Exceptions onBusy={value=>{setBusy(value);onBusy(value);}} onCase={id=>{setExceptions(false);void run(()=>open(id));}}/></div>;
  return <section className="space-y-4 border border-[#E3D7DA] border-t-2 border-t-[#890022] bg-white p-4 sm:p-5">
    <div className="flex flex-wrap justify-between gap-3"><h2 className="text-lg font-semibold">Identity Review</h2><button type="button" className={button} disabled={busy} onClick={()=>setExceptions(true)}>Legacy and import exceptions</button></div>
    <p className="text-sm text-muted-foreground">Cases are saved in the Registry. Independent reviewers must inspect the existing verified records and explicitly address every candidate before a supported decision.</p>
    {error&&<p role="alert" className="border-l-2 border-red-700 bg-red-50 p-3 text-sm">{error}</p>}
    {notice&&<p role="status" className="border-l-2 border-[#0B7069] bg-[#EAF5F1] p-3 text-sm">{notice}</p>}
    <div className="flex flex-wrap gap-2"><button className={button} disabled={busy} onClick={()=>run(async()=>{await refresh();})}>Refresh queue</button>{queue.length===50&&<button className={button} disabled={busy} onClick={()=>run(async()=>{await refresh(queue[queue.length-1].case_id);})}>Next 50 cases</button>}</div>
    {queue.length===0&&<p className="text-sm text-muted-foreground">No cases in this page.</p>}
    <ul className="max-h-64 overflow-auto border divide-y">{queue.map(q=><li key={q.case_id}><button type="button" disabled={busy} aria-pressed={detail?.case_id===q.case_id} onClick={()=>run(()=>open(q.case_id))} className="flex w-full flex-wrap justify-between gap-2 p-3 text-left text-sm hover:bg-[#FBF4F5] aria-pressed:bg-[#F8F1F3]"><span className="break-all">{q.case_id}</span><span>{label(q.status)} · v{q.version}</span></button></li>)}</ul>
    {detail&&<div className="space-y-3 border-t pt-4">
      <h3 className="font-semibold">{detail.incoming.first_name} {detail.incoming.last_name}</h3>
      <p className="text-sm">{detail.incoming.parish} · {label(detail.source)} · {label(detail.status)} · version {detail.version}</p>
      {!canDecide?<p className="text-sm text-muted-foreground">This is your submission or you lack independent reviewer access. No approval is available.</p>:<>
        <p className="text-sm text-muted-foreground">Keep Separate is not available in this candidate; legacy cases with unknown provenance cannot receive terminal approval. Hold or refer cases that cannot be verified.</p>
        <label className="block text-sm">Decision<select className="mt-1 block w-full border p-2" value={decision} disabled={busy} onChange={e=>{setDecision(e.target.value as Decision);setTarget("");setSelected({});}}>
          <option value="hold">Hold for review</option>{detail.source==="legacy"&&<option value="escalate_legacy">Escalate to independent supervisor</option>}<option value="refer_transfer">Refer parish transfer</option>
          {detail.source!=="legacy"&&detail.operation==="create"&&<option value="same_person">Same person — attach missing ministry</option>}
          {detail.source!=="legacy"&&detail.operation==="identity_update"&&<option value="approve_identity_change">Approve identity correction</option>}
          {detail.source!=="legacy"&&<option value="discard">Discard incoming submission</option>}
        </select></label>
        {detail.source!=="legacy"&&detail.operation==="create"&&<div className="border p-3 text-sm"><p className="font-medium">Current attested incoming references</p>{incomingRefs.length===0?<p>No eligible references. Keep Separate remains unavailable.</p>:<ul className="space-y-1">{incomingRefs.map(r=><li className="break-all" key={r.receipt_id}>{label(r.source_kind)} · {r.receipt_id} · expires {new Date(r.expires_at).toLocaleString()}</li>)}</ul>}<p className="text-muted-foreground">References alone are not authorization to create another identity.</p></div>}
        {decision==="same_person"&&<label className="block text-sm">Existing member<select className="mt-1 block w-full border p-2" value={target} disabled={busy} onChange={e=>{setTarget(e.target.value);setSelected({});}}><option value="">Select matching member</option>{(detail.candidates??[]).map(p=><option key={p.member_id} value={p.member_id}>{p.first_name} {p.last_name} · {p.parish}</option>)}</select></label>}
        {people.map(p=><div key={p.member_id} className="space-y-2 border p-3">
          <Link href={"/admin/members/"+encodeURIComponent(p.member_id)} target="_blank" rel="noopener noreferrer" className="text-sm font-semibold underline text-[#890022]">{p.first_name} {p.last_name} — {p.parish} (open verified record)</Link>
          {terminal&&<><label className="block text-sm">Existing verified assignment<select className="mt-1 block w-full border p-2" disabled={busy} value={selected[p.member_id]?.assignment_id??""} onChange={e=>setSelected(old=>({...old,[p.member_id]:{assignment_id:e.target.value,disposition:""}}))}><option value="">Select inspected assignment</option>{options.filter(o=>o.member_id===p.member_id).map(o=><option key={o.assignment_id} value={o.assignment_id}>{o.assignment_id}</option>)}</select></label>
          <label className="block text-sm">Explicit disposition<select className="mt-1 block w-full border p-2" disabled={busy||!selected[p.member_id]?.assignment_id} value={selected[p.member_id]?.disposition??""} onChange={e=>setSelected(old=>({...old,[p.member_id]:{...old[p.member_id],disposition:e.target.value}}))}><option value="">Select only after checking evidence</option><option value={required(p.member_id)}>{label(required(p.member_id))}</option></select></label></>}
        </div>)}
        <label className="block text-sm">Review justification<textarea className="mt-1 block w-full border p-2" minLength={12} maxLength={500} value={reason} disabled={busy} onChange={e=>setReason(e.target.value)}/></label>
        <button className={button} type="button" disabled={busy||!ready} onClick={submit}>Record independent decision</button>
      </>}
    </div>}
  </section>;
}

"use client";
import {useCallback,useEffect,useRef,useState} from "react";
import {registryV2Rpc} from "@/lib/registry-v2-client";
type Cap={reviewer:boolean;legacy_supervisor:boolean;batch_supervisor:boolean};
type Legacy={flag_id:string;case_id:string|null;status:string};
type Escalation={escalation_id:string;case_id:string;case_version:number;provenance:string;status:string;reason:string;can_supervise:boolean};
type Manifest={manifest_id:string;row_count:number;summary:{not_submitted:number}};
type Recovery={recovery_id:string;manifest_id:string;status:string;reason:string;can_approve:boolean;old_owner:string;new_owner:string;requester:string};
type Action={title:string;rpc:string;args:Record<string,unknown>;needsOwner?:boolean;needsReason?:boolean};
const button="border border-[#890022] px-3 py-2 text-sm font-medium text-[#890022] disabled:opacity-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]";
const pretty=(s:string)=>s.replaceAll("_"," ");
const page={p_limit:50,p_after:null};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export function RegistryV2Exceptions({onBusy,onCase}:{onBusy:(value:boolean)=>void;onCase:(id:string)=>void}){
 const [caps,setCaps]=useState<Cap|null>(null),[flags,setFlags]=useState<Legacy[]>([]),[escalations,setEscalations]=useState<Escalation[]>([]),[manifests,setManifests]=useState<Manifest[]>([]),[recoveries,setRecoveries]=useState<Recovery[]>([]);
 const [action,setAction]=useState<Action|null>(null),[reason,setReason]=useState(""),[owner,setOwner]=useState(""),[busy,setBusy]=useState(false),[error,setError]=useState(""),[notice,setNotice]=useState("");
 const flight=useRef(false),request=useRef<{body:string;id:string}|null>(null);
 const refresh=useCallback(async()=>{
  const c=await registryV2Rpc<Cap>("registry_get_review_capabilities_v2");
  setCaps(c);
  if(!c.reviewer){setFlags([]);setEscalations([]);setManifests([]);setRecoveries([]);return;}
  const [f,e,m,r]=await Promise.all([
   registryV2Rpc<Legacy[]>("registry_list_legacy_duplicate_flags_v2",page),
   registryV2Rpc<Escalation[]>("registry_list_legacy_escalations_v2",page),
   registryV2Rpc<Manifest[]>("registry_list_recoverable_manifests_v2",page),
   registryV2Rpc<Recovery[]>("registry_list_batch_recoveries_v2",page),
  ]);
  if(![f,e,m,r].every(Array.isArray))throw new Error("Unexpected exception queue response.");
  setFlags(f);setEscalations(e);setManifests(m);setRecoveries(r);
 },[]);
 useEffect(()=>{refresh().catch(e=>setError(e.message));},[refresh]);
 async function run(work:()=>Promise<void>){
  if(flight.current)return;
  flight.current=true;setBusy(true);onBusy(true);setError("");setNotice("");
  try{await work();}catch(e){setError(e instanceof Error?e.message:"Operation unconfirmed.");}
  finally{flight.current=false;setBusy(false);onBusy(false);}
 }
 function prepare(a:Action){setAction(a);setReason("");setOwner("");request.current=null;}
 const ready=action&&(!action.needsReason||reason.trim().length>=12&&reason.trim().length<=500)&&(!action.needsOwner||uuid.test(owner.trim()));
 async function confirm(){
  if(!action||!ready)return;
  const args={...action.args,...(action.needsReason?{p_reason:reason.trim()}:{}),...(action.needsOwner?{p_new_owner:owner.trim()}:{})};
  const body=JSON.stringify([action.rpc,args]);
  if(request.current?.body!==body)request.current={body,id:crypto.randomUUID()};
  const id=request.current.id;
  await run(async()=>{
   const result=await registryV2Rpc<{status:string;case_id?:string}>(action.rpc,{p_request_id:id,...args});
   setNotice("Recorded result: "+pretty(result.status)+(result.case_id?" · Case "+result.case_id:""));
   setAction(null);request.current=null;
   await refresh();
  });
 }
 return <section className="space-y-4 border border-[#E3D7DA] bg-white p-4 sm:p-5">
  <div className="flex flex-wrap justify-between gap-3"><h2 className="text-lg font-semibold">Legacy and import exceptions</h2><button type="button" className={button} disabled={busy} onClick={()=>run(refresh)}>Refresh exceptions</button></div>
  {error&&<p role="alert" className="border-l-2 border-red-700 bg-red-50 p-3 text-sm">{error}</p>}
  {notice&&<p role="status" className="text-sm">{notice}</p>}
  {!caps?<p className="text-sm">Checking review capability…</p>:!caps.reviewer?<p className="text-sm">Independent reviewer access is required for exception queues.</p>:<>
  <p className="text-sm text-muted-foreground">Legacy supervision preserves historical records. Recovery transfers only incomplete imports whose previous owner lost Registry access. No action here closes a historical identity case.</p>
  <h3 className="font-semibold">Historical duplicate flags</h3>
  {flags.length===0&&<p className="text-sm">No flags in this page.</p>}
  {flags.map(f=><div key={f.flag_id} className="flex flex-wrap items-center justify-between gap-2 border p-3 text-sm"><span className="break-all">{f.flag_id} · {pretty(f.status)}</span>
    {f.case_id?<button className={button} disabled={busy} onClick={()=>onCase(f.case_id!)}>Open case</button>:<button className={button} disabled={busy} onClick={()=>prepare({title:"Adopt original flag without changing it",rpc:"registry_adopt_legacy_duplicate_v2",args:{p_flag_id:f.flag_id}})}>Adopt for review</button>}
  </div>)}
  {flags.length===50&&<button className={button} disabled={busy} onClick={()=>run(async()=>setFlags(await registryV2Rpc<Legacy[]>("registry_list_legacy_duplicate_flags_v2",{p_limit:50,p_after:flags[49].flag_id})))}>Next flags</button>}
  <h3 className="font-semibold">Legacy supervision</h3>
  {escalations.length===0&&<p className="text-sm">No escalations available.</p>}
  {escalations.map(e=><div key={e.escalation_id} className="space-y-2 border p-3 text-sm">
    <p className="break-all">Case {e.case_id} · {pretty(e.status)} · {pretty(e.provenance)}</p><p>{e.reason}</p><button className={button} disabled={busy} onClick={()=>onCase(e.case_id)}>Inspect case</button>
    {e.can_supervise&&<button className={button} disabled={busy} onClick={()=>prepare({title:"Record supervised hold",rpc:"registry_supervise_legacy_case_v2",args:{p_escalation_id:e.escalation_id},needsReason:true})}>Supervise hold</button>}
  </div>)}
  {escalations.length===50&&<button className={button} disabled={busy} onClick={()=>run(async()=>setEscalations(await registryV2Rpc<Escalation[]>("registry_list_legacy_escalations_v2",{p_limit:50,p_after:escalations[49].escalation_id})))}>Next escalations</button>}
  <h3 className="font-semibold">Incomplete imports eligible for recovery</h3>
  {manifests.length===0&&<p className="text-sm">No eligible imports in this page.</p>}
  {manifests.map(m=><div key={m.manifest_id} className="space-y-2 border p-3 text-sm"><p className="break-all">{m.manifest_id}</p><p>{m.row_count-m.summary.not_submitted}/{m.row_count} processed</p>
    <button className={button} disabled={busy} onClick={()=>prepare({title:"Request independent batch recovery",rpc:"registry_request_batch_recovery_v2",args:{p_manifest_id:m.manifest_id},needsOwner:true,needsReason:true})}>Request recovery</button>
  </div>)}
  {manifests.length===50&&<button className={button} disabled={busy} onClick={()=>run(async()=>setManifests(await registryV2Rpc<Manifest[]>("registry_list_recoverable_manifests_v2",{p_limit:50,p_after:manifests[49].manifest_id})))}>Next imports</button>}
  <h3 className="font-semibold">Recovery requests</h3>
  {recoveries.length===0&&<p className="text-sm">No recovery requests available.</p>}
  {recoveries.map(r=><div key={r.recovery_id} className="space-y-2 border p-3 text-sm"><p className="break-all">{r.manifest_id} · {pretty(r.status)}</p><p>{r.reason}</p><dl className="space-y-1 break-all"><div><dt className="font-medium">Previous owner</dt><dd>{r.old_owner}</dd></div><div><dt className="font-medium">Proposed replacement</dt><dd>{r.new_owner}</dd></div><div><dt className="font-medium">Requesting reviewer</dt><dd>{r.requester}</dd></div></dl>
    {r.can_approve&&<button className={button} disabled={busy} onClick={()=>prepare({title:"Approve recovery and preserve previous outcomes",rpc:"registry_approve_batch_recovery_v2",args:{p_recovery_id:r.recovery_id},needsReason:true})}>Approve recovery</button>}
  </div>)}
  {recoveries.length===50&&<button className={button} disabled={busy} onClick={()=>run(async()=>setRecoveries(await registryV2Rpc<Recovery[]>("registry_list_batch_recoveries_v2",{p_limit:50,p_after:recoveries[49].recovery_id})))}>Next recoveries</button>}
  {action&&<div className="space-y-3 border-t pt-4"><h3 className="font-semibold">{action.title}</h3>
    {action.needsOwner&&<label className="block text-sm">Replacement administrator account ID<input className="mt-1 block w-full border p-2" value={owner} disabled={busy} onChange={e=>setOwner(e.target.value)} placeholder="Authorized account UUID"/></label>}
    {action.needsReason&&<label className="block text-sm">Justification<textarea className="mt-1 block w-full border p-2" minLength={12} maxLength={500} value={reason} disabled={busy} onChange={e=>setReason(e.target.value)}/></label>}
    <div className="flex gap-2"><button type="button" className={button} disabled={busy||!ready} onClick={confirm}>Confirm recorded action</button><button type="button" className={button} disabled={busy} onClick={()=>setAction(null)}>Cancel</button></div>
  </div>}
  </>}
 </section>;
}

"use client";

import {useEffect,useRef,useState} from "react";
import {getSupabaseBrowserClient} from "@/lib/supabase/client";
import {TIME_ZONE,type EventInput,type Conflict,type AdminEvent} from "@/lib/annual-calendar";
import {DirectoryCombobox} from "@/components/calendar-filter-controls";
import {ebGaramond} from "@/app/fonts";

const button="inline-flex min-h-11 items-center justify-center border border-[#E6DADC] bg-white px-4 py-2 text-sm font-semibold transition-colors enabled:hover:border-[#970E24] enabled:hover:bg-[#FBF3F4] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] motion-reduce:transition-none disabled:opacity-50";
const field="min-h-11 min-w-0 w-full border border-[#D7CACC] bg-white px-3 py-2 text-base transition-colors hover:border-[#970E24] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#890022] motion-reduce:transition-none sm:text-sm";
const severityLabel={info:"Same-day activity",warning:"Time overlap",high:"High-priority conflict"} as const;
const severityColor={info:"#0B5C5A",warning:"#7A4E00",high:"#B00020"} as const;
const formatStamp=(stamp:string|number)=>new Intl.DateTimeFormat("en-PH",{timeZone:TIME_ZONE,dateStyle:"medium",timeStyle:"short"}).format(new Date(stamp));

export function ConflictTimeline({event,conflicts}:{event:EventInput;conflicts:Conflict[]}){
 const entries=[{id:"proposed",title:event.title,starts_at:event.starts_at,ends_at:event.ends_at,label:"Proposed activity",color:"#3A0010",all_day:event.all_day},...conflicts.map(c=>({...c,label:severityLabel[c.severity],color:severityColor[c.severity],all_day:false}))];
 const valid=entries.filter(e=>Number.isFinite(Date.parse(e.starts_at))&&Number.isFinite(Date.parse(e.ends_at))&&Date.parse(e.ends_at)>Date.parse(e.starts_at));
 if(!conflicts.length||valid.length<2)return null;
 const lo=Math.min(...valid.map(e=>Date.parse(e.starts_at))),hi=Math.max(...valid.map(e=>Date.parse(e.ends_at))),span=hi-lo;
 const pct=(n:number)=>Math.max(0,Math.min(100,(n-lo)/span*100));
 return <details className="mt-3 border border-[#E6DADC] bg-[#FBF9F9] p-3">
  <summary className="min-h-11 cursor-pointer font-semibold text-sm text-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]">Visual schedule comparison ({conflicts.length} related {conflicts.length===1?"activity":"activities"})</summary>
  <p className="mb-3 text-xs text-[#5F4A4F]">Philippine time · Bars share one time scale. End times are exclusive; touching endpoints do not overlap. The written conflict review remains authoritative.</p>
  <div className="flex justify-between gap-2 text-xs text-[#5F4A4F]"><span>{formatStamp(lo)}</span><span className="text-right">{formatStamp(hi)}</span></div>
  <div className="mt-2 space-y-3">
   {valid.map((e,i)=><div key={e.id+"-"+i}>
    <p className="break-words text-sm font-semibold">{e.title}</p>
    <p className="text-xs leading-5 text-[#5F4A4F]">{e.label} · {e.all_day?"All-day · ":""}{formatStamp(e.starts_at)} – {formatStamp(e.ends_at)}</p>
    <div aria-hidden="true" className="relative mt-1 h-4 overflow-hidden border border-[#E6DADC] bg-white">
     <span className="absolute inset-y-0" style={{left:pct(Date.parse(e.starts_at))+"%",width:(pct(Date.parse(e.ends_at))-pct(Date.parse(e.starts_at)))+"%",backgroundColor:e.color,minWidth:"1px"}}/>
    </div>
   </div>)}
  </div>
 </details>;
}

type AuditRow={id:string;event_id:string;actor_id:string;action:string;created_at:string;reason:string|null;title:string;historical_title:boolean;status:string|null;visibility:string|null;activity_level:string|null;conflict_count:number|null};
type AuditPage={rows:AuditRow[];has_more:boolean};
const actions=["create","update","publish","cancel","archive","import","override"];
export function CalendarAuditHistory({events,sessionKey}:{events:AdminEvent[];sessionKey:string}){
 const [action,setAction]=useState(""),[event,setEvent]=useState("");
 const [rows,setRows]=useState<AuditRow[]>([]),[more,setMore]=useState(false);
 const [busy,setBusy]=useState(true),[error,setError]=useState(false);
 const request=useRef(0);
 async function load(append=false){
  const n=++request.current,last=append?rows[rows.length-1]:undefined;
  setBusy(true);setError(false);
  if(!append){setRows([]);setMore(false);}
  try{
   const r=await getSupabaseBrowserClient().rpc("calendar_audit_history",{p_event:event||null,p_action:action||null,p_before_at:last?.created_at??null,p_before_id:last?.id??null,p_limit:50});
   if(n!==request.current)return;
   const data=r.data as AuditPage|null;
   if(r.error||!data||!Array.isArray(data.rows)){setError(true);setRows([]);setMore(false);return;}
   setRows(prev=>append?[...prev,...data.rows]:data.rows);setMore(data.has_more===true);
  }catch{if(n===request.current){setError(true);setRows([]);setMore(false);}}
  finally{if(n===request.current)setBusy(false);}
 }
 useEffect(()=>{void load();return()=>{request.current++;};},[action,event,sessionKey]);
 return <section className="border border-[#E6DADC] border-t-[3px] border-t-[#890022] bg-white p-4 sm:p-6" aria-labelledby="calendar-audit">
  <div className="flex flex-wrap items-start justify-between gap-3"><div><h2 id="calendar-audit" className={ebGaramond.className+" text-[28px] font-medium leading-tight sm:text-[32px]"}>Activity audit history</h2><p className="mt-1 text-sm text-[#5F4A4F]">Read-only change history across all years. The activity filter lists records in the selected calendar year.</p></div><button className={button} type="button" disabled={busy} onClick={()=>void load()}>Refresh</button></div>
  <div className="mt-4 grid gap-3 sm:grid-cols-2">
   <label className="grid min-w-0 gap-1 text-sm font-medium">Action<select className={field} value={action} onChange={e=>setAction(e.target.value)}><option value="">All actions</option>{actions.map(a=><option key={a} value={a}>{a.charAt(0).toUpperCase()+a.slice(1)}</option>)}</select></label>
   <div className="grid min-w-0 gap-1 text-sm font-medium"><span>Activity</span><DirectoryCombobox options={events.map(e=>({id:e.id,name:e.title}))} selected={event?[event]:[]} onChange={v=>setEvent(v[0]??"")} placeholder="All activities" searchPlaceholder="Search activities..." single/></div>
  </div>
  {error&&<p role="alert" className="mt-4 text-sm text-[#890022]">Audit history could not be verified. Refresh to retry.</p>}
  <p role="status" className="my-4 text-sm text-[#5F4A4F]">{busy?"Loading audit history…":rows.length+" entries loaded"}</p>
  <div className="divide-y divide-[#E6DADC] border-y border-[#E6DADC]">{rows.map(r=><article key={r.id} className="py-4">
   <div className="flex flex-wrap items-baseline justify-between gap-2"><h3 className="min-w-0 break-words font-semibold">{r.title}</h3><span className="text-xs font-semibold capitalize text-[#890022]">{r.action}</span></div>
   <p className="mt-1 text-xs text-[#5F4A4F]">{formatStamp(r.created_at)} · Philippine time{!r.historical_title?" · Current title (legacy entry)":""}</p>
   <p className="mt-1 break-all text-xs text-[#5F4A4F]">Actor ID: {r.actor_id}</p>
   {(r.status||r.visibility||r.activity_level)&&<p className="mt-1 text-sm capitalize">{[r.status,r.visibility,r.activity_level].filter(Boolean).join(" · ")}</p>}
   {r.conflict_count!==null&&<p className="mt-1 text-sm">{r.conflict_count} related scheduling entries</p>}
   {r.reason&&<p className="mt-2 whitespace-pre-wrap break-words border-l-2 border-[#890022] pl-3 text-sm"><strong>Override reason: </strong>{r.reason}</p>}
  </article>)}</div>
  {!busy&&!error&&!rows.length&&<p className="py-4 text-sm text-[#5F4A4F]">No matching audit entries.</p>}
  {more&&!error&&<button type="button" disabled={busy} onClick={()=>void load(true)} className={button+" mt-4"}>Load more history</button>}
 </section>;
}

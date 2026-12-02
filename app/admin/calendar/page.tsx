"use client";
import {useCallback,useEffect,useRef,useState,type FormEvent} from "react";
import Papa from "papaparse";
import {useAuth} from "@/lib/auth-context";
import {getSupabaseBrowserClient} from "@/lib/supabase/client";
import {CSV_HEADERS,csvToInputs,editFields,eventTime,initialFields,manilaDate,toEventInput,type AdminEvent,type BatchResult,type EventFields,type EventInput,type Ministry} from "@/lib/annual-calendar";

const field="min-h-11 w-full border border-[#CDBFC3] bg-white px-3 py-2 text-[#1E1114] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]";
const button="min-h-11 border border-[#CDBFC3] bg-white px-4 py-2 font-medium text-[#1E1114] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] disabled:opacity-50";
const primary=button+" !bg-[#890022] !text-white";
const labelClass="grid gap-1 text-sm font-medium";
type Pending={events:EventInput[];isImport:boolean;result:BatchResult};

function download(name:string,text:string){
 const url=URL.createObjectURL(new Blob([text],{type:"text/csv;charset=utf-8"}));
 const link=document.createElement("a");link.href=url;link.download=name;link.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
}
export default function AdminCalendarPage(){
 const {session,loading:authLoading}=useAuth();
 const [year,setYear]=useState(()=>Number(manilaDate(Date.now()).slice(0,4)));
 const [access,setAccess]=useState<"loading"|"granted"|"denied"|"error">("loading");
 const [events,setEvents]=useState<AdminEvent[]>([]);
 const [ministries,setMinistries]=useState<Ministry[]>([]);
 const [form,setForm]=useState<EventFields>(()=>initialFields());
 const [editId,setEditId]=useState<string|null>(null);
 const [pending,setPending]=useState<Pending|null>(null);
 const [ack,setAck]=useState(false),[reason,setReason]=useState("");
 const [busy,setBusy]=useState(false),[message,setMessage]=useState(""),[errors,setErrors]=useState<string[]>([]);
 const epoch=useRef(0);
 const fileInput=useRef<HTMLInputElement>(null);
 const refresh=useCallback(async()=>{
  const n=++epoch.current;
  setAccess("loading");setEvents([]);setMinistries([]);setPending(null);
  if(!session?.access_token){setAccess("denied");return;}
  try{
   const db=getSupabaseBrowserClient();
   const grant=await db.rpc("calendar_can_edit");
   if(n!==epoch.current)return;
   if(grant.error){setAccess("error");return;}
   if(grant.data!==true){setAccess("denied");return;}
   const result=await db.rpc("calendar_admin_snapshot",{p_year:year});
   if(n!==epoch.current)return;
   if(result.error||!result.data||!Array.isArray(result.data.events)||!Array.isArray(result.data.ministries)){setAccess("error");return;}
   setEvents(result.data.events as AdminEvent[]);setMinistries(result.data.ministries as Ministry[]);setAccess("granted");
  }catch{if(n===epoch.current)setAccess("error");}
 },[session?.access_token,year]);
 useEffect(()=>{if(!authLoading){setEditId(null);setForm(initialFields());setErrors([]);setMessage("");void refresh();}return ()=>{epoch.current++;};},[authLoading,refresh]);
 function change<K extends keyof EventFields>(key:K,value:EventFields[K]){
  setForm(prev=>({...prev,[key]:value}));setPending(null);setAck(false);setReason("");setErrors([]);setMessage("");
 }
 function beginEdit(event?:AdminEvent){
  setEditId(event?.id??null);setForm(event?editFields(event):initialFields());setPending(null);setErrors([]);setMessage("");setAck(false);setReason("");
 }
 async function review(items:EventInput[],isImport:boolean){
  setBusy(true);setErrors([]);setMessage("");setPending(null);setAck(false);setReason("");
  const n=epoch.current;
  try{
   const response=await getSupabaseBrowserClient().rpc("calendar_save_batch",{p_events:items,p_preview:true,p_import:isImport});
   if(n!==epoch.current)return;
   if(response.error||!response.data||!Array.isArray(response.data.rows)){setErrors(["Calendar validation is unavailable. No events were saved."]);return;}
   setPending({events:items,isImport,result:response.data as BatchResult});
  }catch{if(n===epoch.current)setErrors(["Unable to validate the schedule. No events were saved."]);}
  finally{setBusy(false);}
 }
 async function submitForm(e:FormEvent){
  e.preventDefault();
  try{await review([{...toEventInput(form),...(editId?{id:editId}:{})}],false);}
  catch(error){setErrors([error instanceof Error?error.message:"Invalid event"]);setPending(null);}
 }
 async function handleFile(file?:File){
  if(!file)return;
  setErrors([]);setPending(null);setMessage("");
  if(file.size>1000000){setErrors(["CSV must be at most 1 MB."]);return;}
  setBusy(true);
  try{
   const parsed=Papa.parse<string[]>(await file.text(),{skipEmptyLines:"greedy"});
   if(parsed.errors.length){setErrors(parsed.errors.map(e=>"CSV: "+e.message));return;}
   const normalized=csvToInputs(parsed.data,ministries);
   if(normalized.errors.length){setErrors(normalized.errors);return;}
   await review(normalized.events,true);
  }catch{setErrors(["Unable to read the CSV file."]);}
  finally{setBusy(false);if(fileInput.current)fileInput.current.value="";}
 }
 const conflicts=pending?.result.rows.flatMap(r=>r.conflicts)??[];
 const high=conflicts.some(c=>c.severity==="high"),warning=conflicts.some(c=>c.severity!=="info");
 async function commit(){
  if(!pending||!pending.result.valid||busy||warning&&!ack||high&&!reason.trim())return;
  setBusy(true);setErrors([]);setMessage("");
  const n=epoch.current;
  try{
   const items=pending.events.map((event,i)=>({...event,acknowledge:ack,reviewed_conflicts:pending.result.rows[i]?.reviewed_conflicts??[],override_reason:pending.result.rows[i]?.conflicts.some(c=>c.severity==="high")?reason.trim():null}));
   const response=await getSupabaseBrowserClient().rpc("calendar_save_batch",{p_events:items,p_preview:false,p_import:pending.isImport});
   if(n!==epoch.current)return;
   if(response.error||!response.data||!Array.isArray(response.data.rows)){setErrors(["Save could not be confirmed. Reload the calendar before retrying."]);return;}
   const result=response.data as BatchResult;
   if(!result.committed){
    setPending({...pending,result});setAck(false);setReason("");
    setErrors(["No records were saved. Review the updated validation results, then run validation again."]);return;
   }
   const count=items.length;
   beginEdit();await refresh();setMessage(count+" "+(count===1?"event":"events")+" saved.");
  }catch{if(n===epoch.current)setErrors(["Save could not be confirmed. Reload before retrying."]);}
  finally{setBusy(false);}
 }
 function exportCsv(){
  const name=(id:string|null)=>id?ministries.find(m=>m.id===id)?.name??id:"Office";
  const rows=events.map(e=>{const f=editFields(e);return [f.title,f.category,f.start_date,f.end_date,String(f.all_day),f.start_time,f.end_time,name(e.organizer_ministry_id),e.participating_ministries.map(name).join("|"),f.venue,f.description,f.visibility,f.internal_notes,f.import_key];});
  download("annual-calendar-"+year+".csv",Papa.unparse({fields:[...CSV_HEADERS],data:rows},{escapeFormulae:true}));
 }
 if(authLoading||access==="loading")return <p role="status" className="p-6">Checking calendar access…</p>;
 if(access!=="granted")return <section className="p-6"><h1 className="text-2xl font-semibold">Annual Calendar</h1><p role="alert" className="mt-3">{access==="denied"?"Calendar editor permission is required. Registry access alone does not grant calendar access.":"Calendar access could not be verified. Try again later."}</p><button className={button+" mt-4"} onClick={()=>void refresh()}>Retry</button></section>;
 return <main className="mx-auto max-w-6xl space-y-7 p-4 sm:p-6 text-[#1E1114]">
  <header><h1 className="text-3xl font-semibold">Annual Calendar</h1><p className="mt-2 text-sm text-[#5F4A4F]">Manage office and ministry activities. Times are in Asia/Manila; review scheduling warnings before saving.</p></header>
  <div className="flex flex-wrap items-end gap-3">
   <label className={labelClass}>Calendar year<input className={field+" max-w-[150px]"} type="number" min={2000} max={2100} value={year} onChange={e=>{const y=Number(e.target.value);if(Number.isInteger(y)&&y>=2000&&y<=2100)setYear(y);}}/></label>
   <button type="button" className={button} onClick={()=>beginEdit()} disabled={busy}>New event</button>
   <button type="button" className={button} onClick={()=>download("calendar-import-template.csv",Papa.unparse([[...CSV_HEADERS]]))}>CSV template</button>
   <button type="button" className={button} onClick={exportCsv}>Export year (includes internal fields)</button>
  </div>
  {message&&<p role="status" className="border border-[#CDBFC3] bg-white p-3">{message}</p>}
  {errors.length>0&&<div role="alert" className="border border-[#890022] bg-white p-4"><p className="font-semibold text-[#890022]">Review required</p><ul className="mt-2 list-disc space-y-1 pl-5">{errors.map((e,i)=><li key={i}>{e}</li>)}</ul></div>}
  <section className="border border-[#E6DADC] bg-white p-4 sm:p-6" aria-labelledby="calendar-editor">
   <h2 id="calendar-editor" className="text-xl font-semibold">{editId?"Edit event":"New event"}</h2>
   <form onSubmit={submitForm}><fieldset disabled={busy} className="mt-4 grid gap-4 sm:grid-cols-2">
    <label className={labelClass}>Title<input required maxLength={250} className={field} value={form.title} onChange={e=>change("title",e.target.value)}/></label>
    <label className={labelClass}>Category<input required maxLength={100} className={field} value={form.category} onChange={e=>change("category",e.target.value)} placeholder="Meeting, formation, celebration…"/></label>
    <label className={labelClass}>Start date<input required className={field} type="date" value={form.start_date} onChange={e=>change("start_date",e.target.value)}/></label>
    <label className={labelClass}>End date (inclusive for all-day)<input required className={field} type="date" value={form.end_date} onChange={e=>change("end_date",e.target.value)}/></label>
    <label className="flex items-center gap-2 text-sm font-medium sm:col-span-2"><input type="checkbox" checked={form.all_day} onChange={e=>change("all_day",e.target.checked)}/> All-day activity</label>
    {!form.all_day&&<><label className={labelClass}>Start time<input required type="time" className={field} value={form.start_time} onChange={e=>change("start_time",e.target.value)}/></label><label className={labelClass}>End time<input required type="time" className={field} value={form.end_time} onChange={e=>change("end_time",e.target.value)}/></label></>}
    <label className={labelClass}>Organizer<select className={field} value={form.organizer} onChange={e=>change("organizer",e.target.value)}><option value="">Office</option>{ministries.filter(m=>m.active||m.id===form.organizer).map(m=><option key={m.id} value={m.id}>{m.name}{!m.active?" (inactive)":""}</option>)}</select></label>
    <label className={labelClass}>Venue<input className={field} maxLength={250} value={form.venue} onChange={e=>change("venue",e.target.value)}/></label>
    <fieldset className="sm:col-span-2"><legend className="text-sm font-medium">Participating ministries</legend><div className="mt-2 grid gap-2 sm:grid-cols-2">{ministries.filter(m=>m.active||form.participating_ministries.includes(m.id)).map(m=><label className="flex items-start gap-2 text-sm" key={m.id}><input type="checkbox" className="mt-1" checked={form.participating_ministries.includes(m.id)} onChange={e=>change("participating_ministries",e.target.checked?[...form.participating_ministries,m.id]:form.participating_ministries.filter(id=>id!==m.id))}/>{m.name}</label>)}</div></fieldset>
    <label className={labelClass}>Visibility<select className={field} value={form.visibility} onChange={e=>change("visibility",e.target.value as EventFields["visibility"])}><option value="public">Public</option><option value="internal">Internal</option></select></label>
    <label className={labelClass}>Status<select className={field} value={form.status} onChange={e=>change("status",e.target.value as EventFields["status"])}>{["draft","published","cancelled","archived"].map(s=><option value={s} key={s}>{s}</option>)}</select></label>
    <label className={labelClass+" sm:col-span-2"}>Public description<textarea className={field} rows={3} maxLength={10000} value={form.description} onChange={e=>change("description",e.target.value)}/></label>
    <label className={labelClass+" sm:col-span-2"}>Internal notes (never public)<textarea className={field} rows={3} maxLength={10000} value={form.internal_notes} onChange={e=>change("internal_notes",e.target.value)}/></label>
    <div className="flex flex-wrap gap-3 sm:col-span-2"><button type="submit" className={primary} disabled={busy}>Review schedule</button><button type="button" className={button} disabled={busy} onClick={()=>beginEdit()}>Reset</button></div>
   </fieldset></form>
  </section>
  <section className="border border-[#E6DADC] bg-white p-4 sm:p-6" aria-labelledby="csv-import">
   <h2 id="csv-import" className="text-xl font-semibold">CSV bulk upload</h2>
   <p className="mt-2 text-sm leading-6 text-[#5F4A4F]">Use the template, ISO dates (YYYY-MM-DD), 24-hour times (HH:mm), exact ministry names or Office, and a pipe (|) between participating ministries. Up to 200 rows, 1 MB. Imports are saved as drafts; any invalid row blocks the batch.</p>
   <label className={labelClass+" mt-4"}>Choose CSV file<input ref={fileInput} className={field} type="file" accept=".csv,text/csv" disabled={busy} onChange={e=>void handleFile(e.target.files?.[0])}/></label>
  </section>
  {busy&&<p role="status">Processing calendar request…</p>}
  {pending&&<section className="border border-[#E6DADC] bg-white p-4 sm:p-6" aria-labelledby="calendar-review">
   <h2 id="calendar-review" className="text-xl font-semibold">Review {pending.isImport?"import":"event"}</h2>
   <p className="mt-2 text-sm">{pending.events.length} {pending.events.length===1?"entry":"entries"} · {pending.result.valid?"Validated":"Corrections required"}. No changes are saved by a preview.</p>
   <div className="mt-4 space-y-3">{pending.result.rows.map(row=><article key={row.row} className="border border-[#E6DADC] p-3"><h3 className="font-semibold">{row.row}. {pending.events[row.row-1]?.title??"Event"}</h3>{row.error&&<p className="mt-1 text-sm text-[#890022]">{row.error}</p>}{row.conflicts.length===0&&row.valid&&<p className="mt-1 text-sm">No scheduling warnings.</p>}{row.conflicts.map((c,i)=><div className="mt-2 border-l-2 border-[#CDBFC3] pl-3 text-sm" key={c.id+"-"+i}><p className="font-medium">{c.severity==="high"?"High-priority conflict":c.severity==="warning"?"Time overlap":"Same-day activity"}: {c.title}</p><p>{manilaDate(c.starts_at)} · {eventTime({...c,all_day:false})}{c.venue?" · "+c.venue:""}{c.shared_ministry?" · Shared organizer/ministry":""}{c.shared_venue?" · Shared venue":""}</p></div>)}</article>)}</div>
   {warning&&<label className="mt-4 flex items-center gap-2 text-sm font-medium"><input type="checkbox" checked={ack} onChange={e=>setAck(e.target.checked)}/> I acknowledge the overlapping activities listed above.</label>}
   {high&&<label className={labelClass+" mt-3"}>Reason for proceeding with high-priority conflicts<textarea className={field} maxLength={2000} value={reason} onChange={e=>setReason(e.target.value)} rows={3}/></label>}
   {!pending.result.valid&&<p className="mt-3 text-sm">Correct the event or CSV file, or run validation again before saving.</p>}
   <div className="mt-4 flex flex-wrap gap-3"><button className={primary} type="button" disabled={busy||!pending.result.valid||(warning&&!ack)||(high&&!reason.trim())} onClick={()=>void commit()}>{pending.isImport?"Save draft events":"Save event"}</button><button className={button} type="button" disabled={busy} onClick={()=>void review(pending.events,pending.isImport)}>Revalidate</button><button className={button} type="button" disabled={busy} onClick={()=>setPending(null)}>Close review</button></div>
  </section>}
  <section className="border border-[#E6DADC] bg-white p-4 sm:p-6" aria-labelledby="calendar-records"><h2 id="calendar-records" className="text-xl font-semibold">Activities in {year}</h2><p className="mt-2 text-sm">{events.length} records</p><div className="mt-4 space-y-3">{events.map(e=><article key={e.id} className="flex flex-wrap items-center justify-between gap-3 border border-[#E6DADC] p-3"><div><h3 className="font-semibold">{e.title}</h3><p className="text-sm text-[#5F4A4F]">{manilaDate(e.starts_at)} · {eventTime(e)} · {e.status} · {e.visibility}</p></div><button type="button" className={button} onClick={()=>{beginEdit(e);document.getElementById("calendar-editor")?.scrollIntoView({block:"start"});}} disabled={busy}>Edit</button></article>)}{events.length===0&&<p className="text-sm">No events recorded for this year.</p>}</div></section>
 </main>;
}

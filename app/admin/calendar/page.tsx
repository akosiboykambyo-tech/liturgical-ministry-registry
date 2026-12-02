"use client";
import {useCallback,useEffect,useRef,useState,type FormEvent} from "react";
import Papa from "papaparse";
import { ebGaramond } from "@/app/fonts";
import {CalendarSearch,DirectoryCombobox} from "@/components/calendar-filter-controls";
import {MultiSelectCombobox} from "@/components/multi-select-combobox";
import { Plus, ExternalLink, SlidersHorizontal } from "@/components/phosphor-icons";
import { CenteredAdminLoader } from "@/components/admin-centered-loader";
import {CalendarAuditHistory,ConflictTimeline} from "@/components/calendar-admin-review";
import {useAuth} from "@/lib/auth-context";
import {getSupabaseBrowserClient} from "@/lib/supabase/client";
import {ACTIVITY_LEVELS,LEVEL_LABELS,CSV_HEADERS,csvToInputs,editFields,eventTime,initialFields,manilaDate,toEventInput,matchesCalendarSearch,endDate,type AdminEvent,type BatchResult,type EventFields,type EventInput,type Ministry,type Parish,type ActivityLevel} from "@/lib/annual-calendar";

const field="min-h-11 min-w-0 w-full border border-[#D7CACC] bg-white px-3 py-2 text-base text-[#1E1114] transition-colors hover:border-[#970E24] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-[#890022] motion-reduce:transition-none sm:text-sm disabled:opacity-60";
const action="inline-flex min-h-11 max-w-full items-center justify-center gap-2 px-4 py-2 text-sm font-semibold transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] motion-reduce:transition-none disabled:cursor-not-allowed disabled:opacity-50";
const button=action+" border border-[#E6DADC] bg-white text-[#1E1114] enabled:hover:border-[#970E24] enabled:hover:bg-[#FBF3F4]";
const primary=action+" border border-transparent bg-[#890022] text-white enabled:hover:bg-[#6D1027]";
const labelClass="grid min-w-0 gap-1 text-sm font-medium";
const panel="border border-[#E6DADC] border-t-[3px] border-t-[#890022] bg-white p-4 sm:p-6";
const card="border border-[#E6DADC] bg-[#FBF9F9] shadow-[0_12px_24px_-20px_rgba(58,0,16,0.4)]";
const heading=ebGaramond.className+" text-[28px] font-medium leading-tight sm:text-[32px]";
const statusColor:Record<AdminEvent["status"],string>={draft:"text-[#7A4E00]",published:"text-[#0B5C5A]",cancelled:"text-[#B00020]",archived:"text-[#5F4A4F]"};
const conflictColor={info:"border-[#0B5C5A] text-[#0B5C5A]",warning:"border-[#7A4E00] text-[#7A4E00]",high:"border-[#B00020] text-[#B00020]"} as const;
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
 const [parishes,setParishes]=useState<Parish[]>([]);
 const [workspace,setWorkspace]=useState<"records"|"editor"|"csv"|"audit">("records");
 const [searchInput,setSearchInput]=useState("");
 const [search,setSearch]=useState("");
 useEffect(()=>{const t=setTimeout(()=>setSearch(searchInput),300);return()=>clearTimeout(t);},[searchInput]);
 const [statusFilter,setStatusFilter]=useState<string[]>([]);
 const [levelFilter,setLevelFilter]=useState<string[]>([]);
 const [monthFilter,setMonthFilter]=useState("");
 const [parishFilter,setParishFilter]=useState<string[]>([]);
 const [ministryFilter,setMinistryFilter]=useState<string[]>([]);
 const [yearInput,setYearInput]=useState(String(year));
 const [form,setForm]=useState<EventFields>(()=>initialFields());
 const [editId,setEditId]=useState<string|null>(null);
 const [pending,setPending]=useState<Pending|null>(null);
 const [ack,setAck]=useState(false),[reason,setReason]=useState("");
 const [busy,setBusy]=useState(false),[message,setMessage]=useState(""),[errors,setErrors]=useState<string[]>([]);
 const epoch=useRef(0);
 const fileInput=useRef<HTMLInputElement>(null);
 const refresh=useCallback(async()=>{
  const n=++epoch.current;
  setAccess("loading");setEvents([]);setMinistries([]);setParishes([]);setPending(null);
  if(!session?.access_token){setAccess("denied");return;}
  try{
   const db=getSupabaseBrowserClient();
   const grant=await db.rpc("calendar_can_edit");
   if(n!==epoch.current)return;
   if(grant.error){setAccess("error");return;}
   if(grant.data!==true){setAccess("denied");return;}
   const result=await db.rpc("calendar_admin_snapshot",{p_year:year});
   if(n!==epoch.current)return;
   if(result.error||!result.data||!Array.isArray(result.data.events)||!Array.isArray(result.data.ministries)||!Array.isArray(result.data.parishes)){setAccess("error");return;}
   setEvents(result.data.events as AdminEvent[]);setMinistries(result.data.ministries as Ministry[]);setParishes(result.data.parishes as Parish[]);setAccess("granted");
  }catch{if(n===epoch.current)setAccess("error");}
 },[session?.access_token,year]);
 useEffect(()=>{if(!authLoading){setEditId(null);setForm(initialFields());setErrors([]);setMessage("");setWorkspace("records");void refresh();}return ()=>{epoch.current++;};},[authLoading,refresh]);
 function change<K extends keyof EventFields>(key:K,value:EventFields[K]){
  setForm(prev=>({...prev,[key]:value}));setPending(null);setAck(false);setReason("");setErrors([]);setMessage("");
 }
 function beginEdit(event?:AdminEvent){
  setEditId(event?.id??null);setForm(event?editFields(event):initialFields(year===Number(manilaDate(Date.now()).slice(0,4))?manilaDate(Date.now()):year+"-01-01"));setWorkspace("editor");setPending(null);setErrors([]);setMessage("");setAck(false);setReason("");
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
  try{const existing=editId?events.find(e=>e.id===editId):undefined;if(editId&&(!existing||!Number.isSafeInteger(existing.revision)))throw new Error("The event could not be verified. Reload before editing.");await review([{...toEventInput(form),...(existing?{id:existing.id,expected_revision:existing.revision}:{})}],false);}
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
   const normalized=csvToInputs(parsed.data,ministries,parishes);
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
   beginEdit();await refresh();setWorkspace("records");setMessage(count+" "+(count===1?"event":"events")+" saved.");
  }catch{if(n===epoch.current)setErrors(["Save could not be confirmed. Reload before retrying."]);}
  finally{setBusy(false);}
 }
 function exportCsv(){
  const name=(id:string|null)=>id?ministries.find(m=>m.id===id)?.name??id:"Office";
  const rows=events.map(e=>{const f=editFields(e);return [f.title,f.category,f.start_date,f.end_date,String(f.all_day),f.start_time,f.end_time,name(e.organizer_ministry_id),e.participating_ministries.map(name).join("|"),f.venue,f.description,f.visibility,f.internal_notes,f.import_key,f.activity_level,parishes.find(p=>p.id===f.organizer_parish)?.name??"",f.organizer_body,f.participation,f.participating_parishes.map(id=>parishes.find(p=>p.id===id)?.name??id).join("|")];});
  download("annual-calendar-"+year+".csv",Papa.unparse({fields:[...CSV_HEADERS],data:rows},{escapeFormulae:true}));
 }
 const organizerName=(e:AdminEvent)=>e.activity_level==="parish"?parishes.find(p=>p.id===e.organizer_parish_id)?.name??"Parish":e.activity_level==="diocesan"?e.organizer_body??"Diocese":e.organizer_ministry_id?ministries.find(m=>m.id===e.organizer_ministry_id)?.name??"Ministry":"Commission";
 const filtered=events.filter(e=>(!statusFilter.length||statusFilter.includes(e.status))&&(!levelFilter.length||levelFilter.includes(e.activity_level))&&(!monthFilter||(manilaDate(e.starts_at)<=year+"-"+monthFilter+"-"+String(new Date(Date.UTC(year,Number(monthFilter),0)).getUTCDate()).padStart(2,"0")&&manilaDate(Date.parse(e.ends_at)-1)>=year+"-"+monthFilter+"-01"))&&(!parishFilter.length||parishFilter.some(p=>e.organizer_parish_id===p||e.participating_parishes?.includes(p))||e.participation==="diocese")&&(!ministryFilter.length||ministryFilter.some(m=>e.organizer_ministry_id===m||e.participating_ministries.includes(m))||e.participation==="diocese")&&matchesCalendarSearch(search,[e.title,e.category,organizerName(e),LEVEL_LABELS[e.activity_level],e.organizer_body,e.venue,e.public_description,...parishes.filter(p=>e.participating_parishes.includes(p.id)).map(p=>p.name),...ministries.filter(m=>e.participating_ministries.includes(m.id)).map(m=>m.name)]));
 function switchWorkspace(next:typeof workspace){
  if(busy||next===workspace)return;
  if(next!==workspace&&(pending||workspace==="editor"&&form.title.trim())&&!window.confirm("Discard the current unsaved entry or review?"))return;
  setPending(null);setErrors([]);setMessage("");setAck(false);setReason("");if(next==="editor")beginEdit();else {setWorkspace(next);setEditId(null);setForm(initialFields());}
 }
 if(authLoading||access==="loading")return <CenteredAdminLoader label="Checking calendar access…"/>;
 if(access!=="granted")return <section className={panel}><h1 className={heading}>Annual Calendar</h1><p role="alert" className="mt-3 text-sm leading-6 text-[#5F4A4F]">{access==="denied"?"Calendar editor permission is required. Registry access alone does not grant calendar access.":"Calendar access could not be verified. Try again later."}</p><button className={button+" mt-4"} onClick={()=>void refresh()}>Retry</button></section>;
 return <div className="mx-auto w-full min-w-0 max-w-[1440px] space-y-6 pb-8 text-[#1E1114] sm:space-y-8">
  <header className="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
   <div><p className="text-xs font-semibold uppercase tracking-[0.15em] text-[#890022]">Annual Calendar</p><h1 className={ebGaramond.className+" mt-1 text-[42px] font-medium leading-none sm:text-[48px]"}>Calendar Management</h1><p className="mt-2 text-sm leading-6 text-[#5F4A4F]">Manage diocesan, commission, ministry and parish activities. Philippine time.</p></div>
   <button type="button" className={primary+" self-start sm:self-auto"} onClick={()=>switchWorkspace("editor")} disabled={busy}><Plus className="h-4 w-4" aria-hidden="true"/>New activity</button>
  </header>
  <div className="grid grid-cols-2 gap-3 xl:grid-cols-5">
   {[["Total activities",events.length],["Published",events.filter(e=>e.status==="published").length],["Drafts",events.filter(e=>e.status==="draft").length],["Cancelled",events.filter(e=>e.status==="cancelled").length],["Archived",events.filter(e=>e.status==="archived").length]].map(([label,value])=><div key={label} className={card+" min-w-0 p-4"}><p className="text-sm font-medium text-[#5F4A4F]">{label}</p><p className={ebGaramond.className+" mt-1 text-[34px] font-medium leading-tight tabular-nums text-[#890022]"}>{value}</p></div>)}
  </div>
  <div className="flex flex-wrap items-end justify-between gap-3">
   <form className="flex items-end gap-2" onSubmit={e=>{e.preventDefault();const y=Number(yearInput);if(!Number.isInteger(y)||y<2000||y>2100||busy)return;if((pending||workspace==="editor"&&form.title.trim())&&!window.confirm("Discard the current unsaved entry or review?"))return;setYear(y);}}>
    <label className={labelClass}>Calendar year<input className={field+" max-w-[120px]"} type="number" required min={2000} max={2100} value={yearInput} disabled={busy} onChange={e=>setYearInput(e.target.value)}/></label>
    <button type="submit" className={button} disabled={busy}>Go</button>
   </form>
   <a href={"/calendar?year="+year} target="_blank" rel="noopener noreferrer" className="registry-text-link inline-flex min-h-11 items-center gap-2 text-sm font-semibold underline underline-offset-4 transition-colors motion-reduce:transition-none">View public calendar (new tab)<ExternalLink className="h-4 w-4" aria-hidden="true"/></a>
  </div>
  <nav aria-label="Calendar management workspace" className="flex flex-wrap gap-2">{([["records","Activities"],["editor",editId?"Edit activity":"New activity"],["csv","CSV import"],["audit","Audit history"]] as const).map(([id,label])=><button key={id} type="button" aria-pressed={workspace===id} className={workspace===id?primary:button} disabled={busy} onClick={()=>switchWorkspace(id)}>{label}</button>)}</nav>
  {message&&<p role="status" className="border-l-4 border-[#0B5C5A] bg-[#EAF2F1] px-4 py-3 text-sm leading-6 text-[#0B5C5A]">{message}</p>}
  {errors.length>0&&<div role="alert" className="border-l-4 border-[#B00020] bg-[#FBEFEF] px-4 py-3 text-sm leading-6"><p className="font-semibold text-[#B00020]">Review required</p><ul className="mt-2 list-disc space-y-1 pl-5">{errors.map((e,i)=><li key={i}>{e}</li>)}</ul></div>}
  {workspace==="editor"&&<section className={panel} aria-labelledby="calendar-editor">
   <h2 id="calendar-editor" className={heading}>{editId?"Edit event":"New event"}</h2>
   <form onSubmit={submitForm}><fieldset disabled={busy} className="mt-4 grid min-w-0 gap-4 sm:grid-cols-2">
    <label className={labelClass}>Title<input required maxLength={250} className={field} value={form.title} onChange={e=>change("title",e.target.value)}/></label>
    <label className={labelClass}>Category<input required maxLength={100} className={field} value={form.category} onChange={e=>change("category",e.target.value)} placeholder="Meeting, formation, celebration…"/></label>
    <label className={labelClass}>Start date<input required className={field} type="date" value={form.start_date} onChange={e=>change("start_date",e.target.value)}/></label>
    <label className={labelClass}>End date (inclusive for all-day)<input required className={field} type="date" value={form.end_date} onChange={e=>change("end_date",e.target.value)}/></label>
    <label className="flex items-center gap-2 text-sm font-medium sm:col-span-2"><input className="h-4 w-4 shrink-0 accent-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022]" type="checkbox" checked={form.all_day} onChange={e=>change("all_day",e.target.checked)}/> All-day activity</label>
    {!form.all_day&&<><label className={labelClass}>Start time<input required type="time" className={field} value={form.start_time} onChange={e=>change("start_time",e.target.value)}/></label><label className={labelClass}>End time<input required type="time" className={field} value={form.end_time} onChange={e=>change("end_time",e.target.value)}/></label></>}
    <label className={labelClass}>Activity level<select className={field} value={form.activity_level} onChange={e=>{setForm(prev=>({...prev,activity_level:e.target.value as ActivityLevel,organizer:"",organizer_parish:"",organizer_body:""}));setPending(null);setAck(false);setReason("");}}>{ACTIVITY_LEVELS.map(l=><option key={l} value={l}>{LEVEL_LABELS[l]}</option>)}</select></label>
    {form.activity_level==="commission"&&<div className={labelClass}>Organizer<p className={field}>Commission on Worship &amp; Liturgy</p></div>}
    {form.activity_level==="ministry"&&<div className={labelClass}><span>Organizing ministry</span><DirectoryCombobox options={ministries.filter(m=>m.active||m.id===form.organizer)} selected={form.organizer?[form.organizer]:[]} onChange={v=>change("organizer",v[0]??"")} placeholder="Choose ministry" searchPlaceholder="Search ministries..." disabled={busy} single/></div>}
    {form.activity_level==="parish"&&<div className={labelClass}><span>Organizing parish</span><DirectoryCombobox options={parishes.filter(p=>p.active||p.id===form.organizer_parish)} selected={form.organizer_parish?[form.organizer_parish]:[]} onChange={v=>change("organizer_parish",v[0]??"")} placeholder="Choose parish" searchPlaceholder="Type a parish name..." disabled={busy} single/></div>}
    {(form.activity_level==="diocesan"||form.activity_level==="parish")&&<label className={labelClass}>{form.activity_level==="diocesan"?"Organizing diocesan office":"Parish committee (optional)"}<input required={form.activity_level==="diocesan"} className={field} maxLength={250} value={form.organizer_body} onChange={e=>change("organizer_body",e.target.value)}/></label>}
    <label className={labelClass}>Venue<input className={field} maxLength={250} value={form.venue} onChange={e=>change("venue",e.target.value)}/></label>
    <label className={labelClass}>Participation<select className={field} value={form.participation} onChange={e=>{const value=e.target.value as EventFields["participation"];setForm(prev=>({...prev,participation:value,...(value==="host"?{participating_ministries:[],participating_parishes:[]}:{} )}));setPending(null);setAck(false);setReason("");}}><option value="host">Organizing institution only</option><option value="selected">Selected parishes or ministries</option><option value="diocese">Diocese-wide</option></select></label>
    {form.participation!=="host"&&<>
     <div className={labelClass+" sm:col-span-2"}><span>Participating ministries</span><DirectoryCombobox options={ministries.filter(m=>m.active||form.participating_ministries.includes(m.id))} selected={form.participating_ministries} onChange={v=>change("participating_ministries",v)} placeholder="Select ministries" searchPlaceholder="Search ministries..." disabled={busy}/></div>
     <div className={labelClass+" sm:col-span-2"}><span>Participating parishes</span><DirectoryCombobox options={parishes.filter(p=>p.active||form.participating_parishes.includes(p.id))} selected={form.participating_parishes} onChange={v=>change("participating_parishes",v)} placeholder="Select parishes" searchPlaceholder="Type a parish name..." disabled={busy}/></div>
    </>}
    <label className={labelClass}>Visibility<select className={field} value={form.visibility} onChange={e=>change("visibility",e.target.value as EventFields["visibility"])}><option value="public">Public</option><option value="internal">Internal</option></select></label>
    <label className={labelClass}>Status<select className={field} value={form.status} onChange={e=>change("status",e.target.value as EventFields["status"])}>{["draft","published","cancelled","archived"].map(s=><option value={s} key={s}>{s}</option>)}</select></label>
    <label className={labelClass+" sm:col-span-2"}>Public description<textarea className={field} rows={3} maxLength={10000} value={form.description} onChange={e=>change("description",e.target.value)}/></label>
    <label className={labelClass+" sm:col-span-2"}>Internal notes (never public)<textarea className={field} rows={3} maxLength={10000} value={form.internal_notes} onChange={e=>change("internal_notes",e.target.value)}/></label>
    <div className="flex flex-wrap gap-3 sm:col-span-2"><button type="submit" className={primary} disabled={busy}>Review schedule</button><button type="button" className={button} disabled={busy} onClick={()=>{if(window.confirm("Reset this entry and discard unsaved changes?"))beginEdit(editId?events.find(e=>e.id===editId):undefined);}}>Reset</button></div>
   </fieldset></form>
  </section>}
  {workspace==="csv"&&<section className={panel} aria-labelledby="csv-import">
   <h2 id="csv-import" className={heading}>CSV bulk upload</h2>
   <p className="mt-2 text-sm leading-6 text-[#5F4A4F]">Use the template, ISO dates (YYYY-MM-DD), 24-hour times (HH:mm), activity_level (diocesan, commission, ministry, parish), exact directory names, and a pipe (|) between participants. Participation is host, selected or diocese. Legacy Office/ministry CSV files remain supported. Up to 200 rows, 1 MB. Imports are saved as drafts; any invalid row blocks the batch.</p>
   <button type="button" className={button+" mt-4"} disabled={busy} onClick={()=>download("calendar-import-template.csv",Papa.unparse([[...CSV_HEADERS]]))}>Download CSV template</button>
   <label className={labelClass+" mt-4"}>Choose CSV file<input ref={fileInput} className={field+" file:mr-3 file:border-0 file:bg-[#F3E7EA] file:px-3 file:py-1.5 file:text-sm file:font-semibold file:text-[#890022]"} type="file" accept=".csv,text/csv" disabled={busy} onChange={e=>void handleFile(e.target.files?.[0])}/></label>
  </section>}
  {busy&&<p role="status" className="text-sm font-medium text-[#5F4A4F]">Processing calendar request…</p>}
  {pending&&<section className={panel} aria-labelledby="calendar-review">
   <h2 id="calendar-review" className={heading}>Review {pending.isImport?"import":"event"}</h2>
   <p className="mt-2 text-sm">{pending.events.length} {pending.events.length===1?"entry":"entries"} · {pending.result.valid?"Validated":"Corrections required"}. No changes are saved by a preview.</p>
   <div className="mt-4 space-y-3">{pending.result.rows.map(row=><article key={row.row} className="min-w-0 border border-[#E6DADC] p-3"><h3 className="break-words font-semibold">{row.row}. {pending.events[row.row-1]?.title??"Event"}</h3>{row.error&&<p className="mt-1 break-words text-sm text-[#B00020]">{row.error}</p>}{row.conflicts.length===0&&row.valid&&<p className="mt-1 text-sm">No scheduling warnings.</p>}{pending.events[row.row-1]&&row.conflicts.length>0&&<ConflictTimeline event={pending.events[row.row-1]} conflicts={row.conflicts}/>}{row.conflicts.map((c,i)=><div className={"mt-2 break-words border-l-2 pl-3 text-sm "+conflictColor[c.severity]} key={c.id+"-"+i}><p className="font-semibold">{c.severity==="high"?"High-priority conflict":c.severity==="warning"?"Time overlap":"Same-day activity"}: {c.title}</p><p className="text-[#5F4A4F]">{manilaDate(c.starts_at)}{endDate(c)!==manilaDate(c.starts_at)?" – "+endDate(c):""} · {eventTime({...c,all_day:false})}{c.venue?" · "+c.venue:""}{c.shared_ministry?" · Shared organizer/ministry":""}{c.shared_venue?" · Shared venue":""}{c.shared_parish?" · Shared parish":""}{c.shared_office?" · Shared organizing office":""}{c.diocese_wide?" · Diocese-wide participation":""}</p></div>)}</article>)}</div>
   {warning&&<label className="mt-4 flex items-center gap-2 text-sm font-medium"><input className="h-4 w-4 shrink-0 accent-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022]" type="checkbox" checked={ack} onChange={e=>setAck(e.target.checked)}/> I acknowledge the overlapping activities listed above.</label>}
   {high&&<label className={labelClass+" mt-3"}>Reason for proceeding with high-priority conflicts<textarea className={field} maxLength={2000} value={reason} onChange={e=>setReason(e.target.value)} rows={3}/></label>}
   {!pending.result.valid&&<p className="mt-3 text-sm">Correct the event or CSV file, or run validation again before saving.</p>}
   <div className="mt-4 flex flex-wrap gap-3"><button className={primary} type="button" disabled={busy||!pending.result.valid||(warning&&!ack)||(high&&!reason.trim())} onClick={()=>void commit()}>{pending.isImport?"Save draft events":"Save event"}</button><button className={button} type="button" disabled={busy} onClick={()=>void review(pending.events,pending.isImport)}>Revalidate</button><button className={button} type="button" disabled={busy} onClick={()=>setPending(null)}>Close review</button></div>
  </section>}
  {workspace==="audit"&&<CalendarAuditHistory events={events} sessionKey={session?.access_token??""}/>}
  {workspace==="records"&&<section className={panel} aria-labelledby="calendar-records">
   <div className="flex flex-wrap items-center justify-between gap-3"><h2 id="calendar-records" className={heading}>Activities in {year}</h2><button type="button" className={button} disabled={busy} onClick={exportCsv}>Export year (includes internal fields)</button></div>
   <div className="mt-4 border border-[#E6DADC]"><div className="flex items-center gap-2 border-b border-[#E6DADC] px-4 py-3"><SlidersHorizontal className="h-4 w-4" aria-hidden="true"/><h3 className="text-sm font-semibold">Search &amp; Filters</h3></div>
   <div className="grid gap-3 p-4 sm:grid-cols-2 lg:grid-cols-3">
    <div className="sm:col-span-2 lg:col-span-3"><CalendarSearch value={searchInput} onChange={v=>{setSearchInput(v);if(!v)setSearch("");}} placeholder="Search activity, organizer, parish or venue..."/></div>
    <MultiSelectCombobox options={["Draft","Published","Cancelled","Archived"]} selected={statusFilter.map(s=>s[0].toUpperCase()+s.slice(1))} onChange={v=>setStatusFilter(v.map(s=>s.toLowerCase()))} placeholder="All statuses" searchPlaceholder="Search statuses..."/>
    <MultiSelectCombobox options={ACTIVITY_LEVELS.map(l=>LEVEL_LABELS[l])} selected={levelFilter.map(l=>LEVEL_LABELS[l as ActivityLevel])} onChange={v=>setLevelFilter(ACTIVITY_LEVELS.filter(l=>v.includes(LEVEL_LABELS[l])))} placeholder="All activity levels" searchPlaceholder="Search activity levels..."/>
    <select aria-label="Filter by month" className={field} value={monthFilter} onChange={e=>setMonthFilter(e.target.value)}><option value="">All months</option>{Array.from({length:12},(_,i)=><option key={i} value={String(i+1).padStart(2,"0")}>{new Intl.DateTimeFormat("en-PH",{month:"long",timeZone:"UTC"}).format(new Date(Date.UTC(2027,i,1)))}</option>)}</select>
    <DirectoryCombobox options={parishes} selected={parishFilter} onChange={setParishFilter} placeholder="All parishes" searchPlaceholder="Type a parish name..."/>
    <DirectoryCombobox options={ministries} selected={ministryFilter} onChange={setMinistryFilter} placeholder="All ministries" searchPlaceholder="Search ministries..."/>
    {(searchInput||statusFilter.length>0||levelFilter.length>0||parishFilter.length>0||ministryFilter.length>0||monthFilter)&&<button type="button" className={button} onClick={()=>{setSearchInput("");setSearch("");setStatusFilter([]);setLevelFilter([]);setParishFilter([]);setMinistryFilter([]);setMonthFilter("");}}>Clear filters</button>}
   </div></div>
   <p role="status" className="my-4 text-sm text-[#5F4A4F]">{filtered.length} of {events.length} records</p>
   <div className="hidden overflow-x-auto lg:block"><table className="w-full text-left text-sm"><caption className="sr-only">Activity records</caption><thead className="border-y border-[#E6DADC] bg-[#FBF9F9]"><tr>{["Activity / organizer","Schedule","Level","Status / visibility","Action"].map(h=><th key={h} scope="col" className="px-3 py-3 font-semibold">{h}</th>)}</tr></thead><tbody className="divide-y divide-[#E6DADC]">{filtered.map(e=><tr key={e.id}><td className="max-w-xs break-words px-3 py-3"><p className="font-semibold">{e.title}</p><p className="text-xs text-[#5F4A4F]">{organizerName(e)}</p></td><td className="px-3 py-3">{manilaDate(e.starts_at)}{endDate(e)!==manilaDate(e.starts_at)?" – "+endDate(e):""}<p className="text-xs text-[#5F4A4F]">{eventTime(e)}</p></td><td className="px-3 py-3">{LEVEL_LABELS[e.activity_level]}</td><td className="px-3 py-3"><span className={"font-semibold capitalize "+statusColor[e.status]}>{e.status}</span><p className="text-xs capitalize text-[#5F4A4F]">{e.visibility}</p></td><td className="px-3 py-3"><button type="button" className={button} disabled={busy} aria-label={"Edit "+e.title} onClick={()=>beginEdit(e)}>Edit</button></td></tr>)}</tbody></table></div>
   <div className="space-y-3 lg:hidden">{filtered.map(e=><article key={e.id} className="border border-[#E6DADC] p-3"><h3 className="break-words font-semibold">{e.title}</h3><p className="mt-1 text-xs text-[#5F4A4F]">{LEVEL_LABELS[e.activity_level]} · {organizerName(e)}</p><p className="mt-2 text-sm">{manilaDate(e.starts_at)}{endDate(e)!==manilaDate(e.starts_at)?" – "+endDate(e):""} · {eventTime(e)}</p><div className="mt-2 flex items-center justify-between gap-3"><span className="text-sm capitalize"><span className={"font-semibold "+statusColor[e.status]}>{e.status}</span> · {e.visibility}</span><button type="button" className={button} aria-label={"Edit "+e.title} disabled={busy} onClick={()=>beginEdit(e)}>Edit</button></div></article>)}</div>
   {filtered.length===0&&<p className="py-5 text-sm text-[#5F4A4F]">No activities match these filters.</p>}
  </section>}
 </div>;
}

import Link from "next/link";
import type { Metadata } from "next";
import { createClient } from "@supabase/supabase-js";
import { RegistryHeader } from "@/components/registry-header";
import { RegistryFooter } from "@/components/registry-footer";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";
import { ebGaramond } from "@/app/fonts";
import { MONTHS, manilaDate, endDate, eventTime, onDay, type PublicCalendarEvent } from "@/lib/annual-calendar";

export const metadata:Metadata={title:"Annual Calendar",description:"Public schedule of office and liturgical ministry activities."};
export const dynamic="force-dynamic";
const focus="focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022]";
const field="min-h-11 rounded-none border border-[#CDBFC3] bg-white px-3 py-2 "+focus;
const monthLabel=(y:number,m:number)=>MONTHS[m-1]+" "+y;
const dateLabel=(s:string)=>new Intl.DateTimeFormat("en-PH",{timeZone:"UTC",month:"long",day:"numeric",year:"numeric"}).format(new Date(s+"T00:00:00Z"));

async function loadEvents(year:number):Promise<{events:PublicCalendarEvent[];error:boolean}>{
 const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
 if(!url||!key)return {events:[],error:true};
 try{
  const db=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
  const {data,error}=await db.rpc("calendar_public_events",{p_year:year});
  if(error||!Array.isArray(data))return {events:[],error:true};
  return {events:data as PublicCalendarEvent[],error:false};
 }catch{return {events:[],error:true};}
}
function EventCard({event:e}:{event:PublicCalendarEvent}){
 const start=manilaDate(e.starts_at),end=endDate(e);
 return <details className="border border-[#E6DADC] bg-white p-4">
  <summary className={"cursor-pointer font-semibold text-[#1E1114] "+focus}>
   {e.title}{e.status==="cancelled"&&<span className="ml-2 text-sm font-medium text-[#890022]">Cancelled</span>}
   <span className="mt-1 block text-sm font-normal text-[#5F4A4F]">{dateLabel(start)}{end!==start?" – "+dateLabel(end):""} · {e.category} · {e.organizer}</span>
  </summary>
  <div className="mt-3 space-y-2 text-sm leading-6 text-[#5F4A4F]">
   <p>{dateLabel(start)}{end!==start?" – "+dateLabel(end):""} · {eventTime(e)}</p>
   {e.venue&&<p>Venue: {e.venue}</p>}
   {e.ministries.length>0&&<p>Participating ministries: {e.ministries.join(", ")}</p>}
   {e.description&&<p className="whitespace-pre-wrap break-words">{e.description}</p>}
  </div>
 </details>;
}
export default async function CalendarPage({searchParams}:{searchParams:Promise<Record<string,string|string[]|undefined>>}){
 const query=await searchParams;
 const read=(key:string)=>typeof query[key]==="string"?query[key] as string:"";
 const today=manilaDate(Date.now());
 const currentYear=Number(today.slice(0,4)), currentMonth=Number(today.slice(5,7));
 const suppliedYear=Number(read("year")),suppliedMonth=Number(read("month"));
 const year=Number.isInteger(suppliedYear)&&suppliedYear>=2000&&suppliedYear<=2100?suppliedYear:currentYear;
 const month=Number.isInteger(suppliedMonth)&&suppliedMonth>=1&&suppliedMonth<=12?suppliedMonth:currentMonth;
 const view=["annual","monthly","agenda"].includes(read("view"))?read("view"):"agenda";
 const {events,error}=await loadEvents(year);
 const organizers=Array.from(new Set(events.flatMap(e=>[e.organizer,...e.ministries]))).sort((a,b)=>a.localeCompare(b));
 const selected=organizers.includes(read("ministry"))?read("ministry"):"";
 const term=read("q").trim().slice(0,150);
 const filtered=events.filter(e=>(!selected||e.organizer===selected||e.ministries.includes(selected))&&(!term||[e.title,e.category,e.organizer,e.venue||"",e.description||"",...e.ministries].join(" ").toLowerCase().includes(term.toLowerCase())));
 const inMonth=(m:number)=>{const first=year+"-"+String(m).padStart(2,"0")+"-01";const last=year+"-"+String(m).padStart(2,"0")+"-"+String(new Date(Date.UTC(year,m,0)).getUTCDate()).padStart(2,"0");return filtered.filter(e=>manilaDate(e.starts_at)<=last&&endDate(e)>=first);};
 const href=(next:Record<string,string|number>)=>"/calendar?"+new URLSearchParams({year:String(year),month:String(month),view,ministry:selected,q:term,...Object.fromEntries(Object.entries(next).map(([k,v])=>[k,String(v)]))});
 const firstWeekday=new Date(Date.UTC(year,month-1,1)).getUTCDay(),days=new Date(Date.UTC(year,month,0)).getUTCDate();
 const monthEvents=inMonth(month);
 return <PublicMaintenanceGate><div className="min-h-screen bg-[#FBF9F9] text-[#1E1114]">
 <RegistryHeader current="calendar"/>
 <main className="mx-auto max-w-[1120px] px-4 py-10 sm:px-8 lg:px-0">
  <p className="text-sm font-semibold uppercase tracking-wider text-[#0B5C5A]">Office and ministries</p>
  <h1 className={ebGaramond.className+" mt-2 text-5xl font-medium leading-tight sm:text-6xl"}>Annual Calendar</h1>
  <p className="mt-3 max-w-2xl text-base leading-7 text-[#5F4A4F]">Browse public activities of the office and its ministries. All times are in Philippine time.</p>
  <nav aria-label="Calendar view" className="mt-7 flex flex-wrap gap-2">
   {["annual","monthly","agenda"].map(v=><Link key={v} href={href({view:v})} aria-current={v===view?"page":undefined} className={(v===view?"bg-[#890022] text-white":"border border-[#CDBFC3] bg-white text-[#1E1114]")+" px-4 py-3 font-medium capitalize "+focus}>{v}</Link>)}
  </nav>
  <form method="get" action="/calendar" className="mt-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
   <input type="hidden" name="view" value={view}/>
   <label className="grid gap-1 text-sm font-medium">Year<input className={field} name="year" type="number" min="2000" max="2100" defaultValue={year} required/></label>
   {view==="monthly"?<label className="grid gap-1 text-sm font-medium">Month<select name="month" defaultValue={month} className={field}>{MONTHS.map((m,i)=><option key={m} value={i+1}>{m}</option>)}</select></label>:<input type="hidden" name="month" value={month}/>}
   <label className="grid gap-1 text-sm font-medium">Ministry<select name="ministry" defaultValue={selected} className={field}><option value="">All ministries and office</option>{organizers.map(m=><option key={m}>{m}</option>)}</select></label>
   <label className="grid gap-1 text-sm font-medium">Search<input name="q" type="search" maxLength={150} defaultValue={term} placeholder="Find an activity" className={field}/></label>
   <button type="submit" className={"self-end min-h-11 bg-[#0B5C5A] px-5 py-2 text-white "+focus}>Apply filters</button>
  </form>
  {error?<p role="alert" className="mt-8 border border-[#CDBFC3] bg-white p-5">The calendar is temporarily unavailable. Please try again later.</p>:<>
   <p aria-live="polite" className="my-6 text-sm text-[#5F4A4F]">{filtered.length} matching {filtered.length===1?"activity":"activities"} in {year}</p>
   {view==="annual"&&<section aria-label={"Annual overview "+year} className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">{MONTHS.map((m,i)=>{const list=inMonth(i+1);return <section key={m} className="border border-[#E6DADC] bg-white p-5"><h2 className={ebGaramond.className+" text-2xl font-medium"}><Link href={href({view:"monthly",month:i+1})} className={"text-[#890022] underline underline-offset-4 "+focus}>{m}</Link></h2><p className="mt-2 text-sm text-[#5F4A4F]">{list.length} {list.length===1?"activity":"activities"}</p>{list.length>0&&<ul className="mt-3 space-y-2 text-sm">{list.slice(0,3).map(e=><li key={e.id}>{e.title}{e.status==="cancelled"?" (Cancelled)":""}</li>)}</ul>}{list.length>3&&<p className="mt-2 text-sm">+ {list.length-3} more</p>}</section>;})}</section>}
   {view==="monthly"&&<section aria-label={monthLabel(year,month)}>
    <h2 className={ebGaramond.className+" mb-4 text-3xl font-medium"}>{monthLabel(year,month)}</h2>
    <table className="w-full table-fixed border-collapse bg-white text-center">
     <caption className="sr-only">Dates and activity counts for {monthLabel(year,month)}</caption>
     <thead><tr>{["Sun","Mon","Tue","Wed","Thu","Fri","Sat"].map(d=><th key={d} scope="col" className="border border-[#E6DADC] p-2 text-xs sm:text-sm">{d}</th>)}</tr></thead>
     <tbody>{Array.from({length:Math.ceil((firstWeekday+days)/7)},(_,row)=><tr key={row}>{Array.from({length:7},(_,col)=>{
      const day=row*7+col-firstWeekday+1;
      if(day<1||day>days)return <td key={col} className="border border-[#E6DADC] bg-[#F0ECEC] p-1"/>;
      const key=year+"-"+String(month).padStart(2,"0")+"-"+String(day).padStart(2,"0");
      const count=monthEvents.filter(e=>onDay(e,key)).length;
      return <td key={col} className="border border-[#E6DADC] p-1 align-top sm:p-2"><span className={today===key?"font-bold text-[#890022]":"font-medium"}>{day}</span>{count>0&&<a href={"#date-"+key} className={"mt-1 block min-h-9 rounded-sm bg-[#F3E7EA] px-1 py-2 text-xs text-[#890022] "+focus} aria-label={count+" activities on "+dateLabel(key)}>{count}<span className="hidden sm:inline"> {count===1?"event":"events"}</span></a>}</td>;
     })}</tr>)}</tbody>
    </table>
    <div className="mt-7 space-y-5">{Array.from({length:days},(_,i)=>year+"-"+String(month).padStart(2,"0")+"-"+String(i+1).padStart(2,"0")).map(day=>{const list=monthEvents.filter(e=>onDay(e,day));return list.length?<section key={day} id={"date-"+day} className="scroll-mt-4"><h3 className="mb-2 font-semibold">{dateLabel(day)}</h3><div className="space-y-2">{list.map(e=><EventCard key={e.id} event={e}/>)}</div></section>:null;})}{monthEvents.length===0&&<p className="border border-[#E6DADC] bg-white p-5">No scheduled activities match this month.</p>}</div>
   </section>}
   {view==="agenda"&&<section aria-label="Calendar agenda" className="space-y-3">{filtered.map(e=><EventCard key={e.id} event={e}/>)}{filtered.length===0&&<p className="border border-[#E6DADC] bg-white p-5">No published activities match your filters.</p>}</section>}
  </>}
 </main><RegistryFooter/></div></PublicMaintenanceGate>;
}

import Link from "next/link";
import type { Metadata } from "next";
import { createClient } from "@supabase/supabase-js";
import { RegistryHeader } from "@/components/registry-header";
import { RegistryFooter } from "@/components/registry-footer";
import { PublicMaintenanceGate } from "@/components/public-maintenance-gate";
import { ChevronLeft, ChevronRight, ExternalLink } from "@/components/phosphor-icons";
import { ebGaramond } from "@/app/fonts";
import { MONTHS, ACTIVITY_LEVELS, LEVEL_LABELS, type ActivityLevel, manilaDate, endDate, eventTime, onDay, type PublicCalendarEvent } from "@/lib/annual-calendar";

export const metadata: Metadata = { title: "Annual Calendar", description: "Public schedule of office and liturgical ministry activities." };
export const dynamic = "force-dynamic";
const focus = "focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022]";
const field = "min-h-11 min-w-0 w-full rounded-none border border-[#CDBFC3] bg-white px-3 py-2 " + focus;
// Same surface, border and shadow as the homepage verification member card.
const card = "border border-[#E6DADC] bg-[#FBF9F9] shadow-[0_12px_24px_-20px_rgba(58,0,16,0.4)]";
const control = "inline-flex min-h-11 min-w-11 items-center justify-center border border-[#E6DADC] text-[#890022] hover:bg-[#F3E7EA] " + focus;
const monthLabel = (y: number, m: number) => MONTHS[m - 1] + " " + y;
const dateLabel = (s: string) => new Intl.DateTimeFormat("en-PH", {timeZone:"UTC",month:"long",day:"numeric",year:"numeric"}).format(new Date(s+"T00:00:00Z"));
const pad = (n: number) => String(n).padStart(2,"0");
const activityCount = (count: number) => count + (count === 1 ? " activity" : " activities");
const monthId = (m: number) => "month-" + pad(m);
const eventLevel = (e:PublicCalendarEvent):ActivityLevel => e.level??(e.organizer==="Office"?"commission":"ministry");
const levelLabel = (e:PublicCalendarEvent) => LEVEL_LABELS[eventLevel(e)];
const organizerText = (e:PublicCalendarEvent) => eventLevel(e)==="commission"?"Commission":e.organizer;
const levelStyle:Record<ActivityLevel,string> = {diocesan:"border-[#890022] bg-[#F3E7EA] text-[#890022]",commission:"border-[#3A0010] bg-[#F3E7EA] text-[#3A0010]",ministry:"border-[#0B5C5A] bg-[#EAF2F1] text-[#0B5C5A]",parish:"border-[#5F4A4F] bg-[#EEE9EA] text-[#5F4A4F]"};
type CalendarHref = (next: Record<string,string|number>) => string;

async function loadEvents(year: number): Promise<{events: PublicCalendarEvent[]; error: boolean}> {
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL,key=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if(!url||!key)return {events:[],error:true};
  try {
    const db=createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false}});
    const {data,error}=await db.rpc("calendar_public_events",{p_year:year});
    if(error||!Array.isArray(data))return {events:[],error:true};
    return {events:data as PublicCalendarEvent[],error:false};
  } catch {return {events:[],error:true};}
}

function NavArrow({href,label,direction}:{href?:string;label:string;direction:"previous"|"next"}) {
  const Icon=direction==="previous"?ChevronLeft:ChevronRight;
  return href?<Link href={href} aria-label={label} className={control}><Icon className="h-4 w-4" aria-hidden="true"/></Link>
    :<span aria-disabled="true" aria-label={label} className={control+" opacity-40"}><Icon className="h-4 w-4" aria-hidden="true"/></span>;
}

function DateBlock({event:e,month,year}:{event:PublicCalendarEvent;month:number;year:number}) {
  const first=year+"-"+pad(month)+"-01",last=year+"-"+pad(month)+"-"+pad(new Date(Date.UTC(year,month,0)).getUTCDate());
  const start=manilaDate(e.starts_at),end=endDate(e);
  const visibleStart=start<first?first:start,visibleEnd=end>last?last:end;
  const day=visibleStart.slice(8,10),lastDay=visibleEnd.slice(8,10);
  return <span aria-label={dateLabel(start)+(start!==end?" to "+dateLabel(end):"")} className="inline-flex min-h-10 w-[54px] shrink-0 items-center justify-center bg-[#F3E7EA] px-1.5 py-2 text-center text-sm font-semibold tabular-nums text-[#890022]">
    {day}{visibleStart!==visibleEnd?"–"+lastDay:""}
  </span>;
}

function MonthCard({year,month,events,href,today}:{year:number;month:number;events:PublicCalendarEvent[];href:CalendarHref;today:string}) {
  const current=today.slice(0,7)===year+"-"+pad(month);
  const link=href({view:"monthly",month});
  return <section id={monthId(month)} aria-labelledby={monthId(month)+"-title"} className={card+" flex min-w-0 scroll-mt-36 flex-col p-5 sm:scroll-mt-28"}>
    <div className="flex items-baseline justify-between gap-2">
      <h2 id={monthId(month)+"-title"} className={ebGaramond.className+" text-[30px] font-medium leading-none tracking-[-0.02em]"}><Link href={link} className={"hover:text-[#890022] "+focus}>{MONTHS[month-1]}</Link></h2>
      {current&&<span className="text-xs font-medium text-[#890022]">Current month</span>}
    </div>
    <p className="mt-2 border-b border-[#E6DADC] pb-3 text-xs text-[#5F4A4F]">{activityCount(events.length)}</p>
    {events.length?<ul className="mb-4 divide-y divide-[#E6DADC]">
      {events.slice(0,3).map(e=><li key={e.id} className="flex min-w-0 items-start gap-3 py-3">
        <DateBlock event={e} year={year} month={month}/>
        <div className="min-w-0 flex-1">
          <p className="break-words text-sm font-semibold leading-5">{e.title}</p>
          <p className="mt-1 break-words text-xs leading-[1.5] text-[#5F4A4F]">{levelLabel(e)}{eventLevel(e)!=="commission"?" · "+organizerText(e):""}</p>
          {e.status==="cancelled"&&<p className="mt-1 text-xs font-semibold text-[#890022]">Cancelled</p>}
        </div>
      </li>)}
    </ul>:<p className="py-5 text-sm text-[#5F4A4F]">No scheduled activities.</p>}
    <Link href={link} aria-label={"View "+MONTHS[month-1]+(events.length?" — "+activityCount(events.length):"")} className={"mt-auto flex min-h-11 items-center justify-between gap-2 border-t border-[#E6DADC] pt-3 text-sm font-semibold text-[#0B5C5A] hover:underline "+focus}>
      {events.length>3?"View all "+activityCount(events.length):"View month"}
      <ExternalLink className="h-4 w-4 shrink-0" aria-hidden="true"/>
    </Link>
  </section>;
}

function EventCard({event:e}:{event:PublicCalendarEvent}) {
  const start=manilaDate(e.starts_at),end=endDate(e);
  return <details className={card+" group p-4 sm:p-5"}>
    <summary className={"cursor-pointer list-none [&::-webkit-details-marker]:hidden "+focus}>
      <span className="flex items-start gap-3">
        <span className="flex w-12 shrink-0 flex-col items-center bg-[#F3E7EA] px-1 py-2 text-[#890022]">
          <span className="text-xs font-medium uppercase">{MONTHS[Number(start.slice(5,7))-1].slice(0,3)}</span>
          <span className={ebGaramond.className+" text-2xl font-semibold leading-none tabular-nums"}>{start.slice(8,10)}</span>
        </span>
        <span className="min-w-0 flex-1">
          <span className="block break-words font-semibold leading-6">{e.title}</span>
          {e.status==="cancelled"&&<span className="block text-xs font-semibold text-[#890022]">Cancelled</span>}
          <span className="mt-1 block text-xs leading-5 text-[#5F4A4F]">{dateLabel(start)}{end!==start?" – "+dateLabel(end):""} · {eventTime(e)}</span>
          <span className="mt-1 block text-xs leading-5 text-[#5F4A4F]">{e.category} · {levelLabel(e)}{eventLevel(e)!=="commission"?" · "+organizerText(e):""}</span>
        </span>
        <ChevronRight aria-hidden="true" className="mt-1 h-4 w-4 shrink-0 text-[#890022] group-open:rotate-90"/>
      </span>
    </summary>
    <div className="mt-4 space-y-2 border-t border-[#E6DADC] pt-4 text-sm leading-6 text-[#5F4A4F]">
      {e.venue&&<p><strong className="font-medium text-[#1E1114]">Venue:</strong> {e.venue}</p>}
      {e.ministries.length>0&&<p><strong className="font-medium text-[#1E1114]">Participating ministries:</strong> {e.ministries.join(", ")}</p>}
      {e.organizer_body&&eventLevel(e)==="parish"&&<p><strong className="font-medium text-[#1E1114]">Committee:</strong> {e.organizer_body}</p>}
      {e.participation==="diocese"&&<p>Diocese-wide participation</p>}
      {!!e.parishes?.length&&<p><strong className="font-medium text-[#1E1114]">Participating parishes:</strong> {e.parishes.join(", ")}</p>}
      {e.description&&<p className="whitespace-pre-wrap break-words">{e.description}</p>}
      {!e.venue&&!e.ministries.length&&!e.description&&<p>No additional activity details.</p>}
    </div>
  </details>;
}

export default async function CalendarPage({searchParams}:{searchParams:Promise<Record<string,string|string[]|undefined>>}) {
  const query=await searchParams;
  const read=(key:string)=>typeof query[key]==="string"?query[key] as string:"";
  const today=manilaDate(Date.now());
  const currentYear=Number(today.slice(0,4)),currentMonth=Number(today.slice(5,7));
  const suppliedYear=Number(read("year")),suppliedMonth=Number(read("month"));
  const year=Number.isInteger(suppliedYear)&&suppliedYear>=2000&&suppliedYear<=2100?suppliedYear:currentYear;
  const month=Number.isInteger(suppliedMonth)&&suppliedMonth>=1&&suppliedMonth<=12?suppliedMonth:currentMonth;
  const view=["annual","monthly","agenda"].includes(read("view"))?read("view"):"annual";
  const {events,error}=await loadEvents(year);
  const organizers=Array.from(new Set(events.flatMap(e=>[...(eventLevel(e)==="ministry"?[e.organizer]:[]),...e.ministries]))).sort((a,b)=>a.localeCompare(b));
  const parishNames=Array.from(new Set(events.flatMap(e=>[...(e.parish?[e.parish]:[]),...(e.parishes??[])]))).sort((a,b)=>a.localeCompare(b));
  const rawLevel=read("level");
  const level=ACTIVITY_LEVELS.includes(rawLevel as ActivityLevel)?rawLevel:"";
  const parish=read("parish").trim().slice(0,250);
  const parishOptions=parish&&!parishNames.includes(parish)?[...parishNames,parish]:parishNames;
  // Preserve a selected ministry when navigating to an empty year.
  const selected=read("ministry").trim().slice(0,250);
  const options=selected&&!organizers.includes(selected)?[...organizers,selected]:organizers;
  const term=read("q").trim().slice(0,150);
  const filtered=events.filter(e=>(!level||eventLevel(e)===level)&&(!parish||e.parish===parish||e.parishes?.includes(parish)||e.participation==="diocese")&&(!selected||e.organizer===selected||e.ministries.includes(selected)||e.participation==="diocese")&&(!term||[e.title,e.category,e.organizer,levelLabel(e),e.organizer_body||"",e.venue||"",e.description||"",...e.ministries,...(e.parishes??[])].join(" ").toLowerCase().includes(term.toLowerCase())));
  const inMonth=(m:number)=>{
    const first=year+"-"+pad(m)+"-01",last=year+"-"+pad(m)+"-"+pad(new Date(Date.UTC(year,m,0)).getUTCDate());
    return filtered.filter(e=>manilaDate(e.starts_at)<=last&&endDate(e)>=first);
  };
  const href:CalendarHref=(next)=>"/calendar?"+new URLSearchParams({year:String(year),month:String(month),view,ministry:selected,level,parish,q:term,...Object.fromEntries(Object.entries(next).map(([k,v])=>[k,String(v)]))});
  const shiftMonth=(offset:number)=>{
    const date=new Date(Date.UTC(year,month-1+offset,1)),y=date.getUTCFullYear();
    return y>=2000&&y<=2100?href({year:y,month:date.getUTCMonth()+1}):undefined;
  };
  const firstWeekday=new Date(Date.UTC(year,month-1,1)).getUTCDay(),days=new Date(Date.UTC(year,month,0)).getUTCDate();
  const monthEvents=inMonth(month);

  return <PublicMaintenanceGate><div className="min-h-screen bg-[#FBF9F9] text-[#1E1114]">
    <RegistryHeader current="calendar"/>
    <main className="mx-auto max-w-[1120px] px-4 py-9 sm:px-8 lg:px-8 xl:px-0">
      <p className="text-xs font-semibold uppercase tracking-[0.14em] text-[#890022]">Diocesan Commission on Worship &amp; Liturgy</p>
      <h1 className={ebGaramond.className+" mt-2 text-[44px] font-medium leading-none tracking-[-0.025em] sm:text-[56px]"}>Annual Calendar</h1>
      <p className="mt-3 max-w-2xl text-sm leading-6 text-[#5F4A4F]">Diocesan, commission, ministry and parish activities throughout the year. All times are in Philippine time.</p>

      <div className="mt-7 flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2" aria-label="Calendar year">
          <NavArrow href={year>2000?href({year:year-1}):undefined} label="Previous year" direction="previous"/>
          <span className={ebGaramond.className+" min-w-16 text-center text-3xl font-medium tabular-nums"}>{year}</span>
          <NavArrow href={year<2100?href({year:year+1}):undefined} label="Next year" direction="next"/>
          <Link href={href({year:currentYear,month:currentMonth})} className={"inline-flex min-h-11 items-center px-2 text-xs font-semibold text-[#890022] underline underline-offset-4 "+focus}>This year</Link>
        </div>
        <nav aria-label="Calendar view" className="flex max-w-full border border-[#CDBFC3]">
          {["annual","monthly","agenda"].map(v=><Link key={v} href={href({view:v})} aria-current={v===view?"page":undefined} className={(v===view?"bg-[#890022] text-white":"text-[#5F4A4F] hover:bg-[#F3E7EA]")+" inline-flex min-h-11 items-center px-3 text-sm font-medium capitalize sm:px-4 "+focus}>{v}</Link>)}
        </nav>
      </div>
      <form key={year+"-"+month+"-"+selected+"-"+term+"-"+level+"-"+parish} method="get" action="/calendar" className="mt-4 grid gap-3 border border-[#E6DADC] bg-white p-3 sm:grid-cols-2 lg:grid-cols-3">
        <input type="hidden" name="view" value={view}/>
        <input type="hidden" name="month" value={month}/>
        <label className="grid min-w-0 gap-1 text-xs font-medium">Year<input className={field} name="year" type="number" min="2000" max="2100" defaultValue={year} required/></label>
        <label className="grid min-w-0 gap-1 text-xs font-medium">Activity level<select name="level" defaultValue={level} className={field}><option value="">All activity levels</option>{ACTIVITY_LEVELS.map(l=><option key={l} value={l}>{LEVEL_LABELS[l]}</option>)}</select></label>
        <label className="grid min-w-0 gap-1 text-xs font-medium">Parish<select name="parish" defaultValue={parish} className={field}><option value="">All parishes</option>{parishOptions.map(p=><option key={p}>{p}</option>)}</select></label>
        <label className="grid min-w-0 gap-1 text-xs font-medium">Ministry<select name="ministry" defaultValue={selected} className={field}><option value="">All ministries</option>{options.map(m=><option key={m}>{m}</option>)}</select></label>
        <label className="grid min-w-0 gap-1 text-xs font-medium">Search<input name="q" type="search" maxLength={150} defaultValue={term} placeholder="Find an activity" className={field}/></label>
        <button type="submit" className={"self-end min-h-11 bg-[#0B5C5A] px-5 py-2 text-sm font-semibold text-white "+focus}>Apply filters</button>
      </form>
      {error?<p role="alert" className={card+" mt-6 p-5"}>The calendar is temporarily unavailable. Please try again later.</p>:<>
        <div className="my-5 flex flex-wrap items-center justify-between gap-2 text-sm text-[#5F4A4F]">
          <p aria-live="polite">{filtered.length} matching {filtered.length===1?"activity":"activities"} in {year}</p>
          {(selected||term||level||parish)&&<Link href={href({ministry:"",q:"",level:"",parish:""})} className={"text-[#0B5C5A] underline underline-offset-4 "+focus}>Clear filters</Link>}
        </div>
        {view==="annual"&&<>
          <nav aria-label="Jump to month" className="sticky top-0 z-10 mb-5 grid grid-cols-6 gap-px border border-[#E6DADC] bg-[#E6DADC] shadow-[0_8px_16px_-12px_rgba(58,0,16,0.3)] lg:grid-cols-12">
            {MONTHS.map((m,i)=><a key={m} href={"#"+monthId(i+1)} aria-label={"Jump to "+m} className={"flex min-h-11 items-center justify-center bg-[#FBF9F9] px-1 text-xs font-semibold text-[#5F4A4F] hover:bg-[#F3E7EA] hover:text-[#890022] "+focus}>{m.slice(0,3)}</a>)}
          </nav>
          <section aria-label={"Annual overview "+year} className="grid items-stretch gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {MONTHS.map((m,i)=><MonthCard key={m} year={year} month={i+1} events={inMonth(i+1)} href={href} today={today}/>)}
          </section>
        </>}
        {view==="monthly"&&<section aria-label={monthLabel(year,month)}>
          <div className={card+" p-3 sm:p-5"}>
            <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
              <h2 className={ebGaramond.className+" text-3xl font-medium"}>{monthLabel(year,month)}</h2>
              <div className="flex items-center gap-2">
                <NavArrow href={shiftMonth(-1)} label="Previous month" direction="previous"/>
                <NavArrow href={shiftMonth(1)} label="Next month" direction="next"/>
              </div>
            </div>
            <nav aria-label="Choose month" className="mb-4 grid grid-cols-6 gap-1 lg:grid-cols-12">
              {MONTHS.map((m,i)=><Link key={m} href={href({month:i+1})} aria-label={m} aria-current={month===i+1?"date":undefined} className={(month===i+1?"bg-[#890022] text-white":"border border-[#E6DADC] text-[#5F4A4F] hover:bg-[#F3E7EA]")+" flex min-h-11 items-center justify-center text-xs font-semibold "+focus}>{m.slice(0,3)}</Link>)}
            </nav>
            <table className="w-full table-fixed border-separate border-spacing-[2px] text-left">
              <caption className="sr-only">Dates and activities for {monthLabel(year,month)}</caption>
              <thead><tr>{["Sun","Mon","Tue","Wed","Thu","Fri","Sat"].map(d=><th key={d} scope="col" className="py-2 text-center text-xs font-medium uppercase text-[#5F4A4F]">{d}</th>)}</tr></thead>
              <tbody>{Array.from({length:Math.ceil((firstWeekday+days)/7)},(_,row)=><tr key={row}>{Array.from({length:7},(_,col)=>{
                const day=row*7+col-firstWeekday+1;
                if(day<1||day>days)return <td key={col} className="p-1"/>;
                const key=year+"-"+pad(month)+"-"+pad(day);
                const list=monthEvents.filter(e=>onDay(e,key));
                return <td key={col} className={"align-top p-1 sm:p-2 "+(today===key?"border border-[#890022] bg-[#F3E7EA]":"bg-[#F4F0F1]")}>
                  <span aria-current={today===key?"date":undefined} className={"block text-center text-sm font-medium sm:text-left "+(today===key?"text-[#890022]":"text-[#1E1114]")}>{day}</span>
                  {list.length>0&&<a href={"#date-"+key} aria-label={activityCount(list.length)+" on "+dateLabel(key)} className={"mt-1 block min-h-11 bg-white p-1 text-center text-xs font-medium text-[#890022] sm:text-left "+focus}>
                    <span className="block lg:hidden">{list.length}<span className="sr-only"> activities</span></span>
                    <span className="hidden space-y-1 lg:block" aria-hidden="true">
                      {list.slice(0,2).map(e=><span key={e.id} title={e.title} className={"block truncate border-l-2 px-1 py-1 "+levelStyle[eventLevel(e)]}>{e.status==="cancelled"?"Cancelled: ":""}{e.title}</span>)}
                      {list.length>2&&<span className="block text-xs">+ {list.length-2} more</span>}
                    </span>
                  </a>}
                </td>;
              })}</tr>)}</tbody>
            </table>
            <div className="mt-4 flex flex-wrap gap-4 border-t border-[#E6DADC] pt-3 text-xs text-[#5F4A4F]">
              {ACTIVITY_LEVELS.map(l=><span key={l} className="flex items-center gap-2"><span className={"h-3 w-3 border-l-2 "+levelStyle[l]}/>{LEVEL_LABELS[l]}</span>)}
              <span className="flex items-center gap-2"><span className="h-3 w-3 border border-[#890022]"/>Today</span>
            </div>
          </div>
          <div className="mt-6 space-y-5">
            {Array.from({length:days},(_,i)=>year+"-"+pad(month)+"-"+pad(i+1)).map(day=>{
              const list=monthEvents.filter(e=>onDay(e,day));
              return list.length?<section key={day} id={"date-"+day} className="scroll-mt-4"><h3 className={ebGaramond.className+" mb-2 text-2xl font-medium"}>{dateLabel(day)}</h3><div className="space-y-3">{list.map(e=><EventCard key={e.id} event={e}/>)}</div></section>:null;
            })}
            {monthEvents.length===0&&<p className={card+" p-5 text-sm text-[#5F4A4F]"}>No scheduled activities match this month.</p>}
          </div>
        </section>}
        {view==="agenda"&&<section aria-label="Calendar agenda" className="space-y-6">
          {MONTHS.map((m,i)=>{const list=filtered.filter(e=>Math.max(year,Number(manilaDate(e.starts_at).slice(0,4)))===year&&(manilaDate(e.starts_at)<year+"-01-01"?i===0:Number(manilaDate(e.starts_at).slice(5,7))===i+1));return list.length?<section key={m}><h2 className={ebGaramond.className+" mb-3 border-b border-[#E6DADC] pb-2 text-3xl font-medium"}>{m}</h2><div className="space-y-3">{list.map(e=><EventCard key={e.id} event={e}/>)}</div></section>:null;})}
          {filtered.length===0&&<p className={card+" p-5 text-sm text-[#5F4A4F]"}>No published activities match your filters.</p>}
        </section>}
      </>}
    </main>
    <RegistryFooter/>
  </div></PublicMaintenanceGate>;
}

// Dates are office-local in Asia/Manila. End timestamps are exclusive.
export const TIME_ZONE = "Asia/Manila";
export const MONTHS = ["January","February","March","April","May","June","July","August","September","October","November","December"];
export type PublicCalendarEvent = {
 id:string; title:string; category:string; starts_at:string; ends_at:string; all_day:boolean;
 venue:string|null; description:string|null; organizer:string; ministries:string[]; status:"published"|"cancelled";
};
export type Ministry = {id:string;name:string;active:boolean};
export type EventInput = {
 id?:string; title:string; category:string; starts_at:string; ends_at:string; all_day:boolean;
 organizer_ministry_id:string|null; participating_ministries:string[]; venue:string|null;
 public_description:string|null; internal_notes:string|null; visibility:"public"|"internal";
 status:"draft"|"published"|"cancelled"|"archived"; import_key?:string|null;
 acknowledge?:boolean; override_reason?:string|null; reviewed_conflicts?:Omit<Conflict,"id">[];
};
export type AdminEvent = EventInput & {id:string; import_key:string|null};
export type Conflict = {id:string;title:string;starts_at:string;ends_at:string;venue:string|null;severity:"info"|"warning"|"high";overlap:boolean;shared_ministry:boolean;shared_venue:boolean};
export type BatchResult = {preview:boolean;committed:boolean;valid:boolean;rows:{row:number;valid:boolean;error?:string;conflicts:Conflict[];reviewed_conflicts?:Omit<Conflict,"id">[];id?:string|null}[]};
export type EventFields = {
 title:string;category:string;start_date:string;end_date:string;all_day:boolean;start_time:string;end_time:string;
 organizer:string;participating_ministries:string[];venue:string;description:string;internal_notes:string;
 visibility:EventInput["visibility"];status:EventInput["status"];import_key:string;
};
const dateFormatter=new Intl.DateTimeFormat("en-CA",{timeZone:TIME_ZONE,year:"numeric",month:"2-digit",day:"2-digit"});
const timeFormatter=new Intl.DateTimeFormat("en-GB",{timeZone:TIME_ZONE,hour:"2-digit",minute:"2-digit",hourCycle:"h23"});
export function manilaDate(value:string|number|Date):string {
 const parts=dateFormatter.formatToParts(new Date(value));
 const get=(type:string)=>parts.find(p=>p.type===type)?.value ?? "";
 return get("year")+"-"+get("month")+"-"+get("day");
}
export function manilaTime(value:string|number|Date):string { return timeFormatter.format(new Date(value)); }
export function endDate(e:{ends_at:string}):string {return manilaDate(Date.parse(e.ends_at)-1);}
export function validDate(date:string):boolean {
 if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||Number(date.slice(0,4))<2000||Number(date.slice(0,4))>2100) return false;
 const ms=Date.parse(date+"T00:00:00Z");
 return Number.isFinite(ms)&&new Date(ms).toISOString().slice(0,10)===date;
}
export function nextDay(date:string):string {
 if(!validDate(date)) throw new Error("Use a valid date in YYYY-MM-DD format.");
 return new Date(Date.parse(date+"T00:00:00Z")+86400000).toISOString().slice(0,10);
}
export function localStamp(date:string,time:string):string {
 if(!validDate(date)||!/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) throw new Error("Use valid dates and 24-hour HH:mm times.");
 return date+"T"+time+":00+08:00";
}
export function toEventInput(f:EventFields):EventInput {
 if(!f.title.trim()||!f.category.trim()) throw new Error("Title and category are required.");
 if(!validDate(f.start_date)||!validDate(f.end_date)||f.end_date<f.start_date) throw new Error("Check the start and end dates.");
 const start=localStamp(f.start_date,f.all_day?"00:00":f.start_time);
 const end=f.all_day?nextDay(f.end_date)+"T00:00:00+08:00":localStamp(f.end_date,f.end_time);
 if(Date.parse(end)<=Date.parse(start)) throw new Error("End must be later than start.");
 return {title:f.title.trim(),category:f.category.trim(),starts_at:start,ends_at:end,all_day:f.all_day,
 organizer_ministry_id:f.organizer||null,participating_ministries:f.participating_ministries,venue:f.venue.trim()||null,
 public_description:f.description.trim()||null,internal_notes:f.internal_notes.trim()||null,
 visibility:f.visibility,status:f.status,import_key:f.import_key.trim()||null};
}
export function initialFields(date=manilaDate(new Date())):EventFields {
 return {title:"",category:"",start_date:date,end_date:date,all_day:false,start_time:"09:00",end_time:"10:00",organizer:"",
 participating_ministries:[],venue:"",description:"",internal_notes:"",visibility:"public",status:"draft",import_key:""};
}
export function editFields(e:AdminEvent):EventFields {
 return {...initialFields(manilaDate(e.starts_at)),title:e.title,category:e.category,end_date:e.all_day?endDate(e):manilaDate(e.ends_at),
 all_day:e.all_day,start_time:manilaTime(e.starts_at),end_time:manilaTime(e.ends_at),organizer:e.organizer_ministry_id||"",
 participating_ministries:e.participating_ministries,venue:e.venue||"",description:e.public_description||"",
 internal_notes:e.internal_notes||"",visibility:e.visibility,status:e.status,import_key:e.import_key||""};
}
export function onDay(e:PublicCalendarEvent,day:string):boolean { return manilaDate(e.starts_at)<=day&&endDate(e)>=day; }
export function eventTime(e:{starts_at:string;ends_at:string;all_day:boolean}):string {
 const start=manilaDate(e.starts_at),end=e.all_day?endDate(e):manilaDate(e.ends_at);
 if(e.all_day)return start===end?"All day":start+" – "+end+" · All day";
 const fmt=new Intl.DateTimeFormat("en-PH",{timeZone:TIME_ZONE,hour:"numeric",minute:"2-digit",hour12:true});
 return start===end?fmt.format(new Date(e.starts_at))+" – "+fmt.format(new Date(e.ends_at)):start+" "+fmt.format(new Date(e.starts_at))+" – "+end+" "+fmt.format(new Date(e.ends_at));
}
export const CSV_HEADERS=["title","category","start_date","end_date","all_day","start_time","end_time","organizer","participating_ministries","venue","description","visibility","internal_notes","import_key"] as const;
export function csvToInputs(rows:string[][],ministries:Ministry[]):{events:EventInput[];errors:string[]} {
 if(rows.length<2)return {events:[],errors:["CSV contains no event rows."]};
 if(rows.length>201)return {events:[],errors:["Use no more than 200 event rows per import."]};
 const headers=rows[0].map(h=>h.replace(/^\uFEFF/,"").trim().toLowerCase());
 if(new Set(headers).size!==headers.length||headers.some(h=>!(CSV_HEADERS as readonly string[]).includes(h))||["title","category","start_date","organizer"].some(h=>!headers.includes(h)))return {events:[],errors:["CSV headers are missing, duplicated, or unsupported. Use the template."]};
 const ministryId=(name:string):string=>{
  const matches=ministries.filter(m=>m.active&&m.name.trim().toLowerCase()===name.trim().toLowerCase());
  if(matches.length!==1)throw new Error("Unknown, ambiguous or inactive ministry: "+name);
  return matches[0].id;
 };
 const events:EventInput[]=[],errors:string[]=[];
 rows.slice(1).forEach((row,index)=>{
  try {
   if(row.length!==headers.length)throw new Error("Column count does not match the header.");
   const get=(h:string)=>row[headers.indexOf(h)]?.trim()||"";
   const allDay=get("all_day").toLowerCase();
   if(!["","true","false","yes","no","1","0"].includes(allDay))throw new Error("all_day must be true or false.");
   const visibility=get("visibility")||"public";
   if(visibility!=="public"&&visibility!=="internal")throw new Error("Visibility must be public or internal.");
   const organizer=get("organizer");
   if(!organizer)throw new Error("Organizer is required; enter Office for an office activity.");
   const f:EventFields={...initialFields(get("start_date")),title:get("title"),category:get("category"),
    start_date:get("start_date"),end_date:get("end_date")||get("start_date"),all_day:["true","yes","1"].includes(allDay),
    start_time:get("start_time"),end_time:get("end_time"),organizer:organizer.toLowerCase()==="office"?"":ministryId(organizer),
    participating_ministries:Array.from(new Set(get("participating_ministries").split("|").filter(s=>s.trim()).map(ministryId))),
    venue:get("venue"),description:get("description"),internal_notes:get("internal_notes"),visibility,status:"draft",import_key:get("import_key")};
   events.push(toEventInput(f));
  } catch(error){errors.push("CSV row "+(index+2)+": "+(error instanceof Error?error.message:"Invalid row"));}
 });
 return {events,errors};
}

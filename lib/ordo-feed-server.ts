import "server-only";
import { createClient } from "@supabase/supabase-js";
import { ORDO_FIELDS, type OrdoEntry, ordoMonthDates, validOrdoDate, validOrdoMonth } from "@/lib/ordo-feed";

function publicClient() {
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if(!url||!key)throw new Error("Ordo feed unavailable");
  return createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{fetch:(input,init)=>fetch(input,{...init,cache:"no-store"})}});
}
const columns=ORDO_FIELDS.join(",");
export async function getOrdoDay(date:string):Promise<OrdoEntry[]> {
  if(!validOrdoDate(date))throw new Error("Invalid date");
  const {data,error,count}=await publicClient().from("ordo_feed_entries").select(columns,{count:"exact"})
    .eq("date",date).order("variant").order("language").limit(1000);
  if(error||!data||count===null||count!==data.length||data.length>=1000)throw new Error("Ordo feed unavailable");
  return data as unknown as OrdoEntry[];
}
/** Compact date markers; read only metadata, not an entire month's reading text. */
export async function getOrdoMonth(month:string):Promise<string[]> {
  if(!validOrdoMonth(month))throw new Error("Invalid month");
  const dates=ordoMonthDates(month);
  const {data,error,count}=await publicClient().from("ordo_feed_entries").select("date",{count:"exact"})
    .gte("date",dates[0]).lte("date",dates[dates.length-1])
    .order("date").limit(1000);
  if(error||!data||count===null||count!==data.length||data.length>=1000)throw new Error("Ordo calendar unavailable");
  return Array.from(new Set(data.map(row=>row.date as string)));
}

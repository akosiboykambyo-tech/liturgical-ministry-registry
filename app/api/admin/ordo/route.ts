import { NextResponse, type NextRequest } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { ORDO_MAX_REQUEST_BYTES, mayPublishOrdo, validateOrdoBatch } from "@/lib/ordo-feed";

export const runtime="nodejs";
export const dynamic="force-dynamic";
const headers={"Cache-Control":"no-store"};
const fail=(status:number,error:string)=>NextResponse.json({error},{status,headers});

class InvalidPayload extends Error {}
async function jsonWithinLimit(request:NextRequest):Promise<unknown> {
  const declared=request.headers.get("content-length");
  if(declared&&(!/^\d+$/.test(declared)||Number(declared)>ORDO_MAX_REQUEST_BYTES))throw new InvalidPayload("too large");
  if(!request.body)throw new InvalidPayload("empty");
  const reader=request.body.getReader();
  const decoder=new TextDecoder("utf-8",{fatal:true});
  let bytes=0,raw="";
  try {
    while(true){
      const {done,value}=await reader.read(); if(done)break;
      bytes+=value.byteLength;
      if(bytes>ORDO_MAX_REQUEST_BYTES){await reader.cancel();throw new InvalidPayload("too large");}
      raw+=decoder.decode(value,{stream:true});
    }
    raw+=decoder.decode();
    return JSON.parse(raw);
  } catch(error) {
    if(error instanceof InvalidPayload)throw error;
    throw new InvalidPayload("invalid");
  } finally { reader.releaseLock(); }
}
// Read-only permission probe. No table access or service-role client.
export async function GET(request:NextRequest) {
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL, anon=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
    service=process.env.SUPABASE_SERVICE_ROLE_KEY, allowed=process.env.ORDO_ADMIN_USER_IDS;
  if(!url||!anon||!service||!allowed)return fail(503,"Ordo publishing is not configured.");
  const match=/^Bearer ([^\s]+)$/i.exec(request.headers.get("authorization")??"");
  if(!match||match[1].length>8192)return fail(401,"Sign in again.");
  try {
    const auth=createClient(url,anon,{auth:{persistSession:false,autoRefreshToken:false}});
    const {data,error}=await auth.auth.getUser(match[1]);
    if(error||!data.user)return fail(401,"Sign in again.");
    if(!mayPublishOrdo(data.user.id,allowed))return fail(403,"This account cannot update the Ordo.");
    return NextResponse.json({canPublish:true},{headers});
  } catch { return fail(503,"Ordo permission verification unavailable."); }
}
export async function POST(request:NextRequest) {
  const url=process.env.NEXT_PUBLIC_SUPABASE_URL, anon=process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
    service=process.env.SUPABASE_SERVICE_ROLE_KEY, allowed=process.env.ORDO_ADMIN_USER_IDS;
  if(!url||!anon||!service||!allowed)return fail(503,"Ordo publishing is not configured.");
  const match=/^Bearer ([^\s]+)$/i.exec(request.headers.get("authorization")??"");
  if(!match||match[1].length>8192)return fail(401,"Sign in again.");
  if(!/^application\/json(?:\s*;|$)/i.test(request.headers.get("content-type")??""))return fail(415,"Use JSON.");
  const opts={auth:{persistSession:false,autoRefreshToken:false}};
  // Validate the access token with Auth; never trust client roles or user-editable metadata.
  try {
    const auth=createClient(url,anon,opts);
    const {data,error}=await auth.auth.getUser(match[1]);
    if(error||!data.user)return fail(401,"Sign in again.");
    if(!mayPublishOrdo(data.user.id,allowed))return fail(403,"This account cannot update the Ordo.");
    let input:unknown;
    try { input=await jsonWithinLimit(request); }
    catch(e){return fail(e instanceof InvalidPayload&&e.message==="too large"?413:400,"Invalid or oversized upload.");}
    const result=validateOrdoBatch(input);
    if(result.issues.length)return NextResponse.json({error:"Correct the CSV before saving.",issues:result.issues},{status:422,headers});
    // Single POST (single database transaction). Existing keys update; omitted rows never delete.
    const admin=createClient(url,service,opts);
    const {error:writeError}=await admin.from("ordo_feed_entries").upsert(
      result.rows.map(row=>({...row,updated_at:new Date().toISOString(),updated_by:data.user!.id})),
      {onConflict:"date,variant,language"},
    );
    if(writeError)return fail(503,"The Ordo feed could not be saved.");
    return NextResponse.json({saved:result.rows.length},{headers});
  } catch { return fail(503,"The Ordo feed could not be saved."); }
}

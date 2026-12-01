"use client";
import { useEffect, useState, useCallback } from "react";
import Link from "next/link";
import { ebGaramond } from "@/app/fonts";
import { useAuth } from "@/lib/auth-context";
import { ArrowLeft, RefreshCw, ShieldCheck, Users } from "@/components/phosphor-icons";
type Directory = { users: {id:string;email:string;roles:{roleCode:string;active:boolean}[]}[]; currentUserId:string; mutationsEnabled:false };
const labels:Record<string,string> = {
 registry_administrator:"Registry Administrator",
 cowl_financial_workspace_viewer:"COWL Financial Steward — read-only",
 curia_financial_workspace_viewer:"Curia Financial Steward — read-only",
};
const button="inline-flex min-h-11 items-center gap-2 border border-[#BFAFB3] bg-white px-4 text-sm font-medium text-[#890022] focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022] disabled:opacity-50";
export default function StaffAndAccessPage(){
 const {session,loading:authLoading}=useAuth();
 const [directory,setDirectory]=useState<Directory|null>(null),[busy,setBusy]=useState(true),[error,setError]=useState("");
 const load=useCallback(async(token:string,signal:AbortSignal)=>{
  setBusy(true);setDirectory(null);setError("");
  try{
   const response=await fetch("/api/admin/staff-access",{headers:{Authorization:"Bearer "+token},cache:"no-store",signal});
   const data=await response.json();
   if(signal.aborted)return;
   if(!response.ok||!Array.isArray(data.users)||data.users.length!==3||data.mutationsEnabled!==false)throw new Error(data.error||"Approved staff directory unavailable.");
   setDirectory(data);
  }catch(e){if(!signal.aborted)setError(e instanceof Error?e.message:"Staff directory unavailable.");}
  finally{if(!signal.aborted)setBusy(false);}
 },[]);
 const [refresh,setRefresh]=useState(0);
 useEffect(()=>{
  if(authLoading)return;
  if(!session?.access_token){setDirectory(null);setBusy(false);setError("Sign in to view staff access.");return;}
  const controller=new AbortController();void load(session.access_token,controller.signal);return()=>controller.abort();
 },[session?.access_token,authLoading,refresh,load]);
 return <div className="space-y-6 pb-12 text-[#1E1114]">
  <Link href="/admin/administration" className="inline-flex min-h-11 items-center gap-2 text-sm font-medium text-[#890022] underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]"><ArrowLeft className="h-4 w-4" aria-hidden="true"/>System Management</Link>
  <div><p className="text-xs font-semibold uppercase tracking-[0.15em] text-[#890022]">System Management</p><h1 className={ebGaramond.className+" mt-1 text-[42px] font-medium leading-none sm:text-[48px]"}>Staff and Access</h1><p className="mt-2 text-sm text-[#6B5C62]">Review the institutionally approved staff access configuration.</p></div>
  <div className="flex gap-3 border-l-[3px] border-[#890022] bg-[#FBF3F5] p-4 text-sm leading-6 text-[#5A1730]"><ShieldCheck className="h-5 w-5 shrink-0" aria-hidden="true"/><p><strong>Restricted launch scope.</strong> Staff invitations, changes to access, independent review appointments and financial transactions are not enabled. Future appointments require separate approval.</p></div>
  <section className="space-y-4 border border-[#E6DADB] bg-white p-5">
   <div className="flex flex-wrap items-center justify-between gap-3"><h2 className="flex items-center gap-2 text-xl font-semibold"><Users className="h-5 w-5" aria-hidden="true"/>Staff Directory</h2><button className={button} disabled={busy} type="button" onClick={()=>setRefresh(n=>n+1)}><RefreshCw className="h-4 w-4" aria-hidden="true"/>Refresh</button></div>
   {busy&&<p role="status" className="text-sm text-[#6B5C62]">Verifying approved staff access…</p>}
   {error&&<p role="alert" className="border-l-2 border-[#890022] bg-[#FBF3F5] p-3 text-sm">{error}</p>}
   {directory&&<ul className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">{directory.users.map(user=><li key={user.id} className="space-y-3 border border-[#E6DADB] p-4">
    <p className="break-all font-semibold">{user.email||"Account email unavailable"}</p>
    {user.id===directory.currentUserId&&<p className="text-xs text-[#6B5C62]">Your account</p>}
    <ul className="space-y-2">{user.roles.map(r=><li className="border border-[#B7D4CC] bg-[#F1FAF7] px-3 py-2 text-sm font-medium text-[#0B5C5A]" key={r.roleCode}>{labels[r.roleCode]??"Restricted role"}</li>)}</ul>
   </li>)}</ul>}
  </section>
 </div>;
}

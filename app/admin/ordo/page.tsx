"use client";

import { useRef, useState, type ChangeEvent } from "react";
import Papa from "papaparse";
import Link from "next/link";
import { ebGaramond } from "@/app/fonts";
import { getSupabaseBrowserClient } from "@/lib/supabase/client";
import {
  ORDO_FIELDS, ORDO_MAX_CSV_BYTES, ORDO_MAX_REQUEST_BYTES, blankOrdoEntry,
  ordoMonthDates, readOrdoCsvCells, validateOrdoBatch, type OrdoEntry, type OrdoIssue,
} from "@/lib/ordo-feed";

const PRIMARY="inline-flex min-h-11 items-center justify-center bg-[#890022] px-4 py-2 text-sm font-semibold text-white hover:bg-[#75081B] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] disabled:opacity-50";
const SECONDARY="inline-flex min-h-11 items-center justify-center border border-[#0B5C5A] px-4 py-2 text-sm font-semibold text-[#0B5C5A] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#0B5C5A] disabled:opacity-50";
function manilaMonth(){
  const p=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Manila",year:"numeric",month:"2-digit"}).formatToParts(new Date());
  return p.find(x=>x.type==="year")?.value+"-"+p.find(x=>x.type==="month")?.value;
}
function template(month:string){
  const data=ordoMonthDates(month).flatMap(date=>[blankOrdoEntry(date,"en"),blankOrdoEntry(date,"tl")]);
  const csv="\uFEFF"+Papa.unparse({fields:Array.from(ORDO_FIELDS),data:data.map(row=>ORDO_FIELDS.map(f=>row[f]))},{escapeFormulae:true});
  const url=URL.createObjectURL(new Blob([csv],{type:"text/csv;charset=utf-8"}));
  const a=document.createElement("a");a.href=url;a.download="ordo-"+month+"-template.csv";
  document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
}

export default function OrdoManagementPage(){
  const [month,setMonth]=useState(manilaMonth);
  const [rows,setRows]=useState<OrdoEntry[]>([]);
  const [issues,setIssues]=useState<OrdoIssue[]>([]);
  const [filename,setFilename]=useState("");
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState("");
  const [error,setError]=useState("");
  const operation=useRef(false);

  async function importFile(event:ChangeEvent<HTMLInputElement>){
    const file=event.target.files?.[0];event.target.value="";
    if(!file||operation.current)return;
    operation.current=true;setBusy(true);setRows([]);setIssues([]);setError("");setMessage("");setFilename(file.name);
    try {
      if(!file.name.toLowerCase().endsWith(".csv")||file.size>ORDO_MAX_CSV_BYTES)
        throw new Error("Choose a UTF-8 CSV file no larger than 3 MB.");
      const input=new TextDecoder("utf-8",{fatal:true}).decode(await file.arrayBuffer());
      // Skip genuinely empty physical lines only; never normalize passage text.
      const parsed=Papa.parse<string[]>(input.replace(/^\uFEFF/,""),{skipEmptyLines:true,delimiter:","});
      if(parsed.errors.length)throw new Error("CSV formatting error. Check quoted multiline fields.");
      const read=readOrdoCsvCells(parsed.data);
      const parsedRows=read.issues.length?read:validateOrdoBatch(read.rows);
      setIssues(parsedRows.issues);
      if(!parsedRows.issues.length){
        const size=new TextEncoder().encode(JSON.stringify(parsedRows.rows)).length;
        if(size>ORDO_MAX_REQUEST_BYTES)throw new Error("Split this CSV into smaller uploads.");
        setRows(parsedRows.rows);
        setMessage(parsedRows.rows.length+" entries ready to save.");
      }
    } catch(e){ setError(e instanceof Error?e.message:"Could not read the CSV."); }
    finally {operation.current=false;setBusy(false);}
  }
  async function save(){
    if(operation.current||!rows.length||issues.length)return;
    // Explicit Save click commits the validated batch; do not depend on native confirmation.
    operation.current=true;setBusy(true);setError("");setMessage("");
    try{
      const {data,error:sessionError}=await getSupabaseBrowserClient().auth.getSession();
      if(sessionError||!data.session)throw new Error("Sign in again to save the Ordo.");
      const response=await fetch("/api/admin/ordo",{method:"POST",cache:"no-store",
        headers:{"Content-Type":"application/json","Authorization":"Bearer "+data.session.access_token},
        body:JSON.stringify(rows)});
      const result=await response.json();
      if(!response.ok){
        if(Array.isArray(result.issues))setIssues(result.issues);
        throw new Error(result.error||"The Ordo feed could not be saved.");
      }
      if(result.saved!==rows.length)throw new Error("Save could not be confirmed. Reload the Ordo before retrying.");
      setRows([]);setMessage(result.saved+" entries saved to the Ordo feed.");
    }catch(e){setError(e instanceof Error?e.message:"The Ordo feed could not be saved.");}
    finally{operation.current=false;setBusy(false);}
  }
  return <div className="space-y-6">
    <header>
      <h1 className={ebGaramond.className+" text-[42px] leading-tight sm:text-[54px]"}>Ordo Management</h1>
      <p className="mt-3 max-w-[720px] text-sm leading-7 text-[#5F4A4F]">Upload your prepared liturgical data to update the public Ordo and printable readings. Complete content and licensing review outside LMR before saving.</p>
      <Link href="/ordo" className="mt-2 inline-flex min-h-11 items-center text-sm font-semibold text-[#0B5C5A] underline">View the Ordo</Link>
    </header>
    <section className="border border-[#E6DADC] bg-white p-5 sm:p-6 space-y-5" aria-labelledby="upload-heading">
      <h2 id="upload-heading" className="text-lg font-semibold">CSV upload</h2>
      <div className="flex flex-wrap gap-3 items-end">
        <label className="text-sm font-semibold">Template month
          <input type="month" min="2000-01" max="2099-12" className="mt-1 block min-h-11 border border-[#D8C5CA] px-3" value={month} onChange={e=>setMonth(e.target.value)} disabled={busy}/>
        </label>
        <button type="button" className={SECONDARY} disabled={busy||!ordoMonthDates(month).length} onClick={()=>template(month)}>Download CSV template</button>
      </div>
      <p className="text-sm text-[#5F4A4F] leading-6">The template includes English and Filipino rows for every day. Remove rows you are not submitting. Use YYYY-MM-DD dates, a unique Mass variant (e.g. day or vigil), and en or tl for language. Save as UTF-8 CSV. Upload 1–250 entries, up to 3 MB; files can cover more than one month.</p>
      <div>
        <label htmlFor="ordo-csv" className="mb-2 block text-sm font-semibold">Choose CSV file</label>
        <input id="ordo-csv" type="file" accept=".csv,text/csv" disabled={busy} onChange={importFile}
          className="block max-w-full text-sm file:mr-3 file:border-0 file:bg-[#890022] file:px-4 file:py-3 file:font-semibold file:text-white"/>
        {filename&&<p className="mt-2 text-sm break-all text-[#5F4A4F]">{filename}</p>}
      </div>
      {busy&&<p role="status" className="text-sm">{rows.length?"Saving the Ordo feed…":"Validating CSV…"}</p>}
      {message&&<p role="status" className="font-medium text-[#0B5C5A]">{message}</p>}
      {error&&<p role="alert" className="font-medium text-[#890022]">{error}</p>}
      {issues.length>0&&<div role="alert" className="border border-[#D2B8BC] p-4 text-sm">
        <p className="font-semibold">Correct these issues in your CSV and upload it again.</p>
        <ul className="mt-2 max-h-64 list-disc overflow-auto pl-5 space-y-1">
          {issues.map((issue,i)=><li key={i}>CSV row {issue.row}: {issue.message}</li>)}
        </ul>
      </div>}
      {!!rows.length&&<div className="overflow-x-auto">
        <table className="w-full min-w-[530px] text-sm text-left">
          <thead className="bg-[#F7E9ED]"><tr>{["Date","Mass variant","Language","Celebration"].map(s=><th scope="col" key={s} className="p-3">{s}</th>)}</tr></thead>
          <tbody>{rows.map(row=><tr key={row.date+"|"+row.variant+"|"+row.language} className="border-b border-[#E6DADC]"><td className="p-3">{row.date}</td><td className="p-3">{row.variant}</td><td className="p-3">{row.language==="tl"?"Filipino":"English"}</td><td className="p-3">{row.celebration}</td></tr>)}</tbody>
        </table>
      </div>}
      <p id="ordo-save-help" className="text-sm leading-6 text-[#5F4A4F]">Saving updates matching dates, Mass variants and languages. Other entries stay unchanged. Choose a valid CSV to enable Save.</p>
      <button type="button" className={PRIMARY} aria-describedby="ordo-save-help" aria-busy={busy} disabled={busy||!rows.length||!!issues.length} onClick={()=>void save()}>{busy?(rows.length?"Saving…":"Validating CSV…"):"Save and update Ordo"}</button>
    </section>
  </div>;
}

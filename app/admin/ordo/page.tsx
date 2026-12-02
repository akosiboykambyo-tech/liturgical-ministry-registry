"use client";

import { useRef, useState, type ChangeEvent } from "react";
import Papa from "papaparse";
import { ebGaramond } from "@/app/fonts";
import Link from "next/link";

// Browser-only editorial workflow prototype. No data is sent to the registry,
// persisted in browser storage, or published. The existing admin layout is
// not a substitute for server-side authorization in the future write API.
const FIELDS = [
  "date", "variant", "language", "celebration", "season", "color", "rank",
  "first_reference", "first_text", "psalm_reference", "psalm_response", "psalm_text",
  "second_reference", "second_text", "acclamation_reference", "acclamation_text",
  "gospel_reference", "gospel_text", "prayer_of_the_faithful", "source", "local_note",
] as const;
type Field = (typeof FIELDS)[number];
type Entry = Record<Field, string>;

const LABELS: Record<Field, string> = {
  date: "Liturgical date", variant: "Mass variant / identifier", language: "Reading language",
  celebration: "Liturgical celebration", season: "Liturgical season", color: "Liturgical color",
  rank: "Liturgical rank", first_reference: "First reading reference", first_text: "First reading text",
  psalm_reference: "Psalm reference", psalm_response: "Psalm response", psalm_text: "Psalm verses",
  second_reference: "Second reading reference", second_text: "Second reading text",
  acclamation_reference: "Gospel acclamation reference", acclamation_text: "Gospel acclamation text",
  gospel_reference: "Gospel reference", gospel_text: "Gospel text",
  prayer_of_the_faithful: "Prayer of the Faithful", source: "Source / edition / page", local_note: "Local liturgical notes",
};
const COLORS = ["green", "violet", "white", "red", "rose", "black", "gold"];
const SEASONS = ["Advent", "Christmas", "Lent", "Paschal Triduum", "Easter", "Ordinary Time"];
const RANKS = ["Weekday", "Sunday", "Optional Memorial", "Memorial", "Feast", "Solemnity", "Other"];
const TEXT_FIELDS: Field[] = ["first_text", "psalm_text", "second_text", "acclamation_text", "gospel_text", "prayer_of_the_faithful", "local_note"];
const REQUIRED: Field[] = ["date", "variant", "language", "celebration", "season", "color", "rank", "first_reference", "psalm_reference", "gospel_reference", "source"];
const MAX_ROWS = 250;
const MAX_BYTES = 3 * 1024 * 1024;
const PANEL = "border border-[#E6DADC] bg-white p-5 sm:p-6";
const INPUT = "min-h-[44px] w-full border border-[#D8C5CA] bg-white px-3 py-2 text-sm leading-6 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#970E24]";
const PRIMARY = "inline-flex min-h-[44px] items-center justify-center bg-[#890022] px-4 py-2 text-sm font-semibold text-white hover:bg-[#75081B] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#890022] disabled:opacity-50";
const SECONDARY = "inline-flex min-h-[44px] items-center justify-center border border-[#0B5C5A] px-4 py-2 text-sm font-semibold text-[#0B5C5A] focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#0B5C5A] disabled:opacity-50";

function manilaMonth(): string {
  const p = new Intl.DateTimeFormat("en-CA", {timeZone:"Asia/Manila", year:"numeric", month:"2-digit"}).formatToParts(new Date());
  return p.find((x) => x.type === "year")?.value + "-" + p.find((x) => x.type === "month")?.value;
}
function validMonth(month: string): boolean { return /^20\d{2}-(0[1-9]|1[0-2])$/.test(month); }
function datesFor(month: string): string[] {
  if (!validMonth(month)) return [];
  const [y,m] = month.split("-").map(Number);
  return Array.from({length:new Date(Date.UTC(y,m,0)).getUTCDate()}, (_,i) => month+"-"+String(i+1).padStart(2,"0"));
}
function blank(date: string): Entry {
  const row = {} as Entry;
  FIELDS.forEach((key) => { row[key] = ""; });
  row.date = date; row.variant = "day"; row.language = "tl";
  return row;
}
function keyOf(row: Entry): string {
  return [row.date, row.variant.trim().toLowerCase(), row.language].join("|");
}
function validate(row: Entry, month: string, counts: Map<string,number>): string[] {
  const issues: string[] = [];
  for (const name of REQUIRED) if (!row[name].trim()) issues.push(LABELS[name]+" is required");
  if (!datesFor(month).includes(row.date)) issues.push("Date must be a valid YYYY-MM-DD date in the selected month");
  if (!/^[a-z0-9][a-z0-9_-]{0,63}$/i.test(row.variant)) issues.push("Variant must be a short stable identifier, e.g. day or vigil");
  if (!["tl","en"].includes(row.language)) issues.push("Language must be tl or en");
  if (row.color && !COLORS.includes(row.color)) issues.push("Unknown liturgical color");
  if (row.season && !SEASONS.includes(row.season)) issues.push("Unknown liturgical season");
  if (row.rank && !RANKS.includes(row.rank)) issues.push("Unknown liturgical rank");
  if ((counts.get(keyOf(row)) ?? 0)>1) issues.push("Duplicate date + variant + language");
  if (row.second_text.trim() && !row.second_reference.trim()) issues.push("Second reading text requires its reference");
  for (const field of FIELDS) {
    if (row[field].length > (TEXT_FIELDS.includes(field) ? 25000 : 500)) issues.push(LABELS[field]+" exceeds the length limit");
  }
  return issues;
}
function download(name: string, content: string, type: string) {
  const url = URL.createObjectURL(new Blob([content], {type}));
  const a = document.createElement("a"); a.href = url; a.download = name;
  document.body.appendChild(a); a.click(); a.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 1000);
}
function csv(rows: Entry[]): string {
  // Protect spreadsheet users against formula injection on export.
  return "\uFEFF"+Papa.unparse({fields:Array.from(FIELDS),data:rows.map((row) => FIELDS.map((f) => row[f]))}, {escapeFormulae:true});
}

export default function OrdoManagementPreview() {
  const [month,setMonth] = useState(manilaMonth);
  const [rows,setRows] = useState<Entry[]>([]);
  const [selected,setSelected] = useState<number|null>(null);
  const [message,setMessage] = useState("");
  const [error,setError] = useState("");
  const [busy,setBusy] = useState(false);
  const version = useRef(0);
  const dates = datesFor(month);
  const counts = new Map<string,number>();
  rows.forEach((row) => counts.set(keyOf(row),(counts.get(keyOf(row)) ?? 0)+1));
  const issues = rows.map((row) => validate(row,month,counts));
  const covered = new Set(rows.filter((row,i) => issues[i].length===0).map((row) => row.date));
  const completeText = rows.filter((row,i) => issues[i].length===0 && row.first_text.trim() && row.psalm_text.trim() && row.psalm_response.trim() && row.gospel_text.trim() && (!row.second_reference.trim() || row.second_text.trim())).length;
  const missing = dates.filter((d) => !covered.has(d));
  const active = selected===null ? undefined : rows[selected];
  function replaceRows(next: Entry[], notice: string) {
    setRows(next); setSelected(next.length ? 0 : null); setMessage(notice); setError("");
  }
  function confirmReplace(): boolean {
    return rows.length===0 || window.confirm("Replace the current in-memory draft? Export a backup first if needed.");
  }
  async function importFile(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    event.target.value = "";
    if (!file || !validMonth(month) || !confirmReplace()) return;
    setError(""); setMessage(""); setBusy(true);
    const current = ++version.current;
    try {
      if (!file.name.toLowerCase().endsWith(".csv") || file.size>MAX_BYTES) throw new Error("Choose a UTF-8 CSV file no larger than 3 MB.");
      const input = (await file.text()).replace(/^\uFEFF/,"");
      const parsed = Papa.parse<string[]>(input,{skipEmptyLines:"greedy"});
      if (parsed.errors.length) throw new Error("CSV formatting error. Check quotes and multiline cells, then export again.");
      const [header,...body] = parsed.data;
      if (!header || header.length!==FIELDS.length || FIELDS.some((name,i) => header[i]?.trim()!==name)) throw new Error("The column headers or order do not match the current template.");
      if (body.length===0 || body.length>MAX_ROWS) throw new Error("Import 1–250 entries at a time.");
      const next = body.map((cells,i) => {
        if (cells.length!==FIELDS.length) throw new Error("Row "+(i+2)+" has the wrong number of columns.");
        const row = {} as Entry;
        FIELDS.forEach((key,j) => { row[key] = TEXT_FIELDS.includes(key) ? cells[j] : cells[j].trim(); });
        return row;
      });
      if (current===version.current) replaceRows(next, next.length+" entries loaded for review. No records have been saved or published.");
    } catch(e) {
      if (current===version.current) setError(e instanceof Error ? e.message : "Could not read the CSV.");
    } finally {
      if (current===version.current) setBusy(false);
    }
  }
  function changeField(field: Field,value: string) {
    if (selected===null) return;
    setRows((old) => old.map((row,i) => i===selected ? {...row,[field]:value} : row));
  }
  const choices: Partial<Record<Field,string[]>> = {language:["tl","en"],color:COLORS,season:SEASONS,rank:RANKS};
  function renderField(field: Field) {
    if (!active) return null;
    const options = choices[field];
    const value = active[field];
    const id = "ordo-field-"+field;
    return <div key={field} className={TEXT_FIELDS.includes(field)?"sm:col-span-2":""}>
      <label htmlFor={id} className="mb-1 block text-sm font-semibold">{LABELS[field]}{REQUIRED.includes(field)?" *":""}</label>
      {options ? <select id={id} className={INPUT} value={value} onChange={(e)=>changeField(field,e.target.value)}>
        <option value="">Select</option>
        {value && !options.includes(value) && <option value={value}>{value} (review)</option>}
        {options.map((o)=><option key={o} value={o}>{o==="tl"?"Filipino":o==="en"?"English":o}</option>)}
      </select> : TEXT_FIELDS.includes(field) ? <textarea id={id} className={INPUT} rows={5} maxLength={25000} value={value} onChange={(e)=>changeField(field,e.target.value)}/> :
      <input id={id} className={INPUT} type="text" maxLength={500} value={value} onChange={(e)=>changeField(field,e.target.value)}/>}
    </div>;
  }

  return <div className="space-y-6">
    <header>
      <p className="text-xs font-bold uppercase tracking-[0.13em] text-[#890022]">Editorial workflow · Prototype</p>
      <h1 className={ebGaramond.className+" mt-2 text-[42px] leading-tight sm:text-[54px]"}>Ordo Management</h1>
      <p className="mt-3 max-w-[760px] text-sm leading-7 text-[#5F4A4F]">Prepare monthly calendar entries and authorized reading texts. Test the import and review process in your browser before enabling database storage.</p>
      <Link href="/ordo" className="mt-2 inline-flex min-h-[44px] items-center text-sm font-semibold text-[#0B5C5A] underline">View public Ordo preview</Link>
    </header>
    <div role="note" className="border-l-4 border-[#890022] bg-[#F7E9ED] p-4 text-sm leading-6">
      <strong>Draft workspace only.</strong> Nothing is saved to Supabase or published. Changes are lost on refresh or navigation; export a backup before leaving. Use sample or authorized texts only.
    </div>
    <section className={PANEL} aria-labelledby="month-heading">
      <h2 id="month-heading" className="text-lg font-semibold">Monthly import</h2>
      <div className="mt-4 flex flex-wrap items-end gap-3">
        <div><label htmlFor="ordo-month" className="mb-1 block text-sm font-semibold">Month</label>
          <input id="ordo-month" type="month" min="2000-01" max="2099-12" className={INPUT} disabled={busy} value={month} onChange={(e)=>{
            const next=e.target.value;
            if (next===month || !validMonth(next) || !confirmReplace()) return;
            setMonth(next); replaceRows([],"Month changed. Generate or import a new draft.");
          }}/></div>
        <button className={SECONDARY} disabled={busy || !dates.length} onClick={()=>download("ordo-"+month+"-template.csv",csv(dates.map(blank)),"text/csv;charset=utf-8")}>Download CSV template</button>
        <button className={SECONDARY} disabled={busy || !dates.length} onClick={()=>{if(confirmReplace()) replaceRows(dates.map(blank),"Blank draft created for every day of the month.");}}>Create blank month</button>
      </div>
      <p className="mt-3 text-sm leading-6 text-[#5F4A4F]">Open the CSV in Excel, keep dates as YYYY-MM-DD text, and save as CSV UTF-8. Duplicate a date for a different Mass variant or language. Keep the same column headers and order. Long passages and line breaks are supported in quoted CSV cells.</p>
      <div className="mt-5">
        <label htmlFor="ordo-csv" className="mb-2 block text-sm font-semibold">Import prepared CSV</label>
        <input id="ordo-csv" type="file" accept=".csv,text/csv" disabled={busy} onChange={importFile} className="block max-w-full text-sm file:mr-3 file:border-0 file:bg-[#890022] file:px-4 file:py-3 file:font-semibold file:text-white"/>
        <p className="mt-2 text-xs text-[#5F4A4F]">CSV UTF-8 only · 3 MB maximum · up to 250 rows. No automatic source requests.</p>
      </div>
      {busy && <p role="status" className="mt-3 text-sm">Reading CSV…</p>}
      {message && <p role="status" className="mt-3 text-sm text-[#0B5C5A]">{message}</p>}
      {error && <p role="alert" className="mt-3 text-sm font-semibold text-[#890022]">{error}</p>}
    </section>
    <section aria-label="Monthly coverage" className="grid grid-cols-2 gap-3 lg:grid-cols-4">
      {[["Calendar days",dates.length],["Days with valid references",covered.size],["Days needing review",missing.length],["Rows with core texts",completeText]].map(([label,value])=><div key={label} className={PANEL}><p className="text-sm text-[#5F4A4F]">{label}</p><p className={ebGaramond.className+" mt-1 text-[36px] leading-tight"}>{value}</p></div>)}
    </section>
    {rows.length>0 && <section className={PANEL} aria-labelledby="draft-heading">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 id="draft-heading" className="text-lg font-semibold">Draft entries ({rows.length})</h2>
        <div className="flex flex-wrap gap-2">
          <button className={SECONDARY} disabled={busy || rows.length>=MAX_ROWS} onClick={()=>{setRows((old)=>[...old,blank(active?.date ?? dates[0])]);setSelected(rows.length);}}>Add Mass / language</button>
          <button className={PRIMARY} disabled={busy} onClick={()=>download("ordo-"+month+"-draft.csv",csv(rows),"text/csv;charset=utf-8")}>Export draft CSV</button>
        </div>
      </div>
      <p className="mt-3 text-sm leading-6 text-[#5F4A4F]">Reference validation is not liturgical or copyright approval. No draft can be published from this prototype.</p>
      <div className="mt-4 max-h-[420px] overflow-auto">
        <table className="w-full min-w-[650px] text-left text-sm">
          <thead className="sticky top-0 bg-[#F7E9ED]"><tr>{["Date","Variant / language","Celebration","Validation","Edit"].map((s)=><th scope="col" key={s} className="p-3">{s}</th>)}</tr></thead>
          <tbody>{rows.map((row,i)=><tr key={i} className={"border-b border-[#E6DADC] "+(i===selected?"bg-[#FBF0F2]":"")}>
            <td className="p-3">{row.date}</td><td className="p-3">{row.variant} / {row.language}</td><td className="p-3">{row.celebration || "Not entered"}</td>
            <td className="p-3">{issues[i].length?issues[i].length+" issue(s)":"References ready"}</td>
            <td className="p-3"><button className={SECONDARY} aria-label={"Edit entry "+(i+1)+" "+row.date} aria-pressed={i===selected} onClick={()=>setSelected(i)}>Edit</button></td>
          </tr>)}</tbody>
        </table>
      </div>
    </section>}
    {active && selected!==null && <section className={PANEL} aria-labelledby="editor-heading">
      <div className="flex flex-wrap justify-between gap-3"><h2 id="editor-heading" className="text-lg font-semibold">Edit entry {selected+1} · {active.date}</h2>
        <button className={SECONDARY} onClick={()=>{if(window.confirm("Remove this draft entry?")){setRows((old)=>old.filter((_,i)=>i!==selected));setSelected(null);}}}>Remove entry</button></div>
      {issues[selected].length>0 && <div className="mt-4 border border-[#D2B8BC] p-4 text-sm" aria-live="polite">
        <p className="font-semibold">Review required</p><ul className="mt-2 list-disc space-y-1 pl-5">{issues[selected].map((issue)=><li key={issue}>{issue}</li>)}</ul>
      </div>}
      <p className="mt-4 text-xs text-[#5F4A4F]">* Required for reference validation. Text fields remain optional until the authorized full-text publishing workflow is implemented.</p>
      <div className="mt-4 grid gap-4 sm:grid-cols-2">{FIELDS.map(renderField)}</div>
      <p className="mt-5 text-sm text-[#5F4A4F]">Edits are reflected in the draft immediately. Export the CSV to keep them.</p>
    </section>}
    <section className={PANEL}>
      <h2 className="text-lg font-semibold">Coverage review</h2>
      <p className="mt-2 text-sm leading-6">{missing.length ? "Dates without any reference-valid entry: "+missing.join(", ") : "Every date has at least one reference-valid entry. Alternative celebrations and local precedence still require editorial review."}</p>
    </section>
  </div>;
}

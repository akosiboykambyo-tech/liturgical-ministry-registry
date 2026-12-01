"use client";
import { useCallback, useEffect, useRef, useState } from "react";
import { issueRegistryManifest, registryV2Rpc, type Manifest, type ManifestChunk, type ManifestSummary } from "@/lib/registry-v2-client";

export function RegistryV2Import({ onBusy, onReview }: { onBusy: (busy: boolean) => void; onReview: () => void }) {
  const [file, setFile] = useState<File | null>(null);
  const [year, setYear] = useState(new Date().getFullYear());
  const [items, setItems] = useState<Manifest[]>([]);
  const [selected, setSelected] = useState<Manifest | null>(null);
  const [summary, setSummary] = useState<ManifestSummary | null>(null);
  const [rows, setRows] = useState<ManifestChunk["rows"]>([]);
  const [busy, setBusy] = useState(false);
  const [confirmed, setConfirmed] = useState(false);
  const [error, setError] = useState("");
  const inFlight = useRef(false);
  const refresh = useCallback(async () => {
    const manifests = await registryV2Rpc<Manifest[]>("registry_list_owned_manifests_v2");
    if (!Array.isArray(manifests)) throw new Error("Unexpected manifest list.");
    setItems(manifests);
    return manifests;
  }, []);
  useEffect(() => { refresh().catch(e => setError(e.message)); }, [refresh]);
  async function run(work: () => Promise<void>) {
    if (inFlight.current) return;
    inFlight.current = true;
    setBusy(true); onBusy(true); setError("");
    try { await work(); }
    catch (e) { setError(e instanceof Error ? e.message : "Operation unconfirmed. Reload saved imports to resume."); }
    finally { inFlight.current = false; setBusy(false); onBusy(false); }
  }
  function choose(m: Manifest) {
    setSelected(m); setSummary(m.summary); setRows([]); setConfirmed(false);
  }
  async function stage() {
    if (!file) return;
    await run(async () => {
      const m = await issueRegistryManifest(file, year);
      const list = await refresh();
      const stored = list.find(x => x.manifest_id === m.manifest_id);
      if (!stored) throw new Error("Manifest saved but not listed. Refresh saved imports.");
      choose(stored); setFile(null);
    });
  }
  async function process() {
    if (!selected || !confirmed) return;
    const id = selected.manifest_id;
    if (!Number.isInteger(selected.row_count) || selected.row_count < 1 || selected.row_count > 3000) {
      setError("Unexpected manifest row count."); return;
    }
    await run(async () => {
      setRows([]);
      // Replaying source ordinals is safe even after refresh or reassignment.
      // No row payload, hash or legacy write is sent by this client.
      for (let first = 1; first <= selected.row_count; first += 100) {
        const ordinals = Array.from({length: Math.min(100, selected.row_count - first + 1)}, (_, i) => first + i);
        const args = {p_request_id: crypto.randomUUID(), p_manifest_id: id, p_row_numbers: ordinals};
        const result = await registryV2Rpc<ManifestChunk>("registry_submit_manifest_chunk_v2", args);
        if (result.status !== "accepted" || result.manifest_id !== id || !Array.isArray(result.rows) ||
            result.rows.length !== ordinals.length || result.rows.some((r,i) => r.row_number !== ordinals[i]))
          throw new Error("Unconfirmed chunk response. Reload and resume this manifest.");
        setSummary(result.summary);
        setRows(prev => [...prev, ...result.rows]);
      }
      await refresh();
      setConfirmed(false);
    });
  }
  const button = "border border-[#890022] px-4 py-2 text-sm font-medium text-[#890022] disabled:opacity-50 focus-visible:outline focus-visible:outline-2 focus-visible:outline-[#890022]";
  return <section className="space-y-4 border border-[#E3D7DA] border-t-2 border-t-[#890022] bg-white p-4 sm:p-5">
    <h2 className="text-lg font-semibold">Trusted registration import</h2>
    <p className="text-sm text-muted-foreground">Upload the current four-column registration CSV. Every source record receives a durable outcome. Duplicate cases go to Identity Review.</p>
    <a className="text-sm underline text-[#890022]" download="liturgical-ministry-import-template.csv" href={"data:text/csv;charset=utf-8," + encodeURIComponent("First Name,Last Name,Parish,Ministry\r\nJuan,Dela Cruz,San Bartolome Parish,Mother Butler Guild\r\n")}>Download registration template</a>
    {error && <p role="alert" className="border-l-2 border-red-700 bg-red-50 p-3 text-sm">{error}</p>}
    <div className="grid gap-3 sm:grid-cols-2">
      <label className="block text-sm">CSV file<input type="file" accept=".csv,text/csv" disabled={busy} className="mt-1 block w-full text-sm" onChange={e=>setFile(e.target.files?.[0] ?? null)}/></label>
      <label className="block text-sm">Service year<input type="number" min={2000} max={2100} value={year} disabled={busy} onChange={e=>setYear(Number(e.target.value))} className="mt-1 block w-full border p-2"/></label>
    </div>
    <button type="button" disabled={busy || !file} onClick={stage} className={button}>Prepare trusted manifest</button>
    <div className="space-y-2 border-t pt-4">
      <div className="flex flex-wrap items-center justify-between gap-2"><h3 className="font-semibold">Saved imports</h3><button type="button" disabled={busy} className={button} onClick={()=>run(async()=>{await refresh();})}>Refresh</button></div>
      {items.length === 0 && <p className="text-sm text-muted-foreground">No saved manifests.</p>}
      {items.map(m=><button key={m.manifest_id} type="button" disabled={busy} onClick={()=>choose(m)} aria-pressed={selected?.manifest_id===m.manifest_id} className="flex w-full flex-wrap justify-between gap-2 border p-3 text-left text-sm hover:bg-[#FBF4F5] aria-pressed:border-[#890022]">
        <span className="break-all">{m.file_name}</span><span>{m.summary.row_count-m.summary.not_submitted}/{m.row_count} processed · {m.summary.status}</span>
      </button>)}
    </div>
    {selected && summary && <div className="space-y-3 border-t pt-4">
      <h3 className="break-all font-medium">{selected.file_name}</h3>
      <div role="status" aria-live="polite" className="text-sm">{summary.row_count-summary.not_submitted} of {summary.row_count} processed · {summary.created} created · {summary.review_required} review required · {summary.rejected} rejected</div>
      <progress aria-label="Registration import progress" max={summary.row_count} value={summary.row_count-summary.not_submitted} className="w-full"/>
      {summary.status!=="completed"&&<label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={confirmed} disabled={busy} onChange={e=>setConfirmed(e.target.checked)} className="mt-1 accent-[#890022]"/>I understand this import creates Pending Verification registrations and saves unresolved identity cases for independent review.</label>}
      <div className="flex flex-wrap gap-2"><button className={button} type="button" disabled={busy || !confirmed || summary.status==="completed"} onClick={process}>{busy?"Processing…":"Start or resume import"}</button><button type="button" disabled={busy} className={button} onClick={onReview}>Identity Review</button></div>
      {rows.length>0 && <details><summary className="cursor-pointer text-sm">Source-row outcomes ({rows.length})</summary><div className="max-h-80 overflow-auto"><table className="w-full text-left text-sm"><thead><tr><th scope="col">Row</th><th scope="col">Outcome</th><th scope="col">Reference</th></tr></thead><tbody>{rows.map(r=><tr key={r.row_number} className="border-t"><td>{r.row_number}</td><td>{r.outcome.status.replaceAll("_"," ")}</td><td className="break-all">{r.outcome.uid ?? r.outcome.case_id ?? "—"}</td></tr>)}</tbody></table></div></details>}
    </div>}
  </section>;
}

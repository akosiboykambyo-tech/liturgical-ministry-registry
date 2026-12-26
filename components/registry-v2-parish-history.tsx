"use client";
import { useEffect, useState } from "react";
import { registryV2Enabled, registryV2Rpc } from "@/lib/registry-v2-client";

type Move = { kind: "transfer" | "correction"; from_parish: string; to_parish: string; transferred_on: string | null; recorded_at: string; approval_reference: string; approved_on: string };

/** Parish changes for one member. Administrators only; never on public pages. */
export function RegistryV2ParishHistory({ memberId }: { memberId: string }) {
  const [moves, setMoves] = useState<Move[] | null>(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    if (!registryV2Enabled) return;
    let current = true;
    setMoves(null); setFailed(false);
    registryV2Rpc<Move[]>("registry_get_parish_history_v2", { p_member_id: memberId })
      .then(data => { if (current) { if (Array.isArray(data)) setMoves(data); else setFailed(true); } })
      .catch(() => { if (current) setFailed(true); });
    return () => { current = false; };
  }, [memberId]);
  if (!registryV2Enabled || (!failed && !moves?.length)) return null;
  return <section aria-labelledby="parish-history" className="space-y-2 border border-[#E3D7DA] bg-white p-4 text-sm">
    <h2 id="parish-history" className="font-semibold">Parish history</h2>
    {failed ? <p role="alert">Parish history could not be loaded.</p>
      : <ul className="space-y-2">{moves?.map((m, i) => <li key={i}>
        <p>{m.from_parish} → {m.to_parish}</p>
        <p className="text-muted-foreground">{m.kind === "transfer" ? `Transferred ${m.transferred_on}` : "Entry corrected"} · Commission approval {m.approval_reference}, {m.approved_on}</p>
      </li>)}</ul>}
  </section>;
}

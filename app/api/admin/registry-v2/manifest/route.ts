import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { MAX_CSV_BYTES, parseRegistryCsv } from "@/lib/registry-v2-csv";
import { registryV2ServerMode, registryV2ServerReady } from "@/lib/registry-v2-release-server";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
function reply(status: number, data: unknown) {
  return NextResponse.json(data, { status, headers: { "Cache-Control": "no-store" } });
}
export async function POST(request: NextRequest) {
  const mode = registryV2ServerMode();
  const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (mode.kind === "disabled" || !anon || !service)
    return reply(503, { error: "Trusted registration import is not enabled." });
  const url = mode.url;
  const token = request.headers.get("authorization")?.match(/^Bearer ([^\s]+)$/i)?.[1];
  if (!token || token.length > 8192) return reply(401, { error: "Sign in again." });
  const auth = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });
  try {
    const { data, error } = await auth.auth.getUser(token);
    if (error || !data.user || data.user.is_anonymous) return reply(401, { error: "Sign in again." });
    if (!await registryV2ServerReady(mode)) return reply(503, { error: "Restricted release is not active on the approved target." });
    let name: string;
    try { name = decodeURIComponent(request.headers.get("x-lmr-file-name") ?? ""); }
    catch { return reply(400, { error: "Invalid CSV filename." }); }
    const year = Number(request.headers.get("x-lmr-service-year"));
    if (!name || name.length > 240 || !/\.csv$/i.test(name) || /[\\/\x00-\x1f]/.test(name) ||
        !Number.isInteger(year) || year < 2000 || year > 2100)
      return reply(400, { error: "A valid CSV filename and service year are required." });
    // Stream and bound actual body bytes rather than trusting Content-Length.
    if (!request.body) return reply(400, { error: "CSV file required." });
    const reader = request.body.getReader();
    const parts: Uint8Array[] = [];
    let count = 0;
    try {
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        count += value.byteLength;
        if (count > MAX_CSV_BYTES) {
          await reader.cancel();
          return reply(413, { error: "CSV must not exceed 2 MiB." });
        }
        parts.push(value);
      }
    } finally { reader.releaseLock(); }
    const bytes = Buffer.concat(parts);
    let rows;
    try { rows = parseRegistryCsv(bytes, year); }
    catch (e) { return reply(400, { error: e instanceof Error ? e.message : "Invalid CSV." }); }
    const issuer = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
    const result = await issuer.rpc("registry_issue_application_csv_manifest_v2", {
      p_actor: data.user.id, p_file_name: name, p_bytes_hex: bytes.toString("hex"), p_rows: rows,
    });
    if (result.error) return reply(result.error.code === "42501" ? 403 : result.error.code === "55P03" ? 409 : result.error.code === "22023" ? 422 : 503,
      { error: "Manifest unavailable. Check authorization, existing imports and file limits. No legacy import was attempted.", code: result.error.code });
    if (typeof result.data?.manifest_id !== "string" || result.data?.row_count !== rows.length)
      return reply(503, { error: "Unexpected manifest response. Retrieve existing imports before retrying." });
    return reply(200, result.data);
  } catch {
    return reply(503, { error: "Import service unavailable. Retrieve existing imports before retrying." });
  }
}

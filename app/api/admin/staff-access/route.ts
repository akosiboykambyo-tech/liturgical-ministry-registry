import { createClient } from "@supabase/supabase-js";
import { NextRequest, NextResponse } from "next/server";
import { registryV2ServerMode, registryV2ServerReady } from "@/lib/registry-v2-release-server";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
const reply = (status: number, body: Record<string, unknown>) =>
  NextResponse.json(body, { status, headers: {
    "Cache-Control": "private, no-store, max-age=0", Vary: "Authorization",
    "X-Content-Type-Options": "nosniff",
  } });

// Launch scope: inspection only, no invitation or role mutation path.
export async function GET(request: NextRequest) {
  const mode = registryV2ServerMode();
  const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (mode.kind === "disabled" || !anon)
    return reply(503, { error: "Staff directory is not enabled in this environment." });
  const url = mode.url;
  const token = request.headers.get("authorization")?.match(/^Bearer ([^\s]+)$/i)?.[1];
  if (!token || token.length > 8192) return reply(401, { error: "Sign in again." });
  try {
    const client = createClient(url, anon, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: "Bearer " + token } },
    });
    const verified = await client.auth.getUser(token);
    if (verified.error || !verified.data.user || verified.data.user.is_anonymous)
      return reply(401, { error: "Sign in again." });
    if (!await registryV2ServerReady(mode)) return reply(503, { error: "Restricted release is not active on the approved target." });
    const result = await client.rpc("staff_access_launch_roster_v1");
    if (result.error) return reply(result.error.code === "42501" ? 403 : 503,
      { error: "Approved staff scope could not be verified. No directory data was disclosed." });
    if (!Array.isArray(result.data?.users) || result.data.users.length !== 3 ||
        result.data.currentUserId !== verified.data.user.id || result.data.mutationsEnabled !== false)
      return reply(503, { error: "Approved staff scope could not be verified." });
    return reply(200, result.data);
  } catch {
    return reply(503, { error: "Staff directory is temporarily unavailable." });
  }
}

export async function POST() {
  // Even setting the former mutation flag cannot authorize an unappointed role.
  return reply(403, { error: "Staff invitations, role grants and revocations are disabled in this release." });
}

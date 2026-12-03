import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { registryV2ServerMode, registryV2ServerReady } from "@/lib/registry-v2-release-server";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
function reply(status: number, ready: boolean) {
  return NextResponse.json({ready},{status,headers:{"Cache-Control":"private, no-store, max-age=0",Vary:"Authorization"}});
}
export async function GET(request: NextRequest) {
  const mode = registryV2ServerMode();
  const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (mode.kind === "disabled" || !anon) return reply(503,false);
  const token = request.headers.get("authorization")?.match(/^Bearer ([^\s]+)$/i)?.[1];
  if (!token || token.length > 8192) return reply(401,false);
  try {
    const client = createClient(mode.url,anon,{
      auth:{persistSession:false,autoRefreshToken:false},
      global:{headers:{Authorization:"Bearer "+token}},
    });
    const {data,error} = await client.auth.getUser(token);
    if (error || !data.user || data.user.is_anonymous) return reply(401,false);
    const admin = await client.rpc("registration_is_admin");
    if (admin.error || admin.data !== true) return reply(403,false);
    return await registryV2ServerReady(mode) ? reply(200,true) : reply(503,false);
  } catch { return reply(503,false); }
}

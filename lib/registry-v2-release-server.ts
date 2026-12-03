import { createClient } from "@supabase/supabase-js";
import { resolveRegistryReleaseMode, verifyRegistryReleaseMode, type RegistryReleaseMode } from "@/lib/registry-v2-release-policy";

// Server routes only. Never import this module in a client component.
export function registryV2ServerMode(): RegistryReleaseMode {
  return resolveRegistryReleaseMode({
    url: process.env.NEXT_PUBLIC_SUPABASE_URL,
    localFlag: process.env.LMR_V2_DISPOSABLE,
    publicMode: process.env.NEXT_PUBLIC_LMR_V2_RELEASE_MODE,
    serverMode: process.env.LMR_V2_RELEASE_MODE,
    expectedOrigin: process.env.LMR_V2_EXPECTED_SUPABASE_ORIGIN,
    targetFingerprint: process.env.LMR_V2_EXPECTED_TARGET_FINGERPRINT,
    catalogFingerprint: process.env.LMR_V2_EXPECTED_CATALOG_FINGERPRINT,
    artifactSha256: process.env.LMR_V2_EXPECTED_ARTIFACT_SHA256,
    applicationSha: process.env.LMR_V2_EXPECTED_APP_SHA,
    deployedApplicationSha: process.env.VERCEL_GIT_COMMIT_SHA,
  });
}

export async function registryV2ServerReady(mode: RegistryReleaseMode): Promise<boolean> {
  // No service credential goes to a URL until the exact origin and release
  // configuration have passed validation. Status is rechecked, not cached.
  return verifyRegistryReleaseMode(mode, async () => {
    if (mode.kind !== "restricted") return null;
    const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
    if (!key) return null;
    const client = createClient(mode.url,key,{ auth:{ persistSession:false,autoRefreshToken:false } });
    const result = await client.rpc("registry_release_status_v1").abortSignal(AbortSignal.timeout(8000));
    return result.error ? null : result.data;
  });
}

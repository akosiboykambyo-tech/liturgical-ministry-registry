/**
 * Pure activation policy. Browser feature intent is not authorization.
 * Production must match the configured database, and that database must list
 * the exact deployed commit as an owner-approved version.
 * No credentials, network calls or environment reads in this module.
 */
export interface RegistryReleaseConfig {
  url?: string;
  localFlag?: string;
  publicMode?: string;
  serverMode?: string;
  expectedOrigin?: string;
  targetFingerprint?: string;
  deployedApplicationSha?: string;
}
export type RegistryReleaseMode =
  | { kind: "disabled" }
  | { kind: "local"; url: string }
  | { kind: "restricted"; url: string; targetFingerprint: string;
      applicationSha: string };

const hash = (value: unknown, length: 40 | 64): value is string =>
  typeof value === "string" && (length === 40 ? /^[a-f0-9]{40}$/ : /^[a-f0-9]{64}$/).test(value);

export function resolveRegistryReleaseMode(c: RegistryReleaseConfig): RegistryReleaseMode {
  if (c.publicMode || c.serverMode) {
    // Any partial or invalid restricted intent denies instead of falling back.
    if (c.publicMode !== "restricted" || c.serverMode !== "restricted" ||
        !c.url || !c.expectedOrigin || !/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(c.expectedOrigin) ||
        (c.url !== c.expectedOrigin && c.url !== c.expectedOrigin + "/") ||
        !hash(c.targetFingerprint,64) || !hash(c.deployedApplicationSha,40)) return { kind: "disabled" };
    return { kind: "restricted", url: c.expectedOrigin, targetFingerprint: c.targetFingerprint,
      applicationSha: c.deployedApplicationSha };
  }
  if (c.localFlag === "true" && c.url && /^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(c.url))
    return { kind: "local", url: c.url };
  return { kind: "disabled" };
}

export function matchesRegistryReleaseStatus(mode: RegistryReleaseMode, value: unknown): boolean {
  if (mode.kind !== "restricted" || !value || typeof value !== "object" || Array.isArray(value)) return false;
  const s = value as Record<string, unknown>;
  return s.contract_version === "rc1-restricted-v1" &&
    s.phase === "active" && s.compatible === true && s.activated === true &&
    s.target_fingerprint === mode.targetFingerprint &&
    // The database compares its own structure with the approved one (compatible).
    Array.isArray(s.approved_application_shas) && s.approved_application_shas.includes(mode.applicationSha);
}

export async function verifyRegistryReleaseMode(
  mode: RegistryReleaseMode, probe: () => Promise<unknown>
): Promise<boolean> {
  if (mode.kind === "disabled") return false;
  // The existing signed synthetic fixture remains loopback-only. Operational
  // candidate RPCs additionally enforce activation in the database itself.
  if (mode.kind === "local") return true;
  try { return matchesRegistryReleaseStatus(mode, await probe()); }
  catch { return false; }
}

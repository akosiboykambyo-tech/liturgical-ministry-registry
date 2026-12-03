import { getSupabaseBrowserClient } from "@/lib/supabase/client";

// Explicit remote intent chooses the restricted UI even on misconfiguration:
// never fall back to legacy writes merely because readiness cannot be proven.
const remoteReleaseIntent = Boolean(process.env.NEXT_PUBLIC_LMR_V2_RELEASE_MODE);
export const registryV2Enabled = remoteReleaseIntent || (process.env.NEXT_PUBLIC_LMR_V2_DISPOSABLE === "true" &&
  /^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(process.env.NEXT_PUBLIC_SUPABASE_URL ?? ""));

export class RegistryV2Error extends Error {
  constructor(message: string, public readonly code?: string) { super(message); }
}
export async function registryV2Rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  if (!registryV2Enabled) throw new RegistryV2Error("Registry v2 is not enabled in this environment.");
  if (remoteReleaseIntent) {
    try {
      const session = await getSupabaseBrowserClient().auth.getSession();
      const token = session.data.session?.access_token;
      if (session.error || !token) throw new Error("Sign-in required");
      const response = await fetch("/api/admin/registry-v2/readiness", {
        headers: { Authorization: "Bearer " + token }, cache: "no-store",
      });
      if (!response.ok || (await response.json()).ready !== true) throw new Error("Release not ready");
    } catch {
      throw new RegistryV2Error("Restricted registry is unavailable. No legacy operation was attempted.");
    }
  }
  const { data, error } = await getSupabaseBrowserClient().rpc(name, args);
  if (error) throw new RegistryV2Error(error.code === "55P03" ? "Registry is busy. Retry the same request." :
    error.code === "42501" ? "You are not authorized for this operation." :
    "The secure operation could not be confirmed. Check the recorded outcome before retrying.", error.code);
  if (data === null || typeof data !== "object") throw new RegistryV2Error("Invalid secure response.");
  return data as T;
}
export type ManifestSummary = {
  status: "processing" | "completed"; row_count: number; created: number; review_required: number;
  rejected: number; not_submitted: number; unresolved: number;
};
export type Manifest = { manifest_id: string; file_name: string; row_count: number; summary: ManifestSummary };
export type ManifestChunk = { status: string; manifest_id: string; summary: ManifestSummary;
  rows: { row_number: number; outcome: { status: string; case_id?: string; uid?: string } }[] };

export async function issueRegistryManifest(file: File, year: number) {
  if (!registryV2Enabled) throw new RegistryV2Error("Registry v2 is unavailable.");
  const { data } = await getSupabaseBrowserClient().auth.getSession();
  if (!data.session) throw new RegistryV2Error("Sign in again.");
  if (file.size === 0 || file.size > 2 * 1024 * 1024) throw new RegistryV2Error("Choose a CSV of at most 2 MiB.");
  const response = await fetch("/api/admin/registry-v2/manifest", {
    method: "POST",
    headers: { Authorization: "Bearer " + data.session.access_token,
      "Content-Type": "text/csv", "X-LMR-File-Name": encodeURIComponent(file.name), "X-LMR-Service-Year": String(year) },
    body: file, cache: "no-store",
  });
  const body = await response.json();
  if (!response.ok) throw new RegistryV2Error(body.error ?? "Import unavailable.", body.code);
  if (typeof body.manifest_id !== "string" || !Number.isInteger(body.row_count))
    throw new RegistryV2Error("Unexpected manifest response.");
  return body as { manifest_id: string; file_name: string; row_count: number };
}

type Identity = {first_name:string;last_name:string;parish:string};
type IdentitySubject = Identity & {member_id:string;uid:string;identity_revision:number};
export type IdentityRequest = {body:string;id:string};
export async function submitRegistryIdentityCorrection(
  member: Identity & {id:string;uid:string;identity_revision?:number}, proposed: Identity,
  request: {current:IdentityRequest|null},
) {
  const subject = await registryV2Rpc<IdentitySubject>("registry_get_identity_subject_v2",{p_member_id:member.id});
  if (subject.member_id!==member.id || subject.uid!==member.uid ||
      subject.first_name!==member.first_name || subject.last_name!==member.last_name || subject.parish!==member.parish ||
      (member.identity_revision!==undefined && subject.identity_revision!==member.identity_revision) ||
      !Number.isSafeInteger(subject.identity_revision))
    throw new RegistryV2Error("Member identity changed. Reload the record before requesting a correction.");
  const args={p_member_id:member.id,p_data:proposed,p_expected_subject:subject};
  const body=JSON.stringify(args);
  if(request.current?.body!==body) request.current={body,id:crypto.randomUUID()};
  const result=await registryV2Rpc<{status:string;case_id?:string}>("registry_submit_identity_change_v2",{p_request_id:request.current.id,...args});
  if(result.status==="unchanged") return "Identity is unchanged.";
  if((result.status==="review_required"||result.status==="referred")&&result.case_id)
    return (result.status==="referred"?"Parish transfer referred for supervised review. ":"Correction submitted for independent review. ")+"Case: "+result.case_id+". Existing member unchanged.";
  throw new RegistryV2Error("Correction not confirmed. Reload the record and check Identity Review.");
}

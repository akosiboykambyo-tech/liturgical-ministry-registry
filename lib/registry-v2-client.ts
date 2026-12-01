import { getSupabaseBrowserClient } from "@/lib/supabase/client";

export const registryV2Enabled = process.env.NEXT_PUBLIC_LMR_V2_DISPOSABLE === "true" &&
  /^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "");

export class RegistryV2Error extends Error {
  constructor(message: string, public readonly code?: string) { super(message); }
}
export async function registryV2Rpc<T>(name: string, args: Record<string, unknown> = {}): Promise<T> {
  if (!registryV2Enabled) throw new RegistryV2Error("Registry v2 is not enabled in this environment.");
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

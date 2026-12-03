import type { Member, MemberMinistry } from "@/lib/types";
import { getExpirationStatus } from "@/lib/constants";

/** Matches the approved inclusive annual-validity certificate gate.
 * This batch preflight never alters member data, issuance counts or validity.
 */
type BulkCertificateAssignment = Pick<MemberMinistry, "id" | "member_id" | "ministry" | "status" | "expiration_date">;
export type BulkCertificateMember = Pick<Member, "id" | "uid" | "first_name" | "last_name" | "parish" | "ministries"> & { member_ministries: BulkCertificateAssignment[] };
export type BulkCertificateEntry = {
  member: BulkCertificateMember;
  assignment: BulkCertificateAssignment;
};
export type BulkCertificateExclusion = {
  memberId: string;
  memberName: string;
  ministry: string;
  reason: string;
};
export type BulkCertificatePlan = {
  eligible: BulkCertificateEntry[];
  excluded: BulkCertificateExclusion[];
};

export const MAX_BULK_CERTIFICATES = 100;

export function buildBulkCertificatePlan(
  members: BulkCertificateMember[],
  ministryFilter: readonly string[]
): BulkCertificatePlan {
  if (ministryFilter.length === 0) return { eligible: [], excluded: [] };

  const requested = new Set(ministryFilter);
  const now = new Date(); // One civil-date snapshot per reviewed plan.
  const seen = new Set<string>();
  const eligible: BulkCertificateEntry[] = [];
  const excluded: BulkCertificateExclusion[] = [];

  for (const member of members) {
    const name = (member.first_name + " " + member.last_name).trim();
    const assignments = (member.member_ministries ?? []).filter((entry) =>
      requested.has(entry.ministry)
    ).slice().sort((a, b) => a.ministry.localeCompare(b.ministry) || String(a.id).localeCompare(String(b.id)));

    if (assignments.length === 0) {
      excluded.push({
        memberId: member.id,
        memberName: name,
        ministry: "—",
        reason: "No assignment matches the selected ministry filter.",
      });
      continue;
    }

    for (const assignment of assignments) {
      const key = member.id + "/" + assignment.id;
      if (seen.has(key)) continue;
      seen.add(key);

      const expiration = getExpirationStatus(assignment.expiration_date, now);
      let reason: string | null = null;

      if (!member.uid?.trim() || member.uid.trim() === "PENDING") {
        reason = "Member does not have an issued registry UID.";
      } else if (!assignment.id || !assignment.member_id || assignment.member_id !== member.id) {
        reason = "Ministry assignment is missing or does not belong to this member.";
      } else if (assignment.status !== "New" && assignment.status !== "Renewed") {
        reason = "Ministry is " + assignment.status + "; verification is required.";
      } else if (expiration === "expired") {
        reason = "Ministry registration has expired.";
      } else if (expiration === "none") {
        reason = "Ministry registration validity is not established.";
      }
      // Expiring soon is a reminder, not invalid registration; expiry is inclusive.

      if (reason) {
        excluded.push({ memberId: member.id, memberName: name, ministry: assignment.ministry, reason });
      } else {
        eligible.push({ member, assignment });
      }
    }
  }

  return { eligible, excluded };
}

/** One bounded PDF per operator click; stable boundaries retain the reviewed order. */
export function certificateBatchParts<T>(entries: readonly T[]): T[][] {
  const parts: T[][] = [];
  for (let i = 0; i < entries.length; i += MAX_BULK_CERTIFICATES) {
    parts.push(entries.slice(i, i + MAX_BULK_CERTIFICATES));
  }
  return parts;
}

/** A changed live record requires another review before generating the PDF. */
export function certificatePlanFingerprint(plan: BulkCertificatePlan): string {
  return JSON.stringify({
    eligible: plan.eligible.map(({ member, assignment }) => [
      member.id, member.uid, member.first_name, member.last_name, member.parish,
      assignment.id, assignment.ministry, assignment.status, assignment.expiration_date,
    ]),
    excluded: plan.excluded.map(({ memberId, ministry, reason }) => [memberId, ministry, reason]),
  });
}

/** Screen-side copy of the investigation rules. The database enforces them. */
export const IDENTITY_PROOFS = {
  birth_record_seen: "Birth record seen",
  baptismal_record_seen: "Baptismal record seen",
  valid_id_seen: "Valid ID seen",
  parish_record_compared: "Parish records compared",
} as const;
export type InvestigationDraft = {
  contacts: Record<string, { contact: string; contacted_on: string }>;
  compared: string[];
  identity_proof: string; identity_confirmed_on: string;
  priest_name: string; priest_recommended_on: string;
  approval_reference: string; approved_on: string;
};
export const emptyInvestigation = (): InvestigationDraft => ({
  contacts: {}, compared: [], identity_proof: "", identity_confirmed_on: "",
  priest_name: "", priest_recommended_on: "", approval_reference: "", approved_on: "",
});
const day = /^\d{4}-\d{2}-\d{2}$/;
const named = (value: string) => value.trim().length >= 3 && value.trim().length <= 160;

/** Plain-language list of what is still missing. Empty means ready to submit. */
export function investigationGaps(d: InvestigationDraft, parishes: string[], memberIds: string[], submittedOn: string, today: string): string[] {
  const gaps: string[] = [];
  const checks: string[] = [];
  for (const parish of parishes) {
    const c = d.contacts[parish];
    if (!c || !named(c.contact) || !day.test(c.contacted_on)) gaps.push(`Who you contacted in ${parish}, and when`);
    else checks.push(c.contacted_on);
  }
  if (memberIds.some(id => !d.compared.includes(id))) gaps.push("Compare every possible match");
  if (!(d.identity_proof in IDENTITY_PROOFS) || !day.test(d.identity_confirmed_on)) gaps.push("Proof of identity and the date you checked it");
  else checks.push(d.identity_confirmed_on);
  if (!named(d.priest_name) || !day.test(d.priest_recommended_on)) gaps.push("The parish priest's recommendation and its date");
  else checks.push(d.priest_recommended_on);
  if (!named(d.approval_reference) || !day.test(d.approved_on)) gaps.push("The Commission's approval reference and date");
  else {
    if (checks.some(x => x > d.approved_on)) gaps.push("The Commission's approval must come after the checks");
    if (d.approved_on < submittedOn) gaps.push("The Commission's approval must be for this case, not an earlier one");
  }
  if ([...checks, d.approved_on].some(x => x > today)) gaps.push("Dates cannot be in the future");
  return gaps;
}
export function investigationPayload(d: InvestigationDraft, parishes: string[], memberIds: string[]) {
  return {
    parish_contacts: parishes.map(parish => ({ parish, contact: d.contacts[parish].contact.trim(), contacted_on: d.contacts[parish].contacted_on })),
    compared_member_ids: memberIds,
    identity_proof: d.identity_proof, identity_confirmed_on: d.identity_confirmed_on,
    priest_name: d.priest_name.trim(), priest_recommended_on: d.priest_recommended_on,
    approval_reference: d.approval_reference.trim(), approved_on: d.approved_on,
  };
}

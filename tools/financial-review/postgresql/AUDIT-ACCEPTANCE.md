# FS-08 Technical Acceptance Board — review-only remediation

Candidate: 38c758c19f4a1a2628e95cafda53cc8028127061. Independent-style review by one AI assistant applying seven specialist methodologies, not separate independently employed auditors. All test data synthetic. This is not institutional or production acceptance.

## Evidence and decision

Original inherited suites: 415 domain tests (fresh verified FS-07 archive extraction), 88 PostgreSQL 18.6 named cases (exact candidate source in disposable Unix-socket cluster), two restore checks. Original adversarial rehearsal: 0/9 denied or detected. Corrected rehearsal: 88/88 inherited PostgreSQL cases, 9/9 adversarial checks and two restore checks. Inherited source/test/schema/fixture bytes unchanged except the PostgreSQL commands file. The 415 domain tests were rerun independently before SQL remediation; the domain source remains unchanged. Total named cases: 512 across the two suites; restore checks additional. Ten existing PostgreSQL concurrency scenarios rerun; no additional simultaneous-session scenario executed during this review. The published audit output is the corrected run, not the expired sandbox's original failure log.

| ID | Original behavior | Corrected disposition |
|---|---|---|
| A01 | accepted unknown command property | denied, strict top-level shape and types |
| A02 | submitted remittance during custody hold | denied, receipt_ready recheck |
| A03 | validated receipt during custody hold | denied, receipt and packet recheck |
| A04 | accepted future-year requisition | denied, current-year request and authorization |
| A05 | closed request with unresolved funding document | denied, pending funding/authorization documents checked |
| A06 | reviewer matched documentary issuer string | denied, exact fixture identity comparison only |
| A07 | reconcile missed altered direct-pay document amount | detected, compare reviewed document to direct_pay row |
| A08 | reconcile missed spoiled remitted receipt | detected, compare receipt confirmation and amount |
| A09 | reconcile missed erased closed-through projection | detected, closure/command and revision consistency |

A01–A06 exercised through fixture client commands; A07–A09 were privileged fault injections rolled back, not ordinary-user write exploits. Denials checked intended error and unchanged revision/evidence consumption. Prior receipt workflow and balances retained. The original candidate remains in Git history. Exact SQL and test runner blob IDs match disposable execution. Audit runner: `FS08_AUDIT_STRICT=1 bash run-audit.sh` in disposable Linux with PostgreSQL 18.6. Existing `run-disposable.sh` still runs the inherited 88 cases.

## Specialist dispositions

- Security Engineer: conditional — command shape and exact self-issuer check verified; real identity linkage, appointment authority, evidence purpose/provenance, session expiry and revocation races remain.
- Database Specialist: conditional — existing 10 competing-session cases pass; new contention tests for hold, revocation and closure/clock required; production version/locking compatibility pending.
- Finance Tracker: conditional — all nine corrections verified and existing accounting cases pass; pending document rejection/cancellation, real receipt attestation, correction/reversal, fiscal policy and official statement need approval.
- Software Architect: review-only pass — isolated changes, no application or shared authentication changes; parity and typed production contract incomplete.
- Evidence Collector: pass for observed evidence — 415 + 88 + 9 named cases and two restore checks; no invented independent personnel or production assurances.
- DevOps Automator: conditional — disposable-only restoration demonstrated, target branch guard preserved; actual remote publication/read-back checked separately; production DB/Auth/Storage recovery not certified.
- Reality Checker: NO-GO for FS-09 authenticated integration until outstanding concurrency, evidence/identity and lifecycle contracts have explicit acceptance; conditional GO for preparatory design or disposable test development only if owner approves. No operational migration, merge, deployment or activation.

## Open FS-09 gates

Before enabling any authenticated write surface: prove signed non-anonymous sessions and fresh scoped authority, canonical issuer identity distinct from reviewer, evidence object/source authenticity and target/amount binding, authority/revocation timing and stable lock order under contention, posting date semantics across Manila midnight, pending/declined/duplicate document lifecycle, robust institution scoping and fail-closed RLS/EXECUTE grants, strict API contracts and parity, independent reviewer dispositions and owner sign-off. Existing institution-wide revision lock is conservative; no performance claim. No new race cases were executed for these open risks. No live Supabase project modified.

## Reproducibility

Corrected command SQL SHA-256 edcac51b4b028413a48316c3780eb3b76596c0ac04362832a0d5d46ca4768d00. Audit runner and suite in this directory; corrected execution log: audit-corrected-test-output.txt. Review-only SQL remains outside operational migration directories. Do not use fixture roles in production.

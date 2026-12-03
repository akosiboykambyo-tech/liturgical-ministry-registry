# FS-09 · Technical Acceptance Board disposition

**Review-only PASS (isolated candidate). Integrated acceptance HOLD / NO-GO for authenticated financial writes.** No GitHub publication; GitHub is not currently connected. The approved baseline is identified by owner-provided commit `4f461fe5b3b1a5e44b499e24d22437d7a1bd2b4a`; fresh verification of branch, guard and other PR heads was impossible. No existing Supabase project, Git branch or deployment was modified. Vercel's branch-filtered deployment listing returned zero records; the disposable sandbox was stopped. The board represents seven distinct review methodologies applied by one assistant, not seven independent humans or independently running agents.

## Executed evidence

| Suite | Fresh observed result | Meaning |
|---|---:|---|
| FS-07 domain and SQLite | 415/415 | Approved ZIP manifest 136/136 passed before clean rebuild and tests; Node 22.16.0, TypeScript 5.8.3 |
| Corrected FS-08 PostgreSQL | Not rerun (97 cases) | Previously reported 97/97 plus two restore checks, exact approved commit not retrievable this turn; do not count as fresh |
| FS-09 first complete prototype | 68/68 | PostgreSQL 18.6; pre-hardening contract; replaced by hardened suite below |
| FS-09 hardened candidate | 82/82 | Actual disposable PostgreSQL 18.6, exact tested source SHA-256s and log in manifest |
| Actual competing-session cases | 5/5 | Included in 82, observed lock waits and expected denial/revision outcome |

Fresh executed total = **497** passing named cases across two separate suites (415 + 82). Historical inherited baseline = 512; 97 remain to rerun. No claim of 594/594 combined acceptance. The 14 additional hardened cases are included in 82, not added again. Exact raw log `postgresql-test-output.txt` SHA-256 `94917adbb4faca7c14a166265833167d23f7af43fb45e69e278301c55ac5b229`. It matches the sandbox's byte hash after local transfer. PostgreSQL candidate and runner hashes checked against the sandbox. `inherited-domain-tests.txt` and `inherited-manifest-verification.txt` are independent local outputs.

### Test breakdown

- 33 security/access checks (signature, issuer/audience, anonymous/role, claim types and duplicate claims, scope/session binding, expiry/disable/revocation, privilege and RLS).
- 24 evidence and documentary authority checks (actual byte hashes, metadata binding, independent verifier, no reuse, canonical money, appointment kind and recheck).
- 15 lifecycle and immutable-history checks (terminal decision, cancel/replacement, accepted correction docket and review, original untouched, command/revision count).
- 10 concurrency/replay/date checks, including 5 actual contention scenarios (not additional tests).

## Defect correction record

Initial schema install failed because the DDL search path selected pg_catalog instead of the private owner schema. Corrected DDL search path; runtime definer search path remains pg_catalog, trusted private schema, pg_temp last. Second run found ambiguity of `id` variable in command queries. Renamed to `v_id`, then 68/68 passed. A further assurance review recognized digest-only attestation did not explicitly establish inspected transaction metadata; hardened to require and persist exact canonical metadata binding and reject self/issuer verification, with additional auth lifecycle/duplicate claims/ref checks. Hardened run 82/82. No monetary ledger mutation was introduced. The source transfer write initially returned an extraction error; transferred compressed source via base64 plus SHA-256 verification instead. These are local rehearsal issues, not vulnerabilities established in deployed LMR.

## Assignment dispositions

| Assignment | Review candidate | Integrated acceptance |
|---|---|---|
| 09.1 Verified session identity | PASS synthetic signed assertions, live session/principal validity | HOLD provider JWT/GoTrue/session contract |
| 09.2 Scoped permissions | PASS synthetic grant scope and revocation | HOLD real staff directory, provisioning/regrant and role governance |
| 09.3 RLS and function privileges | PASS real PostgreSQL private schema ACL and forced RLS tests | HOLD actual provider API exposed policies, storage ACL and target version |
| 09.4 Documentary authority and evidence | PASS fixture issuer identity + kind/date scope; metadata and bytes bound | HOLD actual external issuer provenance, private Storage/version/quarantine, real FS-08 event/evidence consumption |
| 09.5 Rejection, cancellation, correction | PASS append-only docket transitions | HOLD approved financial correction/reversal/settlement policy and ledger effects |
| 09.6 Concurrent revocation/hold/closure | PASS 5 observed lock waits and sequential timing tests | HOLD shared FS-08 transaction lock, actual posting vs closure and provider races; no real midnight transaction |
| 09.7 Typed command/security boundary | PASS exact top-level keys, JSONB types, UUID, canonical cents, replay | HOLD typed HTTP/RPC interface, full cross-module transaction linkage and parity |
| 09.8 Board acceptance | PASS observed local evidence; seven dispositions below | HOLD fresh exact FS-08 regression, branch read-back and publication, separate approval |

## Seven standing specialist methodologies

| Reviewer | Evidence-backed disposition |
|---|---|
| Security Engineer | Conditional local PASS. Signature checks, live identity/grant validity, raw privilege denial and forced RLS proven. Fixture HMAC is not Supabase JWT verification; trusted key issuer, provider sessions, Storage, parameterized transport, exposure and actual staff authorization remain required. |
| Database Specialist | Conditional local PASS. Real PG18.6, private relational schema, immutable records, shared/exclusive institution lock, five observed races. Target PostgreSQL version, real FS-08 journal lock ordering, global administration concurrency, performance, deadlocks, integrated restore not certified. |
| Finance Tracker | Conditional local PASS for documentary lifecycle only. No changes to monetary journal, no inferred Curia funds. Docket approval is not authority to reverse funds. Accounting policy, actual receipt custody, close seals, partial settlements and direct-pay event linkage need acceptance. |
| Software Architect | PASS for isolated separation. Proposed additive review directory only, no application wiring. Exact branch not accessible; worker and shared revision integration not done. |
| Evidence Collector | PASS for 415 + 82 fresh named tests, 136 original manifest entries and exact hardened sandbox log. Prior 97 tests and restore checks are not fresh. Combined pass unproven. |
| DevOps Automator | PASS for disposable isolation and cleanup, zero branch deployment records at inspection. GitHub ref/guard/PR freshness and publish verification unavailable; no commit or push attempted. |
| Reality Checker (lead) | GO for retaining the tested local review package. NO-GO for claiming completed/published FS-09, integrated authenticated writes, FS-10 operational UI, merge or deployment. Reconnect GitHub and fulfill gates before owner accepts next baseline. |

## Explicit next acceptance gate

- [ ] Reconnect GitHub; verify approved commit, current finance tip, main, protected P0/P1 heads and branch-specific deployment guard.
- [ ] Obtain exact approved FS-08 source and original test hashes; rerun 415 + 97 + 82 named cases and inherited restore checks in correct isolated environments, with all inherited files/cases preserved.
- [ ] Demonstrate single atomic authorization-and-financial-command boundary, canonical subject/issuer/scope, evidence binding, and source-to-journal reconciliation with the real FS-08 worker.
- [ ] Run fresh disposable Supabase-compatible Auth/PostgREST/Storage tests with actual signed provider token, fresh sessions, strict RLS/ACL, actual signed evidence and no anonymous or service-role bypass. Verify platform docs and target version; changelog unavailable in this turn.
- [ ] Complete integrated lock ordering, expiry/revocation/hold/closure/duplicate business races and Manila clock boundary; actual ledger restore, reversal/refund policy and correction reconciliation.
- [ ] Publish only verified additive review files on the existing finance branch; verify remote head and no deployment. Obtain independent-style retest and explicit project owner acceptance before FS-10.

Production remains NO-GO even after review gates until separate institutional and qualified independent human acceptance, operational recovery, physical receipt checks and release authorization. No approved monetary write surface exists in this candidate.

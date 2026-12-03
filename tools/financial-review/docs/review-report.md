# FS-01 review report — isolated financial domain foundation

**Disposition:** LOCAL DOMAIN QA PASS / OWNER REVIEW REQUESTED / BRANCH NOT CREATED / PRODUCTION NO-GO

## 1. Method and evidence

Implemented the FS-01 slice of the supplied Financial Stewardship v2 architecture revision 0.2. Applied the roles of software architect, backend architect, finance tracker, application security reviewer, test automation engineer and reality checker as separate review lenses in one assistant workflow. No separately running autonomous agents, independent human reviewer, institutional accountant, Curia officer or legal adviser participated. This is not an audit opinion. The prior source audit and its pinned PRs/links remain in `architecture-baseline.md`; the source audit was not repeated against a changing remote main in this coding-only review. Recheck main and the P0/P1 owners' exact integration contract after branch approval.

Actual local verification: TypeScript 5.8.3 strict compilation with no errors, Node v22.16.0, **62/62 named tests passed**, 0 failed/skipped; two deterministic generated-case loops exercised 10,000 monetary round trips/multiplications and 1,000 partial acknowledgment calculations. The final console transcript is `test-output.txt`. Test counts are not a measure of production coverage, and loops are not independent end-to-end cases. No external APIs, database, credentials, GitHub writes, deployment, or actual printer/bank operation were used.

## 2. Control design implemented in this slice

| ID | Control | Local result | Still required |
|---|---|---|---|
| FS01-01 | Exact integer centavos, safe ranges, malformed amounts/dates | Tested | Decimal-string API serialization and database bounds |
| FS01-02 | Explicit proposed action capabilities; revoked/expired/future/no-scope grants denied | Tested with fixture actors | Server auth, trusted grant queries, authorization under locks, read projections, institutional approval |
| FS01-03 | Approved quantity/rate snapshot; independent counted/matched funds proof; reject overpayment or repeated claim/credit; direct Curia deposit no COWL custody | Tested | Approved rates, account/credit and actual bank evidence, allocation across obligations, controlled unapplied balances/refunds |
| FS01-04 | Exact preprinted serial, assigned acknowledged stock, immutable issuance snapshot, retained COWL duplicate, uncertain print cannot recycle stock | Tested in memory | Curia stock authority, physical print UAT, immutable persistence, approved calibration, void/reprint/replacement policy |
| FS01-05 | Submission vs actual handover, item bounds, partial acknowledged amounts, external/portal decisions separately attributed | Tested | Real document provenance, durable unique references, approved external channel, handover packet and transfer controls |
| FS01-06 | Curia validation requires explicit evidence of retained-copy inspection for all receipts and cannot exceed acknowledgment; open cases block validation | Tested | Institution-approved partial inspection/validation policy, decision corrections, COWL response workflow, actual Curia verification |
| FS01-07 | Control ledger balances; no silent discrepancy write-off; duplicate event and closed period rejected; exact reversal plan | Tested | Authorized journal posting, linkage to dependent receipts/remittance, approved corrections, posting period authority |
| FS01-08 | Budget approval no cash, partial actual release, direct supplier payment no COWL custody, expenses and returns, independent liquidation | Tested with fixtures | Full documentary expenditure workflow, reservation release/cancellation/adjustments, invoice identity and liquidation approval policies |
| FS01-09 | Dated external statement projection; absent information is unavailable, not reconstructed cash | Tested | Signed provenance, historical statement series, scope and reconciliation |
| FS01-10 | Same-key same-payload replay, changed payload conflict, stale revision denial, revoked actor blocked | Tested in single-process planner | Transactional durable idempotency, per-action/read permission recheck, deterministic locks, race/retry/network tests |

## 3. Representative scenarios (fictional fixtures)

### A. Documentary-first remittance without a Curia LMR user

1. ₱5,000 collection verified from distinct proof under a synthetic verifier. Debit 1100 ₱5,000 / credit 2100 ₱5,000.
2. Issue exact assigned receipt `000104` once; no extra monetary entry; physical carbonless duplicate stays under COWL custody.
3. Packet submission does not move money. Evidenced handover debits 1200 and credits 1100 ₱5,000.
4. A COWL recorder transcribes Curia's fictional acknowledgment; distinct provenance reviewer records explicit ₱4,800 acknowledged. Debit 2100 / credit 1200 ₱4,800. ₱200 remains unresolved; validated amount stays zero. No implied automatic validation.
5. Discrepancy is open, so validation denied. Separate acknowledged ₱200 and distinct documented resolution, then explicit validation with all receipt inspection evidence. All control balances zero. No official Curia-held balance is inferred. Tested in `partial ack + discrepancy + final settlement balances to zero without Curia login`.

### B. Expenditure and liquidation

Approved budget ₱3,000; Curia approval creates budget commitment but no cash. Actual release ₱2,000 debits 1300 / credits 2300. Actual ₱1,500 expense debits 3100 / credits 1300; budget actual increases and commitment decreases, avoiding double-counting. Actual ₱500 return debits 1310 / credits 1300. Independent liquidation acceptance and Curia return acknowledgment clear the two remaining control accounts. Journal balances zero, release closed. Remaining budget commitment is still ₱1,500 (₱3,000 less ₱1,500 actual), **not** automatically released merely by closing one release. Future authorized decommitment is required. No collection cash is used for expenses. Direct supplier payment separately tested without creating COWL cash.

### C. Negative controls

Rejected self-verification, same-evidence verification, foreign evidence, mismatched amount, reused claim/credit, excess collection, tampered obligation total, unauthorized stock, duplicate issue, invalid receipt total, duplicate remittance allocation, cross-remittance reuse of external decision, same preparer/submitter/handover actor approving, unmatched inspection, over-acknowledgment, excessive validation, unbalanced journal, duplicate reversal, closed posting period, overspending, self-liquidation, stale revision and unauthorized replay. These tests demonstrate pure functions reject specified input; they do not prove actual API/database access control.

## 4. Review findings and intentional conservative defaults

- **Corrected during local review:** external decision target was initially not bound to the remittance identifier; now explicitly bound and tested. Separate packet submitter and handover actor now included in maker/checker exclusion. Explicit exact receipt inspection coverage added before validation. Prior posted obligation amounts and recomputed quantity×rate now checked even if an allocation snapshot is incomplete. All five new negative tests passed in final run.
- **Critical integration boundary:** trusted snapshots and actor/evidence assertions are supplied as arguments. A caller with arbitrary access to these functions could fabricate data. Do not expose the package directly; add independently verified server adapters and transactional constraints. Fixture proof distinctness is not verification of a real bank credit or cash count. Real grant and capability assignment is not included.
- **Documentary route:** recorded external evidence is structured metadata, and a separate fixture reviewer triggers a decision. Cryptographic authenticity, channel verification, persisted transcription history, exact document contents, external issuer legitimacy and anti-forgery require FS-04. Portal and documentary duplicate references require institution-wide storage constraints; in-memory lists are not authoritative. No final validation from a COWL assertion alone is permitted operationally.
- **Conservative scope:** direct-to-Curia deposits cannot issue COWL stock in this slice; QR/bank not activated; overpayments are held/rejected for review rather than automatically posted; one receipt per collection; full batch handover only (split via separate batches); acknowledgment capped at handed-over amount, excess held for review. Full inspection coverage required for each validation; no partial-copy allocation logic. No automatic write-offs, reclassifications, receipt serial recycling, or reversals of already-remitted funds. `reversal` and `closeThrough` are internal journal planners, not authorized user commands.
- **Expenditure scope:** approval, direct payment and return acknowledgment planners model a fixture Curia officer, not the final documentary-first expenditure adapter. No budget revision/decommitment, real procurement, reimbursement, supplier/invoice dedupe or authoritative journal classification approved. These are FS-05 work. Release closing does not free budget commitments or constitute Curia's official general ledger.
- **Data model:** no SQL or API route is present. This is independent of the old `fs_` schema. Before integration, map existing staging tables/RPCs, reconcile the role foundation, and agree canonical Registry IDs with P0/P1. Do not replay old migrations, drop production tables, change shared authentication, or alter existing staff grants.
- **Readiness:** no physical financial operations, live dataset, production catalog inspection, true JWT, RLS/ACL, private Storage bytes, disaster recovery, performance SLA, browser accessibility, or concurrency test performed. No separate agent or human certified the output.

## 5. Acceptance crosswalk to architecture F01–F17

| Architecture tests | FS-01 local coverage | Open next |
|---|---|---|
| F01–F03 | Money/date and scoped fixture collection checks | Real policy/evidence, allocation and refunds |
| F04–F05 | Pure duplicate/stock/receipt checks only | Actual transaction races and physical printer |
| F06–F08 | Pure handover, documentary/portal and reviewer checks | Actual evidence channels, signed HTTP/RLS/tenant isolation |
| F09–F10 | Proposed budget/release/statement arithmetic | Accountant approval and documentary expenditure workflow |
| F11–F14 | Fixture grants, metadata, replay and journal checks | Real security/storage, concurrent persistence, audit/period authority |
| F15–F17 | No operational coverage | UI, migration, recovery, institutional acceptance and release |

## 6. Review gate — before branching

Owner should approve or request changes to: (a) the proposed control-account semantics; (b) optional portal/documentary-first policy; (c) receipt copies remain in COWL custody; (d) explicit segregation-of-duties and required external proof; (e) conservative holds on unsupported exceptions; (f) next FS-02 isolated scope. The next technical step, **only after authorization**, is to recheck exact current main, agree protected P0/P1 boundaries, create a fresh P2 branch containing reviewed domain files and tests, and develop a synthetic-data Receipt Management preview (FS-02). No finance writes or actual printing enabled. FS-03–FS-07 require their own gates. Production remains NO-GO.

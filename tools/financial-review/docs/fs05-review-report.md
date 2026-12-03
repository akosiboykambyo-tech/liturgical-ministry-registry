# FS-05 — COWL Expenditure Accounting

Revision 0.6.0 | 3 December 2026 | Local pre-branch review only

## Disposition

PASS for the scoped synthetic SQLite transaction acceptance; NO-GO for operational or production release. This is an extension of the archived FS-04 v0.5.0 package, not a change to the actual LMR repository, Supabase, Vercel, Trello, or staff permissions. The inherited TypeScript domain modules and tests remain unchanged. FS-05 uses the audited `budgetAvailable`, `commitBudget`, `realizeBudget`, `releaseRemaining`, `releaseClosed`, authorization, exact-centavo and balanced-journal functions; its documentary acceptance and relational persistence are implemented in the trusted local adapter rather than pretending a local reviewer has Curia's authority.

## Governance and accounting

- Budget proposal and independent documentary approval are distinct. Current and next calendar fiscal-year budgets may be proposed/approved; requisitions, funding and expense realization are current-year only. A budget, request, endorsement, or Curia authorization is not cash received. The local fixture scopes a program to an existing parish; commission-wide cost centers, funds, restricted categories, budget amendments and fiscal carry-forward need institutionally approved modeling before integration.
- Approved request reserves the authorized amount, possibly less than requested. COWL cannot self-approve. Declined authorization reserves nothing. The system allows competing endorsed requisitions, but approval must have sufficient uncommitted budget under the serialized transaction lock.
- COWL records Curia-origin evidence. An independently authenticated source will eventually be required. The harness has a separately seeded synthetic issuer allowlist by parish, decision type and effective date; reviewed documentary evidence is scoped and bound to the exact command, and the recorder and reviewing person must be different. No Curia LMR account is required. There is no Curia ERP integration and no payment initiation.
- A release is only posted when both the Curia release document and separate actual-receipt attestation by an authorized COWL expense recorder exist, and a distinct reviewer accepts them. Exact full receipt of that particular release is required; several separate releases per requisition are supported within the authorized limit. A confirmed but not accepted release remains an explicit pending evidence item (no journal posting yet); it cannot be rejected away or bypassed by closure. Disputed confirmed receipt corrections need an explicit future workflow. Never treat this pending report as a complete physical cash count.
- Actual supplier direct payments are independently documentary-reviewed, tied to an exact supplier and source reference, and realize the budget commitment. They do **not** post to the COWL custody journal: Curia pays the supplier, not COWL. They are retained as non-custody budget/settlement events with itemized source provenance, not fictional COWL cash inflows. This treatment follows the FS-01 direct-pay plan and architecture baseline. Final official ledger classification is for Curia's accountant.
- Recorded expense and return each consume cash from the particular release, not from pooled collections or another release. An expense realizes its budget commitment and creates an expense-clearing debit. A return goes to return-in-transit, not an immediate write-off or new available budget. Source invoice/transfer references are unique across the FS-05 institution fixture; accepted external references and posted FS-03 collection and FS-04 transfer/decision references are checked in both directions by the adapter and added cross-module triggers. Production reference namespaces, normalization and document provenance require policy and review.
- Partial liquidation is item-level: selected complete expense items must match the exact accepted amount and be unaccepted previously. Return acknowledgments are separate, use exact selected return items, and cannot count an expense. Multiple approvals over different items are possible. Reviewer and maker/checker conflicts are evaluated across the relevant request and releases. A release closes only when all cash is spent or returned and every expense and return has been independently accepted. Request closure is a separate Curia-authorized documentary decision, only with all releases closed, no pending decisions, and exact unused commitment. No silent release of budget, reopening, automatic refund, or netting of COWL collections against expenses.
- Posting date is current server-clock Asia/Manila date; evidence date is retained separately and cannot be in the future or precede the relevant prerequisite. Prior elapsed periods cannot be backdated through these commands. Returns and settlement of prior-year releases are possible in a later current accounting period; new expense realization against an earlier year is held.

### Control journal (not official GL)

| Event | Debit | Credit |
|---|---|---|
| Accepted actual release | 1300 release custody | 2300 release accountability |
| COWL expense recorded | 3100 liquidation clearing | 1300 release custody |
| Unused funds actually returned | 1310 returns in transit | 1300 release custody |
| Expense liquidation accepted | 2300 release accountability | 3100 liquidation clearing |
| Return acknowledged | 2300 release accountability | 1310 returns in transit |
| Budget/request approval, direct supplier payment, close unused commitment | Durable non-custody budget event | No COWL custody entry |

Budget availability = approved − committed − actual. Request commitment residual = approved − actual COWL expense − actual direct supplier payment; returns alone do not release that residual. Release cash = received − spent − returned. Unliquidated accountability = received − accepted expense liquidation − acknowledged returns. Official Curia balance is always `null` in this implementation, never inferred from these controls. A dated independently sourced official statement workflow is deferred.

## Source map / command contracts

`adapter/expenditure-schema.sql`: eleven tables (budget/request/release headers, expense/return items, documentary drafts/reviews/accepted decisions, exact item acceptances, append-only entity snapshots, external authority fixtures, actual receipt confirmations). Foreign keys, uniqueness, STRICT integer columns, deferred command-revision FKs, immutable update/delete triggers. Added cross-module reference triggers. Schema is a fresh local fixture format, not an upgrade migration for real databases.

`adapter/expenditure.cjs`: exact nested command shapes, documentary decision validation, maker/checker checks, journal construction, scope-derived views and independent normalized-row versus snapshot and SQL journal reconciliation. Decimal integer centavos on wire, bigint in domain, SQLite INTEGER for amounts; no floating-point conversion. Aggregate report recomputes approvals, releases, expense/return totals, item acceptances, actual/committed budget and four control balances. Report compares normalized lines to reconstructed balances and fails closed on mismatch. It is a consistency check, not a tamper-proof audit or reconciliation of actual bank records.

`adapter/ledger.cjs`: adds schema registration, immutable tables, seed validation, dispatch, view. Existing `BEGIN IMMEDIATE`, single revision, evidence consumption, command replay and audit are shared; every accepted financial command commits or rolls back state, evidence, journal and audit together. `adapter/schema.sql`: adds evidence kinds `expenditure`, `expenditure_decision`; marks new format `fs05-local-v1`. Old databases intentionally not accepted; archived packages remain separately runnable.

Commands use outer `{kind:'expenditure',command:{...}}`, trusted fixture actor ID, idempotency key, expected current global revision. These are **local adapter contracts, not exposed HTTP endpoints**. Exact fields are enumerated in `shapes` in source. Each proof ID resolves server-side to immutable fixture evidence and canonical command binding; caller cannot supply evidence content, reviewer identity, granted role, scope for existing entities, or documentary amount directly. For local proposal/request/expense/return the amount is in the canonical command, bound to proof; for Curia decisions it is read from the independently sourced fixture document. All commands have evidence except no separate approval is inferred from a proposal.

| Command | Required existing synthetic capability | Result |
|---|---|---|
| propose_budget | budget_prepare | proposal |
| request | budget_prepare | requested requisition |
| endorse | budget_approve | separate staff endorsement |
| record_external (budget/request/closure) | record_external + budget_prepare | pending document |
| record_external (release/direct pay/settlement) | record_external + expense_record | pending document |
| confirm_received | expense_record | distinct actual receipt attestation, no posting |
| review_external (budget/request/closure) | review_external + budget_approve | accepted/rejected, commitment transition only |
| review_external (funding/settlement) | review_external + liquidation_review | accepted/rejected, journal if custody event |
| expense / return | expense_record | immutable item, balanced entry |
| expenditureView | at least one expenditure-specific capability | parish-scoped projected financial state, no raw document content |

Documentary types: approve_budget, approve_request, decline_request, release, direct_pay, liquidate, return_ack, close_request. External issuer identity is not the local reviewer. This is documentary-only; no new operational role codes or grants in LMR. Future optional authenticated Curia expenditure portal, approval policy and real identity mapping require separate implementation. Existing FS-04 optional remittance portal command model is unchanged. Generic remittance reviewer alone cannot access FS-05 budgets.

## Evidence and acceptance

`tests/fs05.test.cjs`: 76 new tests, including 5 actual independent-process contention races using the inherited worker and synchronization barrier. Both workers have independent SQLite connections to the same database. Global write lock and revision protect shared commitments and exact one-time transactions; fresh retry tests demonstrate the financial constraints independently of stale revision.

1. competing approvals against same budget: one commits; fresh retry fails budget limit.
2. identical release review: one commit and one authenticated-fixture idempotent replay; one journal posting.
3. competing expense records: one commits; fresh retry fails release overspend.
4. competing liquidation of same item: one commits; fresh retry fails item eligibility.
5. competing separately attested releases: one commits; fresh retry fails authorization limit, unresolved confirmed receipt remains pending.

Adversarial checks cover cross-parish access, unauthorized or out-of-date external officer, reviewer versus document recorder/request maker/receipt confirmer, no release from approval alone, exact received amount, duplicate invoice and direct-pay reference, item-level validation, pending confirmed receipt refusal to discard, closed request, stale revision, revoked grant replay, future/backdated evidence, exact >JS-safe-integer centavos, no netting and cross-module reference reuse. Injected late audit and acceptance-row failure roll back entire transaction and preserve the prior state. Deliberately tampered normalized journal causes report reconciliation to fail; this demonstrates diagnostic detection, not protection against a privileged administrator. Fresh fixture SQL integrity and FK checks passed.

First run of 63 tests: 60 passed, 3 failed. One test provided proof owned by a different reviewer and therefore failed at the earlier evidence-ownership guard; corrected to give the self-review actor their own synthetic proof to actually exercise the segregation guard. Two assertions incorrectly expected six instead of seven journal entries (release, two expenses, return, two liquidation acceptances, return acknowledgment). Corrected expectations, preserved raw initial test output. Additional 13 tests and reconciliation checks added. Final: 76/76 new and 255/255 inherited, total 331/331. See `fs05-test-output.txt` and fresh extraction verification.

## Executed synthetic example

Approved program budget PHP 3,000; request authorized PHP 3,000. Actual release accepted PHP 2,000; COWL expenses PHP 1,000 and PHP 500; Curia direct supplier payment PHP 500; unused funds returned PHP 500. Two expense items accepted separately (partial then full), return acknowledged; actual budget use PHP 2,000, unliquidated balance PHP 0. Before request closure PHP 1,000 remains committed, after exact Curia-authorized closure PHP 1,000 available within that budget (not cash on hand). Four expenditure control accounts net zero. Seven journal entries total PHP 6,000 debit and PHP 6,000 credit; direct payment is recorded in budget/decision history, not custody. Reopened database yielded same financial state. `demo/fs05-run.cjs` generates `fs05-demo-output.json` using real synthetic adapter and SQL queries. No actual money or staff data.

## Integration blockers / decisions requiring approval

- PostgreSQL/Supabase parity, production-shaped migration, DB roles/grants/RLS, security-definer review, transaction locking/deadlock ordering and genuine authenticated signed-session tests remain outstanding. SQLite BEGIN IMMEDIATE serialization is not proof of row-lock safety. `node:sqlite` is experimental in tested Node v22.16.0. Existing v8 serialized snapshots are a local review format, not interoperable production persistence; production should use typed normalized columns and immutable event provenance. No production migration has been authored or run.
- Fixture staff and external authority selection and evidence bytes are synthetic and trusted inputs. No genuine staff authentication, documentary signature checks, upload screening, revocation feed, actual cash counts, or institutional approvals have been established. Real provenance and evidence storage are blocking; local file/DB owner is trusted. No external identity or ERP connection required by this proposal.
- Conservative policy decisions: parish-scoped program budgets, current/next-year planning and current-year commitment/expense posting, exact individual received-release amount, complete item-level acceptance, no split item, no automatic re-release of returned amounts, no document correction/reopening of confirmed receipt without a defined exception policy, no budget amendment, refund, advance/reimbursement or vendor payment initiation. Duplicate source references reserved institution-wide in this harness. If an actual receipt is attested but unaccepted (e.g. overauthorization), hold unresolved for documented exception review; never claim zero risk based on posted ledger alone.
- No certified official chart of accounts, expense categories, fund restrictions, tax treatment, procurement, reimbursement, statements from Curia, or physical cash/receipt handling. The approved-accountant and institutional sign-off gates remain open. FS-02 browser acceptance and actual Epson NCR physical print acceptance also remain open.
- No full new browser/UI integration; no release/portal simulation represented as production. Existing FS-02 offline demo is preserved unchanged, browser acceptance previously inconclusive. Package uses pinned TypeScript version but no newly generated lockfile/dependency installation; repository clean CI still required.
- Independent-style test review in this session is not independent human certification. The next stage is FS-06 reporting, security and recovery with production-independent design, verification and separate approval before branch work. All inherited P0/P1 work remains untouched.

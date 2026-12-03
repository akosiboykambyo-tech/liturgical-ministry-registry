# LMR Financial Stewardship v2
## Architecture, accounting model, institutional governance and implementation specification

**Revision:** 0.2 — 3 December 2026 (Asia/Manila)  
**Workstream:** P2-A, ERP and Liturgical Operations  
**Disposition:** PROPOSED DESIGN / READ-ONLY SOURCE AUDIT / NO PRODUCTION AUTHORIZATION  
**Scope owner:** COWL project owner; institutional approvals remain separate  
**Baseline inspected:** GitHub main `08dd73dc34f6be04a7ddda583d0130205b915409` (the latest released baseline established in the earlier reconciliation); draft #58 `2c8b79b400447e0b0343c0962f7020fe23c85853`; draft #84 `1f99a8f9435691579111ef579881b67fcc8643b7`. Recheck current main and exact branch heads before development.

## 1. Decision summary and definitions

Build a modular COWL subsidiary accounting and financial stewardship system. It records obligations, collections, receipt stock, handovers, external acknowledgments, budget commitments, documented releases and expenditure liquidation. It does not replace Curia's official ERP/general ledger or operate Curia's treasury. It does not initiate bank transfers, represent COWL as the owner of Curia-controlled cash, or authorize minister registration on the basis of payment.

**Confirmed project direction** (not proof of promulgated institutional policy): COWL may collect authorized payments; Curia independently receives remittances, validates them and identifies discrepancies; COWL funds are entrusted to Curia and access is by request; Curia should not be required to adopt an LMR account, integration, API, SSO, shared database or ERP import. Original official receipts go to the payer; carbonless duplicates stay in COWL physical custody for Curia inspection, as documented in #84. No role appointment, fee, bank account, expense delegation or tax/receipt determination is established by this document.

**Proposed design:** documentary reconciliation is the default; optional Curia portal is an alternative channel for the same domain events. COWL maintains an operational subledger, with a double-entry custody/settlement control journal plus a distinct budget/expenditure and externally confirmed statement layer. Accounting classifications and the chart of accounts are proposals pending review by the institution's accountant/Curia. All sample amounts are fictional. Do not call LMR financial records the official diocesan books.

Definitions: an **obligation** is an approved amount due, a **claim** is unverified payment evidence, a **verified collection** is an authorized finding of actual received funds, a **receipt** is the exact authorized physical document, a **remittance** is an itemized transfer/handover, an **acknowledgment** records actual receipt, and **validation** is the independent disposition of that remittance. A **discrepancy** is an open variance or evidence exception, not an automatic loss or income adjustment. A **fund release** is an evidenced transfer from Curia to COWL or a direct payment to a supplier; budget approval alone does not move money.

## 2. Agency Agents methodology and review ownership

Adapt the Agency Agents NEXUS strategy: use role-specific outputs, cross-discipline review and evidence gates. This work was performed by one assistant applying the methodologies; no separate agents were deployed or human approval obtained.

| Methodology | Output / gate |
|---|---|
| Software Architect | Bounded contexts, architectural decisions, dependency map and change isolation |
| Backend Architect | Relational model, command contracts, transaction/locking and idempotency design |
| Finance Tracker | Custody control journal, budget model, cash reconciliation and reports |
| Security Architect / Application Security Engineer | Threat model, least privilege, grants/RLS, actor separation and evidence lifecycle |
| UX Architect / UI Designer | Existing navigation reuse, role-specific workflow and accessible evidence handling |
| Legal Compliance Checker | Written collection/receipt/custody/privacy/retention and financial policy gates; not a legal opinion |
| Test Automation Engineer | Positive, negative, race, persistence, print and reconciliation test matrix |
| Reality Checker | Evidence register; distinguish source, synthetic QA, real UAT and authorization; default NO-GO until prerequisites are met |

## 3. Evidence-based implementation audit

### 3.1 What exists

| Evidence | Observed or documented result | Reuse decision |
|---|---|---|
| Main `app/api/financial-stewardship/access/route.ts` | GET-only, verified Supabase user, caller JWT/RLS selects own non-revoked grants; no service key; 401/403/503 fail-closed; private/no-store. Registry admin check is navigation only. | Retain contract for workspace routing. It is NOT write authorization. |
| Main `lib/financial-stewardship/access-model.ts` | Nine recognized role codes; expiry/future/revocation checks; sections inventory, collections, remittances. Provisioner and Registry reviewer confer no finance sections. | Preserve existing viewer scopes; separate action capabilities from section navigation. |
| Main `components/financial-stewardship/live-read-only-portal.tsx` | Role-aware COWL/Curia navigation, honest unavailable amounts, no financial transaction client. Remittance wording still refers to duplicate-paper handover. | Keep interface; amend misleading handover text in isolated branch, not live. |
| Main `20261110010332` and `20261110031102` migrations | Finance role foundation and viewer role vocabulary; PR #73 documents two test viewer accounts provisioned historically. | Do not replay table creation or change grants. Verify current catalog before any future operational migration. |
| #58 phase 4 proposal and staging rollout | Historical 28 fs_ tables, 28 scoped SELECT policies, 14 public invoker commands, 9 immutability triggers, fs-private bucket. Original 27 tables plus fund receipts. | Retain source, reconcile with existing production role table and later directories; do not apply old proposals wholesale. |
| #58 phase 4.3 / #67 | Operational staging UI, checked booklet custody, OTC posting, paper receipts, remittances and Curia review; QR/bank evidence ingestion blocked pending authorized source. | Reuse guarded domain logic and staging component patterns after source/target review. |
| #58 transaction and remittance command SQL | Locks claims/credits/requests/serials/collections, checks roles and evidence, disallows duplicate use, requires exact totals and blocks self-confirmation. | Preserve these invariants; extend for documentary channel, partial receipts, custody inspection and reversals. |
| #88 RC1 test record (retained on main) | Rollback-only synthetic OTC-to-Curia lifecycle passed Nov 20 with temporary roles and fictional physical attestations; all synthetic rows rolled back. | Reusable regression evidence, NOT real cash, physical stock, signed HTTP or live accounting certification. |
| #84 receipt-management draft | UI-only issue/register/calibration; 111.76 × 170.18 mm portrait; integer centavos; payer parish, ministry particulars, distinct actual paid amount; preprinted serial not overprinted; COWL retains duplicate. | Reuse interface; operational issue/print/publish still disabled. |
| #89 RC1 release | Role-aware read-only finance release documented; no finance writes authorized. | Protect current release. No live transaction table inventory independently queried for this audit. |
| #62 prototype | Simulated OTP and financial claim/reconciliation views with browser-local state. | Design reference only; never import fictional transactions or OTP logic into live. |
| #97 Annual Calendar | Candidate independent `registry_parishes` / `registry_ministries` directory architecture; not established as deployed. | Coordinate a future shared directory contract; do not depend on Finance tables or merge #97. |

### 3.2 Gap register (severity is proposed release impact, not a penetration-test finding)

| ID | Gap | Severity | Required resolution |
|---|---|---|---|
| FS-G01 | Old `fs_submit_cowl_remittance`, `fs_verify_curia_receipt_copy` and review design requires duplicate copy handover/inspection; latest policy retains copies with COWL. | High | Separate physical custody from inspection evidence. No false handover attestation. Keep prior records immutable; version command contract. |
| FS-G02 | Old completion flow depends on a Curia authenticated actor in LMR. | High | Default documentary receipt and validation with provenance and independent verification; portal optional; no COWL impersonation. |
| FS-G03 | Read-only route/role visibility is not transaction authority; older staging grants differ from live grants. | High | Fresh command-level authorization, capability/scope and actor checks; versioned migration and effective privilege audit. |
| FS-G04 | Staging `fs_parishes`, `fs_ministries`, `fs_renewal_batches`, `fs_batch_members` may duplicate Registry authority; proposed calendar directories not live-certified. | High | Canonical mapping/read adapter; immutable obligation snapshots, no automatic member mutations; no duplicate authoritative registry. |
| FS-G05 | No approved source ingestion for real bank credit/QR, receiving account, rates or receipt issuance authority. | High | Written authorization; evidence-first matching; keep QR/bank operations disabled until proven. |
| FS-G06 | Old remittance model uses one unique fund receipt per remittance and unique review reference; partial handover, shortfall, repeat receipt and dispute lifecycle need explicit treatment. | High | Append-only receipt/decision events, partial matching, independent discrepancy closure, reversal controls. |
| FS-G07 | COWL expenditure, budget/release requests, returns and liquidation are not established operationally. | High | New expenditure cycle and separate controls. |
| FS-G08 | Old test fixtures prove some invariants but not full genuine signed HTTP, negative role matrix, private byte recovery, real bank evidence, physical printer or independent acceptance. | High | Isolated end-to-end QA and authorized physical UAT, then operational acceptance. |
| FS-G09 | Corrections/refunds, overpayments, journal posting/period lock and statement reconciliation not established. | High | Versioned reversals and adjustment policy, explicit discrepancy ledger. |
| FS-G10 | Current portal's unavailable metrics and navigation are appropriate but cannot show accountable balances or dated Curia statements yet. | Medium | Read models with provenance, as-of dates and pending/unknown states. |
| FS-G11 | Existing `fs_staff_grants` role table and older 27-table proposal both claim role foundation. | High | Migration mapping; preserve grants and historical IDs, never drop/recreate or silently add operational capabilities. |
| FS-G12 | Receipt UI calibration word is not authentication; offsets are unapproved. | Medium/High for issue | Server-approved version, printer UAT, issue/print separation, duplicate/void policy. |

Audit limitations: selected source files and PR metadata were read; this is not an exhaustive line-by-line security audit, live database/catalog inspection, execution of SQL, production test, accounting opinion or independent human acceptance. Historical documented tests were not rerun. Current deployment and grant inventory need authorized revalidation at release. No P0/P1 branches, production, TEST or Trello were modified in preparing this specification.

## 4. Bounded contexts and integration contracts

```text
                   Registry (existing authority)
              canonical IDs + approved obligation snapshot
                              |
                              v
   COWL intake -> Obligations/Collections -> Receipt custody/issue
                         |                          |
                         +------- Remittance -------+
                                      |
               default: exported packet + existing Curia channel
               optional: authorized restricted Curia portal
                                      |
               receipt/validation/discrepancy evidence adapter
                                      |
                COWL subsidiary control journal + reports
                                      |
       Budget -> requisition -> Curia decision -> release / direct pay
                                  -> expenses -> liquidation -> returns

         Curia official ERP and treasury: EXTERNAL authority; no integration
```

ADR-01 — Modular monolith inside LMR, independent finance domain/service namespace and explicit adapters, rather than a separate ERP or new authentication stack. Continue Next.js and Supabase/PostgreSQL. No shared P0/P1 auth edits in initial P2 slices.

ADR-02 — Single institutional tenant for current implementation; add institution_id to new domain keys/relationships and plan scoped directory mapping for future installations. No claim of multi-tenant readiness; isolate deployments until tenancy and RLS formally tested. Do not use a client-supplied institution_id as authority.

ADR-03 — Financial operations are commands, not generic CRUD. Existing workspace navigation authorizes visibility only. Transactions use an approved role and live scope, not editable JWT metadata, email or UI controls.

ADR-04 — Existing Registry owns ministry and member status. Finance receives versioned approved obligation snapshots (source ID, approved count, fee version, parish/ministry, period, revision). No direct member/renewal/certificate writes from finance. Registry may consume explicitly approved read-only settlement signals later, never payment-triggered registration. Canonical shared directories are read via adapter only after P1 owner agrees; temporary isolated fixtures are acceptable, no second live source of truth.

ADR-05 — The authoritative Curia record remains external. Every assertion stores origin, time, evidence, author and attestation level. No mandatory LMR account; optional reviewer uses identical event model. No API/import/SSO/bank requirement. Do not transmit a full Registry roster or private documents where aggregates suffice.

ADR-06 — Append-only event and control journal; transactional current-state projections; no rewriting posted money, evidence or decisions. Idempotent commands, reversals linked to originals, period close and controlled corrections. Financial amounts use bigint integer centavos, exact currency PHP, explicit date-only Manila business date and timezone-aware event timestamps; decimal strings over JSON to avoid JavaScript precision loss.

ADR-07 — Production read-only experience remains unchanged until explicit separately authorized activation. Finance feature flags must be server-controlled, target/schema-bound and default OFF; no local prototype route reachable in production. Do not reuse P0/P1 active branches, migrations or flags.

## 5. Operating workflows and state machines

### 5.1 Obligations, collections and official receipts

1. Approved obligation snapshot is created from a permitted source. The fee schedule is immutable/versioned and effective for parish/ministry/period; amount = approved quantity × approved integer-centavo rate + explicitly approved adjustment lines. No fee approval by developer. Use unique obligation reference, permit supplemental obligation, prohibit double billing of the same source revision; zero-fee obligation has no collection requirement.
2. QR evidence is an unverified claim until matched to independent bank statement evidence with approved beneficiary/account, provider/reference, amount, timestamp and duplicate detection. An image alone never posts payment. If account belongs directly to Curia, use the direct-to-Curia channel (no fictitious COWL custody or second transfer). Keep QR disabled until authority and independent evidence channels approved.
3. OTC payment: record actual cash count or approved payment channel, custodian and evidence, create pending collection; independent verifier confirms under approved segregation policy. An operator's `true` checkbox alone is not independent proof. A provisional claim may be corrected; posted collection may only be reversed/adjusted. Underpayment remains part-paid; overpayment held as unapplied funds for approved disposition/refund, never silently increase obligation or mark renewal.
4. Allocate verified collection to one or more approved obligations; allocation cannot exceed verified available amount or open obligation. One collection may have several line items; any split or multiple receipts require explicit policy. Current one-issued-receipt-per-collection remains default until written exception policy.
5. Curia registers/authorizes receipt series/booklet or supplies documentary stock authority. COWL records physical acceptance by named custodian; serials are strings preserving leading zeros. Assigned issuer can reserve/use only available serial within acknowledged booklet. Original to payer, NCR duplicate retained by COWL. Issuance creates an immutable snapshot with approved format, payer wording, ministry, item lines, actual amount, date, serial, actor and calibration version. Print must never create a second issuance. Reprints use same record and approved copy marking; spoiled/void/missing numbers remain traceable, never recycled.

State model:
- Obligation: draft -> approved/open -> part-paid -> settled; canceled/adjusted only through policy, historical postings preserved.
- Payment claim: submitted -> needs-review -> verified/rejected/duplicate-disputed. Verification creates a separate collection once.
- Collection: pending -> posted -> reversed (approved compensating event; remitted/issued references preserved and handled by explicit linked adjustment).
- Stock: registered -> assigned -> custody-acknowledged -> available -> reserved -> issued/void/missing. Reserved serial cannot be silently reused; cancel before physical printing only under documented evidence policy. Failed/uncertain print leads to reconciliation, not fresh issuance.
- Receipt: issued -> print pending/printed/uncertain; void or approved replacement retains original identity. Print state is operational, not financial settlement state.

### 5.2 Remittance and Curia acknowledgment (default documentary mode)

COWL prepares a versioned batch of posted eligible collections and remittable amounts. Snapshot item amounts, receipt references, discrepancies, custody evidence, cash/bank transfer channel and separate handover reference. No double allocation. No netting expenses against collections. Export a numbered, checksum-bound PDF/CSV packet containing batch/version, scope/period, collection and receipt register, declared total, transfer evidence, copy-inspection availability and exceptions. Full payer/bank data redacted to approved minimum. Print or send by existing approved channel; no automatic email without authorization.

Record preparation, transmission, actual handover and acknowledgment separately. A COWL declaration does not mean Curia has received money. On actual evidenced handover move the custody amount to in-transit; mere packet submission makes no journal transfer. If Curia receives less, record the actual acknowledged amount and outstanding difference; never force amounts to match. COWL cannot finalize its own remittance.

**External evidence path:** COWL may transcribe a signed Curia receipt or acknowledgment, statement, or discrepancy notice, record external issuer/office, document date, reference, verified channel, source file/hash and claimed amount. A second approved COWL evidence reviewer may attest document provenance against an approved channel (not decide for Curia). Record `external_document_verified` separately from `curia_portal_authenticated`; validate only the explicit Curia decision and scope actually documented. Unverified documents remain pending and cannot create final Curia validation. If Curia will not issue a decision, retain pending status. Corrected external decisions supersede by linked event. No login on Curia's behalf, no synthetic acknowledgment or fabricated signature.

**Optional portal:** distinct approved Curia role can record actual received funds, inspect COWL-held receipt copies in place or approved evidence, raise discrepancies and independently confirm or partially validate. Actor must not be the collection verifier, preparer, submitter or evidence recorder for the same transaction where conflict rules apply. Curia custodian does not automatically receive treasury powers. The two channels use the same idempotent decision reference; duplicate import/portal entry is rejected or matched for review.

Discrepancies: record shortage/excess, missing or mismatched serial, missing evidence, reference mismatch, wrong allocation, late handover, duplicate claim or other approved reason. Each has original event references, expected and observed amount, evidence, responsible respondent, status and review-by date. COWL investigates, proposes correction, supplies evidence; Curia's independently sourced disposition closes/accepts/rejects. Shortage stays as outstanding settlement until authorized resolution; no automatic write-off or expense. Partial receipt and validation modeled as separate events rather than overwriting totals. Do not mark full confirmation while unresolved amount/document exceptions remain.

State: draft -> prepared -> submitted -> handover evidenced -> partially acknowledged / acknowledged -> discrepancy-open / partially validated / validated. Acknowledgment can arrive before a COWL operator completes entry; record event chronology and reconcile rather than invent missing steps. Cancellation only before transfer; after transfer use compensating events and documented authority. Document status is separate: requested -> received -> provenance checked -> decision recorded/superseded. Inspection status is separate: retained at COWL -> available -> inspected/exception (not physically surrendered unless policy-approved transfer event).

### 5.3 Expenditure and COWL accounting cycle

1. Establish period, budget program/activity, approved budget version, fund restrictions and authorization reference. Draft budget not spending authority. Revisions and transfers preserve approved amounts and approval dates.
2. COWL raises requisition against program/budget, purpose, supplier/payee reference, amount, supporting documents and requested payment method. Independent COWL approver endorses; Curia decision external or optional portal. Rejected/withdrawn requests retain history.
3. Approved commitments reserve budget availability according to approved rules; requested/endorsed and Curia-approved remain separately reported. Curia may authorize full, partial, or no release; approval is not cash. Track multiple releases against request; require exact evidence. Release to COWL posts custody only when actual funds received; direct payment to supplier is an externally documented expense/payment, never COWL cash receipt.
4. Record actual COWL expense against release and budget with invoice/evidence, payee, date and amount; prevent overspending or double invoice/payment; reimbursements and advances follow approved policies. Record unspent return with actual transfer evidence and subsequent Curia acknowledgment. No cash draw on entrusted balance and no offset of current collections against expenses.
5. Liquidation package: approved purpose, releases, direct payments, actual expenses, outstanding advances, unused funds, returns, vouchers, supporting files and reviewer disposition. Partial liquidation, rejected evidence and corrections remain visible. Independently approved expense/return closes release balance; Curia confirmation required where institutional rules demand.
6. Request for Curia-held balance/statement is a tracked information request; Curia may return a dated statement. Preserve the reported balance, coverage, issuer, restrictions and reconciliation differences. Never synthesize official balance from historical COWL remittances.

States: requisition draft -> endorsed -> submitted -> Curia approved/part-approved/rejected -> partially released/released/direct-paid -> liquidating -> submitted -> accepted/disputed -> closed. Separate request, approval, release, expense and liquidation objects prevent status conflation. No approved/released amount without evidence and actor provenance.

## 6. Accounting model (proposed, subject to accountant approval)

Maintain a balanced, append-only **custody and settlement control journal** for amounts COWL physically receives, holds, transfers or spends. This is a memorandum/subsidiary ledger, not the official general ledger; account labels below are operational control accounts, not final income/liability recognition. Budget commitments and official Curia-held balances are separate records. Do not count stewardship inflows as unrestricted COWL income. Recognition of donations, restricted funds, taxes, payables, receivables, advances and expense categories must be formally approved before production. No initial balances without dated reconciliation evidence.

| Code | Control account | Normal side / meaning |
|---|---|---|
| 1100 | COWL collection cash in custody | Debit; verified cash awaiting transfer |
| 1110 | Authorized COWL-designated account in custody | Debit; independently matched deposits, only if COWL actually controls account |
| 1200 | Remittance in transit | Debit; actual handover not yet independently acknowledged |
| 1210 | Unresolved settlement exception | Debit/credit per authorized documented reclassification; never used as balancing plug |
| 2100 | Collections accountable to Curia | Credit; amounts COWL must account for/remit (operational control, not legal determination) |
| 2200 | Unapplied collections/refunds pending | Credit; distinct unresolved overpayments |
| 1300 | Released funds in COWL custody | Debit; documented actual fund release received |
| 2300 | Released funds awaiting liquidation | Credit; accountability control for funds received |
| 1310 | Return in transit | Debit; actual return awaiting acknowledgment |
| 3100 | Liquidation/expense clearing | Debit/credit per approved model; evidence-linked actual spending |

Illustrative control entries (fictional; debit and credit per event must balance):

| Event | Debit | Credit | Amount |
|---|---|---|---:|
| Verified OTC collection | Collection cash | Collections accountable | ₱5,000 |
| Paper receipt issued | No new monetary posting | — | — |
| Actual cash handover | Remittance in transit | Collection cash | ₱5,000 |
| Curia acknowledges actual receipt of ₱4,800 | Collections accountable | Remittance in transit | ₱4,800 |
| ₱200 difference remains | No automatic posting/write-off; discrepancy linked to ₱200 in-transit/accountability balances | — | — |
| Curia subsequently confirms remaining ₱200 received | Collections accountable | Remittance in transit | ₱200 |
| Budget/request/approval of ₱3,000 | No monetary posting | — | — |
| Curia releases ₱2,000 actually received | Released funds in custody | Released funds awaiting liquidation | ₱2,000 |
| Documented COWL expense | Liquidation/expense clearing | Released funds in custody | ₱1,500 |
| Authorized expense liquidation accepted | Released funds awaiting liquidation | Liquidation/expense clearing | ₱1,500 |
| Unused ₱500 actually returned | Return in transit | Released funds in custody | ₱500 |
| Curia acknowledges return | Released funds awaiting liquidation | Return in transit | ₱500 |

Final custody and accountability balances in this example are zero, excluding separate externally reported Curia-held balances. If Curia pays supplier directly, record documentary direct-payment and budget actuals (no COWL cash journal entry). Direct-to-Curia parish deposits likewise use externally verified settlement evidence, not invented COWL cash/remittance; receipt authority must be explicitly approved. Corrections to recognized amounts reverse original journal entries and repost authorized replacements with linked event and reason; do not erase paper serials or reuse references. Reversals for already-remitted funds require coordinated discrepancy/return settlement, not silently reopening old batch.

Reporting equations: collection custody = verified funds received by COWL − actual handovers − authorized refunds/other evidenced dispositions; in-transit = actual handovers − independently acknowledged portions − authorized documented reclassifications; released funds custody = actual releases received − documented COWL expenses − actual returns; approved budget remaining = approved revisions − recognized commitments/actuals according to a single approved reservation policy, without double counting commitments converted to actuals. Acknowledgment and validation must be reported separately. Curia reported balance = last authenticated official statement (as-of, scope, issuer), not computed from those equations. Separate pending/disputed totals and show unavailable rather than zero when data source absent.

## 7. Logical data model and migration reconciliation

Use existing `fs_` records where equivalent after mapping, not duplicate live tables. Names below are logical target names; no executable DDL is authorized. All transactional entities include id, institution scope, created_at/by, immutable source references, version where mutable draft, and event linkage. Monetary fields use bigint cents with positive/nonnegative checks appropriate to type, currency PHP and bounded arithmetic. Unique keys scoped to institution/issuer/account as appropriate; composite FKs enforce same-institution relationships. Use append-only journal entries and immutable posted snapshots. Index role grant, period/parish/ministry/status/date, source id, remittance/collection/evidence references. Use a bounded pagination strategy, not whole-registry reads.

| Existing/proposed entity | Keys, critical attributes and constraints |
|---|---|
| Directory adapter (existing `fs_parishes`, `fs_ministries`) | map legacy key to canonical Registry ID; explicit approved mapping; unresolved values block posting; snapshot display labels |
| `fs_staff_grants` (existing) / proposed scoped capabilities | live approved user, role, scope, granted_by, grant/expiry/revocation, authorization reference; no self-grant or viewer escalation |
| `fs_fee_schedules` (existing) | ministry/program, period, version, rate, effective dates, independent approval, immutable approved version |
| `fs_payment_requests` (existing) / obligation snapshots | unique source/revision; approved quantity/rate/lines, totals, status, source authority, no member-write coupling |
| `fs_payment_claims`, `fs_receiving_accounts`, `fs_bank_credits`, `fs_payment_reconciliations` (existing) | unique account/provider/statement transaction, proof reference/hash, separate independent verification, account control owner; no reusable verified credit |
| `fs_collections`, `fs_collection_allocations` (existing) | unique source/payment match; posted amount, allocation sum bounded by collection and obligation; suspense balance |
| `fs_receipt_series`, `fs_receipt_booklets`, `fs_receipt_numbers`, `fs_receipt_custody_events` (existing) | unique series + printed serial text; no overlapping booklets; authorized assignee, independent custody confirmation; monotonic stock history |
| `fs_receipt_issues`, `fs_receipt_issue_lines` (existing) | unique issued stock and collection under default one-receipt policy; exact immutable amount/lines, paper/format version, payer/parish and ministry snapshots |
| proposed `fs_print_calibration_versions`, `fs_print_attempts` | approved version, dimensions, signed approver, printer profile; immutable issue reference, attempt outcome, copy reason; no financial side effects |
| `fs_remittances`, `fs_remittance_items` (existing) | batch/version immutable submission snapshot, collection allocation reference, declared amount, transfer channel/reference, dates; prevent duplicate allocation; phase 1 whole collections only unless partial policy approved |
| `fs_duplicate_copy_handoffs` (existing legacy) / proposed inspection events | keep legacy handover history; new event records holder, inspection status/time, approved evidence and inspector; not a claim of physical surrender |
| `fs_curia_fund_receipts`, `fs_curia_reviews` (existing) | legacy one-per-remittance constraints need reviewed additive migration/versioned new events for partial receipts/decisions. Never mutate past decision. |
| proposed `fs_external_acknowledgments`, `fs_discrepancy_cases`, `fs_discrepancy_events` | origin, reference, evidence hash, external issuer and explicit decision, transcription vs verification actor, amount/status, due dates, linked resolution |
| proposed `fs_budget_periods`, `fs_budget_versions`, `fs_budget_lines`, `fs_budget_commitments` | unique approved revision, program/restriction, amount and approval; commitment/actual conversion, budget concurrency control |
| proposed `fs_requisitions`, `fs_requisition_lines`, `fs_approval_events`, `fs_fund_releases` | approved purpose, request/decision amount, dated external evidence, payment channel, unique external release reference; multiple partial releases |
| proposed `fs_expenses`, `fs_expense_allocations`, `fs_liquidations`, `fs_returns` | invoice/reference, release and budget scope, expense proof, reviewer and decision, return acknowledgment; no duplicate claims |
| proposed `fs_statement_requests`, `fs_curia_statements`, `fs_statement_reconciliations` | dated request, authentic statement source/as-of, scope/restrictions, reported balances and variances; no automatic official balance |
| proposed `fs_evidence_objects`, `fs_evidence_links` | private object path, SHA-256, media/type/size, scan status, source/channel, version, retention class, legal hold, authorized access records |
| proposed `fs_journal_accounts`, `fs_journal_entries`, `fs_journal_lines` | stable account codes; unique event-to-journal link; debit/credit positive on exactly one side; balanced entry via command/deferred enforcement; reversal link, period, no UPDATE/DELETE |
| `fs_audit_events` (existing) / command idempotency table | immutable actor/role/scope, transition, reason, source, before/after references, request ID, timestamp; unique scoped key + payload digest and durable outcome |

Migration strategy: inventory actual target catalog and effective grants including function overloads, triggers, defaults, policies, storage and existing `fs_staff_grants`. Diff old proposal against exact target; map legacy records and preserve original IDs/serials/audit. Prefer additive versioned tables/columns or compatibility views; no destructive rename/drop, no automatic legacy backfill, no synthetic rows on operational target. Prepare checksummed migration/rollback, validate row and document preservation, shadow reports and reconcile totals. Retain old private commands disabled for new writes or explicitly revoke only after verified compatible cutover. Do not run prior TEST rollback files on production. Never assume TEST is production-shaped. No schema changes in this planning session.

## 8. Proposed authorization matrix

Existing role codes retained. New capabilities/roles below are design labels, not actual grants. The baseline keeps current read-only viewers read-only. Role assignment, conflict matrix and any two-person control exception require written institutional approval; do not create fictional staff or assume the same actor can perform all functions.

| Principal | Read scope | Allowed command scope after authorization | Explicit denial |
|---|---|---|---|
| Unauthenticated / unassigned / revoked | none | none | all private finance and mutations |
| Registry admin/reviewer (existing) | Registry only; minimal approved settlement indicator if later allowed | Registry-owned decisions only | finance authority by virtue of Registry role |
| COWL workspace viewer (`cowl_financial_workspace_viewer`) | scoped COWL summaries; no private evidence unless explicitly granted | none | issue, approve, post, validate |
| Curia viewer (`curia_financial_workspace_viewer`) | scoped Curia inventory/remittance views | none | treasury/custody commands |
| Parish representative (future) | own approved parish obligations/status and own documents | submit claim/document only | other parish, bank statement, member mutation, ledger, Curia decision |
| COWL cashier/intake (proposed capability) | own authorized collection intake | submit counted funds/evidence; not verify own record | self-verification, issuance without grant, Curia decision |
| COWL finance verifier (`cowl_finance_verifier`) | scoped claims, approved obligations and bank evidence | independently match/post, approve allocation | own claim verification, Curia validation, Registry renewal |
| COWL receipt issuer (`cowl_receipt_issuer`) | assigned acknowledged booklets and posted collections | acknowledge assigned custody, reserve/issue, record print/void request | stock outside assignment, duplicate issuance, treasury |
| COWL remittance preparer (`cowl_remittance_preparer`) | scoped posted collections and receipt register | prepare/submit packet, record evidenced handover, respond to discrepancy | own Curia acknowledgment/validation |
| COWL evidence recorder (proposed) | permitted remittance/requisition documents | transcribe external decision/source | act as Curia or finalize own evidence |
| COWL independent evidence reviewer (proposed) | source evidence and scoped cases | attest approved external provenance and exact documented scope | create a Curia decision or attest own transcription |
| Curia receipt custodian (`curia_receipt_custodian`) | authorized stock/custody/inspection references | authorize/register/assign stock and inspect copies | COWL collection or treasury validation solely by this role |
| Curia treasury reviewer (`curia_treasury_reviewer`) | submitted scoped batches and minimum necessary evidence | acknowledge actual funds, independently decide/raise/close discrepancy | self-review, Registry data, mandatory ERP access |
| COWL budget preparer / requisitioner (proposed) | own/scoped budget, requests | prepare budgets/requests, expense evidence | own endorsement, Curia release |
| COWL budget approver / liquidation reviewer (proposed) | scoped budget, supporting evidence | endorse independently, review liquidation | authorize Curia funds or self-review |
| Authorized Curia expenditure officer (optional, proposed) | submitted requests and necessary proof | record external-institution decision/release/direct pay | unauthorized disbursement initiation, own COWL request |
| Auditor (proposed) | approved read-only records/metadata; sensitive access logged | export approved audit reports | alteration, financial authority |
| Platform provisioner (`platform_provisioner`) | technical metadata only | separately approved role provisioning process | automatic finance/Registry business powers, self-grant |

Conflict policy: same user may hold several approved capabilities only when institution permits, but never satisfy both maker and checker for the same event. Reject conflicting grant combinations where policy prohibits them; transaction must check prior actors even if roles change. For two-staff office, choose independent reviewer outside COWL or hold the operation; do not silently waive independence. Reauthentication/MFA policy, scope, revocation and authorizer references approved before live. Optional Curia account cannot be substituted by a shared account, COWL credentials, or staff grant issued by developer.

## 9. Command/API contracts and security design

Candidate P2 interfaces: `/api/financial-stewardship/v2/...` server routes with verified session and no-store responses, read projection endpoints separate from commands. Reuse existing `/api/financial-stewardship/access` unchanged in initial P2 development. These paths are proposed, not existing implementation. Use typed JSON validation, sanitized errors, request idempotency key, expected revision, explicit evidence IDs, server-derived actor and scope. Reject unknown fields, over-size request, invalid amount/format/date, stale version, forbidden transition and missing evidence. Do not trust client total, roles, flags, actor ID or institution ID. Consistent response: stable resource ID, revision, state, event ID, replay indicator; 401 unauthenticated, 403 denied, 404 scoped-not-found, 409 conflict/stale/idempotency mismatch, 422 business validation, 503 unavailable. No financial details in logs.

| Command family | Preconditions / effect (all atomic) |
|---|---|
| `approve_obligation`, `submit_claim`, `post_collection`, `allocate_collection` | approved fee/source; verified independent funds evidence; lock request/credit/collection; exactly-once ledger + audit; reject excess or record approved unapplied balance |
| `acknowledge_booklet`, `reserve_serial`, `issue_receipt`, `record_print_attempt`, `void_receipt` | assigned stock/custodian, approved series/format, lock stock/collection; immutable issue and evidence; print failure cannot double issue |
| `prepare_remittance`, `submit_remittance`, `record_handover` | eligible posted collection, exact snapshot/totals; lock item allocations in stable order; distinguish packet sent from actual transfer; journal only actual movement |
| `record_external_evidence`, `verify_external_provenance`, `record_curia_ack`, `record_curia_validation` | authenticated authority or reviewed external document with explicit scope; conflict checks; partial acknowledgment; unique references; no default auto-validation |
| `raise_discrepancy`, `respond_discrepancy`, `resolve_discrepancy` | linked open case, documented amount and evidence; authorized independent Curia disposition; no direct edit of monetary history |
| `approve_budget_version`, `endorse_requisition`, `record_curia_decision`, `record_release` | approved source, budget limit and authority; lock budget/commitment; multiple partial release; no cash on approval |
| `record_expense`, `submit_liquidation`, `record_return`, `acknowledge_return`, `accept_liquidation` | scoped release, proof, independent review, no overspend or duplicate invoice; atomic balanced journal where applicable |
| `request_statement`, `record_statement_evidence`, `reconcile_statement` | verified scope and source, dated statement; no alteration of reported external balance |
| `reverse_posting`, `close_period` | approved reason, linked original, independent approval, no silently altering closed periods or finalized remittances; compensating journal |

Example request (illustrative, no endpoint exists):

```json
{"idempotency_key":"example-fs-remittance-001","expected_revision":3,"collection_ids":["fixture-collection-id"],"evidence_ids":["fixture-packet-evidence-id"]}
```

Transaction algorithm: authenticate verified nonanonymous user, check server target and action enabled, acquire transaction-scoped request key and verify payload hash, lock relevant grants/aggregate rows in deterministic order, recheck scope and effective authorization under lock, verify current revision and prerequisites, calculate amounts server-side, create event + journal + projections + evidence refs atomically, persist outcome, commit. On replay return same result only after checking current read authorization; different payload for same key -> conflict. Retry deadlocks/serialization with bounded retry, same key; uncertain network outcome -> reconcile by request key before new command. No database and physical print/bank side effect treated as one atomic event; explicit outbox/attempt/evidence status for non-transactional effects. No direct browser INSERT/UPDATE/DELETE on authoritative finance records.

Supabase design: dedicated non-exposed finance internal schema; explicit API exposure/grant inventory, RLS on exposed and private tables as defense in depth. Prefer SECURITY INVOKER; necessary privileged internal functions fixed empty search_path, schema-qualified objects, narrowly privileged owner, explicit fresh auth.uid()/grant/scope checks. Revoke PUBLIC/anon/default execute and unnecessary schema/table privileges, grant only reviewed wrappers and minimal required underlying execute/usage. Test direct PostgREST/RPC paths and helper reachability, inherited grants and function overloads; hiding endpoint in UI is not security. User-scoped JWT rather than blanket service key; if privileged server process required, independently authorize every action with auditable restricted service boundary. Never expose service key. Reject anonymous sign-in; check revocation, future/expired grants on every sensitive operation. Do not trust editable user metadata. RLS scope by institution, role and parish/transaction as relevant; explicit view security_invoker or restricted internal projection. Verify effective ACLs and advisors; no reliance on RLS alone against privileged functions.

Private evidence: deny by default, server-validated file type/size/content and malware screening, quarantine then approval; versioned immutable bytes and hash, no public buckets, signed short-lived URLs after current role check, no PII in object paths/logs, least-privilege exports, retention and legal holds. Corrections use new versions, never overwrite official evidence. Restrict bank screenshots and statement details, grant Curia only necessary remittance evidence; logged access/export. Test actual private byte access/recovery, not merely empty bucket listing. Recovery procedures include encrypted DB/Auth/Storage, verified restoration and RTO/RPO, separate from Registry P0/P1 gates.

## 10. UI architecture and reports

Preserve crimson #890022, EB Garamond headings, Inter body, Phosphor Light, clear semantic contrast and existing responsive hover/pin/mobile sidebar. Keep navigation consistent with approved live portal; add sections only when functionality and permissions are accepted. Do not create duplicate global tab navigation. Receipt Management retains its specifically approved three sub-tabs (Issue Receipt / Register / Calibration).

COWL: Overview (operational custody, pending transfers, open discrepancies, outstanding requests, budget execution); Receipt Inventory; Collections & Receipts; Remittances & Curia; Budget & Accounting (budget/commitments/actuals, journal); Fund Requests & Liquidation; Statements & Reports; Audit/Activity (authorized). Optional Curia: Receipt Inventory, Incoming Remittances, Discrepancies, Fund Requests if institution elects, Reports/Audit. Default documentary mode does not require Curia portal access; COWL has clearly labeled external evidence record actions. Avoid misleading zero or green confirmed state for missing information. Distinguish submitted, acknowledged, validated, disputed and externally reported balances with text plus color; show source and as-of date. Use accessible status/error messages, focus, keyboard interaction, 200% zoom and responsive tables; no color-only state distinctions.

Receipt print: 111.76 × 170.18 mm portrait, actual Epson LX-310 paired NCR stock test, no fit-to-page; align paper fields only, never overprint preprinted number. Preserve leading zeros in displayed register; calibration locked by default, independent approved version, audit/revert via new version, test grayscale and duplicate legibility. Actual issued snapshot independent of print settings. Failed print prompts reconciliation; no silent new receipt.

Reports (role-scoped, filters, reproducible dated snapshots, PDF/CSV export with access audit): daily collection/custody register, receipts issued/void/missing/unused reconciliation per series/booklet; pending and acknowledged remittances, validated amounts, open variance aging; approved budget vs commitments/actuals, requisition/release/expense/return/liquidation statement; Curia statement request/received/as-of variance, journal/control balances and audit exceptions. No compulsory export/import in Curia ERP. Avoid unapproved full roster or bank detail in remittance packet. All reports distinguish unaudited/provisional from independently sourced/accepted.

## 11. Implementation roadmap and isolation gates

No time estimates or release dates are commitments. Work in separate P2 review branch only after coordination; no changes made here. Proposed future branch: `feature/p2-financial-stewardship-v2` from fresh agreed main or a disposable fixture baseline; do not merge #58 or #84 as-is, cherry-pick reviewed scoped changes only. P0/P1 owners retain control of #96, #97, #102, shared auth, migrations, Staff and Access and release gates. Use synthetic data, local/disposable finance schema or separate authorized test project; never point a P2 preview at production credentials or mutate existing TEST. Shared directory/auth contracts reviewed with other department without changing their branch. Keep production finance operational flags off. Repository work and Trello edits require separate authorization if scope expands.

| Slice | Deliverable | Exit evidence / dependency |
|---|---|---|
| FS-00 | Approve governance ADR, decision register, legacy schema inventory and mapping; acceptance fixtures | Owner review, finance/Curia authority policy confirmed for relevant live steps; P2 branch/target isolation agreed |
| FS-01 | Isolated domain types, money/date functions, event state machines, custody journal planner, documentary evidence model | Unit/property tests for exact cents, balanced journal, transitions, partials, duplicates; no SQL/API or live changes required |
| FS-02 | Receipt custody and issue preview hardening; adapt #84, calibration UX, packet preview; synthetic fixture UI | Accessible device/keyboard QA, immutable issue snapshots, exact serial, physical test plan. No operational issue/print without authority. |
| FS-03 | Collections, receipt stock and ledger in disposable database; atomic command/permission tests | Approved policy fixtures, signed role matrix, race/idempotency tests, reconciliation and storage tests; bank path disabled unless source approved |
| FS-04 | Documentary-first remittance and discrepancy cycle; optional portal shares same events | Both modes pass, no-portal path works, partial and duplicate/reference tests, independent evidence and custody inspection UAT |
| FS-05 | Budget/requisition/releases/direct pay/expenses/returns/liquidation; statements | Accountant-approved model, budget control and no-netting tests, external evidence and period close UAT |
| FS-06 | Harden read models/reports, permission matrix, recovery, target migration rehearsal | Effective grants/RLS + actual private bytes, migration preservation, exact commit/schema hashes, signed device UAT and independent review |
| FS-07 | Separately authorized operational pilot and release | Written institutional authority, change-window go/no-go, rollback/recovery, applicable P0/P1 security acceptance/compatibility and no blocking findings; controlled pilot then monitored rollout |

**Immediate implementation recommendation: FS-01 only.** Pure domain/state/journal tests, documentary evidence fixtures and data contracts. It is independent of production role provisioning, migrations, P0/P1 and Curia participation. The finance prototype/design may be worked in parallel once scoped authorization is given; do not enable operations.

## 12. Acceptance test matrix

Record exact commit, environment/target fingerprint, test fixtures, expected vs actual, redacted logs and artifacts. Passing CI does not certify actual cash, official receipt authority, real bank evidence or independent institutional acceptance.

| ID | Acceptance scenario / required result |
|---|---|
| F01 | ₱50.00 × 113 = 565000 centavos; reject overflow, negatives, invalid decimal and future/stale dates where policy prohibits; no floating-point rounding |
| F02 | Partial, zero-fee, overpaid, adjustment and refunded obligations; no automatic registration or certificate write; no double allocation |
| F03 | Missing/foreign/reused bank credit or screenshot only denied; exact independent credit accepted once; direct-to-Curia never creates fake COWL cash |
| F04 | Two simultaneous collection posts/receipt serial reservations/remittance allocations: exactly one permissible posting; balanced journal and no orphaned rows |
| F05 | Out-of-stock, unassigned, unacknowledged or void serial denied; leading zeros preserved; actual issue only once, uncertain print/retry cannot double issue; check physical NCR pair at 100% |
| F06 | Packet submission alone no journal; evidenced handover transfers custody; partial Curia ack reconciles actual amount; discrepancy remains open; no COWL self-confirmation |
| F07 | COWL-only documentary mode with no Curia user works; unsigned/unverified evidence never validates; independent provenance check copies only explicit decision; same reference imported twice cannot duplicate event |
| F08 | Portal Curia reviewer sees only scoped remittance; custodian/viewer/ungranted/Registry user cannot treasury-confirm; cross-workspace/tenant/parish URL/RPC/storage access denied |
| F09 | Requisition approval no cash; two partial releases, direct supplier payment, documented expense, unused return, liquidation; no negative budget or double commitment/actual; no netting collections against expenses |
| F10 | Curia balance request returns dated externally reported statement; missing data shows unavailable; no reconstructed official balance |
| F11 | Expired/revoked/future grants, anonymous JWT, tampered user metadata, self-approval and direct endpoint calls denied; revoked actor cannot replay old private result |
| F12 | Evidence quarantine, bad MIME/size/path, foreign doc denial, private byte fetch/expiry, audit logs redacted; versioned evidence survives authorized restore |
| F13 | Retry same key/payload returns same resource; different payload conflicts; network disconnect after commit yields safe reconcile; reversal preserves original event and stock |
| F14 | Period close denies backdating/change except approved current-period adjustment; journal totals balance and custody/report totals reconcile; independent accountant verifies classifications |
| F15 | All current UI routes preserve existing auth/sidebar; responsive, keyboard, focus/error, reduced motion, contrast, 200% zoom; no production-only test route or feature activation |
| F16 | Migration with populated synthetic and approved production-shaped metadata: existing records, IDs, grants, evidence, role restrictions preserved; encrypted DB/Auth/Storage restore proven and rollback/recovery tested |
| F17 | Real authorized signed HTTP sessions of each role, separate Curia/COWL actors, negative cross-scope, independent technical review and physical cash/receipt UAT; exact release acceptance and change-window approval |

## 13. Decision register and release blockers

| Decision | Owner / evidence required | Until approved |
|---|---|---|
| Collection authority, rates, fee exemptions, refund and overpayment policy | Commission/authorized Curia authority, signed policy | no live collection |
| Receipt type/official terminology, issuer, series, stock ownership, duplicate custody, void/spoil/reprint, retention | Curia/accountant, written policy and specimen | UI preview only |
| QR/OTC receiving account, account controller, bank statement evidence and authentication | Curia finance, approved channel/account documentation | no actual payment/QR bank matching |
| Remittance frequency, handover evidence, acceptable Curia acknowledgment and discrepancy channel | COWL + Curia existing procedure | documentary pending; no final validation without proof |
| Who independently checks evidence and acts as maker/checker; permitted role combinations | authorized institution, named grants privately recorded | fail closed; no self-approval |
| Accounting classifications, fund restrictions, chart, initial balances, direct pays, budgets, expenses/returns/liquidation and period close | accountant/Curia written approval | illustrative subledger only |
| Data controller/custody, privacy, retention, evidence access/export and recovery | DPO/management and technical owner | minimize synthetic data; no live private documents |
| Shared Registry IDs/source revision and finance settlement signal | P0/P1 maintainers and owner | fixture adapter; no shared branch changes |
| Operational migration, independent acceptance, exact release and recovery | technical reviewer, authorized operator, management | production HOLD |

Priority rule: no final financial authorization is presumed from technical tests, user interface approval, previous TEST roles, Registry administrator status, this proposal, or a P2 branch merge. Use documentary mode even if Curia declines the portal; the actual independent validation still must come from Curia. Seek institutional accounting/legal review of applicable Philippine requirements rather than asserting tax/official receipt classification in code.

## 14. Sources and evidence anchors

- [Commercialization Strategy, 1 December 2026 — governance and expenditure direction](https://chatgpt.com/space/page_46ee69e958f88191a1150f780764053f)
- [Pinned main finance access route](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/app/api/financial-stewardship/access/route.ts) and [access model](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/lib/financial-stewardship/access-model.ts)
- [Pinned read-only portal](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/components/financial-stewardship/live-read-only-portal.tsx)
- [Production role foundation](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/supabase/migrations/20261110010332_finance_role_grants_readonly_foundation.sql) and [viewer role migration](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/supabase/migrations/20261110031102_finance_readonly_workspace_roles_production.sql)
- [PR #58](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/58), [#67](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/67), [#68](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/68), [#69](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/69), [#73](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/73), [#89](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/89)
- [Phase 4 schema/security review](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/docs/financial-stewardship-phase4-schema-security-review.md), [staging rollout](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/docs/financial-stewardship-phase4-test-rollout-2026-11-08.md), [operational integration](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/docs/financial-stewardship-phase4-3-operational-integration.md)
- [Phase 4 transaction commands](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/supabase/proposals/financial_stewardship_phase4_transaction_commands.sql), [remittance commands](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/supabase/proposals/financial_stewardship_phase4_curia_remittance_commands.sql), [fund receipt extension](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/2c8b79b400447e0b0343c0962f7020fe23c85853/supabase/proposals/financial_stewardship_phase4_curia_funds_extension.sql)
- [PR #84 receipt preview](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/84) and [approved v0.5 UI specification](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/1f99a8f9435691579111ef579881b67fcc8643b7/docs/receipt-management-ui-v05.md)
- [RC1 signed-session and synthetic finance lifecycle record](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/docs/release/2026-11-20-rc1-signed-jwt-qa-and-finance-lifecycle.md), [rollback-only source](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/docs/sql/rc1-test-finance-otc-to-curia.ROLLBACK-ONLY.sql)
- [PR #62 prototype](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/62), [PR #97 directory candidate](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/97), [PR #96 restricted launch](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/96), [Issue #98 acceptance](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/issues/98), [PR #102 annual validity](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/102)
- [Agency Agents repository](https://github.com/msitarzewski/agency-agents), [NEXUS strategy playbook](https://github.com/msitarzewski/agency-agents/blob/main/strategy/playbooks/phase-1-strategy.md), [Enterprise feature runbook](https://github.com/msitarzewski/agency-agents/blob/main/strategy/runbooks/scenario-enterprise-feature.md)

**Disposition:** suitable for review and isolated domain development, subject to project-owner review. Not independently accepted for production, not a financial authorization, not executable migration or code implementation. Preserve historical development/billing evidence; distinguish reusing work from new engineering deliverables.

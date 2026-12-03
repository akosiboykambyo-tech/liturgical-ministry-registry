# FS-07 — institutional acceptance and release gates

**Status: production NO-GO.** This checklist is a proposed authorization framework, not a signed approval. Each gate requires evidence tied to the exact candidate commit, schema/migration digest, date, approver, and target. A passing automated test is supporting evidence only. The user has authorized local development and pre-branch review, not branch creation or release.

| Gate | Responsible approver / participants | Acceptance criteria and evidence | Present status |
|---|---|---|---|
| G0 — local pre-branch | Product owner, engineering reviewer | Review v0.8.0 audit; original failure evidence, 415 tests, package manifest, explicit restrictions and limitations; agree isolated branch scope. | Local pass; owner decision pending |
| G1 — coordination | P0/P1 lead, finance lead, Registry/Calendar owners | Re-fetch main and all overlapping PR heads, pin target; confirm PR103/96/102 and issue98 disposition, Staff & Access and Calendar directory ownership. No edits to shared auth without reviewed handoff. Approve proposed additive file manifest. | Pending |
| G2 — institutional rules | COWL, Curia authorized leadership, independent accountant/DPO as appropriate | Written responsibility matrix, approved fee/receipt custody, actual evidence channels and authorities, role appointments, accounting control accounts, cost centers/fund restrictions, permitted exceptions, fiscal/period policy, privacy and retention. | Pending |
| G3 — disposable PostgreSQL | DBA, backend lead, independent security reviewer | Catalog-derived migration plan; exact schema, ACL/default grants, RLS/Storage; genuine signed GoTrue/PostgREST tests, separate scopes, actual concurrent sessions, replay/revocation/rollback. No TEST credentials to PROD; no old migration replay. | Not implemented |
| G4 — authenticated UI and operational simulation | UX/QA, finance officers, receipt custodian | Current source build, exact-role UAT, WCAG 2.2 AA audit, print calibration on detached paired NCR stock, immutable serial custody, documentary remittance and expenditure cycle with exceptions, no duplicate journal. | Pending |
| G5 — independent technical/accounting acceptance | Qualified independent security reviewer and independent accountant; management | Resolve high findings, approve residual risks explicitly; source-to-ledger reconciliation, integration parity, external authority/provenance, full DB/Auth/Storage encrypted recovery with RTO/RPO; exact head CI and P0/P1 acceptance, no self-certification. | Pending |
| G6 — controlled release | Authorized diocesan management, Curia/COWL, release operator | Separate written target/schema-bound activation, approved scoped staff, explicit change window and recovery point, rollback/incident runbook, no unauthorized finance writes. | Not authorized |
| G7 — limited operational pilot | Finance owners, release operator, independent reviewers | Reconciled daily sample, physical custody/receipt verification, Curia acknowledgment and expense reports, discrepancy escalation; stop if anomaly; documented exit/expansion decision. | Not authorized |

## Policy decisions required from COWL and Curia (all pending institutional sign-off)

- [ ] Confirm COWL collection authority, official approved fee schedules and source snapshots, channels permitted. Decide partial/supplemental payments, bank/check evidence, direct Curia payments, refunds/reversals; disable unsupported cases until approved.
- [ ] Confirm Curia controls preprinted series/booklets; original to payer, carbonless duplicates retained by COWL for inspection, issue/void/spoiled/missing stock, uncertain print and replacement/duplicate rules, audit retention and physical inventory count frequency. Authorize Epson LX-310 exact paired NCR test.
- [ ] Confirm handover schedule, custody proof, itemized packet format, Curia's authorized decision channels/appointed issuers, authenticity review and independent closure. Decide split handovers/partial remittances, abandoned prepared batch cancellation, reference namespaces, discrepancy correction and no automatic write-off. Curia ERP integration optional, no compulsory LMR account.
- [ ] Confirm cost-center/program/fund hierarchy, restricted funds and commission-wide budgets, fiscal year rules, requisition approval matrix, release/direct pay, expense/reimbursement/return/partial liquidation, budget amendment and commitment release; resolve actual confirmed but unposted receipt procedure. COWL cannot net collections against spending or present entrusted funds as free cash.
- [ ] Approve chart of subsidiary control accounts, posting and recognition dates, authoritative documentary statements, current versus historical report labels, close/adjustment policy, dual control for period closure and independent retention of seals; no Curia GL replacement. Identify formal statutory/institutional reporting requirements with accountant/counsel, not assumed satisfied by local model.
- [ ] Appoint staff roles with scope, expiry, approver and reference; authorize separate financial report viewer; enforce independent reviewers and emergency revocation; technical provisioner cannot approve transactions by role alone. Approve actual evidence privacy, retention, incident and request handling. No staff identities provisioned by FS07.

## Proposed capability assignment matrix (not approved grants)

| Actor | Allowed future responsibilities | Explicit prohibitions |
|---|---|---|
| Registry reviewer | Authoritative eligibility decision; share approved source snapshot only | No implied finance posting, no finance-controlled renewal approval |
| COWL intake | Record claim against approved obligation | No self-verification or Curia acknowledgment |
| COWL verifier | Verify actual cash and allocate | No self-claim verification, no treasury decision |
| Assigned receipt issuer | Reserve, issue and attest actual print of assigned stock | No self-assign or self-approve calibration; no arbitrary reprint/void |
| Curia receipt custodian | Register/assign approved stock and independently inspect | No auto-acknowledge own COWL custody or treasury approval |
| Remittance preparer | Prepare/submit/handover; discrepancy response | No final Curia acknowledgment/validation of own batch |
| Documentary recorder | Record approved source documents in scope | No accepting own recording; no authority to impersonate issuer |
| Independent documentary reviewer | Verify provenance and acceptance; required extra capability per expense decision | No own preparation/receipt/expense review or unauthorized scope |
| Curia treasury reviewer | Optional signed portal decision | Cannot validate own COWL remittance; no implicit Registry editing |
| Budget preparer / approver | Propose/request / independent endorsement and verification of Curia authorization | Approval is not money release; no self-review |
| Expense recorder | Confirm actual receipt, expense/return evidence | No own liquidation review or use collection custody |
| Liquidation reviewer | Verify exact eligible expense/return items | No self-review; no automatic budget release |
| Financial report viewer | Scope-limited read-only projections | No transaction rights or backup access |
| Period closer | Proposed separately appointed close initiator and independent approver | No backdating, silent reopen or altering posted history |
| Technical provisioner / recovery operator | Authorized scoped grant administration / offline backup recovery, respectively | No automatic finance posting; no secrets exposed; no destructive restore over live ledger |

## Pilot stop criteria

Stop new financial writes if incorrect journal, scope/authorization failure, unreconciled source reference, lost receipt stock, document forgery/suspicion, unexpected migration/schema drift, failed restore or missing independently appointed reviewer. Preserve audit/evidence, disable commands, notify authorized COWL/Curia and technical owners; reconcile under approved policy. Do not delete historical records or restore an earlier database over financial activity without approved recovery/correction plan. Registry service remains independent. No automatic expansion to bank payments, partial obligations, other parishes or funds. Review RTO/RPO, key custody and external independent recovery with actual data only under separate authorization.

Approval log template: gate, candidate SHA, migration manifest SHA256, target identity, evidence URI, accountable approver, independent reviewer, date/time PHT, decision PASS/HOLD/REJECT, accepted residual risks, next gate and rollback owner. All blanks until actual approval. Local audit does not imply diocesan permission.

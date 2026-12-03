# FS-03 — Collections and Transactional Ledger | technical review

Revision 0.4.0 • 3 December 2026 • synthetic-only pre-branch candidate

## Decision and evidence

Use an isolated SQLite harness to prove transaction composition of the existing domain contracts, including FS-02. SQLite was available via the installed Node 22 runtime; PostgreSQL tooling was not present. The implementation intentionally does not pretend SQLite transaction semantics, role fixtures, or relational checks certify PostgreSQL, Supabase RLS, signed identity, or physical cash/receipt operations. No actual LMR repository or connected project was touched. Original FS-02 and FS-01 packages retained; FS-02 manifest and sources verified before copying. The original `src/` and `tests/` files are byte-for-byte unchanged. No new production code is proposed in shared auth, Registry or P0/P1 areas.

### Architecture

```
Trusted local fixture provisioner -> immutable source / evidence / staff fixtures
Local caller selects synthetic actor -> Ledger.execute(actorId,key,revision,command)
  BEGIN IMMEDIATE -> load current actor/grants, server fixture clock & durable state
  -> exact payload/target, authorization and durable idempotency check
  -> FS-01 domain rules / FS-02 receipt command planner
  -> normalized data, consumed evidence, journal lines, replay record, audit and receipt snapshot
  -> COMMIT or ROLLBACK
Scoped read projection -> journal balances, obligations, collection summaries or receipt register
```

One database per fixture institution. SQLite uses WAL, synchronous FULL, foreign keys and a 10-second busy timeout on adapter connections. BEGIN IMMEDIATE serializes writers; no promise of scalable PostgreSQL row-level concurrency. Global revision is a conservative conflict token: unrelated writes may cause stale conflicts and revision counts can expose activity, so production should use per-resource revision/locks and avoid cross-scope leakage. Existing state and evidence snapshots are internal V8 binary serialization for the local harness; replace with typed relational schema and migration/version contracts for production. No arbitrary SQL or raw journal mutation exposed through the command entry point. Database file and provisioner are trusted boundaries. Append-only triggers prohibit ordinary UPDATE/DELETE for history; file owners can bypass them. Relational constraints and triggers verify exact joins and amounts; balanced multi-row entries are enforced by the adapter/domain and transaction, not an independent deferred SQLite constraint. No encryption-at-rest, immutable external audit store or disaster-recovery guarantee is claimed.

## Command contracts

| Command | Payload (besides `kind`) | Fresh capabilities | Result |
|---|---|---|---|
| open_obligation | sourceId | intake scoped to source parish | obligation ID |
| submit_claim | obligationId, evidenceId, claimId | intake scoped to obligation | claim ID |
| post_collection | claimId, proofId | verify_collection AND allocate scoped to claim; maker cannot verify | collection ID |
| close_period | parish, through | period_close scoped to parish | closed-through date |
| receipt | command | derived by existing FS-02 planner, receipt_stock or receipt_issue | receipt-command result |

Every new accepted command increments the global revision once; a previously committed key is bound to actor and canonical command payload, including scope/target derivation and required capability set. An identical retry rechecks current grants and returns the original result at the current revision; changing the payload under the same actor/key fails. Stale new command fails without mutation. All writes, including receipt state and consumed evidence, are in the same SQLite transaction. Scope derived from persisted target records, not an arbitrary caller-supplied authority; `register` validates the explicitly requested parish against fixture directory and role, and the evidence target. Receipt proof is provided by identifier, looked up from the fixture catalog, and bound to exact canonical command contents. Embedded proof, caller amount, fee override or caller actor object rejected by shape check. Existing FS-02 `executeReceipt` is the sole receipt mutation path. No direct exposure of older reserve/issue helpers. `view(actorId,parish)` is intentionally limited to scoped `verify_collection` fixture permission; `receiptView` uses original scoped stock/issue roles. Future view roles, paging, redaction and error normalization require dedicated review. Local errors may distinguish missing from forbidden objects and are not suitable for a public API.

## Financial event model

1. Source snapshot has explicit parish, ministry, service year, Registry revision, quantity and authorized fee version; fixture source is immutable and duplicate original parish/ministry/year is blocked. No Registry approval, renewal or record mutation.
2. Obligation amount is quantity × approved integer-centavo rate; opening a quote creates no cash journal. Claims are independent evidence, not collected cash. Proof and claim have different document IDs and digests; evidence catalog records owner, type, scoped target, reference, amount and screened flag. All are synthetic, not authenticated financial documents.
3. Verify actual full OTC claim with independent verifier and allocate capability. Proof must match exact claim and amount; full payment only. Evidence digest/ID consumed once; proof reference globally unique in this local institution. Single collection per original obligation. Current restrictions defer partial payments, supplemental obligations, adjustment, refund, writeoff, reversal and bank/check/QR/direct-Curia handling until approved policy and durable tests. Alternate claim may remain in historical state; a collection blocks further payment. No claim cancellation workflow in this phase.
4. Atomic journal records debit **1100 COWL collection custody**, credit **2100 collection accountability**. Example: 100 × ₱50 = 500,000 centavos. This is proposed subsidiary control accounting, not Curia's general ledger or a recognized income statement. No double posting at receipt issuance, no Curia acknowledgment, no remittance or expenditure posting yet.
5. Ledger stores the full posting date from the trusted Manila clock and rejects writes to closed periods. Close may only advance through a past date; actual institutional approval/close evidence and reopening policy remain pending. Backdated corrections are not implemented.
6. Receipt fact is assembled from persisted collection, full allocation, obligation and source snapshot; no fabricated caller-provided collection or rate. FS-02 controls retain exact paper geometry, immutable issue snapshot, serial reservation, calibration approval, print intent/uncertainty recovery and stock reconciliation. Receipt state is persisted atomically but remains serialized, not a normalized production stock ledger. No printer interaction. No duplicate receipt journal. Previous FS-02 browser UI smoke inconclusive; no new UI test or physical printer test performed.

## Review evidence

50 new tests, including independent subprocess writers released from a synchronization barrier. Same claim/two verifiers: one succeeds and the other fails stale revision; same actor/key/payload: one commit and one replay; two serial reservations for one collection: one commit and one stale rejection. SQL trigger-injected failures at allocation, audit and receipt audit preserve prior counts and state, and retry after removing the fault succeeds. Reopen preserves journal, evidence, command replay, receipt and print uncertainty; grant revocation prevents replay; expired allocation grant denies posting; cross-parish reads/writes blocked; exact proof-to-claim/receipt-target binding; duplicate references and hashes rejected; independent SQL line totals match adapter balances and exact allocations, integrity and FK checks pass; centavo precision above Number.MAX_SAFE_INTEGER survives reopen. Tests use separate disposable database files. These are targeted tests, not load, crash/power-loss, production security or performance certification.

## PostgreSQL / Supabase handoff gates (not executed)

- Obtain approved COWL/Curia fee, receipt, collection, reviewer and accounting policies; resolve partial/supplemental/adjustment and reversal/refund rules. Verify design against existing TEST `fs_*` tables, actual production grant foundation and canonical Registry directories; produce dependency and data-preserving migration map without rewriting Registry or P0/P1 branches.
- Replace local fixtures with verified Auth identities and freshly evaluated institution/parish/capability assignments. Authenticate on server, derive scope by locked target; deny missing/revoked/future grants; no user_metadata, caller role, clock or institution trust. Use trusted upload provenance, checksums, object authorization and independent verification; never trust a client-supplied `screened` boolean. Strict bounded JSON validation and decimal-string-to-bigint parsing, generic error envelope, no leaking inaccessible object existence.
- Normalized private schema, relational scope keys, exact bigint centavos; unique approved source identity, claim/collection/receipt references and consumed evidence; exact allocation, balanced journal and event uniqueness enforced transactionally. Explicit RLS and grants; no direct financial DML from browser; reviewed guarded RPC and narrowly scoped command entry. Implement immutable history with separate audited administration, immutable snapshots and period controls. Check effective grants including defaults, definer ownership/search path, views and Storage; not a blind translation of SQLite DDL. Receipt register and custody require normalized rows, uniqueness and durable print-outbox/uncertainty handling.
- Deterministic lock ordering, per-resource versions, `SELECT FOR UPDATE` or equivalent, transaction-bound replay records, retries for serialization failures/deadlock only where safe, no retry of physical printing. Concurrency cases: competing collections, alternate claims, different actors/keys, duplicate serial, simultaneous close/post, evidence reuse, stale revision and revocation. Use real PostgreSQL transactions and signed local sessions/Storage; test no unauthorized writes and exact journal/receipt/audit persistence. No production credentials/data for these tests.
- Source-bound migration + rollback/recovery rehearsal with approved scope, actual DB/Auth/Storage recovery, exact SHA review, supply-chain lockfile and CI, independently reviewed accounting and operational UAT. Separate explicit deployment approval. SQLite pass is not a release gate waiver.

## Next assignment: FS-04

Extend the reviewed transaction adapter with documentary-first remittance preparation, evidenced handover, independent acknowledgment, receipt inspection, discrepancy resolution, and settlement journal events. Use `receiptForRemittance` only, not legacy receipt flags; protect from double remittance and allow documented partial acknowledgment/receipt-level validation under confirmed policies. Do not require Curia portal adoption, ERP integration or handover of retained NCR duplicates. Maintain the same local-only boundary until owner explicitly authorizes branch integration.

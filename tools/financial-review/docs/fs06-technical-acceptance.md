# Financial Stewardship v2 — FS-06 consolidated technical acceptance

**Revision 0.7.0 · 3 December 2026 · isolated local review**

## 1. Disposition and scope

PASS for the implemented synthetic local reporting, reconciliation, period closure and recovery cases. CONDITIONAL GO for an owner-approved technical integration review; NO-GO for operational financial use or release. Independent-style review performed within the same development session, not independent human/accounting certification. No GitHub writes, branches, merges, Supabase modifications, staff changes, Trello changes, or deployments. The original FS-05 ZIP is unchanged. All original TypeScript source modules, compiled domain modules, inherited tests, receipt demo and transaction implementations for remittance/expenditure are unchanged. The only inherited implementation changes are the local ledger integration, fixture format tag, package scripts and documentation/manifest. Old fixture files are deliberately incompatible; do not migrate in place.

## 2. Implemented assurance contracts

| Contract | Inputs and output | Authorization / trust boundary |
|---|---|---|
| `Ledger.financialReport(actorId, parish, from, through)` | One SQLite read transaction; exact bigint centavos; opening, debits, credits, closing by account, current operations, period seal history | Dedicated `financial_report_grants` row, exact parish, valid time, unrevoked; verified non-anonymous fixture actor; no inherited operational roles implied |
| `close_period` | Existing command; elapsed Manila date, monotonically forward; atomic close record, audit and revision | Existing `period_close` capability; full internal reconciliation before closing |
| `createBackup(source,destination,key)` | SQLite online backup API, independently inspected snapshot, AES-256-GCM envelope | Privileged offline local operator only, not a staff role or network endpoint |
| `restoreBackup(source,destination,key)` | Authenticated decryption, schema and data integrity inspection, exclusive new destination publication | Trusted operator, separately supplied 32-byte key, destination and sidecars must not exist |

The reporter assignment is separate from transactional roles and is seeded only by the trusted fixture creator. No provisioner endpoint, live role migration or production grants. Read-time lookup denies unassigned, wrong-parish, revoked, expired, future and anonymous actors. A user with only a reporter grant cannot use normal collection, receipt, remittance or expenditure command permissions. Actual authentication is not implemented; the local adapter takes trusted fixture identity selection, not real JWTs. Do not expose it directly as an API.

## 3. Financial reports and independent reconstruction

All ledger range dates are Manila posting dates. Opening includes earlier posting dates; movement includes inclusive selected date range; closing = opening + debit − credit. Positive and negative balances retain debit/credit sign convention. `currentOperations` is a current revision projection, not reconstructed historical balance as of `through`. The report labels both; prior-date operational aging/history is not implemented. All computations use bigint and SQL integer-to-text conversion rather than floating point. Aggregate amounts are accumulated in bigint even when beyond JS safe integers; JSON output uses decimal strings. Control account names and accounting recognition remain proposed, not statutory financial statements.

Reconciliation checks normalized records against serialized snapshots and expected journal events. Includes obligation quantity/rate/source version, payment allocation, receipt-to-collection/stock mapping, booklet range, itemized remittance packet fingerprint, exact handover and each acknowledgment, receipt-level inspection totals, discrepancy resolution, budgets/requisitions/actual releases/direct payments, expense and return item acceptance, commitments, all expected account pairs, exact amounts and audit-derived posting dates. The actual journal is compared line-by-line against source events; a balanced but unauthorized account pair or extra balanced journal fails. Audit command/revision/actor/scope/result consistency and evidence consumption references checked; period seals recomputed on report. Report projects counts/totals and financial IDs, not raw document blobs, staff grants or supplier identity. Official Curia balance is always null (unavailable). Cash from collections and releases never netted. Reports fail closed on detected inconsistency rather than issue a misleading statement.

| Journal account | Role |
|---|---|
| 1100 / 1110 | COWL collection custody cash / bank (bank currently disabled) |
| 1200 / 1210 | Remittance transit / other proposed transit control |
| 2100 / 2200 | Collection accountability / other proposed control |
| 1300 | Curia release custody |
| 1310 | Returns in transit |
| 2300 | Release accountability |
| 3100 | Liquidation clearing |

The report does not treat unused budget as cash or official Curia-held funds. No general ledger replacement, accrual income/expense statement or independent cash confirmation is implied. Only supported FS-03–05 monetary events are allowed in the current reconciliation; reversal/refund/adjustment flows must be implemented and independently accounted for before use.

## 4. Period close policy and safeguards

Existing `close_period` command remains a single separately authorized actor action, with full reconciliation and immutable `period_closures` record. Seal records revision, actor, prior date, through date, journal row count and deterministic SHA-256 digest of exact entries/lines through date. SQL guards reject insertion into a closed date, regression of the close date, or deletion of the period row. Existing append-only journal triggers retained. A close transaction failure rolls back the seal and period update. Two-process close/close and prior-day-post/close tests exercised competing writers. Unsettled but accurately recorded amounts can carry forward; closure is not equivalent to final Curia validation or liquidation. No reopening, discretionary backdating or override implemented. Actual dual approval, month/year close policy, exception certification, authorized adjustments and external signed seal anchoring require institutional decision. SQLite privileged file/DDL access can alter any local record; the seal is an integrity check, not a cryptographic notarization or protection against an administrator rewriting the entire state.

## 5. Recovery protocol

Uses SQLite online backup (consistent snapshot including committed WAL state), private temporary directory, 64 MiB snapshot cap before reading into memory; authenticated AES-256-GCM with fresh random 96-bit nonce and 128-bit tag. Header authenticated as AAD. Source DB not overwritten. Verify SQLite integrity, foreign keys, canonical schema digest generated from clean FS-06 fixture, supported scope rows, audit continuity and all known parish reports. Hash typed logical row content and schema objects, including serialized snapshots and evidence, staff and assignments. Publish completed archive/new database using exclusive local hard link after file fsync; directory fsync on non-Windows. Refuse overwrite or existing restore WAL/SHM/journal sidecar. On wrong key, altered/truncated ciphertext, incompatible schema or reconciliation failure no accepted restore is produced. Restore is checked before publication. Only one fresh target; no automated failover.

Use random key stored separately in approved secret custody; never derive from a weak password. Demo keeps key only in memory, clears buffer best-effort, deletes ephemeral archives and databases; no sample key/ciphertext or real data shipped. Temporary plaintext SQLite snapshots and decrypted candidate are created in private directories; file permissions and cleanup are not secure erasure, and crash residue, swap, memory copies and filesystem/OS behavior require operational protection. No tested key rotation, HSM, secure transfer, independent offsite copy, disaster recovery infrastructure, real file attachments/Auth objects or provider recovery. Logical hash is comparison evidence, not external authenticity; verify an independently retained expected revision/digest to detect stale backup selection. Source advancement after backup intentionally restores earlier captured revision; not zero data-loss guarantee. Production backup RPO/RTO remains unset. Recovery currently reads entire <=64 MiB archive into memory and logical hash inspects all rows, so large datasets require streaming and scale validation. Local recovery is restricted to synthetic FS-06 fixtures, not a migration tool.

## 6. Executed verification and defects

331 inherited + 67 FS-06 = 398 passing tests. Strict TypeScript compilation, both actual process races, combined full lifecycle, restored report, integrity/foreign keys and schema fingerprint verified. Test output and fixture evidence included. Initial 55 tests passed; expanded test 56 expected FORBIDDEN on an inherited receipt operation that rejects at evidence authorization first (EVIDENCE_AUTHORITY); fixture test corrected to assert denial and no revision change. No operational permission was granted to make the test pass. Dedicated reporting role replaced early excessive compound operational-role design. Additional tests catch wrong-account balanced tampering, coherent payload/SQL tampering, audit missing/mismatch, wrong dates, invalid period seals, packet and inspection mismatch, incorrect source allocations, invalid expense acceptance, anonymous report attempts, revoked grants, schema drift, wrong key, ciphertext alteration, truncated archive, duplicate destinations, stale sidecars and stale backup recovery. Report and recovery do not constitute exhaustive adversarial code audit; in particular privileged file tampering, coordinated rewriting of normalized sources and snapshots, provenance spoofing and all possible inherited operations still need independent review.

## 7. Consolidated gates and FS-07 handoff

| Gate | Local status | Required before production |
|---|---|---|
| FS-00 architecture | Prepared | Written COWL–Curia governance, accountant-approved subsidiary accounts; no required ERP integration |
| FS-01 domain | 90 tests | Independently review exact integrated code and policy; review prior conservative restrictions |
| FS-02 receipt management | 56 tests | Genuine browser signed-session/accessibility, physical Epson LX-310 paired NCR stock, calibration and issuance/cancellation/replacement policy |
| FS-03 collections | 50 tests | PostgreSQL migration, exact row locks/uniqueness/idempotency, real bank/check/partial payment policy; actual signed evidence |
| FS-04 remittances | 59 tests | Documentary authority registry/provenance (FS-04 external issuer is trusted fixture assertion), optional portal UX, abandoned/cancelled batches and split settlements policy |
| FS-05 expenditure | 76 tests | Cost centers/restricted funds, amendments, reimbursement/refunds/corrections, year-boundary policy and authenticated UI |
| FS-06 assurance | 67 tests | PostgreSQL report role/RLS, independent security review, reconciled period close workflow, real backup with Auth and private Storage, external custody, RTO/RPO and recovery acceptance |
| FS-07 rollout | Not authorized | Owner-approved integration plan on fresh main, conflict review with P0/P1 team, isolated TEST only, exact head CI, independent UAT, explicit institutional authorization, backup/rollback, separate production decision |

Local SQLite uses coarse write serialization, not production PostgreSQL row lock safety. Real data, actual Auth identities, financial document bytes, provider role changes, and physical printers were not exercised. No live branch or deployment. Existing FS-02 browser timeout remains unresolved. Existing documentary settlement evidence is trusted synthetic input; external provenance and institutional authorization are not solved by a checksum. Do not treat the 398 test count as completeness or security certification. Continue with FS-07 integration/release-readiness planning only under separate authorization; do not automatically branch or deploy.

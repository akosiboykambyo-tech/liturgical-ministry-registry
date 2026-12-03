# FS-02 receipt management — implementation and review record

**Version 0.3.0 • December 3, 2026 • Synthetic/local only**

## 1. Baseline and source evidence

- FS-01 audited v0.2.0 archive verified using its manifest before copying. The seven existing TypeScript domain files and two inherited test files were compared byte-for-byte after development. All remain identical. `src/index.ts` adds exports; package name/version/demo script changed. No existing LMR repository path is written.
- [PR #84, draft](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/pull/84), exact head `1f99a8f9435691579111ef579881b67fcc8643b7` inspected. Its [design document](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/1f99a8f9435691579111ef579881b67fcc8643b7/docs/receipt-management-ui-v05.md) and [component](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/1f99a8f9435691579111ef579881b67fcc8643b7/components/financial-stewardship/receipt-management-preview.tsx) establish three tabs, custom stock dimensions, exact money, COWL duplicate custody, provisional map and disabled printing.
- No fresh production catalog query or operational accountant/Curia review was performed. Existing source and prior institutional direction are the baseline, not proof of formal policy approval.

## 2. Implemented state machines

Booklet: register physical series/range → assign to known staff → acknowledge by distinct assigned custodian. Only acknowledged assigned stock is available to issuer. Ranges of the same series cannot overlap anywhere in the supplied institution snapshot, and serial width is immutable per series. Leading zeroes preserved. Limit 500 serials per registration and 12-digit serials for this candidate. Unused/reserved void/missing stock is terminal and never silently recycled. Replacement/transfer/cancellation authority deferred.

Stock: available → reserved for one exact posted collection → issued; available/reserved → void/missing as an exception. Issuance uses the original FS-01 receipt planner and a stricter trusted obligation snapshot. Collection must be OTC, fully paid and unambiguous, same parish and obligation, amount recomputed as quantity × approved rate. Canonical parish and ministry are supplied from a trusted directory adapter, receiver from a trusted staff snapshot. No user-entered amount, receiver or fee override can alter issuance. Same Manila date required; historic/future issue and check, bank, direct-Curia or partial payments held. No receipt or print event creates another journal entry.

Calibration: provisional map → versioned immutable draft → independent approval with synthetic detached-stock, both-copy legibility and actual-scale attestations → retired. One active version per device. Existing approved versions cannot be edited, and pending/unresolved print blocks retirement. Draft fingerprint is canonical encoding, not a cryptographic signature. Offset max ±3 mm; 0.01 mm integers, all 14 allowlisted fields, unique IDs, finite integer geometry, 2 mm proposed margins, no rectangle overlap, no dedicated serial field. The actual printed form has not been scanned or measured here; there is no verified no-ink mask, actual font fitting, device calibration or physical output. Overlay is never sent to a printer. UI lock phrase is a convenience, not authorization. Money words limited to the PR #84 eight-whole-digit design range; unsupported values fail closed.

Printing: issued/pending → one recorded simulated print intent tied to exact version/device → observed confirmed or uncertain. Original delivered and COWL duplicate retained must both be evidenced for confirmation. No automatic retry. Uncertain or abandoned intent may be resolved by independent stock reviewer against physical evidence (represented only by fixtures); spoiled pair remains terminal, no automatic replacement and no accounting reversal. Cannot declare spoiled when original already reported delivered. Prior observations remain in history. `receiptForRemittance` requires confirmed print/custody and no unresolved count hold; the old FS-01 `prepare` function must not be called by an adapter with an arbitrary receipt snapshot.

Count: assigned custodian records complete one-observation-per-serial snapshot → holds book → independent stock reviewer matches or records discrepancy. A disputed count requires a new independently evidenced full recount; only a previously observed unused/reserved missing/void difference may be corrected, and issued/terminal stock cannot be downgraded. Earlier count history is retained. Unresolved unsupported corrections remain held. Issued paper reconciliation is not a change to collection accounting.

## 3. Permission contract

| Command | Candidate capability | Additional check |
|---|---|---|
| register, assign | receipt_stock | scoped stock authority; no self-assignment |
| acknowledge, reserve, issue, flag | receipt_issue | assigned, acknowledged custodian; no count hold for reserve/issue/flag |
| draft_calibration | receipt_issue | institution-wide authorized draft maker |
| approve/retire_calibration | receipt_stock | independent approval, exact version/device/proof, no unresolved prints for retirement |
| print_intent, print_observation | receipt_issue | assigned original issuer, one intent, correct printer/version, both-copy custody for confirmation |
| resolve_print | receipt_stock | independent of issuer; exact intent and distinct evidence |
| count | receipt_issue | assigned acknowledged custodian, complete observations |
| review_count, resolve_count | receipt_stock | independent of count maker, exact discrepancies and supported correction |
| receiptForRemittance | remit | confirmed eligible receipt and no count hold |
| registerView | receipt_issue or receipt_stock | scoped projection only |

These are existing FS-01 capability concepts, not newly provisioned LMR roles. Map them to existing approved role codes only after institutional approval; view-only roles must not inherit command privileges. Institution-wide calibration permission and independent reviewer mapping are proposed. No live roles changed.

## 4. Transaction and adapter design

`executeReceipt(state, command, actor, now, key, expectedRevision)` derives command capability and resource scope from command/resource, runs the inherited replay planner and appends revision, command, target, actor, scope, clock, result and evidence reference. State transitions are copy-on-write; exact successful retries return prior result without new event, conflicting payload and stale revision rejected; current grant checked before replay. Evidence ID and hash reuse across receipt events denied; evidence date cannot be future. All evidence is synthetic metadata in this package. Collection facts, grants, staff display, clock, policy and full institutional stock/history are TRUSTED snapshots; never accept them from client inputs. The planner is not a persistent database, signature verifier or concurrent lock. Canonical fingerprints are not signatures. Resource lookup happens within trusted planner; future HTTP adapter must authenticate before lookup and normalize denied/not-found responses to avoid existence disclosure. Validate external DTO shape/size, rate limit and redact logs.

Future database commit must lock grant, collection, series/serial, booklet, calibration, count, receipt, revision and idempotency rows in deterministic order. Enforce institution+series+serial, one active receipt/collection, one active print intent, unique evidence references/hashes under approved evidence policy, foreign keys, guarded RLS/RPC, private evidence access. Atomically commit state, append-only audit and idempotency record; do not persist entire in-memory state as a mutable JSON blob. Evidence provenance, actual file hash and authorized source must be independently verified. For actual printing, commit durable intent before external spool action, ensure operator reconciliation for unknown outcome, verify correct printer/driver, exact paper dimensions and measured text fit before any authorized print action. No client-side printer call in this package. Actual issuance requires separately approved handling of paid collections with missing/spoiled receipts and direct Curia/bank/check settlement.

## 5. QA evidence

- Node v22.16.0 and global TypeScript 5.8.3. Strict compilation, no runtime dependencies. 90 inherited tests + 56 FS-02 tests = 146/146 passing. Named test evidence: `fs02-test-output.txt`. Tests exercise range/width overlap, actor and scope denial, unacknowledged stock, duplicate collection, partial/foreign payment, invalid/mutated calibration, stale approval, replay and revocation, duplicate/future evidence, exact payer/amount/wording, print uncertainty and abandoned intent, count hold and independent corrections, register scope, state isolation. These are local synthetic domain tests; no real concurrent transactions or authenticated server tests.
- `fs02-demo-output.txt`: real CLI output executing the synthetic ₱5,000 receipt lifecycle, uncertain outcome hold and independently reconciled missing serial. No new financial journal entry.
- Offline UI source uses the actual compiled domain modules, local fixture actors and three tabs, editable locked calibration and guided workflows. No network connections, browser storage, actual print commands or official printable template. A content security policy blocks network requests; print stylesheet suppresses the review UI, not a security guarantee against screenshots. The UI is intentionally synthetic, not production-grade authentication. No licensed font file supplied. JS syntax validated, including generated bundle. Headless Chromium attempts (normal flags then single-process/virtual-time flags) timed out with no DOM output. **Browser runtime/device/accessibility and visual acceptance are unverified**; the built-in `?selftest=1` smoke hook remains available. Do not claim browser PASS.

## 6. Required decisions and next gates

- Confirm two-staff duty separation, exact role mapping and Curia's authorized receipt series and custody process. Stock registration/assignment can later accept verified documentary authority without requiring Curia to use LMR; no self-certification.
- Obtain approved fee schedules, paper layout/fields and actual Epson LX-310 paired detached NCR stock test, printer profile, measured printable area/serial exclusion and font/overflow checks. Confirm cash/check and bank terminology, split payments, cancellation, spoiled original, lost duplicate, replacement and late-issue policy.
- Decide count correction and reviewer authority, evidence retention and permissible shared documents (current no reuse default is conservative). Define physical transfer/reassignment, replacement after reserved void and correction of issued records; do not silently unlock unsupported cases.
- Use isolated future repository integration after owner approval, fresh main baseline, reuse PR #84 design and audited FS-01. Keep P0/P1 branches, auth and Registry untouched. FS-03 must provide durable ledger/database transaction integration and authoritative snapshots before any operational issuance. Full schema, RLS, genuine signed-role browser and concurrency, actual print and recovery, independent accountant/security and institutional acceptance, then separate release approval.

**Disposition:** local domain QA PASS; pre-branch owner review candidate. Browser smoke INCONCLUSIVE. Operational issuance, production deployment, branch creation and merge not authorized. No database, repository, Trello or deployment modifications performed. Methodologies applied directly; no independent human or separate autonomous agents employed.

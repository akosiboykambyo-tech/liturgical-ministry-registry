# LMR Financial Stewardship v2 — FS-01 review package

**3 December 2026 · revision 0.2.0 · audited isolated review candidate**

This standalone TypeScript domain implementation is prepared for owner review **before** a repository branch or deployment. It is not an operational financial system, application UI, production migration, or independent acceptance of financial policy. No existing LMR files, branches, remote databases, deployments, staff grants or Trello records were changed. The architecture baseline is included unchanged under `docs/architecture-baseline.md`.

## Current review disposition

90/90 tests pass: 62 prior scenarios (adapted to revised API contracts) plus 28 adversarial/positive-control review scenarios. Original 17 adversarial checks reproduced against v0.1.0 (0/17 pass). Read `docs/independent-style-audit.md` first for findings, changed contracts, conditional disposition and remaining blockers. `docs/review-report.md` and `docs/test-output.txt` are historical v0.1.0 records, not the latest assessment. `docs/audited-test-output.txt` is current. No actual independent human reviewer or financial accountant signed off.

## Run the tests

Requires Node.js 20+ and TypeScript 5.8.3. No runtime libraries or network services are used. In the review environment Node v22.16.0, npm 10.9.2 and globally available TypeScript 5.8.3 were used. On a fresh machine, run `npm install` (only the pinned TypeScript development dependency), then `npm test`. No lockfile was generated; generate and review one before repository integration. The compiled `dist/` is included to allow direct `node --test tests/*.test.cjs` without installing anything; rebuild before relying on it. `npm test` rebuilds under strict compiler settings.

## Contents

| File | Responsibility |
|---|---|
| `src/core.ts` | bigint centavos, date-only validation, Manila date conversion, fixture grant checks, evidence metadata, canonical replay payload encoding |
| `src/journal.ts` | balanced control journal, duplicate event rejection, exact reversal planner, period lock, balances |
| `src/collection.ts` | approved obligation snapshot, distinct maker/checker, independently sourced payment proof contract, overpayment hold and allocation limits |
| `src/receipt.ts` | assigned acknowledged stock, reserve/issue snapshots, exact printed serial and lines, retained NCR duplicate, print outcome model |
| `src/remittance.ts` | preparation, submission, evidenced handover, external and portal decision models, partial acknowledgments, discrepancy and retained-copy inspection checks |
| `src/expenditure.ts` | illustrative budget commitment/actual conversion, requisition endorsement, approved partial release, direct supplier pay, expense/return/liquidation and external statement projection |
| `src/replay.ts` | pure optimistic revision and replay planner; current fixture capability checked before replay |
| `tests/domain.test.cjs` | 62 original named scenarios, including 10,000 deterministic exact-money iterations and 1,000 partial acknowledgment iterations |
| `tests/adversarial.test.cjs` | 28 additional audit scenarios |
| `docs/independent-style-audit.md` | current audit, findings, changed APIs and residual gates |
| `docs/source-changes.diff` | reproducible source/test/manifest diff |
| `docs/review-report.md` | original historical review |
| `docs/audited-test-output.txt` | current build and Node test output |

## Integration contract — do not deploy this package

Every object passed to the pure functions represents an already loaded, trusted snapshot in a future adapter. `Actor.verified`, `Grant`, `Evidence.screened`, `ExternalDraft`, role capabilities, amounts, prior references, and current revision **must never come directly from an HTTP payload**. Here these are synthetic test values, not verified JWT, authenticated documents, approved fee schedules, actual bank credits, actual stock, or institutional decisions. The `review_external` caller is a *fixture representation* of a provenance reviewer, not a substitute for actual Curia decision proof. A hash in an object is not verification of actual bytes. Treat `src/` as planning/domain functions only, never expose them as an API directly.

No atomic persistence or concurrency safety is claimed: a future database transaction must load authoritative snapshots, lock grant and aggregate rows, independently verify authorization and evidence, enforce unique references/serials, commit journal + audit + state + idempotency together, and safely reconcile uncertain outcomes. Do not enable payment, printing, or finance write routes on the basis of these tests.

## Owner review

Review the specification and executable scenarios, then decide whether to authorize a fresh isolated P2 development branch. No merge, database migration or deployment is requested by this package.

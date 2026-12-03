# LMR Financial Stewardship v2 — FS-02 Receipt Management

**Revision 0.3.0 | 3 December 2026 | Local pre-branch review only**

## Start here

1. Open `demo/receipt-management-review.html` directly in a modern desktop browser (no installation or server required). This is a synthetic interactive review interface, not LMR or an official receipt printer. Start on **Receipt Register**, register the fixture booklet, assign and acknowledge it; then open **Print Calibration**, type CALIBRATE, save the draft and simulate independent approval. On **Issue Receipt**, reserve the serial, issue the fixture receipt, record a print intent and simulate confirmation or uncertainty. Reconcile a count in the register. Refresh/reset discards all state.
2. Read `docs/fs02-review-report.md` for design decisions, test results, contracts and integration blockers. The offline UI uses CSS font fallbacks, not embedded licensed fonts. Actual browser smoke was attempted twice in the review environment and timed out; do not treat the UI as browser-certified. The `?selftest=1` hook exercises the visible controls using only synthetic data and writes `data-qa=PASS` or `FAIL` to the body; a successful future browser run must be captured before integration.
3. Run `node --test tests/*.test.cjs` using included compiled code (Node 20+), or `npm test` to rebuild with TypeScript 5.8.3. For a clean development installation use `npm install` first; a lockfile still needs generation/review before repository integration. `node demo/run.cjs` runs the CLI demonstration, and `node demo/build-browser.cjs` regenerates the offline browser bundle after rebuilding.
4. Verify files: `sha256sum -c SHA256SUMS` on Linux; on Windows, use `Get-FileHash -Algorithm SHA256` and compare entries. The manifest is an integrity aid, not a signature.

## Current result

146/146 automated Node tests pass (90 inherited, 56 new FS-02 cases). The original seven FS-01 source modules and both original test files remain byte-for-byte unchanged; only the barrel export and package manifest were extended, with two new domain modules. Prior audit and architecture documents are retained as historical evidence. Strict TypeScript compilation and synthetic CLI workflow passed. Browser bundle syntax verified; actual browser runtime acceptance remains unverified. No actual printer driver, bank, Auth, Supabase, or financial data is used. No GitHub branch, merge, deployment, Trello mutation or production change occurred.

## Design and scope

The PR #84 design (exact draft head `1f99a8f9435691579111ef579881b67fcc8643b7`) is preserved as the design reference: Issue Receipt / Receipt Register / Print Calibration; crimson #890022, EB Garamond and Inter typeface choices (fallbacks only in offline review); 111.76 × 170.18 mm portrait paper; 14 scan-derived fields; canonical parish as payer, ministry in particulars, exact centavos and retained COWL NCR duplicate. The original PR is not imported or modified. The offline interface is a guided synthetic adaptation, not a drop-in Next.js component. The exact PR #84 documentation and component were inspected through read-only GitHub tools.

The actual FS-02 domain entry point is `executeReceipt`, accepting a trusted whole-institution state, typed command, current server-verified actor, trusted clock, idempotency key and expected revision. Never expose this function or the older FS-01 reserve/issue/recordPrint functions directly as HTTP/RPC handlers. The planner returns state and an audit event, not a database transaction. `receiptForRemittance` provides the narrow confirmed projection; a future adapter must use it rather than bypassing reconciliation via the legacy FS-01 API. `registerView` is a scoped projection; real viewer-role mapping is pending.

Conservative policy defaults: OTC cash only, exact full verified obligation, same Manila day issue, no split/partial payments, no check or bank-paper treatment, no reassignment or automatic reissue after reserved stock is voided/missing, no financial reversal on paper spoilage. Missing or uncertain paper and unsupported cases remain held for explicit institutional policy. No actual financial entries are posted by FS-02.

## Files

- `src/receipt-calibration.ts` — provisional layout, integer geometry, allowlisted overlay, exact peso/centavo words.
- `src/receipt-management.ts` — institution-scoped inventory, custody, versioned calibration, reservations, issuance, print intent/observation/recovery, stock count review/resolution, projections, audit and revision/replay planning.
- `tests/fs02.test.cjs`, `tests/fs02-fixtures.cjs` — 56 synthetic tests and fixtures.
- `demo/` — CLI and standalone browser review, build scripts and source.
- `docs/fs02-test-output.txt`, `docs/fs02-demo-output.txt` — captured real output.
- `docs/fs02-review-report.md` — design, limitations and handoff.
- `docs/fs01-baseline-*`, prior audit records — inherited evidence, not current FS-02 test claims.

**Disposition:** conditional GO for local review only; no operational issuance, branch, deployment or production migration approved by this package.

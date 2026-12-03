# FS-07 integration manifest

Proposal only. No branch or file was written to GitHub. See JSON for machine-readable mapping. Proposed paths are not claims that files currently exist. Re-check exact main and open PRs before approval.

| Source | Proposed destination | Disposition | Gate |
|---|---|---|---|
| `src/collection.ts` | `lib/financial-stewardship/v2/domain/collection.ts` | candidate_portable_source | G1+G3 |
| `src/core.ts` | `lib/financial-stewardship/v2/domain/core.ts` | candidate_portable_source | G1+G3 |
| `src/expenditure.ts` | `lib/financial-stewardship/v2/domain/expenditure.ts` | candidate_portable_source | G1+G3 |
| `src/index.ts` | `lib/financial-stewardship/v2/domain/index.ts` | candidate_portable_source | G1+G3 |
| `src/journal.ts` | `lib/financial-stewardship/v2/domain/journal.ts` | candidate_portable_source | G1+G3 |
| `src/receipt-calibration.ts` | `lib/financial-stewardship/v2/domain/receipt-calibration.ts` | candidate_portable_source | G1+G3 |
| `src/receipt-management.ts` | `lib/financial-stewardship/v2/domain/receipt-management.ts` | candidate_portable_source | G1+G3 |
| `src/receipt.ts` | `lib/financial-stewardship/v2/domain/receipt.ts` | candidate_portable_source | G1+G3 |
| `src/remittance.ts` | `lib/financial-stewardship/v2/domain/remittance.ts` | candidate_portable_source | G1+G3 |
| `src/replay.ts` | `lib/financial-stewardship/v2/domain/replay.ts` | candidate_portable_source | G1+G3 |
| `adapter/assurance-schema.sql` | `tools/financial-review/adapter/assurance-schema.sql` | local_test_only_or_design_reference | G1 |
| `adapter/assurance.cjs` | `tools/financial-review/adapter/assurance.cjs` | local_test_only_or_design_reference | G1 |
| `adapter/expenditure-schema.sql` | `tools/financial-review/adapter/expenditure-schema.sql` | local_test_only_or_design_reference | G1 |
| `adapter/expenditure.cjs` | `tools/financial-review/adapter/expenditure.cjs` | local_test_only_or_design_reference | G1 |
| `adapter/ledger.cjs` | `tools/financial-review/adapter/ledger.cjs` | local_test_only_or_design_reference | G1 |
| `adapter/recovery.cjs` | `tools/financial-review/adapter/recovery.cjs` | local_test_only_or_design_reference | G1 |
| `adapter/remittance-schema.sql` | `tools/financial-review/adapter/remittance-schema.sql` | local_test_only_or_design_reference | G1 |
| `adapter/remittance.cjs` | `tools/financial-review/adapter/remittance.cjs` | local_test_only_or_design_reference | G1 |
| `adapter/schema.sql` | `tools/financial-review/adapter/schema.sql` | local_test_only_or_design_reference | G1 |
| `tests/adversarial.test.cjs` | `tools/financial-review/tests/adversarial.test.cjs` | isolated_test_only | G1 |
| `tests/domain.test.cjs` | `tools/financial-review/tests/domain.test.cjs` | isolated_test_only | G1 |
| `tests/fs02-fixtures.cjs` | `tools/financial-review/tests/fs02-fixtures.cjs` | isolated_test_only | G1 |
| `tests/fs02.test.cjs` | `tools/financial-review/tests/fs02.test.cjs` | isolated_test_only | G1 |
| `tests/fs03-fixtures.cjs` | `tools/financial-review/tests/fs03-fixtures.cjs` | isolated_test_only | G1 |
| `tests/fs03-worker.cjs` | `tools/financial-review/tests/fs03-worker.cjs` | isolated_test_only | G1 |
| `tests/fs03.test.cjs` | `tools/financial-review/tests/fs03.test.cjs` | isolated_test_only | G1 |
| `tests/fs04-fixtures.cjs` | `tools/financial-review/tests/fs04-fixtures.cjs` | isolated_test_only | G1 |
| `tests/fs04.test.cjs` | `tools/financial-review/tests/fs04.test.cjs` | isolated_test_only | G1 |
| `tests/fs05-fixtures.cjs` | `tools/financial-review/tests/fs05-fixtures.cjs` | isolated_test_only | G1 |
| `tests/fs05.test.cjs` | `tools/financial-review/tests/fs05.test.cjs` | isolated_test_only | G1 |
| `tests/fs06-fixtures.cjs` | `tools/financial-review/tests/fs06-fixtures.cjs` | isolated_test_only | G1 |
| `tests/fs06-worker.cjs` | `tools/financial-review/tests/fs06-worker.cjs` | isolated_test_only | G1 |
| `tests/fs06.test.cjs` | `tools/financial-review/tests/fs06.test.cjs` | isolated_test_only | G1 |
| `tests/fs07.test.cjs` | `tools/financial-review/tests/fs07.test.cjs` | isolated_test_only | G1 |
| `demo/build-browser.cjs` | `tools/financial-review/demo/build-browser.cjs` | synthetic_review_only | G1 |
| `demo/fs03-run.cjs` | `tools/financial-review/demo/fs03-run.cjs` | synthetic_review_only | G1 |
| `demo/fs04-run.cjs` | `tools/financial-review/demo/fs04-run.cjs` | synthetic_review_only | G1 |
| `demo/fs05-run.cjs` | `tools/financial-review/demo/fs05-run.cjs` | synthetic_review_only | G1 |
| `demo/fs06-run.cjs` | `tools/financial-review/demo/fs06-run.cjs` | synthetic_review_only | G1 |
| `demo/receipt-management-review.html` | `tools/financial-review/demo/receipt-management-review.html` | synthetic_review_only | G1 |
| `demo/review-template.html` | `tools/financial-review/demo/review-template.html` | synthetic_review_only | G1 |
| `demo/review-ui.js` | `tools/financial-review/demo/review-ui.js` | synthetic_review_only | G1 |
| `demo/run.cjs` | `tools/financial-review/demo/run.cjs` | synthetic_review_only | G1 |
| `PR84 design` | `components/financial-stewardship/v2/receipt-management.tsx` | future_proposed_not_implemented | G2+G3+G4 |
| `new work` | `app/financial-stewardship/v2/**` | future_proposed_not_implemented | G2+G3+G4 |
| `new work` | `app/api/financial-stewardship/v2/**` | future_proposed_not_implemented | G2+G3+G4 |
| `new work` | `app/curia/v2/**` | future_proposed_not_implemented | G2+G3+G4 |
| `new work` | `lib/financial-stewardship/v2/server/**` | future_proposed_not_implemented | G2+G3+G4 |
| `migration architecture` | `docs/sql/finance-v2-*.REVIEW-ONLY.sql` | future_proposed_not_implemented | G2+G3+G4 |
| `current main / active PRs` | `app/admin/layout.tsx` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/admin/staff-access/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/api/admin/staff-access/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `lib/auth-context.tsx` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `lib/staff-entry-routing.ts` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `lib/financial-stewardship/access-model.ts` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/api/financial-stewardship/access/route.ts` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `components/financial-stewardship/live-read-only-portal.tsx` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `package.json` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `package-lock.json` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `supabase/migrations/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/admin/renewal-reviews/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/verify/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/calendar/**` | protected_no_initial_edit | G1+separate_review |
| `current main / active PRs` | `app/admin/calendar/**` | protected_no_initial_edit | G1+separate_review |
| `dist/**` | `tools/financial-review/ or docs/financial-stewardship/v2/ (review evidence only)` | do_not_replace_repository_root | G1 |
| `SHA256SUMS` | `tools/financial-review/ or docs/financial-stewardship/v2/ (review evidence only)` | do_not_replace_repository_root | G1 |
| `package.json` | `tools/financial-review/ or docs/financial-stewardship/v2/ (review evidence only)` | do_not_replace_repository_root | G1 |
| `tsconfig.json` | `tools/financial-review/ or docs/financial-stewardship/v2/ (review evidence only)` | do_not_replace_repository_root | G1 |
| `docs/**` | `tools/financial-review/ or docs/financial-stewardship/v2/ (review evidence only)` | do_not_replace_repository_root | G1 |

## Exclusion and sequencing rules

1. Preserve all baseline GitHub files and historical PR58/84 work. No direct merge of either old draft; do not replace root package/lockfile or copy compiled dist into app.
2. Review portable domain source and test harness separately. Pin isolated Node22/TS5.8.3 test toolchain; prove domain compiles under main TS5.2.2 before integration. No `node:sqlite` or `node:v8` in production bundle; PostgreSQL adapter must be newly reviewed.
3. Initial branch additive domain/docs/tests only, after approval. No protected path edits. Subsequent discrete integration reviews: canonical directories + scoped grants, PG disposable schema, UI read-only, guarded commands, acceptance.
4. P0/P1 changes to shared auth/sidebar/scripts and directory schema require agreed ownership; union scripts, retain every existing security regression. No change to active candidate PR103 or its parents.
5. No application secrets, actual IDs, bank information, evidence bytes, SQLite fixture databases, backup files, encryption keys or generated temporary data committed. No production flags, migrations or deployment until explicit gate.

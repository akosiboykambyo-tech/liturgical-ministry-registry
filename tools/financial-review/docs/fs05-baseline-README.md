# LMR Financial Stewardship — FS-05 local review, v0.6.0

**Synthetic pre-branch review only. No real financial operations, GitHub writes, Supabase changes, deployment, or production authorization.**

This cumulative package preserves the FS-01 audited domain, FS-02 receipt workflows, FS-03 SQLite transactional ledger and FS-04 documentary remittance extension. FS-05 adds budget proposals, documentary approvals, commitments, requisitions, actual received-release attestations, direct supplier payments, expenditure, returns, item-level liquidation and exact commitment closure. Official Curia balance remains unavailable. Existing compiled domain modules are not modified.

## Run locally

Requires Node.js >=22.13 (tested 22.16.0; `node:sqlite` is experimental) and TypeScript 5.8.3, available as `tsc` on PATH or installed as the pinned devDependency. No runtime package downloads are required. Do not point at any existing LMR database. Tests and demos create disposable fresh SQLite fixtures in OS temporary directories and remove them. The local adapter accepts a fixture path only; old FS-04 fixture formats are intentionally incompatible, not migrated.

```sh
npm run build
npm test
npm run test:fs05
npm run demo:fs05
```

Without TypeScript installed, the precompiled `dist/` is included for `node --test tests/*.test.cjs` and `node demo/fs05-run.cjs`. Build must be rerun for any source changes. This package has no real environment variables, passwords, live Auth or API endpoints. On Windows, use PowerShell and a current compatible Node runtime. `sha256sum -c SHA256SUMS` on Linux verifies packaged files (on Windows, use `Get-FileHash` against the listed SHA-256 values). `SHA256SUMS` excludes itself.

## Review map

- `docs/fs05-review-report.md`: governance, accounting, commands, role boundaries, acceptance and unresolved policy/integration decisions.
- `adapter/expenditure.cjs`, `adapter/expenditure-schema.sql`: executable local transaction extension and schema.
- `tests/fs05.test.cjs`, `tests/fs05-fixtures.cjs`: new scenario and adversarial suite, including actual independent-process races.
- `docs/fs05-test-output.txt`: cumulative 331-test output. `docs/fs05-first-test-output.txt`: initial 3 failed assertions preserved.
- `demo/fs05-run.cjs`, `docs/fs05-demo-output.json`: executed synthetic lifecycle, independent SQL and reopen verification.
- `docs/fs05-baseline-preservation.txt`, `docs/fs05-adapter-changes.diff`: inherited file comparison and adapter changes. Original FS-04 README, schema, adapter and manifest are archived in `docs/fs04-baseline-*`.
- `docs/architecture-baseline.md`: original financial architecture. Prior phase reports and evidence are preserved.

FS-02's HTML demo is inherited and unchanged; no new browser acceptance is claimed. There is no authenticated FS-05 UI. Do not use these local command adapters directly as public endpoints. Actual independent institutional review, accountant approval, PostgreSQL concurrency, RLS, document provenance, approved financial policy, signed-session acceptance and recovery remain release gates.

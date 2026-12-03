# LMR Financial Stewardship — FS-07 pre-branch audit v0.8.0

**SYNTHETIC LOCAL REVIEW ONLY. No real financial records, identities, credentials, operational SQL, GitHub writes or deployment.** Conditional GO for owner-approved additive branch preparation only; NO-GO for operational integration or release.

Cumulative FS-01–06 package preserved; FS-07 adds explicit remittance documentary appointments, cross-module finalized reference collision guards, stricter evidence/claim/collection and custody reconciliation. Seven reproduced defects corrected; initial six adversarial failures and follow-up failure preserved. Local fixture format `fs07-local-v1` rejects older fixtures rather than silently migrating. No prior domain module or existing test case removed. Shared FS04 fixture now explicitly appoints known synthetic external issuer. Original FS06 archive is unchanged. No actual PostgreSQL adapter, migrations, authenticated Next.js application or independent human approval included.

## Reproduce

Node.js >=22.13 (tested v22.16.0, experimental `node:sqlite`); TypeScript 5.8.3 installed on PATH in review environment. No runtime dependencies, network or live services required. From an extracted directory:

```sh
sha256sum -c SHA256SUMS
npm run build
npm test
npm run test:fs07
npm run demo:fs07
```

Windows: compare `Get-FileHash -Algorithm SHA256` results with manifest. Compiled domain code is included, so `node --test tests/*.test.cjs` works without TypeScript. The pinned dev dependency is listed, but no clean dependency installation or root LMR build was performed. Keep this separate from LMR's TS5.2.2/Node typings 20 toolchain; do not replace LMR's package or import local adapters in app. Demo creates private synthetic DBs and ephemeral AES key, deletes them; never run backup helpers on uncontrolled paths or production data. New format is incompatible with old fixtures; use their archived harness. Earlier docs are historical evidence, not instructions to run old migration SQL.

## Integration dossier

- `docs/fs07-technical-acceptance.md`: findings, remaining gates and limitations.
- `docs/fs07-github-baseline.md`: exact main, current PRs, protected changes, source evidence.
- `docs/fs07-postgresql-architecture.md`: non-executable migration architecture, entity and lock design, authorization and recovery gates.
- `docs/fs07-integration-manifest.md` and `.json`: proposed file placement, exclusions and protected paths.
- `docs/fs07-ui-implementation-plan.md`: branded authenticated UI proposal, route and access plan, accessibility and operational tests.
- `docs/fs07-institutional-acceptance.md`: accountable approvers, permission matrix, checklist and release gates.
- `docs/fs07-test-output.txt`, `docs/fs07-initial-adversarial-output.txt`, `docs/fs07-followup-adversarial-output.txt`: verification evidence.
- `docs/fs07-recovery-demo.json`: executed combined lifecycle and recovery rehearsal in v0.8.0.
- `docs/fs07-baseline-preservation.txt`, `docs/fs07-source-changes.diff`: preservation and local modifications.

No branch was created; proposed `feature/p2-financial-stewardship-v2` requires separate approval. No Supabase query/write, staff grants, Trello changes or deployment. Existing active P0/P1 candidates remain protected. Browser/physical receipt acceptance, actual PG concurrency/RLS, document authentication, institutional accounting review and production recovery are outstanding. This is not independent human certification.

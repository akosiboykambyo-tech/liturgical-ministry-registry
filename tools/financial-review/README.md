# Financial Stewardship v2 — isolated source import

**OWNER APPROVED v0.8.0 / REVIEW ONLY / DO NOT MERGE OR DEPLOY.**

This directory preserves the approved FS-07 source, tests, adapter and documentation. No production app route imports this material. The `src/*.ts.txt` files are exact original TypeScript source, deliberately staged as text because LMR main targets ES5 and includes `**/*.ts`. The domain relies on BigInt literals, Unicode regular expressions and modern iterators. The local adapter relies on Node 22 SQLite, not PostgreSQL or Supabase. Do not add these source files to the main compilation or change the root TS configuration without an explicit compatibility review.

Run from repository root using an isolated Node >=22.13 and TypeScript 5.8.3 on PATH:

```sh
node tools/financial-review/run-review.cjs
```

The runner restores the exact `.ts` filenames in an OS temporary directory, checks the approved non-dist manifest, rebuilds, runs the synthetic suite, then removes the temp directory. It does not need network, secrets or a Supabase connection. Do not run `adapter` or `demo` against production. Generated `dist` is deliberately not committed.

`APPROVED-BASELINE.md` is the original package README; `docs/` contains the complete historical acceptance dossier. `SHA256SUMS` is the original archive manifest, not a manifest of the renamed staging paths. The owner-approved archive SHA-256 is `ffdbb2a9ed6cd3d309437de54dc18d3713245976497cd79cc4e535529310ed30`.

Integration boundary: baseline main `08dd73dc34f6be04a7ddda583d0130205b915409`; no existing application, root package, workflows, migrations, auth or directory files modified. The new root `vercel.json` disables automatic deployments for this exact proposed branch only. Do not merge it or open a PR as part of initial source import.

Next gates: actual TypeScript 5.2.2 compatibility, main regression/build in isolated environment, disposable PostgreSQL port and RLS, canonical directory coordination with #97, staff contracts and institutional authorization. No operational approval.

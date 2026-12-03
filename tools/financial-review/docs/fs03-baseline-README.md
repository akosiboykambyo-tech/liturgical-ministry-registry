# LMR Financial Stewardship v2 — FS-03 Collections and Transactional Ledger

**Revision 0.4.0 | 3 December 2026 | Local pre-branch review only**

## What to review

- `adapter/ledger.cjs` is a local, durable transaction harness around the audited FS-01 and FS-02 domain models. It opens one isolated SQLite file per synthetic institution. It does not expose HTTP, Supabase, Auth, network, printer or production functionality.
- `adapter/schema.sql` is **SQLite review DDL only, not a production/PostgreSQL migration**. Includes normalized obligations, claims, collections, allocations, journal entries/lines, evidence, command replay, audit and relational guard triggers. Receipt state is persisted as a single trusted serialized snapshot, not a production receipt schema.
- `tests/fs03.test.cjs`: 50 new scenarios, including subprocess contention, rollback and persisted receipt lifecycle. `tests/fs03-fixtures.cjs`: fictional data only. `tests/fs03-worker.cjs`: subprocess synchronization harness.
- `docs/fs03-review-report.md`: decision record, API contract, limitations and PostgreSQL handoff; `docs/fs03-test-output.txt` and `docs/fs03-demo-output.txt`: actual run output.
- All FS-02 source and test files are unchanged. Prior audit, tests, and offline receipt interface remain available as **historical FS-02 evidence**, not a new FS-03 browser interface. The prior browser limitation remains open.

## Run locally

Requires Node.js **22.13+** with the built-in `node:sqlite` module (experimental in the tested Node release). Tested with Node 22.16.0 and TypeScript 5.8.3. No runtime npm dependency is required. Included compiled domain code allows tests and demo without installing TypeScript:

```sh
node --test tests/*.test.cjs
node demo/fs03-run.cjs
```

To rebuild with an installed TypeScript 5.8.3 compiler, run `npm run build` then the commands above. To install the pinned development dependency use `npm install` in an approved development environment; a reviewed lockfile/clean CI installation remains outstanding. No network installation was performed during this review. Fixture files are generated in the OS temporary directory and removed. Do not point the adapter at an existing operational database. `create()` uses exclusive file creation; the package ships no database.

`node --check adapter/ledger.cjs` checks the CommonJS adapter syntax; strict TypeScript applies to the inherited domain modules, not the JavaScript SQLite adapter. Verify extracted package using `sha256sum -c SHA256SUMS` (Windows: compare `Get-FileHash -Algorithm SHA256`). The manifest checks byte integrity, not author identity.

## Safety boundary

No production or TEST Supabase access, no new GitHub branch or merge, no Trello mutation, no role grant changes and no deployment. Identity selection, role data, clock and evidence screening in this adapter are trusted synthetic fixtures, not actual authentication, RLS or independently authenticated documents. Local process/file owners can modify SQLite, including removing triggers; no claim of tamper-proof or production-grade isolation. The command entry point is NOT a public API. The same role or clock arguments must never be exposed to untrusted callers in a future service.

Policy restrictions: exact full OTC payment only; single original parish/ministry/year obligation; one collection and one allocation per obligation; no bank/check/QR/direct-Curia collection; no adjustments/reversal/refund, supplements, multi-obligation or partial payments in this durable adapter. Receipt issuance does not post money again. COWL collection custody is not Curia-held funds, not free cash, and not income recognized under an approved accounting policy. Curia remittance and expenditure persistence are not implemented in FS-03. Phase FS-04 should implement documentary-first remittance accounting; the actual PostgreSQL integration must be separately built, reviewed and tested.

**Disposition:** local transaction review only. No authorization for financial writes to LMR or for branch creation, migration, or deployment.

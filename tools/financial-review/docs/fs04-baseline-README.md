# LMR Financial Stewardship v2 — FS-04 Remittances and Curia Reconciliation

**Revision 0.5.0 | 3 December 2026 | Local pre-branch review only**

FS-04 extends the FS-03 SQLite transaction harness with durable, documentary-first remittances. It does not initiate money transfers, provide actual Auth, validate real documents, operate a printer, or connect to LMR, Supabase or Vercel.

## Review the package
- `adapter/remittance.cjs`: new transactional commands, packet fingerprint, evidence review, independent portal decisions, discrepancy responses, receipt inspections and scoped projection.
- `adapter/remittance-schema.sql`: ten append-only SQLite tables, indexes, unique constraints, foreign keys and scope/amount guard triggers. **Not a PostgreSQL migration.**
- `adapter/ledger.cjs` / `adapter/schema.sql`: additive integration changes; fixture format changed to `fs04-local-v1` to reject prior DB files rather than silently migrate them. All prior TypeScript domain files and test files unchanged. Original FS-03 adapter/schema and README retained in `docs/fs03-baseline-*`; original FS-03 ZIP is unmodified.
- `tests/fs04.test.cjs`, `tests/fs04-fixtures.cjs`: 59 new tests using only synthetic fixtures. Four actual independent-process races. All 196 inherited tests run against the extended package.
- `demo/fs04-run.cjs`: complete documentary workflow, including itemized packet, ₱4,800 acknowledgment, ₱200 discrepancy and response, further settlement, independent receipt-level validation, reopen check.
- `docs/fs04-review-report.md`, `docs/fs04-test-output.txt`, `docs/fs04-demo-output.txt`, `docs/fs04-synthetic-packet.json`, `docs/fs04-synthetic-packet.md`, `docs/fs04-baseline-preservation.txt`, `docs/fs04-adapter-changes.diff`.

## Local execution
Node.js 22.13+ with built-in `node:sqlite`; tested with Node 22.16.0, SQLite 3.49.1 and TypeScript 5.8.3. No runtime dependencies. Included compiled TypeScript supports running without installing packages:

```sh
node --test tests/*.test.cjs
node demo/fs04-run.cjs
```

Optional: generate a separate synthetic JSON packet via `node demo/fs04-run.cjs ./synthetic-packet.json` (exclusive creation; no overwrite). With a pinned TypeScript compiler installed, `npm test` rebuilds and runs all suites. `node --check adapter/remittance.cjs` and `node --check adapter/ledger.cjs` check adapter syntax. Verify byte integrity using `sha256sum -c SHA256SUMS`. No reviewed npm lockfile or clean CI install yet. SQLite's experimental warning is expected on the tested Node release.

## Restrictions
Only exclusive-created fictional databases in temporary directories; never point at existing operational DBs. A prepared batch exclusively reserves whole, fully receipted OTC collections (one parish per batch, max 100). Full batch handover only; partial acknowledgments and receipt-level validation permitted. No split-collection handovers, cancellation/reallocation, reversal/write-off, refund, bank/QR/check, or cross-parish remittances. Nonzero discrepancy closure requires full batch acknowledgment and a documented COWL response, then independent resolution. Rejected external references remain reserved; a corrected decision needs a new authorized reference. These are conservative provisional policy choices.

Curia can use its current processes without an LMR account; an independent local reviewer verifies documentary decisions under synthetic trusted evidence contracts. Optional portal route is a command model, **not a new UI or authenticated portal**. COWL cannot self-validate. Receipt copies remain in COWL custody. Acknowledgment and validation are separate; never infer Curia-held spendable balance, income or official GL from these control accounts. A pending external document prevents a final fully-validated projection. No actual financial evidence has been authenticated.

Local SQLite uses serialized writes and file-owner trust, not production PostgreSQL locks/RLS/permissions. V8 serialized snapshots and Node SQLite are not production storage choices. Production integration needs normalized schema, role and evidence verification, real SQL transaction concurrency and fault tests, recovery rehearsal, independent accounting/institutional approval. Prior FS-02 browser/physical print limitation remains open. No branch, merge, remote database mutation, staff grants, Trello mutation or deployment performed.

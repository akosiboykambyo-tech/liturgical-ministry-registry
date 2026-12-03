# FS-09 · Isolated authentication and documentary assurance candidate

**Disposition: local review-only vertical slice, not an integrated or published LMR milestone.**

Owner-approved predecessor: `4f461fe5b3b1a5e44b499e24d22437d7a1bd2b4a` on `feature/p2-financial-stewardship-v2`. This commit is the requested baseline, not a fresh GitHub read. GitHub is disconnected in this conversation. The available local FS-08 transfer is an earlier rehearsal; its hashes do not establish equivalence to the corrected FS-08 commit. Do not substitute it or reconstruct the approved source from memory. No remote repository mutation has been attempted. The FS-09 package intentionally has no dependency on an unverified FS-08 copy and cannot perform a monetary posting.

## Run the exact tested candidate

Use an unprivileged user on a throwaway Linux machine with PostgreSQL 18.6 server and client binaries, `pgcrypto`, Bash, Python 3 and sha256sum. Review the script and schema first. `sha256sum -c SHA256SUMS` verifies the bundle, then `bash run-disposable.sh` executes the suite. The runner creates a unique private Unix-socket-only cluster and database `lmr_fs09_disposable` (port 55439, no TCP listener); it refuses root, overrides libpq routing variables and removes its temporary database cluster on exit. Fixture assertions are signed with a random key created for the test run. Trust authentication applies only to the local sandbox socket. Never run this SQL against an existing database, production or a Supabase project. Do not copy fixture credentials or fixture signing implementation into an application.

The tested source is byte-identical to the sandbox source; `postgresql-test-output.txt` is the exact transferred sandbox execution log. `inherited-domain-tests.txt` is a fresh 415-case execution from a separate extraction of the approved FS-07 v0.8.0 ZIP; `inherited-manifest-verification.txt` verifies its 136 manifest entries before execution. Those two suites are separate. The corrected FS-08's 97 SQL cases (88 inherited + 9 audit checks) and two restore checks have NOT been rerun in this FS-09 cycle. The previous published evidence remains historical, not fresh combined acceptance.

## Files

- `schema.REVIEW-ONLY.sql`: private synthetic security/documentary tables, constraints, forced RLS, signed-assertion checks, scoped command/report API, append-only document dispositions, correction review dockets, revision/replay control and review-only period markers.
- `test.py`: 82 named checks including five actual competing-session scenarios observed via `pg_stat_activity` lock waits, followed by state/revision checks.
- `run-disposable.sh`: creates and cleans a fresh cluster; no external database.
- `ARCHITECTURE.md`: design contract, scope matrix, integration requirements and known residual risks.
- `ACCEPTANCE.md`: seven specialist dispositions, explicit owner gate and test evidence.
- Test logs, inherited archive manifest verification, and integrity manifest.

## Reproduction and review boundaries

The intended future destination is an additive `tools/financial-review/fs09/` directory on the already authorized finance branch. All files are review-only, outside application runtime and `supabase/migrations/`. Before publication, reconnect GitHub, verify the exact current branch, main and protected PR heads, verify the existing branch-specific Vercel guard, recover the exact approved FS-08 sources and checksums, run all inherited suites and integrate FS-09 through the same transaction and journal boundary. Do not create a branch, merge, change deployment settings, provision production accounts or apply migrations. Do not represent a local test pass as the integrated release gate.

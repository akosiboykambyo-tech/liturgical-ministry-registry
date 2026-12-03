# Consolidated Gate 5 operational release package — 2026-12-01

## Disposition and authority

Institutional direction is owner-confirmed. Automated acceptance: all 8 jobs successful on bc096c51897b0822c21c716223bf6d8680839485, run 46611437164, final job 142520666724, review-input bundle SHA-256 b610f1d62b20e6c0c56c3dd845c6859134b17ad0a34b018e372c03194abb4faf. No extra synthetic test suite or unrelated feature added here. Gate 5 **HOLD**, Gate 6 **not authorized by this package**.

## Exact source inventory and preflight

The catalog fingerprint SQL was executed read-only against authorized Production on December 1, PG17.6. Baseline contains only aggregate SHA-256/counts, never actual user UUIDs, email addresses, records, private document paths, raw policy predicates or routine bodies. Covers columns, constraints, indexes, policies, routines, default privileges, relation ownership/RLS, custom triggers and effective API role privileges. Includes public/private application relations plus storage.objects/buckets. Scope does not include all platform objects, role membership graph, Storage bytes, row counts or underlying data. Hashes are conservative: formatting/ACL order/patch changes can cause drift and must be reviewed, not silently overwritten. Re-run the exact metadata-only SQL in verified target and compare every section with the retained baseline. A catalog match is a precondition, not permission to migrate.

Offline generator scripts/release/rc1-build-operational-review.py packages the exact ordered review SQL sources with SHA-256, catalog query/baseline, private-evidence requirements and candidate Git commit; it accepts a fresh JSON result for drift comparison. Run only on a clean checkout and keep ZIP outside Git. No service secrets, network, SQL execution or mutation. The existing source guards stay intact. The package is not executable production migration.

## One coordinated cutover contract (no intermediate live state)

| Workstream | Candidate and mandatory completion evidence |
|---|---|
| Migration | Reviewed source inputs in operational contract, full current catalog fingerprint. Remaining executable DDL requires a fully populated production-equivalent isolated schema, all dependencies and operational schema-specific guard. Keep a single transaction for atomic schema/grant changes where compatible; never concatenate the review-only files and bypass their guards. Preserve UID, member/assignment dates, documents, flags, audit and history. Distinguish pre-existing review cases from new inputs. No fixture-only issuer or staff helper in production. Explicitly restrict remaining legacy RPCs, defaults and storage paths; independently verify actual renewal batch and other dependent HTTP endpoints. |
| Activation | Existing client/server disposable-only fences remain unchanged until integrated migration and application are tested together. Operational application must bind server-side to exact approved Supabase project URL, exact schema contract/version and active launch readiness; require trusted verified actor and live database grant, reject mismatch before any mutation. Browser feature flag is not a security boundary. No legacy fallback when target is in migration/maintenance. No service-role key in browser or migration artifacts. |
| Staff binding | Exact approved 3 accounts and previous grant identifiers privately verified. Atomically revoke old grants, insert approved new grants and immutable authorization history; retain former users and history. No additional grants or identity reviewer/custodian/supervisor appointments. Never record personal IDs in source. |
| Recovery | Owner/operator must establish independent encrypted backup checkpoint and approved isolated destination; include all database application/Auth rows, roles/ACLs/schema, private Storage bytes with object manifest and configuration. Record source checkpoint UTC, restore completion UTC, actual RPO/RTO, hashes, custody and authorized operator, verified UID/assignment history and fresh signed login/private-object access. Previous local synthetic tests are evidence of method only, not actual source backup. Connector supports SQL and project administration but no independent backup-export/import of full managed DB/Auth/Storage with byte verification. Do not use project unpause/restore as a recovery proof. |
| Final acceptance | Independent qualified reviewer not responsible for implementation checks exact commit and migration hash, source and restored target, complete signed acceptance and unresolved findings. Record signed GO/NO-GO and approved exact change window separately. No reviewer identity assumed or self-approval. |

## Consolidated execution decision

Owner/operator independently confirms target identity, exact private grant binding, recovery checkpoint, verified restore and reviewed migration. Freeze intake and writes including background jobs and direct API paths before migration. Recheck catalog and grants under appropriate locks; abort if drift. Execute only approved operational migration; verify data/history and API rights; deploy compatible application with release activation tied to migrated schema and target. Perform signed smoke checks before reopening intake. If validation fails, remain frozen, preserve all records and invoke recovery/fix-forward decision. Never restore old name uniqueness indexes after new valid same-name identities admitted. No automated destructive rollback, deletion or external deployment from review package.

## Private evidence record (retain outside source control)

Candidate commit: ______; operational migration SHA-256: ______; catalog preflight match UTC: ______; approved target binding reference: ______; exact staff transfer reference: ______; independent encrypted recovery reference: ______; actual RPO/RTO and verification: ______; independent reviewer and dated disposition: ______; exact change-window approval: ______.

All remain unsigned/unverified unless independently documented. The current package does not close Gate 5 or authorize live mutation.

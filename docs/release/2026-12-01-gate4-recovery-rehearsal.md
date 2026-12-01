# Gate 4 — recovery rehearsal and production cutover requirements

Start recovery preparation concurrently with Gate 3; neither gate is closed. Source: consolidated draft #96. No production credentials, backup, migration, grants or deployment authorized.

## Disposable rehearsals
- Reuse the previously successful pinned local GoTrue/Storage recovery suite from QA #95, not the whole PR. Restores synthetic Auth identity and proves fresh login, then restores a synthetic private object and checks SHA-256 and anonymous denial. This is a same-local-stack destructive rehearsal only, not a production backup or a full service recovery.
- At the end of the consolidated signed workflow, take a PG17 logical custom-format dump of the populated synthetic database. Restore into a separate empty database in the same local cluster; compare exact deterministic row digests/counts across members, assignments, audit/import/duplicate records, staff grants, review cases/events, immutable appointments, transfer events, Auth users/identities. Compare RLS policies and table ACLs; verify source unchanged. Report dump/restore elapsed time, not an institutional RTO. Delete the temporary archive and target database. CI failure blocks acceptance.
- These tests are complementary, not yet a combined independent-cluster recovery of all application data, Auth and Storage. No real data or backup artifacts uploaded.

## Required production-ready evidence
Before the approved write freeze, verify backup entitlement and retention, encrypted independent database/Auth archive, full private Storage object byte export and manifest, reviewed role/ACL/schema configuration, application commit/env configuration without secrets in Git. Record checkpoint timestamp and reconcile object/DB consistency. Restore to an isolated access-restricted destination, never existing Production or TEST. Verify UID/UUID, all 19 application tables and dependencies, full certificate/history and documentary linkage, exact roles, new login and revocation, no unexpected access. Establish actual RPO/RTO and recovery owner; exercise stop/fix-forward and rollback with compatible app and schema. Final approval must reference exact migration, backup/recovery evidence and change window. No legacy uniqueness index recreation after valid same-name records are admitted. No disposal or destructive production probes.

Gate 1 legacy/dependent ACL and storage parity, Gate 2 operational transfer and Gate 3 remaining workflows must still pass before production release. Gate 4 is preparatory only until verified.

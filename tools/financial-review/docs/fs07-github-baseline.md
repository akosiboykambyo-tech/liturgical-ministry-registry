# FS-07 — read-only GitHub baseline and conflict register

Snapshot date: 3 December 2026. Repository `akosiboykambyo-tech/liturgical-ministry-registry`. `compare main...main` returned identical at `08dd73dc34f6be04a7ddda583d0130205b915409` (PR101 merge). [Commit](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/commit/08dd73dc34f6be04a7ddda583d0130205b915409). Open PR search returned 17 and open issue search returned issue 98. This snapshot does not certify deployment or current production catalog. No writes.

## Active work (pinned high-overlap candidates)

| PR | Exact head | Changed paths returned | Boundary |
|---|---|---:|---|
| 103 | `5eb6f262d03c4a39d229e37fb7af0cf269e52983` | 134 | Review-only integration of 96+102, on main 08dd73d; protects admin layout, staff/access, renewal, QA scripts and package scripts. |
| 102 | `03f18fbc979064de4863a4238539cdb10f3aac51` | 26 | Annual date/renewal guards, production correction review-only; do not rely on old financial intake/renewal commands. |
| 96 | `e83fb41ec985431b3f6442b15acc06b781c70971` | 102 | Restricted launch, private arbitration, staff/access, migration gates. No finance writes to Registry. |
| 97 | `e0a20c3b8642e8e6dc2b9cd00475cdb6e667a215` | 21 | Calendar, canonical directories, admin sidebar and package scripts. Coordinate shared directories; no calendar dependency on finance. |
| 91 | `189bfac15d0381afa0e117255a8c003b7e9d80cd` | 8 | Staff onboarding/provisioning draft; preserve feature-off behavior and existing grant contracts. |
| 84 | `1f99a8f9435691579111ef579881b67fcc8643b7` | 6 | Receipt design, route, portal navigation and tests. Stale integration base `e2a04e3`; extract only reviewed design/content/tests, never merge wholesale. |
| 58 | `2c8b79b400447e0b0343c0962f7020fe23c85853` | 58 | Old staging auth/role/finance proposal. Preserve; do not merge entire branch or rerun old SQL. |
| 57 | `9dab80933b3b58f4c61ace3590117b17edf7286d` | 59 | Season grid/verification, admin layout, renewal review. Keep payment status independent from approval. |

Other open PRs: 95 (QA), 93 (security integration), 86 (security hardening), 85 (Ordo), 83 (access denied UI), 78 (auth regression), 75 (auth layouts), 62 (OTP/registration prototype), 55 (legacy authorization). All remain outside FS-07 writes; changed-path inspection was performed for the eight named above, not an exhaustive code review of all 17. Issue [98](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/issues/98) remains open; independent reviewer, recovery, exact migration, staff binding and target activation still required.

PR103 exact-head workflows queried: consolidated Gate 5 `47044727937`, annual signed acceptance `47044728012`, bulk certificate `47044727947`, public motion `47044728061`; all completed success. [Integration checkpoint](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/5eb6f262d03c4a39d229e37fb7af0cf269e52983/docs/release/2026-12-03-rc1-annual-integration-checkpoint.md) explicitly states that separately tested annual SQL is not combined operational parity. No approval to merge or deploy. Do not piggyback a finance release on this candidate. Exact-head statuses are metadata, not independently replayed workflows.

## Verified main file contracts

All following paths read at 08dd73d; append path to `https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/08dd73dc34f6be04a7ddda583d0130205b915409/` for source.

| Path | Blob SHA | Observed contract |
|---|---|---|
| `package.json` | f751b0e6051f107e37a8c08d58a14340b1fdabe9 | Next ^15.5.28, React ^19.3.1, TS 5.2.2, node types 20.6.2; existing prebuild tests must be retained. Do not overwrite with local package. |
| `lib/financial-stewardship/access-model.ts` | bd996b4da95c4dcce7d8adb5058a3cb13f4c8d92 | Nine existing role codes, three finance sections; viewers non-transactional; role lifecycle checked. No parish/tenant-scoped permissions. |
| `app/api/financial-stewardship/access/route.ts` | da3ed916af5f5a3e7265f284219c7f0d0080c132 | GET, bearer token verified via getUser, JWT-scoped own grants, no service key, private/no-store, deny on failure; registry admin only affects link. Preserve contract. |
| `lib/staff-entry-routing.ts` | 6251f4eb040840bfa0742c74115bd0f6816062c6 | Explicit finance home allowlist, routing only; registry allowed stays dashboard. New routes not automatic homes. |
| `app/admin/layout.tsx` | 17f274f7fe2d609a490206b2f00d5a3b6580963d | Finance discovery optional; failure hides link, must not block registry. Shared path changed by 103/96/97/91/58/57. |
| `supabase/migrations/20261110010332_finance_role_grants_readonly_foundation.sql` | 106c0c2ea02f76d0df1192c9c8e593ba0b15d333 | Role grant lifecycle/provenance, self-read column ACL, no client writes. No parish scope. Source says applied Nov10; do not infer current DB parity. |
| `supabase/migrations/20261110031102_finance_readonly_workspace_roles_production.sql` | cc1de781f5d74c013c4f0a31ac29320f4a05ea30 | Adds two viewer codes; no write rights. Preserve existing rows and constraints. |
| `components/financial-stewardship/live-read-only-portal.tsx` | c9e875c0f1b76fad431f456a2bbd7677ff80226a | Read-only placeholders, no ledger writes. Text still incorrectly implies handover of physical receipt duplicates. Future authorized UI patch should state retained for inspection. |

## Directory ownership

[PR97 standalone SQL](https://github.com/akosiboykambyo-tech/liturgical-ministry-registry/blob/e0a20c3b8642e8e6dc2b9cd00475cdb6e667a215/docs/sql/annual-calendar-production-standalone.REVIEW-ONLY.sql), blob `518a9c98ef0d4c6e77ceca2fbf7feab771a7a37e`, creates `public.registry_parishes` and `public.registry_ministries` with UUID IDs, names and active status; seeds 52/6, denies direct client access; preflight refuses pre-existing directories. Calendar links via FKs and internal projection. Avoid a second owner or duplicate directory migration: split canonical directory contract into jointly reviewed foundation if needed; verify exact UUIDs/name mapping and preserve existing rows, then adapt Calendar's preflight explicitly. Do NOT apply current standalone script after silently creating the same tables. Finance's old fs_parishes/fs_ministries are staging-history reference only, never source for Calendar. If directory is not approved yet, finance pilot stays disabled or uses disposable fixture IDs; no production backfill.

## Integration boundaries

1. Initial authorized branch (proposal only): `feature/p2-financial-stewardship-v2`, from freshly verified main, not from 58/84/103. Pin exact base; if main advances, repeat conflict and security review. Can prepare additive domain/docs/test-only changes while Registry acceptance remains pending, but no shared auth/sidebar/scripts edits without coordination.
2. Isolated future integration PR sequence: domain + local tests, disposable PG schema/contracts, read-only authenticated v2 UI, command activation candidate, institutional UAT. Never auto-merge stale candidates. Shared scripts must be unioned, not replaced; run exact P0/P1 suites. No automatic role provision or environment toggle.
3. Keep `app/admin/layout.tsx`, `app/admin/staff-access/**`, `app/api/admin/staff-access/**`, `lib/staff-entry-routing.ts`, existing Registry RPCs, auth context, certificate/verification and Calendar code untouched initially. Reuse current financial navigation only via separate reviewed additive change.
4. No migration/deployment or remote SQL in FS07. Current production/catalog and branch-head changes after snapshot must be checked before any future operational work.

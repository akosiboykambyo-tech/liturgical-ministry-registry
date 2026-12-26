#!/usr/bin/env bash
# Applies the complete release candidate to a NEW throwaway PostgreSQL 17.6
# cluster, activates it under real launch rules and runs the SQL contract given.
# No network, credentials or hosted project. The cluster is deleted on exit.
# Usage: PG_BIN=/path/to/postgresql-17.6/bin rc1-v2-investigation-local.sh <contract.sql>
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CONTRACT=${1:?contract SQL file required}
: "${PG_BIN:?Set PG_BIN to a PostgreSQL 17.6 bin directory}"
"$PG_BIN/postgres" --version | grep -q ' 17\.6' || { echo 'PostgreSQL 17.6 required' >&2; exit 1; }
WORK=$(mktemp -d /tmp/lmr-investigation-XXXXXX)
RUN=()
if [ "$(id -u)" = 0 ]; then chown postgres "$WORK"; RUN=(runuser -u postgres --); fi
cleanup() { "${RUN[@]}" "$PG_BIN/pg_ctl" -D "$WORK/data" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
"${RUN[@]}" "$PG_BIN/initdb" -D "$WORK/data" -U postgres -A trust -E UTF8 --locale=C >/dev/null
"${RUN[@]}" "$PG_BIN/pg_ctl" -D "$WORK/data" -w -l "$WORK/log" -o "-c listen_addresses='' -c unix_socket_directories=$WORK" start >/dev/null
sql() { PGHOST="$WORK" PGUSER=postgres PGDATABASE=postgres psql -X -q -v ON_ERROR_STOP=1 "$@"; }
cd "$ROOT"
sql -f tests/qa/rc1-v2-local-platform-stub.sql
sql -f tests/qa/rc1-live-prodshape-schema.sql
python3 scripts/qa/rc1-extract-production-rpc.py "$WORK/legacy.sql" >/dev/null
sql -f "$WORK/legacy.sql"
sql -c "CREATE TABLE registry_private.v2_disposable_fixture(marker text PRIMARY KEY); INSERT INTO registry_private.v2_disposable_fixture VALUES ('synthetic-rc1-v2');"
sql -f tests/qa/rc1-v2-module-fixture.sql
sql -f tests/qa/annual-validity-dependent-schema.fixture.sql
sql -f tests/qa/annual-validity-production-routines.fixture.sql
sql -c "REVOKE ALL ON FUNCTION registry_private.enforce_member_ministry_year_v1() FROM PUBLIC,anon,authenticated,service_role;"
sql -f supabase/migrations/202610150001_add_verification_rate_limiting.sql
sql -f supabase/migrations/20261110010332_finance_role_grants_readonly_foundation.sql
sql -f supabase/migrations/20261110031102_finance_readonly_workspace_roles_production.sql
WORK="$WORK" python3 - <<'PY'
from pathlib import Path
import os,re
work=Path(os.environ["WORK"])
for n in ("annual","public"):
    s=Path(f"tests/qa/rc1-v2-{n}-dependencies.fixture.sql").read_text()
    anchor="to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL"
    assert s.count(anchor)==1 and "synthetic-rc1-v2" in s
    (work/f"{n}.sql").write_text(s.replace(anchor,anchor.replace("IS NULL","IS NOT NULL"),1))
# Only the production source-catalog comparison is replaced; it can never match a
# synthetic database. Target, version, ACL and activation checks stay exact.
c=Path("docs/sql/rc1-consolidated-operational.CANDIDATE.sql").read_text()
g=re.compile(r"DO \$production_catalog\$.*?END \$production_catalog\$;",re.S)
assert len(g.findall(c))==1
local="""DO $production_catalog$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Disposable rehearsal required'; END IF;
END $production_catalog$;"""
(work/"candidate.sql").write_text(g.sub(lambda _:local,c))
PY
sql -f "$WORK/annual.sql"
sql -f "$WORK/public.sql"
sql -f tests/qa/rc1-v2-prod-policy-drift-fixture.sql
sql -c "GRANT ALL ON public.members,public.member_ministries,public.duplicate_flags,public.import_batches,public.audit_logs TO authenticated,service_role; GRANT ALL ON public.duplicate_flags,public.import_batches TO anon; GRANT UPDATE(notes) ON public.members TO authenticated;"
sql -f tests/qa/rc1-v2-investigation-seed.sql
TARGET=$(sql -At -c "SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') FROM pg_control_system()")
export PGOPTIONS="-c lmr.release_target_fingerprint=$TARGET -c lmr.release_review_reference=synthetic-local-review-only"
sql -f "$WORK/candidate.sql"
sql -At -c "SELECT registry_private.v2_bind_launch_staff('a0000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000002','a0000000-0000-0000-0000-000000000003','Synthetic approved accounts');" >/dev/null
sql -At -c "SELECT registry_private.v2_activate_release((SELECT catalog_fingerprint FROM registry_private.v2_release_state),repeat('a',64),repeat('b',40),'synthetic-local-review-only','synthetic-local-recovery','synthetic-local-change');"
sql -f "$CONTRACT"

#!/usr/bin/env bash
set -euo pipefail
# Run as a non-root user on a disposable machine. No TCP or remote database support.
cd "$(dirname "$0")"
[[ $(id -u) != 0 ]] || { echo 'Run unprivileged'; exit 1; }
PG_BIN=${PG_BIN:-$(pg_config --bindir)}
[[ -x "$PG_BIN/initdb" ]] || { echo 'PostgreSQL server binary missing'; exit 1; }
export PATH="$PG_BIN:$PATH"
ROOT=$(mktemp -d /tmp/lmr-fs08-disposable.XXXXXXXX)
chmod 700 "$ROOT"
export PGHOST="$ROOT" PGPORT=55438 PGDATABASE=lmr_fs08_disposable PGUSER="$(id -un)"
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGPASSWORD PGOPTIONS PGSSLMODE PGDATABASEURL || true
cleanup(){ "$PG_BIN/pg_ctl" -D "$ROOT/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$ROOT"; }
trap cleanup EXIT
"$PG_BIN/initdb" -D "$ROOT/db" -A trust --no-locale > "$ROOT/init.log"
"$PG_BIN/pg_ctl" -D "$ROOT/db" -l "$ROOT/server.log" -o "-k $ROOT -p 55438 -c listen_addresses='' -c unix_socket_permissions=0700" start
createdb -h "$ROOT" -p 55438 -U "$PGUSER" "$PGDATABASE"
psql -X -v ON_ERROR_STOP=1 -c 'select version(),current_database(),inet_server_addr() is null as unix_socket_only;'
for f in schema commands fixtures; do psql -X -q -v ON_ERROR_STOP=1 -f "$f.REVIEW-ONLY.sql"; done
python3 audit.py
# Verify that all objects and data can be restored into a separate database on this disposable cluster.
pg_dump -Fc -f "$ROOT/fixture.dump" "$PGDATABASE"
createdb -h "$ROOT" -p 55438 -U "$PGUSER" lmr_fs08_restore
pg_restore --exit-on-error -d lmr_fs08_restore "$ROOT/fixture.dump"
# Restore original fixture roles and grants in a separate database in the same disposable cluster.
for db in lmr_fs08_disposable lmr_fs08_restore; do psql -X -At -d "$db" -c "select count(*),sum(amount) from finance_v2_review.journal; select finance_v2_review.reconcile('fixture');"; done
A=$(psql -X -At -c "select finance_v2_review.seal('fixture','infinity'::date)")
B=$(psql -X -At -d lmr_fs08_restore -c "select finance_v2_review.seal('fixture','infinity'::date)")
[[ "$A" = "$B" ]] || exit 1
printf 'PASS dump/restore journal digest %s\n' "$A"
RA=$(psql -X -At -U observer -c "select finance_v2_review.report('fixture','parish')")
RB=$(psql -X -At -U observer -d lmr_fs08_restore -c "select finance_v2_review.report('fixture','parish')")
[[ "$RA" = "$RB" ]] || exit 1
if psql -X -v ON_ERROR_STOP=1 -U observer -d lmr_fs08_restore -c 'select * from finance_v2_review.journal' >/dev/null 2>&1; then echo 'FAIL restored raw privileges'; exit 1; fi
printf 'PASS restored report and raw-table denial\n'


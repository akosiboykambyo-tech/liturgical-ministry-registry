#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(id -u) != 0 ]] || { echo 'Run as unprivileged user in a disposable Linux environment'; exit 1; }
PG_BIN=${PG_BIN:-$(pg_config --bindir)}
[[ -x "$PG_BIN/initdb" && -x "$PG_BIN/postgres" ]] || { echo 'PostgreSQL server required'; exit 1; }
export PATH="$PG_BIN:$PATH"
ROOT=$(mktemp -d /tmp/lmr-fs09-disposable.XXXXXXXX)
chmod 700 "$ROOT"
# Inherit no database routing parameters or remote credentials.
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGPASSWORD PGPASSFILE PGOPTIONS PGSSLMODE PGDATABASEURL DATABASE_URL || true
export PGHOST="$ROOT" PGPORT=55439 PGDATABASE=lmr_fs09_disposable PGUSER="$(id -un)"
cleanup(){ "$PG_BIN/pg_ctl" -D "$ROOT/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$ROOT"; }
trap cleanup EXIT
"$PG_BIN/initdb" -D "$ROOT/db" -A trust --no-locale > "$ROOT/init.log"
"$PG_BIN/pg_ctl" -D "$ROOT/db" -l "$ROOT/server.log" -o "-k $ROOT -p 55439 -c listen_addresses='' -c unix_socket_permissions=0700 -c log_min_error_statement=panic" start
createdb -h "$ROOT" -p 55439 -U "$PGUSER" "$PGDATABASE"
psql -X -v ON_ERROR_STOP=1 -c 'select version(),current_database(),inet_server_addr() is null as unix_socket_only;'
psql -X -q -v ON_ERROR_STOP=1 -f schema.REVIEW-ONLY.sql
python3 test.py

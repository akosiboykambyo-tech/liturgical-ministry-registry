#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
[[ $(id -u) != 0 ]] || exit 1
# Required exact FS08 files must be supplied from pinned reviewed commit.
FS08=${1:?Pass directory containing exact approved FS08 review source}
(cd "$FS08" && sha256sum -c SHA256SUMS)
# Verify immutable FS09 input files against original package manifest.
sha256sum -c SHA256SUMS
PG_BIN=${PG_BIN:-$(pg_config --bindir)}
export PATH="$PG_BIN:$PATH"
ROOT=$(mktemp -d /tmp/lmr-fs09-bridge.XXXXXXXX)
chmod 700 "$ROOT"
unset PGSERVICE PGSERVICEFILE PGHOSTADDR PGPASSWORD PGPASSFILE PGOPTIONS PGSSLMODE PGDATABASEURL DATABASE_URL || true
export PGHOST="$ROOT" PGPORT=55438 PGDATABASE=lmr_fs08_disposable PGUSER="$(id -un)"
cleanup(){ "$PG_BIN/pg_ctl" -D "$ROOT/db" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$ROOT"; }
trap cleanup EXIT
"$PG_BIN/initdb" -D "$ROOT/db" -A trust --no-locale > "$ROOT/init.log"
"$PG_BIN/pg_ctl" -D "$ROOT/db" -l "$ROOT/server.log" -o "-k $ROOT -p 55438 -c listen_addresses='' -c unix_socket_permissions=0700 -c log_min_error_statement=panic" start
createdb -h "$ROOT" -p 55438 -U "$PGUSER" "$PGDATABASE"
psql -X -v ON_ERROR_STOP=1 -c 'select version(),current_database(),inet_server_addr() is null as unix_socket_only;'
for f in schema commands fixtures; do psql -X -q -v ON_ERROR_STOP=1 -f "$FS08/$f.REVIEW-ONLY.sql"; done
# Adapt only the disposable target guard; retain original FS09 schema bytes on disk.
sed "s/current_database()<>'lmr_fs09_disposable'/current_database()<>'lmr_fs08_disposable'/; s/current_setting('port')<>'55439'/current_setting('port')<>'55438'/" schema.REVIEW-ONLY.sql > "$ROOT/fs09-combined.sql"
psql -X -q -v ON_ERROR_STOP=1 -f "$ROOT/fs09-combined.sql"
python3 test-bridge.py

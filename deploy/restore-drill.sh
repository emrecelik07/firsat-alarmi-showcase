#!/usr/bin/env bash
# Restore drill: loads a backup into a throwaway LOCAL Postgres container, times it and verifies the result.
# It never touches the running stack.
#
#   ./deploy/restore-drill.sh <backup.sql.gz> [app-image]
#
# A real backup holds personal data, therefore:
#   - only table names, row counts and timings are printed, never row contents;
#   - the database lives in memory (tmpfs) and has no network, so nothing is written to disk or reachable;
#   - psql errors, which may quote data, go to a file next to the backup instead of the screen.
# With an app image, the API is started against the restored database in the same isolated network. The worker is
# never started and no external service is configured. The script deletes nothing; it prints the cleanup commands.
set -euo pipefail
export MSYS_NO_PATHCONV=1 # keeps Git Bash on Windows from rewriting container paths
cd "$(dirname "$0")/.."

backup="${1:-}"
app_image="${2:-}"
if [ -z "$backup" ] || [ ! -f "$backup" ]; then
  echo "Usage: ./deploy/restore-drill.sh <backup.sql.gz> [app-image]" >&2
  exit 2
fi
if ! gzip -t "$backup" 2>/dev/null; then
  echo "Not a valid gzip file. A file downloaded from the storage console is still encrypted; use the rclone crypt remote." >&2
  exit 2
fi

name="restore-drill-$(date +%Y%m%d-%H%M%S)"
password="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
errors="$backup.drill-errors.log"
pg_image="postgres:17-alpine" # same major version as docker-compose.yml; compared with the dump below
failed=0

now_ms() { echo $(($(date +%s%N) / 1000000)); }
secs() { awk -v ms="$1" 'BEGIN { printf "%.1f s", ms / 1000 }'; }
check() { # check <0|1> <description>
  if [ "$1" -eq 0 ]; then echo "  OK    $2"; else echo "  FAIL  $2"; failed=1; fi
}
query() { docker exec -i "$name" psql -U app -d app -qAtX -v ON_ERROR_STOP=1 -v VERBOSITY=terse -f - 2>>"$errors"; }
cleanup_hint() {
  echo
  echo "Cleanup (by hand):"
  [ -z "$app_image" ] || echo "  docker rm -f $name-api"
  echo "  docker rm -f -v $name"
  echo "  rm \"$backup\"   # and \"$errors\" if it exists"
}
code=0
trap 'code=$?; if [ "$code" -ne 0 ]; then echo "Drill failed (exit $code). psql errors: $errors" >&2; fi; cleanup_hint' EXIT

echo "==> Backup: $(basename "$backup") ($(wc -c <"$backup" | tr -d ' ') bytes)"
# gzip and rclone both preserve the time the dump finished.
taken="$(date -r "$backup" +%s)"
echo "    taken $(date -r "$backup" '+%Y-%m-%d %H:%M:%S %z'), $(awk -v s="$(($(date +%s) - taken))" 'BEGIN { printf "%.1f", s / 3600 }') hours old"
dump_version="$(gzip -dc "$backup" | awk '/^-- Dumped from database version / { print $6; exit } NR > 60 { exit }' || true)"
# Expected row counts come from the dump itself and are compared with the restored tables.
expected="$(gzip -dc "$backup" | awk '
  !copying && /^COPY [^ ]+ .*FROM stdin;$/ { table = $2; rows = 0; copying = 1; next }
  copying && /^\\\.$/ { print table "|" rows; copying = 0; next }
  copying { rows++ }' | LC_ALL=C sort)"

t0="$(now_ms)"
echo "==> Starting a throwaway Postgres: $name"
POSTGRES_PASSWORD="$password" docker run -d --name "$name" --network none \
  --tmpfs /var/lib/postgresql/data \
  -e POSTGRES_USER=app -e POSTGRES_DB=app -e POSTGRES_PASSWORD \
  "$pg_image" >/dev/null
# -h 127.0.0.1: the temporary server the image runs during init listens on the socket only; do not count it as ready.
for _ in $(seq 1 60); do
  if docker exec "$name" pg_isready -q -h 127.0.0.1 -U app -d app; then break; fi
  sleep 0.5
done
docker exec "$name" pg_isready -q -h 127.0.0.1 -U app -d app
t1="$(now_ms)"

echo "==> Restoring"
gzip -dc "$backup" | docker exec -i "$name" psql -U app -d app -qX -v ON_ERROR_STOP=1 -v VERBOSITY=terse \
  --single-transaction -f - >/dev/null 2>"$errors"
t2="$(now_ms)"

echo "==> Verifying"
actual="$(query <<'SQL' | LC_ALL=C sort
SELECT format('SELECT %L || ''|'' || count(*) FROM %I.%I;', schemaname || '.' || tablename, schemaname, tablename)
FROM pg_tables WHERE schemaname = 'public' \gexec
SQL
)"
echo "$actual" | awk -F'|' '{ printf "  %-34s %8d rows\n", $1, $2 }'

server_version="$(echo "SHOW server_version;" | query)"
[ -n "$dump_version" ] && [ "${dump_version%%.*}" = "${server_version%%.*}" ] && ok=0 || ok=1
check "$ok" "same Postgres major version (dump: ${dump_version:-unknown}, drill: $server_version)"

[ -n "$expected" ] && [ "$expected" = "$actual" ] && ok=0 || ok=1
check "$ok" "every table has as many rows as the dump ($(echo "$actual" | wc -l | tr -d ' ') tables)"

unvalidated="$(echo "SELECT count(*) FROM pg_constraint WHERE NOT convalidated;" | query)"
[ "$unvalidated" = "0" ] && ok=0 || ok=1
check "$ok" "no unvalidated constraints (foreign keys included)"

in_backup="$(echo "SELECT name FROM schema_migrations ORDER BY name;" | query | LC_ALL=C sort)"
in_repo="$(cd demo-app/migrations && printf '%s\n' [0-9]*.sql | LC_ALL=C sort)"
unknown="$(LC_ALL=C comm -23 <(echo "$in_backup") <(echo "$in_repo"))"
[ -n "$in_backup" ] && [ -z "$unknown" ] && ok=0 || ok=1
check "$ok" "every migration in the backup exists in this checkout"
t3="$(now_ms)"

t4="$t3"
if [ -n "$app_image" ]; then
  echo "==> Starting the API on the restored database: $app_image"
  # Sharing the database container's network gives access to 127.0.0.1 and nothing else.
  export DATABASE_URL="postgres://app:$password@127.0.0.1:5432/app"
  if docker run --rm --network "container:$name" -e DATABASE_URL "$app_image" node migrate.js >/dev/null 2>>"$errors"; then ok=0; else ok=1; fi
  check "$ok" "migrate succeeds"
  docker run -d --name "$name-api" --network "container:$name" -e DATABASE_URL "$app_image" node api.js >/dev/null
  ok=1
  for _ in $(seq 1 40); do
    if docker exec "$name-api" node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then ok=0; break; fi
    sleep 0.5
  done
  check "$ok" "/api/health returns 200"
  t4="$(now_ms)"
fi

echo "==> Timings"
echo "  Postgres ready    $(secs $((t1 - t0)))"
echo "  Restore           $(secs $((t2 - t1)))"
echo "  Verification      $(secs $((t3 - t2)))"
[ -z "$app_image" ] || echo "  App start         $(secs $((t4 - t3)))"
echo "  Total             $(secs $((t4 - t0)))   (download not included)"
[ -s "$errors" ] || rm -f "$errors" # an empty error file is this script's own
if [ "$failed" -ne 0 ]; then
  echo "==> Result: FAILED"
  exit 1
fi
echo "==> Result: PASSED"

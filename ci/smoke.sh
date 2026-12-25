#!/usr/bin/env bash
# End-to-end check of this repository with fake data. CI runs it on every push; it also runs locally.
# Needs Docker and free ports 80 and 443. Uses its own Compose project and removes only what it created.
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

export COMPOSE_PROJECT_NAME=showcase-smoke DOMAIN=localhost POSTGRES_PASSWORD=smoke-test-only
export SCAN_PING_URL="" BACKUP_PING_URL="" BACKUP_REMOTE=""
drill_log="$(mktemp)"
backup=""
cleanup() {
  code=$?
  if [ "$code" -ne 0 ]; then docker compose logs --tail 30 || true; cat "$drill_log"; fi
  docker compose down -v --remove-orphans >/dev/null 2>&1 || true
  drill="$(sed -n 's/^==> Starting a throwaway Postgres: //p' "$drill_log")"
  if [ -n "$drill" ]; then docker rm -f -v "$drill-api" "$drill" >/dev/null 2>&1 || true; fi
  rm -f "$drill_log"
  if [ -n "$backup" ]; then rm -f "$backup"; fi
  exit "$code"
}
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
psql_value() { docker compose exec -T db psql -U app -d app -qAtX -c "$1"; }

echo "==> The stack starts and answers through Caddy"
docker compose up -d --build --wait
health="$(curl -fsSk --retry 10 --retry-delay 1 --retry-all-errors -m 5 https://localhost/api/health)" || fail "health"
[ "$health" = '{"ok":true}' ] || fail "unexpected health response: $health"

echo "==> The worker takes the queued scan"
for _ in $(seq 1 30); do
  [ "$(psql_value "SELECT count(*) FROM scan_runs WHERE status = 'succeeded'")" = "1" ] && break
  sleep 1
done
[ "$(psql_value "SELECT count(*) FROM demo_items")" = "3" ] || fail "the scan did not write its rows"

echo "==> Only one scan can be active"
docker compose stop worker >/dev/null 2>&1
docker compose run --rm --no-deps -T worker node enqueue.js || fail "first enqueue"
if docker compose run --rm --no-deps -T worker node enqueue.js; then fail "a second active scan was accepted"; fi

echo "==> A failing migration is rolled back as a whole"
if docker compose run --rm --no-deps -T -v "$PWD/ci/999_broken.sql:/app/migrations/999_broken.sql:ro" migrate; then
  fail "the broken migration was accepted"
fi
[ "$(psql_value "SELECT to_regclass('half_applied') IS NULL")" = "t" ] || fail "the broken migration left a table behind"

echo "==> Backup and restore drill"
backup="$(./deploy/backup.sh | sed -n 's/^Backup written: //p')"
[ -n "$backup" ] || fail "no backup"
./deploy/restore-drill.sh "$backup" firsat-alarmi-showcase:latest >"$drill_log" 2>&1 || fail "restore drill"
sed '/^Cleanup/,$d' "$drill_log"

# deploy.sh also prunes dangling images, which on a workstation may belong to other projects: CI only.
if [ "${CI:-}" = "true" ]; then
  echo "==> deploy.sh releases on top of a running stack"
  ./deploy/deploy.sh
  curl -fsSk --retry 10 --retry-delay 1 --retry-all-errors -m 5 https://localhost/api/health >/dev/null || fail "health after deploy"
fi
echo "==> All checks passed"

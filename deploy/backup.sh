#!/usr/bin/env sh
# Takes a compressed database backup into backups/ and deletes local backups older than 14 days.
# If BACKUP_REMOTE is set, also copies it off-site with rclone. It deletes nothing there: the storage locks the
# backups and removes them itself when their time is up (docs/decisions/0003-encrypted-offsite-backups.md).
# If BACKUP_PING_URL is set, reports success to the monitoring service, or failure to its /fail endpoint.
# rclone is not installed on the host: it runs from the official image, configured in ~/.config/rclone/rclone.conf.
# Run from cron or by hand: ./deploy/backup.sh
set -eu
# A backup holds user e-mail addresses and password hashes: only this user may read the files.
umask 077
cd "$(dirname "$0")/.."
mkdir -p backups

# The environment wins; otherwise only the requested line is read from .env, so other secrets stay out of the shell.
env_value() {
  eval "value=\${$1:-}"
  if [ -z "$value" ]; then value="$(sed -n "s/^$1=//p" .env 2>/dev/null | tail -n 1)"; fi
  printf '%s' "$value"
}

ping_url="$(env_value BACKUP_PING_URL)"
ping() {
  [ -n "$ping_url" ] || return 0
  curl -fsS -m 10 --retry 3 -o /dev/null "$1" || echo "Warning: could not reach the monitoring service." >&2
}
on_exit() {
  code=$?
  if [ "$code" -ne 0 ]; then ping "${ping_url%/}/fail"; fi
}
trap on_exit EXIT

name="app-$(date +%Y%m%d-%H%M%S).sql"
# Plain file first: if pg_dump fails, the script stops here. In a pipe, gzip would hide the failure.
docker compose exec -T db pg_dump -U app -d app --no-owner > "backups/$name"
gzip "backups/$name"
out="backups/$name.gz"
find backups -name 'app-*.sql.gz' -mtime +14 -delete
echo "Backup written: $out"

remote="$(env_value BACKUP_REMOTE)"
if [ -n "$remote" ]; then
  config_dir="${RCLONE_CONFIG_DIR:-$HOME/.config/rclone}"
  rclone() {
    docker run --rm --user "$(id -u):$(id -g)" \
      -v "$config_dir:/config/rclone" -v "$PWD/backups:/data:ro" \
      rclone/rclone:1 "$@"
  }
  rclone copy "/data/$(basename "$out")" "$remote"
  echo "Copied off-site."
else
  echo "BACKUP_REMOTE is not set; the backup exists only on this host."
fi

ping "$ping_url"

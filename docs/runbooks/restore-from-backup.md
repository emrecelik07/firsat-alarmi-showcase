# Runbook: restore from backup

**Use it when** data is lost or damaged, or a server has to be replaced. The restore **replaces the current database**: everything
written after the backup is gone.

## 1. Choose a backup

```bash
ls -lh backups/                          # local copies, 14 days; also one from before every deploy
```

If the server is gone, or the local copies are, take one from the off-site storage (90 days). This needs an rclone configuration with
the storage key and the encryption password from the password manager:

```bash
docker run --rm -v ~/.config/rclone:/config/rclone rclone/rclone:1 lsl offsite-crypt:
docker run --rm --user "$(id -u):$(id -g)" -v ~/.config/rclone:/config/rclone -v "$PWD/backups:/data" \
  rclone/rclone:1 copy offsite-crypt:app-YYYYMMDD-HHMMSS.sql.gz /data
```

| rclone says | Cause |
| --- | --- |
| `Skipping undecryptable file name`, and lists nothing | Wrong encryption password or salt. The exit code is still 0 |
| `directory not found` | The crypt remote does not name the bucket; it has to be `remote = <storage-remote>:<bucket>` |

## 2. Test it first

This does not touch the running stack:

```bash
./deploy/restore-drill.sh backups/app-YYYYMMDD-HHMMSS.sql.gz firsat-alarmi-showcase:latest
```

Continue only after `Result: PASSED`.

## 3. Restore

```bash
./deploy/backup.sh                       # keep the current state, even if it is damaged
docker compose stop api worker           # the site is down from here on
gzip -dc backups/app-YYYYMMDD-HHMMSS.sql.gz | docker compose exec -T db \
  psql -U app -d app -q -v ON_ERROR_STOP=1 --single-transaction \
  -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;" -f - >/dev/null
docker compose up -d --wait              # also applies migrations that are newer than the backup
```

With `--single-transaction` a failed restore changes nothing; the old data is still there.

## Done when

`/api/health` returns `200`, you can log in, and the newest entries match the time of the backup.

**How long it takes:** in the [drill of 25 December 2026](../../README.md#backup-and-restore) download, restore and application start took
7.5 seconds (local measurement). Setting up a new server has not been timed.

---

The local commands were tried on 25 December 2026 with the demo in this repository and fake data.

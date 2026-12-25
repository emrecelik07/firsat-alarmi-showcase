# 3. Encrypted off-site backups with rclone

**Decided:** 3 October 2026 · **Status:** in production, restore drill passed on 25 December 2026

## Context

Backups that exist only on the server are lost together with it. The dump contains e-mail addresses and password hashes, so the
storage provider must not be able to read it.

## Decision

- [`backup.sh`](../../deploy/backup.sh) runs every night and before every deploy. It keeps 14 days locally and copies each backup
  to S3-compatible storage (Cloudflare R2), where it is kept for 90 days.
- rclone's `crypt` layer encrypts content and file names on the server, before upload.
- rclone runs from its official container image. The server needs nothing but Docker.
- The dump goes to a plain file first and is compressed afterwards. In `pg_dump | gzip`, the exit code of `gzip` would hide a
  failed dump, and half a backup could be uploaded as a good one. This was found during development, not in an incident.
- If the upload fails, the script fails and reports it to the monitoring service.

## Alternatives on record

| Option | Outcome |
| --- | --- |
| Snapshots by the server provider | Left out |
| Backblaze B2 | Considered as an equal target, also S3-compatible; R2 is the one in use |

## Consequences

- Losing the encryption password means losing the off-site backups. It has to be stored outside the server.
- With a wrong password rclone does not fail: it skips the files, prints a notice and exits with 0. Found while preparing the
  drill, and now part of the [restore runbook](../runbooks/restore-from-backup.md).
- Up to a day of data can be lost between two nightly backups.
- Restoring is scripted as well: [`restore-drill.sh`](../../deploy/restore-drill.sh) compares row counts with the dump, checks
  constraints and starts the application on the result, without printing any data.

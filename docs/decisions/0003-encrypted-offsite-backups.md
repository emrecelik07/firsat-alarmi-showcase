# 3. Encrypted off-site backups with rclone

**Decided:** 3 October 2026 · **Extended:** 26 December 2026, deletion lock · **Status:** in production, restore drill passed on 25 December 2026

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

## Extended on 26 December 2026: deletion lock

The storage key on the server can delete as well as write. Whoever took over the server could have destroyed the off-site backups
together with the database. Now the storage enforces retention itself:

- **Lock:** an R2 bucket lock rule covers the whole bucket for 90 days. Deleting or overwriting a backup is refused in that time,
  even with a valid key. The server's key is limited to the objects of this one bucket, so it cannot change the rule.
- **Cleanup:** an R2 lifecycle rule removes backups after 91 days.
- **`backup.sh` deletes nothing off-site any more.** Its old `rclone delete --min-age 90d` took the age from the file, not from the
  upload. It could reach a backup whose lock had not ended yet, fail, and stop the next deploy with it. This was reproduced
  against a local stand-in that answers with R2's documented `409 ObjectLockedByBucketPolicy`: the old script failed, the new one
  finished.

What the lock does not do: it does not stop anyone from reading (the server also holds the encryption password), and whoever
controls the Cloudflare account can remove the rule. The price is that no single backup can be deleted early.

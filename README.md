# Fırsat Alarmı: infrastructure showcase

> **Türkçe özet:** Fırsat Alarmı, mühendislik öğrencileri ve yeni mezunlar için hackathon, bootcamp, staj ve iş
> ilanlarını her sabah tek listede toplayan, davetle girilen küçük bir web uygulaması. Uygulamanın kendisi özel bir depoda.
> Burada yalnızca altyapısının **temizlenmiş** hâli var: Docker Compose, otomatik deploy, izleme, şifreli yedek, geri yükleme
> tatbikatı, karar kayıtları, runbook'lar ve bir postmortem. Uygulamanın yerinde küçük bir demo çalışır.

Fırsat Alarmı is a small web app that collects hackathons, bootcamps, internships and entry-level jobs for engineering
students and new graduates in Turkey, and shows them in one list. It is a **closed beta**: invite-only, at most 10 users,
one server.

**This repository is a sanitized showcase of the infrastructure, not the application.** The application code, the names of
the scanned sites, the collected data and every production address are left out on purpose.

The project is developed with Claude Code. The decisions, the review and the operation of the service are mine.

| Part | In this repository |
| --- | --- |
| Compose services, log limits, Caddyfile | Same structure as production, with settings that belong to the private app removed |
| `backup.sh`, `deploy.sh`, `restore-drill.sh` | Same logic as production, translated and renamed |
| Queue statements and migration algorithm | Same as production |
| Deploy job | [Example file](docs/examples/deploy-job.yml), it cannot run here |
| `demo-app/`, `Dockerfile` | A small stand-in that exists only here, so that the stack can start |

## Architecture

```mermaid
flowchart LR
  user([Browser]) -->|HTTPS| caddy
  uptime[UptimeRobot] -->|checks from outside| caddy
  gha[GitHub Actions] -->|SSH| host

  subgraph host [One server, Docker Compose]
    caddy[Caddy<br/>TLS, reverse proxy] --> api[API + web UI]
    api --> db[(Postgres 17<br/>data + job queue)]
    worker[Worker<br/>schedule + scans] --> db
    migrate[migrate<br/>runs once per deploy] --> db
    cron[Host cron<br/>every night] --> backup[backup.sh]
    db --> backup
  end

  worker --> sites[Public web pages]
  worker --> llm[LLM API<br/>classifies unclear items]
  worker -->|ping after each scan| hc[Healthchecks.io]
  backup -->|ping after each backup| hc
  backup -->|encrypted by rclone| r2[(Cloudflare R2)]
```

- **Worker** is a long-running service, not a cron job. Every morning at 09:00 its own schedule puts a scan of 18 sources on
  the queue, and it checks the queue every 10 seconds. The "scan now" button writes to the same queue.
- **Caddy** is the only service reachable from outside.
- **One image** runs the API, the worker and the migrations with different commands.

## Deploy

```mermaid
flowchart LR
  merge[Merge<br/>to main] --> check[Checks<br/>types, lint,<br/>tests, build]
  check --> bak[SSH: git pull,<br/>then backup]
  bak --> build[Build<br/>image]
  build --> mig[Run<br/>migrations]
  mig --> up[Start new<br/>API + worker]
  up --> health[Health check<br/>from CI]

  check -. fails .-> stop1[Nothing is<br/>deployed]
  bak -. fails .-> stop2[Old version<br/>keeps running]
  mig -. fails .-> down[Migration undone,<br/>but the site is down:<br/>known limit]
```

In production since 20 November 2026. Rolling back is a manual step: [runbook](docs/runbooks/roll-back-a-bad-deploy.md).

## Monitoring

| Question | Answered by |
| --- | --- |
| Is the site reachable? | UptimeRobot, from outside |
| Did this morning's scan finish? | Healthchecks.io: the worker pings after each scan, and silence raises the alert |
| Did last night's backup finish, including the off-site copy? | Healthchecks.io: `backup.sh` pings last, or calls `/fail` |
| Is a single source broken? | The app's admin screen, after 3 failed scans in a row. It also warns if no scan has finished for 26 hours |
| Can logs fill the disk? | Limited to 3 × 10 MB per container |

## Backup and restore

A nightly cron job dumps the database, keeps 14 days on the server and 90 days in Cloudflare R2. rclone encrypts the files,
names included, before upload. Every deploy also takes a backup first.

R2 locks every backup for 90 days: in that time it refuses to delete or overwrite one, even with the server's own key. So taking
over the server is not enough to destroy the backups ([how and why](docs/decisions/0003-encrypted-offsite-backups.md)).

**Restore drill, 25 December 2026, passed.** A real backup was downloaded from R2 with a freshly created rclone
configuration and restored into an empty, isolated Postgres of the same version. All 12 tables had the same row counts as the
dump, and the application started on the restored database.

| Step (local measurement on a workstation, one run) | Time |
| --- | --- |
| Download from R2 and decrypt | 2.1 s |
| Start Postgres | 1.3 s |
| Restore (0.5 MB compressed) | 0.4 s |
| Verify | 1.6 s |
| Start the application | 2.1 s |
| **Total** | **7.5 s** |

This is the time to get the data back and the app running on it. It is **not** the time to rebuild a lost server: provisioning,
building the image, DNS and certificates were not part of the drill.

## Try it

Needs Docker and free ports 80 and 443. All data is fake.

```bash
cp .env.example .env
docker compose up -d --build --wait
curl -k https://localhost/api/health      # {"ok":true}
./deploy/backup.sh
./deploy/restore-drill.sh backups/app-*.sql.gz firsat-alarmi-showcase:latest
docker compose down -v                    # removes the demo and its data
```

`./ci/smoke.sh` does this end to end in its own Compose project, and also proves that a second active scan is refused and that a
failing migration leaves nothing behind. CI runs it on every push, together with shellcheck, Compose and Caddy validation, and a
gitleaks scan of the whole history.

## Documents

| | |
| --- | --- |
| Decisions | [Deploy chain](docs/decisions/0001-deploy-chain.md) · [Monitoring without a metrics stack](docs/decisions/0002-lightweight-monitoring.md) · [Encrypted off-site backups](docs/decisions/0003-encrypted-offsite-backups.md) · [Postgres as the job queue](docs/decisions/0004-postgres-job-queue.md) |
| Runbooks | [Site is down](docs/runbooks/site-is-down.md) · [Morning scan did not run](docs/runbooks/morning-scan-did-not-run.md) · [Restore from backup](docs/runbooks/restore-from-backup.md) · [Roll back a bad deploy](docs/runbooks/roll-back-a-bad-deploy.md) |
| Postmortem | [Three removed pages held back 27 others](docs/postmortems/2026-11-29-removed-pages-blocked-detail-fetching.md) |

## Known limits

- **A failed deploy takes the site down.** If a migration fails or the new API does not start, the old API container is already
  gone and Caddy answers 502 until someone fixes or rolls back. Reproduced locally; no such incident is on record in production.
- **A normal deploy is not zero-downtime:** about 2.5 seconds of 502 while the API is replaced (local measurement, two runs).
- **No staging and no automatic rollback.** Rolling back rebuilds the old version. Applied migrations stay.
- **Caddyfile changes need `docker compose restart caddy`.** The deploy does not apply them.
- **One worker by design.** If it is down at 09:00, that scan is not caught up later; the missing ping is what reveals it.
- **Up to a day of data can be lost** if the server disappears just before the nightly backup.

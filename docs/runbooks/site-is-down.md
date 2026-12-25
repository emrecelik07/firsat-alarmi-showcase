# Runbook: the site is down

**Trigger:** an UptimeRobot alert, or somebody reports it. Run everything in the project directory on the server.

## 1. What does the outside see?

```bash
curl -sS -o /dev/null -w '%{http_code}\n' -m 10 https://<domain>/api/health
```

| Result | Meaning | Go to |
| --- | --- | --- |
| `200` | The site is up. Check the alert's time and your own network | End |
| `503` | The API runs but cannot reach the database | Step 3 |
| `502` | Caddy runs but the API does not answer | Step 4 |
| Timeout, connection refused, TLS error | Caddy, the server or DNS | Step 5 |

## 2. Overview

```bash
docker compose ps -a
df -h && docker system df     # a full disk explains many different symptoms
```

## 3. Database (503)

```bash
docker compose logs --tail 50 db
docker compose up -d --wait db
```

If Postgres reports damaged data, stop here and go to [restore from backup](restore-from-backup.md).

## 4. API (502)

```bash
docker compose logs --tail 50 migrate api
```

- **Right after a deploy:** `migrate` exited with an error, or `api` keeps restarting. Go to
  [roll back a bad deploy](roll-back-a-bad-deploy.md).
- **Without a deploy:** `docker compose up -d --wait api`, then read the log to find out why it stopped.

## 5. Caddy or the server

```bash
docker compose logs --tail 50 caddy     # certificate errors show up here
docker compose restart caddy            # also needed after every Caddyfile change
```

If SSH does not work either, use the provider's console. If the server is lost: new server, clone the repository, recreate `.env`,
then [restore from backup](restore-from-backup.md) with the off-site copy.

## Done when

Step 1 returns `200` and `docker compose ps` shows `api` and `db` as healthy.

---

The local commands were tried on 25 December 2026 with the demo in this repository and fake data.

# Runbook: roll back a bad deploy

**Trigger:** the deploy job is red, or the site misbehaves right after a deploy. After a failed deploy the site is probably
**down**, so go back first and look for the cause later.

## 1. Look

```bash
docker compose ps -a
docker compose logs --tail 50 migrate api
git log --oneline -5
```

- `migrate` exited with an error: the migration was rolled back, the schema is still the old one.
- `api` keeps restarting: its migrations are already applied and will stay.

## 2. Go back

```bash
git checkout <last-good-commit>
./deploy/deploy.sh
```

This takes a backup and rebuilds the old version, because no older image is kept. If the backup step fails because the database is not
running, start it with `docker compose up -d --wait db`.

Migrations are never undone. This works as long as a migration only adds things the old code ignores. If a migration damaged data, also
[restore the backup](restore-from-backup.md) that the failed deploy took before it started.

## 3. Return to main

The server is now on a detached commit, and the next automatic deploy will stop at `git pull`. Merge the fix or a revert into `main`,
then on the server:

```bash
git switch main && git pull --ff-only && ./deploy/deploy.sh
```

## Done when

`/api/health` returns `200`, `git status` on the server says `On branch main`, and the latest deploy job is green.

---

Rolling back was tried on 25 December 2026 with the demo in this repository and fake data. There is no record of it being needed in production.

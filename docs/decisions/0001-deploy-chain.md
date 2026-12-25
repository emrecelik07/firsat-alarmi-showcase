# 1. Every merge to main is deployed, and a deploy starts with a backup

**Decided:** 20 November 2026 · **Status:** in production

## Context

One person maintains the project on one server. A merge should reach the server without manual steps, but nothing may be
deployed that has not passed the checks, and a migration must never run without a fresh backup.

## Decision

- The deploy job runs only for `main`, and only after type check, lint, tests on Postgres 17 and the build have passed.
- It connects over SSH with a key made only for this job and a pinned host key, runs `git pull --ff-only`, then
  [`deploy.sh`](../../deploy/deploy.sh): backup, build, migrate, replace containers, wait for health checks.
- If the backup fails, the deploy stops before it touches a container.
- Migrations run in a one-off Compose service. The API and the worker start only after it succeeds. Each file runs in its own
  transaction, and an advisory lock prevents overlapping runs.
- Finally the CI runner calls the health endpoint from outside. Two deploys never overlap; the second one waits.

## Alternatives on record

| Option | Outcome |
| --- | --- |
| A ready-made SSH action | Not used: plain `ssh` does the job without another dependency |
| Manual approval before each deploy | Left out. It can be added later as a rule on the `production` environment |
| Staging environment | Left out |
| Automatic rollback | Left out; rolling back is a [manual step](../runbooks/roll-back-a-bad-deploy.md) |

## Consequences

- Merging is releasing, so the review before the merge matters more.
- A failing migration does not leave the schema half changed. [`ci/smoke.sh`](../../ci/smoke.sh) checks this on every push.
- A failed deploy still takes the site down, because Compose removes the old API container before the migration result is known.
  Local measurement, 24 December 2026, with an isolated copy of the production Compose file and fake data: two runs with a broken
  migration and one with an API that could not start all ended in 502.
- Normal deploys cause about 2.5 seconds of 502 (local measurement: 2,553 ms and 2,525 ms).

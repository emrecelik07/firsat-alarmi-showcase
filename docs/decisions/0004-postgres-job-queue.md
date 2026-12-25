# 4. A Postgres table as the job queue

**On record since:** October 2026 · **Status:** in production

## Context

Scans start in two ways: from the morning schedule in the worker, and from a button in the admin screen, which is served by the
API. The two processes need a way to hand over work, and two scans must never run at the same time.

## Decision

- The table `scan_runs` is both the queue and the history. The API or the schedule inserts a `queued` row; the worker looks for
  one every 10 seconds.
- A partial unique index allows only one row that is `queued` or `running`. The database refuses the second scan, whoever asks:

  ```sql
  CREATE UNIQUE INDEX scan_runs_single_active_idx ON scan_runs ((true)) WHERE status IN ('queued', 'running');
  ```

- The worker takes a job with one atomic statement that uses `FOR UPDATE SKIP LOCKED` ([`queue.js`](../../demo-app/queue.js)).
- On `SIGTERM` the worker stops taking jobs and gives a running scan 25 seconds to finish; Compose waits 30 before it kills the
  container. A scan that is still cut off is marked as failed at the next start, which also frees the queue.

## Alternatives on record

| Option | Outcome |
| --- | --- |
| A separate queue system such as Redis | Not used |

## Consequences

- No extra service to run, monitor or back up, and the history of scans can be read with plain SQL.
- A manual scan starts up to 10 seconds after the click.
- It relies on a single worker. At startup every `running` row is treated as abandoned, so a second worker would need a job lock
  with a heartbeat first.
- If the worker is down at the scheduled time, no row is written and nothing is caught up later. The dead man's switch reports it.

## Reviewed on 26 December 2026

No reason for leaving out a separate queue system was written down when this was decided. Looking at it again, the decision
stands: Postgres is already running, the queue carries a few jobs a day, and a separate queue service is not worth operating for
that.

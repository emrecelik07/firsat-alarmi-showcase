# 2. Four light monitoring layers instead of a metrics stack

**Decided:** 3 October 2026 · **Status:** in production

## Context

The project is small: one server, at most 10 users. A stopped worker, a schedule that no longer fires or a broken backup does not
take the site down, so an uptime check alone cannot see them.

## Decision

1. **Outside check:** UptimeRobot watches the site from the internet. The health endpoint, which the deploy job calls as well,
   returns 200 only if the database answers a query, and 503 otherwise.
2. **Dead man's switch:** the worker pings Healthchecks.io after each scan, `backup.sh` after each backup. A failed
   run calls `/fail`; a stopped worker sends nothing, and the missing ping raises the alert.
3. **Per-source health in the app:** the admin screen warns when a source has failed in 3 scans in a row, or when no scan has
   finished for 26 hours.
4. **Log limits:** 3 × 10 MB per container, because Docker's default driver has no limit.

A failed ping is only logged. Monitoring must not break a scan or a backup.

## Alternatives on record

| Option | Outcome |
| --- | --- |
| Prometheus and Grafana | Not set up, because of the small scale |
| Docker health check on the worker | Left out: Docker does not restart unhealthy containers, and the dead man's switch notices the same failure from outside |
| Central log collection | Left out |

## Consequences

- A scan in which only some sources fail still counts as alive. The broken source shows up on the admin screen, not as an alert.
- The 26-hour threshold assumes a daily scan and has to change with the schedule.
- There are no metrics over time, so slow trends such as memory growth stay invisible.
- No production alert is on record yet, so these layers have not been tested by a real incident.

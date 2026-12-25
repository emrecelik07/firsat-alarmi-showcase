# Runbook: the morning scan did not run

**Trigger:** Healthchecks.io reports a missing or failed scan ping, or the admin screen says that no scan has finished for 26 hours.
The site keeps working meanwhile; the list is just not updated.

## 1. What happened to the last scans?

```bash
docker compose exec -T db psql -U app -d app -c \
  "SELECT trigger, status, queued_at, started_at, finished_at, error FROM scan_runs ORDER BY queued_at DESC LIMIT 5"
```

| Newest row | Meaning | Do |
| --- | --- | --- |
| None from this morning | The worker was not running at the scheduled time. Missed scans are not caught up | Steps 2 and 3 |
| `queued` for more than a minute | No worker is taking jobs | Steps 2 and 3 |
| `running` for much longer than usual | The scan is stuck | Read the log, then restart the worker (step 2) |
| `failed`, "worker restarted" | A restart or a deploy interrupted the scan | Step 3 |
| `partial` | Some sources failed, the others are up to date | No outage. Look at the source on the admin screen |
| `succeeded` | The scan ran, only the ping was lost | Look for "monitoring ping" in the worker log |

## 2. The worker

```bash
docker compose ps -a worker
docker compose logs --tail 100 worker
docker compose restart worker
```

At startup the worker marks a scan that is still `running` as failed. That frees the queue, because only one scan may be active.

## 3. Run the scan now

In production this is the "scan now" button on the admin screen. With the demo in this repository:

```bash
docker compose exec worker node enqueue.js
```

`refused` means that a scan is already queued or running: back to step 1.

## Done when

The newest row is `succeeded` or `partial` and the Healthchecks.io check is green again.

---

The local commands were tried on 25 December 2026 with the demo in this repository and fake data.

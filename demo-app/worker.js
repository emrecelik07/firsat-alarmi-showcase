// Stand-in for the private worker. The loop, shutdown and ping logic follow production; the "scan" writes three fake rows.
// Production also queues a scan every morning from an in-process cron schedule. The demo queues one at startup instead.
import { setTimeout as sleep } from 'node:timers/promises';
import { createPool, log } from './db.js';
import { claimQueuedScan, enqueueScan, failStaleRuns } from './queue.js';

const POLL_MS = 10_000;
const DRAIN_MS = 25_000;
const pool = createPool();
pool.on('error', (error) => log('warn', 'idle database connection lost', { error: error.message }));
let busy = false;
let stopping = false;

/** Dead man's switch. A failed ping is only logged: monitoring must never break the scan. */
async function ping(ok, summary) {
  const url = process.env.SCAN_PING_URL;
  if (!url) return;
  try {
    const target = ok ? url : `${url.replace(/\/+$/, '')}/fail`;
    const res = await fetch(target, { method: 'POST', body: summary, signal: AbortSignal.timeout(10_000) });
    if (!res.ok) log('warn', 'monitoring ping rejected', { status: res.status });
  } catch (error) {
    log('warn', 'monitoring ping failed', { error: error.message });
  }
}

async function runDemoScan(id) {
  for (const n of [1, 2, 3]) {
    await pool.query('INSERT INTO demo_items (scan_run_id, title) VALUES ($1, $2)', [id, `Demo item ${n}`]);
    await sleep(200);
  }
  await pool.query(`UPDATE scan_runs SET status = 'succeeded', finished_at = now(), new_count = 3 WHERE id = $1`, [id]);
}

async function tick() {
  if (busy || stopping) return;
  busy = true;
  let id = null;
  try {
    id = await claimQueuedScan(pool);
    if (id) {
      log('info', 'scan started', { id });
      await runDemoScan(id);
      log('info', 'scan finished', { id });
      await ping(true, 'succeeded: 3 new');
    }
  } catch (error) {
    log('error', 'scan loop error', { error: error.message });
    if (id) {
      await pool
        .query(`UPDATE scan_runs SET status = 'failed', finished_at = now(), error = $2 WHERE id = $1`, [id, error.message])
        .catch(() => {});
      await ping(false, 'failed');
    }
  } finally {
    busy = false;
  }
}

const stale = await failStaleRuns(pool);
if (stale) log('warn', 'marked interrupted scans as failed', { count: stale });
await enqueueScan(pool, 'schedule');
log('info', 'worker ready');
const timer = setInterval(() => void tick(), POLL_MS);
void tick();

async function shutdown(signal) {
  if (stopping) return;
  stopping = true;
  log('info', `${signal} received, shutting down`);
  clearInterval(timer);
  const deadline = Date.now() + DRAIN_MS;
  while (busy && Date.now() < deadline) await sleep(250);
  await pool.end();
  process.exit(0);
}
process.on('SIGTERM', () => void shutdown('SIGTERM'));
process.on('SIGINT', () => void shutdown('SIGINT'));

// Postgres as the job queue. The two statements below are the ones production uses.

/** Queues a scan. Returns null if one is already queued or running (rejected by the partial unique index). */
export async function enqueueScan(pool, trigger) {
  try {
    const { rows } = await pool.query(`INSERT INTO scan_runs (trigger, status) VALUES ($1, 'queued') RETURNING id`, [trigger]);
    return rows[0].id;
  } catch (error) {
    if (error.code === '23505') return null;
    throw error;
  }
}

/** Atomically takes the oldest queued scan, or returns null if the queue is empty. */
export async function claimQueuedScan(pool) {
  const { rows } = await pool.query(`
    UPDATE scan_runs SET status = 'running', started_at = now()
    WHERE id = (
      SELECT id FROM scan_runs WHERE status = 'queued' ORDER BY queued_at LIMIT 1 FOR UPDATE SKIP LOCKED
    )
    RETURNING id`);
  return rows[0]?.id ?? null;
}

/** With a single worker, a run that is still "running" at startup belongs to a process that died. */
export async function failStaleRuns(pool) {
  const { rowCount } = await pool.query(`
    UPDATE scan_runs SET status = 'failed', finished_at = now(), error = 'worker restarted during the scan'
    WHERE status = 'running'`);
  return rowCount;
}

// Applies pending plain-SQL migrations in order. Each file runs in its own transaction together with its bookkeeping
// row, and an advisory lock keeps two runs from overlapping. Same algorithm as production, minus the query builder.
import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';
import { createPool, log } from './db.js';

const LOCK_ID = 7241001;
const dir = process.env.MIGRATIONS_DIR ?? new URL('./migrations', import.meta.url).pathname;
const pool = createPool();
const client = await pool.connect();

try {
  await client.query('SELECT pg_advisory_lock($1)', [LOCK_ID]);
  await client.query(`CREATE TABLE IF NOT EXISTS schema_migrations (
    name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())`);
  const done = new Set((await client.query('SELECT name FROM schema_migrations')).rows.map((row) => row.name));
  const pending = (await readdir(dir)).filter((f) => /^\d+_.+\.sql$/.test(f) && !done.has(f)).sort();

  for (const file of pending) {
    await client.query('BEGIN');
    try {
      await client.query(await readFile(path.join(dir, file), 'utf8'));
      await client.query('INSERT INTO schema_migrations (name) VALUES ($1)', [file]);
      await client.query('COMMIT');
    } catch (error) {
      await client.query('ROLLBACK');
      throw new Error(`${file}: ${error.message}`);
    }
  }
  log('info', pending.length ? 'migrations applied' : 'schema is up to date', { applied: pending });
} catch (error) {
  log('error', 'migration failed and was rolled back', { error: error.message });
  process.exitCode = 1;
} finally {
  client.release(true); // closes the session, which also releases the advisory lock
  await pool.end();
}

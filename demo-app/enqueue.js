// Queues a manual scan: docker compose exec worker node enqueue.js
import { createPool } from './db.js';
import { enqueueScan } from './queue.js';

const pool = createPool();
const id = await enqueueScan(pool, 'manual');
console.log(id ? `queued ${id}` : 'refused: a scan is already queued or running');
await pool.end();
process.exit(id ? 0 : 3);

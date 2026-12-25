// Stand-in for the private API. Only the health endpoint matches production: 200 if the database answers, else 503.
import { createServer } from 'node:http';
import { createPool, log } from './db.js';

const pool = createPool();
pool.on('error', (error) => log('warn', 'idle database connection lost', { error: error.message }));

const server = createServer(async (req, res) => {
  const send = (status, body) => {
    res.writeHead(status, { 'content-type': 'application/json' });
    res.end(JSON.stringify(body));
  };
  if (req.url !== '/api/health') return send(404, { error: 'not found' });
  try {
    await pool.query('SELECT 1');
    send(200, { ok: true });
  } catch {
    send(503, { ok: false });
  }
});
server.listen(Number(process.env.PORT ?? 3000), () => log('info', 'api ready'));

process.on('SIGTERM', () => server.close(() => pool.end().then(() => process.exit(0))));

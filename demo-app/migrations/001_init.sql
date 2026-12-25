-- The queue is a table. Production uses the same status values and the same partial index.
CREATE TABLE scan_runs (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  trigger     text NOT NULL CHECK (trigger IN ('schedule', 'manual')),
  status      text NOT NULL CHECK (status IN ('queued', 'running', 'succeeded', 'partial', 'failed')),
  queued_at   timestamptz NOT NULL DEFAULT now(),
  started_at  timestamptz,
  finished_at timestamptz,
  new_count   integer NOT NULL DEFAULT 0,
  error       text
);
CREATE INDEX scan_runs_queued_at_idx ON scan_runs (queued_at DESC);
-- At most one scan can be queued or running at any time.
CREATE UNIQUE INDEX scan_runs_single_active_idx ON scan_runs ((true)) WHERE status IN ('queued', 'running');

-- Demo data only; the real schema is not part of this repository.
CREATE TABLE demo_items (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  scan_run_id uuid NOT NULL REFERENCES scan_runs (id) ON DELETE CASCADE,
  title       text NOT NULL
);

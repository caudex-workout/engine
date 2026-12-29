ALTER TABLE tracking_workouts ADD COLUMN elapsed_ms INTEGER;
ALTER TABLE tracking_workouts ADD COLUMN active_ms INTEGER;
ALTER TABLE tracking_command_receipts ADD COLUMN timed_start INTEGER NOT NULL DEFAULT 0
  CHECK (timed_start IN (0, 1));
ALTER TABLE history ADD COLUMN elapsed_ms INTEGER;
ALTER TABLE history ADD COLUMN active_ms INTEGER;

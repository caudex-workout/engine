ALTER TABLE tracking_workouts ADD COLUMN annotations_json TEXT;
ALTER TABLE tracking_workout_exercises ADD COLUMN lifecycle_json TEXT;
ALTER TABLE tracking_workout_sets ADD COLUMN lifecycle_json TEXT;

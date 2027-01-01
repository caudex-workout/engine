#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/test_diagnostics.sh"
test_diagnostics_init "CLI batch contract"

cli=$1
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/caudex-cli-batch.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT
database="$temporary_directory/caudex.sqlite"
batch="$temporary_directory/commands.jsonl"
printf '%s\n' \
  '{"args":["--database","'"$database"'","workout","start","--command-id","batch-start","--workout","batch-workout","--started-at","2026-07-26T12:00:00Z","--occurred-at","2026-07-26T12:00:00Z"]}' \
  '{"args":["--database","'"$database"'","history","show","missing"]}' \
  '{"args":["--database","'"$database"'","workout","start","--command-id","batch-start","--workout","batch-workout","--started-at","2026-07-26T12:00:00Z","--occurred-at","2026-07-26T12:00:00Z"]}' >"$batch"

result=$("$cli" batch "$batch")
node -e '
  const assert = require("node:assert/strict");
  const rows = require("node:fs").readFileSync(0, "utf8").trim().split("\n").map(JSON.parse);
  assert.deepEqual(rows.map(row => row.kind), ["caudex.workout.start", "caudex.error", "caudex.workout.start"]);
  assert.equal(rows[0].data.disposition, "applied");
  assert.equal(rows[1].error.code, "tracking.workout_not_found");
  assert.equal(rows[2].data.disposition, "replayed");
' <<<"$result"

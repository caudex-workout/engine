#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/test_diagnostics.sh"
test_diagnostics_init "CLI set-command contract"

cli=$1
seed=$2
temporary_directory=$(mktemp -d "${TMPDIR:-/tmp}/caudex-cli-sets.XXXXXX")
trap 'rm -rf "$temporary_directory"' EXIT
database="$temporary_directory/caudex.sqlite"
"$seed" "$database"
common=(--database "$database" --scope exercise-integration)

"$cli" "${common[@]}" workout start --command-id start-set-test \
  --workout workout-sets --started-at 2026-07-26T12:00:00Z \
  --occurred-at 2026-07-26T12:00:00Z >/dev/null
"$cli" "${common[@]}" workout add-exercise bench-press \
  --workout workout-sets --command-id add-exercise-set-test \
  --membership-id membership-bench --occurred-at 2026-07-26T12:01:00Z >/dev/null

json=("$cli" "${common[@]}" --format json)
original=(set log 70kg 8r @2rir --workout workout-sets --exercise membership-bench
  --command-id log-set-test --occurred-at 2026-07-26T12:02:00Z)
logged=$("${json[@]}" "${original[@]}" --set set-1)
grep -q '"kind":"caudex.set.logged"' <<<"$logged"
grep -q '"commandId":"log-set-test"' <<<"$logged"
grep -q '"revision":4' <<<"$logged"

replay=$("${json[@]}" "${original[@]}" --set set-1)
test_diagnostics_assert_equal "immediate retry" "${logged/applied/replayed}" "$replay"
before=$("${json[@]}" workout show)
test_diagnostics_run_capture "changed set ID" "${json[@]}" "${original[@]}" --set set-2
test_diagnostics_assert_status "changed set ID" 6 "$test_diagnostics_last_status"
grep -q '"code":"tracking.command_payload_conflict"' <<<"$test_diagnostics_last_stderr"
test_diagnostics_assert_equal "conflict leaves workout unchanged" "$before" \
  "$("${json[@]}" workout show)"

"$cli" "${common[@]}" --quiet set reopen --workout workout-sets \
  --exercise membership-bench --set set-1 --command-id reopen-set-test \
  --occurred-at 2026-07-26T12:03:00Z >"$temporary_directory/reopen.stdout"
test ! -s "$temporary_directory/reopen.stdout"

skipped=$("$cli" "${common[@]}" --format json set skip --workout workout-sets \
  --exercise membership-bench --set set-1 --command-id skip-set-test \
  --occurred-at 2026-07-26T12:04:00Z)
grep -q '"kind":"caudex.set.skipped"' <<<"$skipped"

set +e
conflict=$("$cli" "${common[@]}" --format json set log 8r --reps 8 \
  --workout workout-sets --exercise membership-bench 2>&1 >/dev/null)
status=$?
set -e
test "$status" -eq 2
grep -q '"code":"client.invalid_arguments"' <<<"$conflict"

set +e
invalid_transition=$("$cli" "${common[@]}" --format json set log --reps 8 \
  --workout workout-sets --exercise membership-bench --set set-1 \
  --command-id invalid-transition --occurred-at 2026-07-26T12:05:00Z 2>&1 >/dev/null)
status=$?
set -e
test "$status" -eq 6
grep -q '"code":"tracking.invalid_set_transition"' <<<"$invalid_transition"

# Each invocation opens the database anew. A retry must return the original
# snapshot even after reopening and skipping the set.
before=$("${json[@]}" workout show)
replay=$("${json[@]}" "${original[@]}" --set set-1)
test_diagnostics_assert_equal "retry after edits" "${logged/applied/replayed}" "$replay"

# Seconds parse as a unit but tracking rejects them for a load. The proposed
# add must roll back and the command ID must remain available for correction.
test_diagnostics_run_capture "invalid load" "${json[@]}" set log --load 1 s \
  --set set-2 --command-id corrected-log
test_diagnostics_assert_status "invalid load" 3 "$test_diagnostics_last_status"
grep -q '"code":"tracking.invalid_metric"' <<<"$test_diagnostics_last_stderr"
test_diagnostics_assert_equal "rejected log leaves workout unchanged" "$before" \
  "$("${json[@]}" workout show)"
corrected=$("${json[@]}" set log --load 1 kg --set set-2 --command-id corrected-log)
grep -q '"revision":8' <<<"$corrected"

"${json[@]}" set reopen --set set-2 --command-id reopen-existing >/dev/null
existing=$("${json[@]}" set log 5r --set set-2 --command-id log-existing)
grep -q '"revision":10' <<<"$existing"
grep -q '"setCount":2' <<<"$existing"
test_diagnostics_assert_equal "existing set replay" "${existing/applied/replayed}" \
  "$("${json[@]}" set log 5r --set set-2 --command-id log-existing)"

# Discard the response. Neither the generated set ID nor the timestamp is
# available on retry, and a new workout makes current inference ambiguous.
"${json[@]}" set log 6r --command-id lost-response >/dev/null
before=$("${json[@]}" workout show)
grep -q '"revision":12' <<<"$before"
grep -q '"setCount":3' <<<"$before"
"${json[@]}" workout start --workout other --command-id other-start >/dev/null
replay=$("${json[@]}" set log 6r --command-id lost-response)
grep -q '"disposition":"replayed"' <<<"$replay"
grep -q '"workoutId":"workout-sets"' <<<"$replay"
grep -q '"revision":12' <<<"$replay"
test_diagnostics_run_capture "changed metrics" "${json[@]}" set log 7r --command-id lost-response
test_diagnostics_assert_status "changed metrics" 6 "$test_diagnostics_last_status"
grep -q '"code":"tracking.command_payload_conflict"' <<<"$test_diagnostics_last_stderr"
test_diagnostics_assert_equal "lost response retry writes once" "$before" \
  "$("${json[@]}" workout show --workout workout-sets)"

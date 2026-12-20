# Program adherence

Use `history.analytics.occurrences.query(entries, window, block_id, page, out)`
with a snapshot of accepted dispositions for one program instance and one
definition reference. Each `Entry` carries a canonical `ProgramOccurrenceRecord`,
an `attributed_at` instant in Unix seconds, and an optional `workout_id`.
When using the schedule ledger, copy `HistoryEntry.record` and the workout
ID bytes, if available. Keep the attribution instant alongside the ledger.

For a calendar schedule, resolve the original scheduled date in the host's
time zone. A reschedule keeps that attribution even if the workout falls in
another window. For an undated rotation, use the instant the host accepted
the disposition. An interval includes its start and excludes its end.
An optional exact block ID further restricts the interval. No days, intervening
revisions or missing workouts imply obligations.

The numerator counts completed occurrences, including accepted substitutes.
The denominator counts all accepted completed, skipped, partial and abandoned
occurrences. Include a missed occurrence once the host accepts a skip. A skip
cannot carry a workout ID. Pending, due and overdue plans are outside this
ledger. The host must first resolve ambiguous outcomes according to its own
policy. The ratio is null for an empty denominator. For example, one completion
and one skip yield 1/2 even if the only recorded workout met all its targets.
This query neither creates sets nor determines target attainment.

Supply at most `max_entries` (366) entries in any order. Every record must be
v1 and advance one revision. Revision gaps are allowed. Occurrence IDs,
accepted revisions and supplied workout IDs must be unique. Identifiers,
version and fingerprint use the 1–200 byte UTF-8 ID bound. Replace corrected
entries in the input and restart pagination against the new snapshot.

Rows borrow the original entries through caller-owned pointer storage, ordered
by attribution time then ascending accepted revision. Pass a zero-based offset
and a limit from 1 through 256. An offset past the end returns no rows.
The caller needs room for the returned page only. Every page reports the
same full filtered `total` and `adherence`.

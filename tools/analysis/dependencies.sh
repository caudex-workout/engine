#!/usr/bin/env bash
set -euo pipefail
# Discover new workspaces too. Reject tracked lockfiles missing from the checkout.
manifest=$(mktemp)
trap 'rm -f -- "$manifest"' EXIT
git ls-files -z --cached --others --exclude-standard -- 'package-lock.json' '*/package-lock.json' > "$manifest"
test -s "$manifest"
locks=()
while IFS= read -r -d '' lock; do
  test -s "$lock"
  locks+=(-L "$lock")
done < "$manifest"
(cd vendor/sqlite && shasum -a 256 -c <<'HASHES'
d16663a4682aed21b2e595c68d94758b94c1efba655636093cf18f12b4c1df5a  sqlite3.c
40f64c4288bb9ec835d5f8926bfcbb610e715af625d4041a4d82beaaa3945ed6  sqlite3.h
HASHES
)
osv-scanner scan source "${locks[@]}" --format sarif --output-file "${1:-osv.sarif}"

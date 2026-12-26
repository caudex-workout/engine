#!/usr/bin/env bash
set -euo pipefail
actionlint
zizmor --offline --min-severity medium .github/workflows
scripts=(tools/dev/doctor)
sources=()
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
git ls-files --cached --others --exclude-standard -z -- '*.sh' '*.c' > "$work/files"
while IFS= read -r -d '' path; do
  case "$path" in
    *.sh) scripts+=("$path") ;;
    vendor/sqlite/sqlite3.c) ;; # Upstream amalgamation has its own integrity and audit checks.
    *.c) sources+=("$path") ;;
  esac
done < "$work/files"
shellcheck -x -P SCRIPTDIR "${scripts[@]}"
cppcheck --error-exitcode=3 --enable=warning,performance,portability --std=c11 -Iinclude "${sources[@]}"
for source in "${sources[@]}"; do
  clang --analyze -std=c11 -Iinclude -Xanalyzer -analyzer-output=text "$source" 2>"$work/clang" || {
    cat "$work/clang" >&2
    exit 2
  }
  # Clang's analyzer normally exits zero even when it finds defects.
  if [[ -s $work/clang ]]; then
    cat "$work/clang" >&2
    exit 3
  fi
done

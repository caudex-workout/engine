#!/usr/bin/env bash
# Linux x86-64 CI only. Do not execute anything from an unverified archive.
set -euo pipefail
: "${RUNNER_TEMP:?}"
bin="$RUNNER_TEMP/analysis-bin"
mkdir -p "$bin"
for tool in "$@"; do
  entry=$(grep "^$tool " tools/analysis/linux.lock)
  read -r name digest url member <<<"$entry"
  archive=$(mktemp)
  curl --fail --silent --show-error --location --retry 3 --proto '=https' "$url" -o "$archive"
  echo "$digest  $archive" | sha256sum --check -
  if [[ $url == *.tar.gz ]]; then
    tar -xOzf "$archive" "${member:-$name}" > "$bin/$name"
  else
    cp "$archive" "$bin/$name"
  fi
  chmod 755 "$bin/$name"
  rm -- "$archive"
done
echo "$bin" >> "${GITHUB_PATH:?}"

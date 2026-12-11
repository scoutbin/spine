#!/usr/bin/env bash
# Resolves a release tag in the caller's checkout and writes the step outputs.
# Usage: resolve.sh manifest|classify|notes
# Environment: TAG, GITHUB_OUTPUT, and SPINE_CONTRACT for manifest.
set -euo pipefail

manifest() {
  local manifest contract
  manifest=$(go tool spine manifest)
  contract=$(printf '%s\n' "$manifest" | sed -n 's/^contract=//p')
  if [ "$contract" != "$SPINE_CONTRACT" ]; then
    echo "::error::spine contract is '$contract', this workflow expects '$SPINE_CONTRACT': bump the spine workflow ref and go.mod together"
    exit 1
  fi
  printf '%s\n' "$manifest" >> "$GITHUB_OUTPUT"
}

classify() {
  local classified
  classified=$(go tool spine classify "$TAG") || {
    echo "::error::Tag '$TAG' is not a release tag."
    exit 1
  }
  {
    printf '%s\n' "$classified"
    echo "commit=$(git rev-parse HEAD)"
  } >> "$GITHUB_OUTPUT"
}

notes() {
  local notes delimiter
  notes=$(go tool spine notes "$TAG") || {
    echo "::error::CHANGELOG.md has no section for '$TAG'. Release with 'go tool spine change', which writes the section, commits it and tags it. If '$TAG' was pushed without a section, release the next tag instead."
    exit 1
  }
  if [ -z "$(printf '%s' "$notes" | tr -d '[:space:]')" ]; then
    echo "::error::The CHANGELOG.md section for '$TAG' is empty."
    exit 1
  fi
  printf '%s\n' "$notes"
  delimiter="notes_$(openssl rand -hex 16)"
  {
    echo "notes<<$delimiter"
    printf '%s\n' "$notes"
    echo "$delimiter"
  } >> "$GITHUB_OUTPUT"
}

case "${1:-}" in
  manifest | classify | notes) "$1" ;;
  *) echo "usage: resolve.sh manifest|classify|notes" >&2; exit 2 ;;
esac

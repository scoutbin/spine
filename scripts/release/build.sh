#!/usr/bin/env bash
# Verifies the built dist directory and dry-runs the package channels.
# Usage: build.sh verify-dist|homebrew|chocolatey
# Environment: TAG, RUNNER_TEMP, and NAME for homebrew or ID for chocolatey.
set -euo pipefail

verify_dist() {
  (
    cd dist
    sha256sum -c checksums.txt
    # One archive per release target (3 OS x 2 arch) plus checksums.txt.
    test "$(wc -l < checksums.txt)" -eq 6
    # shellcheck disable=SC2012
    test "$(ls -1 | wc -l)" -eq 7
  )
}

homebrew() {
  go tool spine package homebrew --tag "$TAG" --out "$RUNNER_TEMP/packages"
  ruby -c "$RUNNER_TEMP/packages/homebrew/$NAME.rb"
}

chocolatey() {
  go tool spine package chocolatey --tag "$TAG" --out "$RUNNER_TEMP/packages"
  python3 -c 'import sys, xml.etree.ElementTree as et; et.parse(sys.argv[1])' "$RUNNER_TEMP/packages/chocolatey/$ID.nuspec"
}

case "${1:-}" in
  verify-dist) verify_dist ;;
  homebrew) homebrew ;;
  chocolatey) chocolatey ;;
  *) echo "usage: build.sh verify-dist|homebrew|chocolatey" >&2; exit 2 ;;
esac

#!/bin/sh
# Fails if `spine package npm` accepts a malformed tag or leaves a package behind for it.
# Usage: package-rejects-tag.sh <out-dir>
# Needs MANIFEST. Run from the workspace root after dist exists.
set -eu

out=${1:?usage: package-rejects-tag.sh <out-dir>}

if go run ./cmd/spine --manifest "$MANIFEST" package npm --tag bogus --dist dist --out "$out"; then
  echo "::error::package npm accepted the tag bogus"
  exit 1
fi
if [ -e "$out" ]; then
  echo "::error::a rejected tag left a package behind"
  exit 1
fi

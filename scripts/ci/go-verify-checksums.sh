#!/bin/sh
# Verifies a release checksums file and that it lists the expected number of archives.
# Usage: go-verify-checksums.sh <dist-dir> <archive-count>
set -eu

dir=${1:?usage: go-verify-checksums.sh <dist-dir> <archive-count>}
count=${2:?usage: go-verify-checksums.sh <dist-dir> <archive-count>}

cd "$dir"
sha256sum -c checksums.txt
actual=$(wc -l < checksums.txt)
if [ "$actual" -ne "$count" ]; then
  echo "::error::checksums.txt lists $actual archives, expected $count"
  exit 1
fi

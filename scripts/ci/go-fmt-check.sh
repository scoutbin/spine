#!/bin/sh
# Fails if any Go file tracked by the repository in the current directory is
# not gofmt-formatted. Tracked files only, so checked-out helper trees such as
# .spine are never scanned.
set -eu

unformatted=$(git ls-files -z '*.go' | xargs -0 gofmt -l)
if [ -n "$unformatted" ]; then
  echo "Unformatted files:"
  echo "$unformatted"
  exit 1
fi

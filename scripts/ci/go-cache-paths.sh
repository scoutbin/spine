#!/bin/sh
# Writes the Go module and build cache directories as the step output "paths".
set -eu

{
  echo 'paths<<EOF'
  go env GOMODCACHE GOCACHE
  echo 'EOF'
} >> "$GITHUB_OUTPUT"

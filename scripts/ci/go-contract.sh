#!/bin/sh
# Fails unless the caller's spine dev CLI reports the expected contract.
# Usage: go-contract.sh <expected-contract>
set -eu

expected=${1:?usage: go-contract.sh <expected-contract>}

manifest=$(go tool spine manifest)
contract=$(printf '%s\n' "$manifest" | sed -n 's/^contract=//p')
if [ "$contract" != "$expected" ]; then
  echo "::error::spine contract is '$contract', this workflow expects '$expected': bump the spine workflow ref and go.mod together"
  exit 1
fi

#!/usr/bin/env bash
# Renders the Homebrew formula against the local archives, installs it from a local tap and checks the binaries.
# Run from the workspace root after the dist artifact is downloaded.
# Needs MANIFEST and CI_TAG.
set -euo pipefail

fail() {
  echo "::error::$*"
  exit 1
}

if ! command -v brew >/dev/null 2>&1; then
  eval "$(/home/linuxbrew/.linuxbrew/bin/brew shellenv)"
fi

go run ./cmd/spine --manifest "$MANIFEST" package homebrew --tag "$CI_TAG" --dist dist --out packages --base-url "file://$PWD/dist"

brew tap-new --no-git local/example
cp packages/homebrew/example.rb "$(brew --repository local/example)/Formula/example.rb"
brew install local/example/example

line=$("$(brew --prefix)/bin/example" --version)
echo "$line"
case "$line" in
  "example $CI_TAG (commit "*) ;;
  *) fail "example printed an unexpected version line" ;;
esac

info=$("$(brew --prefix)/bin/example" info --json)
echo "$info"
case "$info" in
  *'"channel":"homebrew"'*) ;;
  *) fail "info --json did not report channel homebrew" ;;
esac
case "$info" in
  *'"version":"'"$CI_TAG"'"'*) ;;
  *) fail "info --json did not report version $CI_TAG" ;;
esac

[ "$("$(brew --prefix)/bin/xmpl" --version)" = "$line" ] || fail "xmpl --version differs from example --version"
[ "$("$(brew --prefix)/bin/xmpl" info --json)" = "$info" ] || fail "xmpl info --json differs from example info --json"

upgrade=$("$(brew --prefix)/bin/example" upgrade)
echo "$upgrade"
grep -qxF "  brew upgrade scoutbin/tap/example" <<<"$upgrade" ||
  fail "upgrade did not print the brew upgrade command"

brew test example

#!/usr/bin/env bash
# Checks of the generated GitHub Action against a local release mirror.
# Run from the workspace root after the dist artifact is downloaded.
# Usage: action-e2e.sh <check>
# Needs CI_TAG. stage_mirror needs GITHUB_ENV and GITHUB_WORKSPACE. outputs_and_path needs
# GITHUB_WORKSPACE, INSTALLED_VERSION and INSTALLED_PATH.
set -euo pipefail

fail() {
  echo "::error::$*"
  exit 1
}

stage_mirror() {
  mkdir -p "mirror/$CI_TAG"
  cp dist/* "mirror/$CI_TAG/"
  echo "EXAMPLE_DOWNLOAD_BASE_URL=file://$GITHUB_WORKSPACE/mirror" >>"$GITHUB_ENV"
}

outputs_and_path() {
  [ "$INSTALLED_VERSION" = "$CI_TAG" ] || fail "the version output is '$INSTALLED_VERSION', not $CI_TAG"
  [ "$INSTALLED_PATH" = "$GITHUB_WORKSPACE/action-bin/example" ] || fail "the path output is '$INSTALLED_PATH'"
  [ "$(command -v example)" = "$INSTALLED_PATH" ] || fail "example is not the installed binary on PATH"
  case "$(example --version)" in
    "example $CI_TAG (commit "*) ;;
    *) fail "example printed an unexpected version line" ;;
  esac
  [ "$(command -v xmpl)" = "$GITHUB_WORKSPACE/action-bin/xmpl" ] || fail "xmpl is not the installed alias on PATH"
  [ "$(xmpl --version)" = "$(example --version)" ] || fail "xmpl --version differs from example --version"
  [ "$(xmpl info --json)" = "$(example info --json)" ] || fail "xmpl info --json differs from example info --json"
}

case ${1:-} in
  stage_mirror) stage_mirror ;;
  outputs_and_path) outputs_and_path ;;
  *)
    echo "usage: action-e2e.sh <check>" >&2
    exit 2
    ;;
esac

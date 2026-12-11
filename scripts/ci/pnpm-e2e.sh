#!/usr/bin/env bash
# End-to-end checks of the npm package installed with pnpm, against a local release mirror.
# Run from the workspace root after the dist and npm-tarball artifacts are downloaded.
# Usage: pnpm-e2e.sh <check>
# Needs CI_TAG, RUNNER_TEMP and RUNNER_OS. stage_mirror also needs GITHUB_ENV and PNPM_VERSION.
set -euo pipefail

fail() {
  echo "::error::$*"
  exit 1
}

# pnpm 10 links global bins into PNPM_HOME, later versions into PNPM_HOME/bin.
use_pnpm_home() {
  export PNPM_HOME="$RUNNER_TEMP/$1"
  mkdir -p "$PNPM_HOME"
  home=$PNPM_HOME
  if [ "$RUNNER_OS" = Windows ]; then home=$(cygpath -u "$PNPM_HOME"); fi
  PATH="$home:$home/bin:$PATH"
}

stage_mirror() {
  mkdir -p mirror
  cp dist/* mirror/
  url=$(node -p "require('node:url').pathToFileURL(require('node:path').resolve('mirror')).href")
  echo "EXAMPLE_DOWNLOAD_BASE_URL=$url" >>"$GITHUB_ENV"
  # Absolute, because pnpm 10 resolves a relative path in add -g against its global directory.
  tarball=$(node -p "require('node:path').resolve(process.argv[1])" "npm-tarball/scoutbin-example-${CI_TAG#v}.tgz")
  echo "TARBALL=$tarball" >>"$GITHUB_ENV"
  npm install -g "pnpm@$PNPM_VERSION"
  pnpm --version
}

skipped_script_fix() {
  use_pnpm_home pnpm-fix

  # pnpm 10 prints "Ignored build scripts", pnpm 12 prints "Packages awaiting approval".
  # shellcheck disable=SC2153
  pnpm add -g "$TARBALL" 2>&1 | tee "$RUNNER_TEMP/pnpm-add.log"
  grep -qE "Ignored build scripts|Packages awaiting approval" "$RUNNER_TEMP/pnpm-add.log" || fail "pnpm did not report the skipped install script"

  rc=0
  out=$(example --version 2>&1) || rc=$?
  echo "$out"
  if [ "$RUNNER_OS" = Windows ]; then
    [ "$rc" -ne 0 ] || fail "example exited 0 without the binary"
    fix=$(printf '%s\n' "$out" | sed -n '/To install it, run:/{n;p;}' | sed 's/^  //')
    if [ -n "$fix" ]; then eval "$fix"; else node "$(pnpm root -g)/@scoutbin/example/install.js"; fi
  else
    [ "$rc" -eq 2 ] || fail "the placeholder exited $rc, not 2, without the binary"
    fix=$(printf '%s\n' "$out" | sed -n '/To install it, run:/{n;p;}' | sed 's/^  //')
    [ -n "$fix" ] || fail "the placeholder did not print a fix command"
    eval "$fix"
  fi

  case "$(example --version)" in
    "example $CI_TAG (commit "*) ;;
    *) fail "example did not work after the printed fix" ;;
  esac
  case "$(example info --json)" in
    *'"channel":"npm"'*) ;;
    *) fail "info --json did not report channel npm" ;;
  esac
  [ "$(xmpl --version)" = "$(example --version)" ] || fail "xmpl --version differs from example --version"
  [ "$(xmpl info --json)" = "$(example info --json)" ] || fail "xmpl info --json differs from example info --json"
}

approve_builds() {
  use_pnpm_home pnpm-approve

  pnpm add -g "$TARBALL"
  pnpm approve-builds -g --all
  case "$(example --version)" in
    "example $CI_TAG (commit "*) ;;
    *) fail "example did not work after pnpm approve-builds" ;;
  esac
}

case ${1:-} in
  stage_mirror) stage_mirror ;;
  skipped_script_fix) skipped_script_fix ;;
  approve_builds) approve_builds ;;
  *)
    echo "usage: pnpm-e2e.sh <check>" >&2
    exit 2
    ;;
esac

#!/usr/bin/env bash
# End-to-end checks of the npm package against a local release mirror.
# Run from the workspace root after the dist and npm-tarball artifacts are downloaded.
# Usage: npm-e2e.sh <check>
# Needs CI_TAG, RUNNER_TEMP and RUNNER_OS. stage_mirror also needs GITHUB_ENV and exports TARBALL and EXAMPLE_DOWNLOAD_BASE_URL through it.
set -euo pipefail

fail() {
  echo "::error::$*"
  exit 1
}

use_prefix() {
  if [ "$RUNNER_OS" = Windows ]; then PATH="$(cygpath -u "$1"):$PATH"; else PATH="$1/bin:$PATH"; fi
}

# The mirror holds the archives directly, and the package checks them against the digests it was rendered with.
# A file URL from Node, because file://$GITHUB_WORKSPACE is not valid with Windows paths.
stage_mirror() {
  mkdir -p mirror
  cp dist/* mirror/
  url=$(node -p "require('node:url').pathToFileURL(require('node:path').resolve('mirror')).href")
  echo "EXAMPLE_DOWNLOAD_BASE_URL=$url" >>"$GITHUB_ENV"
  echo "TARBALL=./npm-tarball/scoutbin-example-${CI_TAG#v}.tgz" >>"$GITHUB_ENV"
}

version_and_info() {
  prefix="$RUNNER_TEMP/npm-global"
  use_prefix "$prefix"
  want_os=$(node -p "({ darwin: 'darwin', linux: 'linux', win32: 'windows' })[process.platform]")
  want_arch=$(node -p "({ x64: 'amd64', arm64: 'arm64' })[process.arch]")

  line=$(example --version)
  echo "$line"
  case "$line" in
    "example $CI_TAG (commit "*", built "*", $want_os/$want_arch)") ;;
    *) fail "example printed an unexpected version line" ;;
  esac

  info=$(example info --json)
  echo "$info"
  case "$info" in
    *'"channel":"npm"'*) ;;
    *) fail "info --json did not report channel npm" ;;
  esac
  case "$info" in
    *node_modules*) ;;
    *) fail "info --json did not report a path under node_modules" ;;
  esac
  case "$info" in
    *'example.exe"'*) ;;
    *) fail "info --json did not report a path ending in example.exe" ;;
  esac
  case "$info" in
    *'"version":"'"$CI_TAG"'"'*) ;;
    *) fail "info --json did not report version $CI_TAG" ;;
  esac

  [ "$(xmpl --version)" = "$line" ] || fail "xmpl --version differs from example --version"
  [ "$(xmpl info --json)" = "$info" ] || fail "xmpl info --json differs from example info --json"

  upgrade=$(example upgrade)
  echo "$upgrade"
  grep -qxF "  npm install -g @scoutbin/example@latest" <<<"$upgrade" ||
    fail "upgrade did not print the npm install command"

  rc=0
  example --version >/dev/null || rc=$?
  [ "$rc" -eq 0 ] || fail "example --version exited $rc, not 0"

  if [ "$RUNNER_OS" = Windows ]; then
    shim=$(sed 's/node_modules//gI' "$prefix/example.cmd")
    ! grep -qi node <<<"$shim" || fail "example.cmd goes through node"
  else
    target=$(node -p "require('node:fs').realpathSync(process.argv[1])" "$prefix/bin/example")
    case "$target" in
      */example.exe) ;;
      *) fail "the example bin resolves to $target, not example.exe" ;;
    esac
  fi
}

bad_checksum() {
  mirror="$RUNNER_TEMP/bad-mirror"
  mkdir -p "$mirror"
  cp dist/* "$mirror/"
  for archive in "$mirror"/example_*; do echo tampered >>"$archive"; done
  bad_url=$(node -p "require('node:url').pathToFileURL(process.argv[1]).href" "$mirror")

  prefix="$RUNNER_TEMP/npm-tampered"
  if EXAMPLE_DOWNLOAD_BASE_URL="$bad_url" npm install -g --prefix "$prefix" "$TARBALL" >"$RUNNER_TEMP/tampered.log" 2>&1; then
    fail "the install succeeded with wrong checksums"
  fi
  cat "$RUNNER_TEMP/tampered.log"
  grep -qF "checksum mismatch" "$RUNNER_TEMP/tampered.log" || fail "unexpected error message"
  pkg="$(npm root -g --prefix "$prefix")/@scoutbin/example"
  if [ -d "$pkg" ]; then
    tar -xzOf "$TARBALL" package/example.exe | cmp -s - "$pkg/example.exe" || fail "a failed install replaced the placeholder"
    if ls "$pkg"/example.exe.*.tmp >/dev/null 2>&1; then fail "a failed install left a temp file behind"; fi
  fi
}

without_install_scripts() {
  prefix="$RUNNER_TEMP/npm-noscripts"
  npm install -g --ignore-scripts --prefix "$prefix" "$TARBALL"
  root="$(npm root -g --prefix "$prefix")"
  use_prefix "$prefix"

  rc=0
  out=$(example --version 2>&1) || rc=$?
  echo "$out"
  if [ "$RUNNER_OS" = Windows ]; then
    [ "$rc" -ne 0 ] || fail "example exited 0 without the binary"
    node "$root/@scoutbin/example/install.js"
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
}

case ${1:-} in
  stage_mirror) stage_mirror ;;
  version_and_info) version_and_info ;;
  bad_checksum) bad_checksum ;;
  without_install_scripts) without_install_scripts ;;
  *)
    echo "usage: npm-e2e.sh <check>" >&2
    exit 2
    ;;
esac

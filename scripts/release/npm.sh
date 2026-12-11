#!/usr/bin/env bash
# Installs npm and publishes the rendered package.
# Usage: npm.sh install|publish|reconcile
# Environment: TAG, plus NPM_VERSION for install and DIST_TAG for publish.
set -euo pipefail

fail() { echo "::error::$1"; exit 1; }

package_name() { node -p "require('./dist/packages/npm/package.json').name"; }

install() {
  npm install -g "npm@$NPM_VERSION"
  node --version
  npm --version
}

publish() {
  local name version err found
  name=$(package_name)
  version=$(node -p "require('./dist/packages/npm/package.json').version")
  err=$(mktemp)
  if found=$(npm view "$name@$version" version 2>"$err"); then
    [ "$found" = "$version" ] || fail "npm view $name@$version printed '$found'."
    echo "$name@$version is already on npm. Nothing to publish."
  else
    grep -q 'npm error code E404' "$err" || {
      cat "$err" >&2
      fail "Could not look up $name@$version on npm."
    }
    npm publish ./dist/packages/npm --tag "$DIST_TAG"
  fi
}

reconcile() {
  local name err versions dist_tags changes tag_name target
  name=$(package_name)

  err=$(mktemp)
  if ! versions=$(npm view "$name" versions --json 2>"$err"); then
    grep -q 'npm error code E404' "$err" || {
      cat "$err" >&2
      fail "Could not read the versions of $name."
    }
    echo "$name is not listed on npm yet. Publish set the dist-tag."
    exit 0
  fi

  dist_tags=$(npm view "$name" dist-tags --json) || fail "Could not read the dist-tags of $name."
  changes=$(go tool spine dist-tags "$TAG" --versions "$versions" --dist-tags "$dist_tags") ||
    fail "Could not work out the dist-tag changes."
  if [ -z "$changes" ]; then
    echo "The dist-tags are up to date."
    exit 0
  fi
  while IFS="=" read -r tag_name target; do
    npm dist-tag add "$name@$target" "$tag_name" </dev/null
  done <<<"$changes"
}

case "${1:-}" in
  install) install ;;
  publish) publish ;;
  reconcile) reconcile ;;
  *) echo "usage: npm.sh install|publish|reconcile" >&2; exit 2 ;;
esac

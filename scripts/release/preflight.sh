#!/usr/bin/env bash
# Checks that must pass before a release publishes anything.
# Usage: preflight.sh homebrew-credentials|chocolatey-credentials|unpublished
# Environment: TAP_APP_CLIENT_ID and TAP_APP_PRIVATE_KEY, CHOCOLATEY_API_KEY, or TAG, GH_TOKEN and GH_REPO.
set -euo pipefail

homebrew_credentials() {
  [ -n "$TAP_APP_CLIENT_ID" ] || { echo "::error::The homebrew-tap-app-client-id input is not set"; exit 1; }
  [ -n "$TAP_APP_PRIVATE_KEY" ] || { echo "::error::The homebrew-tap-app-private-key secret is not set"; exit 1; }
}

chocolatey_credentials() {
  [ -n "$CHOCOLATEY_API_KEY" ] || { echo "::error::The chocolatey-api-key secret is not set"; exit 1; }
}

unpublished() {
  local published
  published=$(gh api --paginate "repos/$GH_REPO/releases" |
    jq -s --arg tag "$TAG" '[.[][] | select(.tag_name == $tag and .draft == false)] | length')
  if [ "$published" -gt 0 ]; then
    echo "::error::Release $TAG is already published. \"Re-run all jobs\" would rebuild different bytes. Use \"Re-run failed jobs\" on the original run to recover."
    exit 1
  fi
}

case "${1:-}" in
  homebrew-credentials) homebrew_credentials ;;
  chocolatey-credentials) chocolatey_credentials ;;
  unpublished) unpublished ;;
  *) echo "usage: preflight.sh homebrew-credentials|chocolatey-credentials|unpublished" >&2; exit 2 ;;
esac

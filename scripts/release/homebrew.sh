#!/usr/bin/env bash
# Publishes the rendered Homebrew formula to the tap.
# Usage: homebrew.sh split-tap|push
# Environment: TAP, and GITHUB_OUTPUT for split-tap, or GH_TOKEN, APP_SLUG, NAME for push.
set -euo pipefail

split_tap() {
  {
    echo "owner=${TAP%%/*}"
    echo "repository=${TAP#*/}"
  } >> "$GITHUB_OUTPUT"
}

push() {
  local formula rendered version bot bot_id attempt
  formula="$NAME.rb"
  rendered="dist/packages/homebrew/$formula"
  ruby -c "$rendered"
  version=$(sed -n 's/^  version "\(.*\)"$/\1/p' "$rendered")
  [ -n "$version" ] || { echo "::error::$rendered has no version line"; exit 1; }

  # The token reaches git through a credential helper, so it is never in the remote URL or on disk.
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0=credential.https://github.com.helper
  # The single quotes are deliberate: git's shell expands $GH_TOKEN when the helper runs, so it stays out of the config.
  # shellcheck disable=SC2016
  export GIT_CONFIG_VALUE_0='!f() { echo username=x-access-token; echo "password=$GH_TOKEN"; }; f'
  export GIT_TERMINAL_PROMPT=0

  git clone --branch main "https://github.com/$TAP.git" tap
  if grep -qx "  version \"$version\"" "tap/Formula/$formula" 2>/dev/null; then
    echo "The tap already has $NAME $version. Nothing to push."
    exit 0
  fi

  mkdir -p tap/Formula
  cp "$rendered" "tap/Formula/$formula"
  bot="${APP_SLUG}[bot]"
  bot_id=$(gh api "/users/$bot" --jq .id) || bot_id=""
  [ -n "$bot_id" ] || { echo "::error::The bot user lookup failed for app $APP_SLUG"; exit 1; }
  git -C tap config user.name "$bot"
  git -C tap config user.email "$bot_id+$bot@users.noreply.github.com"
  git -C tap add "Formula/$formula"
  git -C tap commit -m "$NAME $version"
  for attempt in 1 2 3 4 5; do
    git -C tap push origin HEAD:refs/heads/main && exit 0
    echo "The push was rejected (attempt $attempt). Rebasing onto the tap."
    sleep $((attempt * 2))
    git -C tap pull --rebase origin main
  done
  echo "::error::Could not push $NAME $version to $TAP."
  exit 1
}

case "${1:-}" in
  split-tap) split_tap ;;
  push) push ;;
  *) echo "usage: homebrew.sh split-tap|push" >&2; exit 2 ;;
esac

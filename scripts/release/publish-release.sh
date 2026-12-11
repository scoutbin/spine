#!/usr/bin/env bash
# Creates or completes the GitHub release for TAG from dist/, refusing to overwrite or alter published assets.
# Environment: TAG, PRERELEASE, COMMIT, NOTES, GH_TOKEN, GH_REPO, RUNNER_TEMP.
set -euo pipefail
export LC_ALL=C

(cd dist && sha256sum -c checksums.txt)

fail() { echo "::error::$1"; exit 1; }
in_list() {
  local item
  for item in "${@:2}"; do
    [ "$item" = "$1" ] && return 0
  done
  return 1
}
uploaded() {
  gh release view "$TAG" --json assets \
    --jq '.assets[] | select(.state == "uploaded") | .name' | sort
}

expected_names=$({ awk '{print $2}' dist/checksums.txt; echo checksums.txt; } | sort)
# shellcheck disable=SC2012
[ "$(ls -1 dist | sort)" = "$expected_names" ] ||
  fail "Files in dist/ differ from the archives listed in checksums.txt plus checksums.txt itself"
mapfile -t expected <<<"$expected_names"

case "$PRERELEASE" in
  true) release_flags=(--prerelease --latest=false) ;;
  false) release_flags=(--prerelease=false --latest) ;;
  *) fail "Unknown prerelease value '$PRERELEASE' for $TAG" ;;
esac

tagged=$(gh api "repos/$GH_REPO/commits/refs/tags/$TAG" --jq .sha)
[ "$tagged" = "$COMMIT" ] ||
  fail "Tag $TAG points at $tagged, not the built commit $COMMIT. The tag moved after the build."

matches=$(gh api --paginate "repos/$GH_REPO/releases" |
  jq -s --arg tag "$TAG" '[.[][] | select(.tag_name == $tag)]')
case "$(jq length <<<"$matches")" in
  0)
    notes_file="$RUNNER_TEMP/notes.md"
    printf '%s\n' "$NOTES" > "$notes_file"
    gh release create "$TAG" --draft --notes-file "$notes_file" --verify-tag "${release_flags[@]}"
    is_draft=true
    ;;
  1)
    is_draft=$(jq -r '.[0].draft' <<<"$matches")
    ;;
  *)
    fail "More than one release exists for $TAG"
    ;;
esac

if [ "$is_draft" = true ]; then
  # Drop half-uploaded assets left by a failed run so they are uploaded again.
  stale_names=$(gh release view "$TAG" --json assets \
    --jq '.assets[] | select(.state != "uploaded") | .name')
  if [ -n "$stale_names" ]; then
    while read -r name; do
      gh release delete-asset "$TAG" "$name" --yes
    done <<<"$stale_names"
  fi
fi

present_names=$(uploaded)
present=()
[ -z "$present_names" ] || mapfile -t present <<<"$present_names"
mkdir existing
for name in "${present[@]}"; do
  in_list "$name" "${expected[@]}" || fail "Release $TAG has unexpected asset $name"
  gh release download "$TAG" --pattern "$name" --dir existing
  if ! cmp -s "dist/$name" "existing/$name"; then
    sha256sum "dist/$name" "existing/$name"
    if [ "$is_draft" = true ]; then
      hint="The draft is stale. Delete the draft release and re-run."
    else
      hint="Use \"Re-run failed jobs\" on the original run."
    fi
    fail "Asset $name on release $TAG differs from this build. \"Re-run all jobs\" rebuilds different bytes. $hint Refusing to overwrite it."
  fi
done

missing=()
for name in "${expected[@]}"; do
  in_list "$name" "${present[@]}" || missing+=("dist/$name")
done

if [ "${#missing[@]}" -gt 0 ]; then
  [ "$is_draft" = true ] || fail "Published release $TAG is missing ${#missing[@]} asset(s). Refusing to modify a published release."
  gh release upload "$TAG" "${missing[@]}"
fi

[ "$(uploaded)" = "$(printf '%s\n' "${expected[@]}")" ] ||
  fail "Release $TAG does not hold exactly the expected assets"

if [ "$is_draft" = true ]; then
  gh release edit "$TAG" --draft=false "${release_flags[@]}"
fi
[ "$(gh release view "$TAG" --json isDraft --jq .isDraft)" = false ] ||
  fail "Release $TAG is still a draft"
[ "$(gh release view "$TAG" --json isPrerelease --jq .isPrerelease)" = "$PRERELEASE" ] ||
  fail "Release $TAG does not have the prerelease flag $PRERELEASE"
echo "Release $TAG is published with all ${#expected[@]} assets."

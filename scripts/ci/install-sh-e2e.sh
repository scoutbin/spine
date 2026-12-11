#!/usr/bin/env bash
# End-to-end checks of the generated install.sh against a local release mirror.
# Run from the workspace root after the dist and generated artifacts are downloaded.
# Usage: install-sh-e2e.sh <check>
# Needs CI_TAG and RUNNER_TEMP. The workflow sets EXAMPLE_DOWNLOAD_BASE_URL and EXAMPLE_NO_MODIFY_PATH.
set -euo pipefail

fail() {
  echo "::error::$*"
  exit 1
}

detect_host() {
  host_os=$(uname -s | tr '[:upper:]' '[:lower:]')
  case "$(uname -m)" in
    x86_64) host_arch=amd64 ;;
    aarch64 | arm64) host_arch=arm64 ;;
    *) fail "unexpected architecture $(uname -m)" ;;
  esac
}

stage_mirror() {
  mkdir -p "mirror/$CI_TAG"
  cp dist/* "mirror/$CI_TAG/"
}

install_and_info() {
  detect_host

  dir="$RUNNER_TEMP/ok"
  tmpdir="$RUNNER_TEMP/tmp-ok"
  mkdir -p "$tmpdir"
  TMPDIR="$tmpdir" EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh 2>"$RUNNER_TEMP/ok.err"
  cat "$RUNNER_TEMP/ok.err"
  grep -qF "warning: EXAMPLE_DOWNLOAD_BASE_URL is set" "$RUNNER_TEMP/ok.err" || fail "the mirror override did not warn"
  [ -z "$(ls -A "$tmpdir")" ] || fail "a successful install left temporary files behind"
  real=$(cd "$dir" && pwd -P)
  line=$("$dir/example" --version)
  echo "$line"
  case "$line" in
    "example $CI_TAG (commit "*", built "*", $host_os/$host_arch)") ;;
    *) fail "example printed an unexpected version line" ;;
  esac
  [ "$("$dir/example" info --json)" = "{\"path\":\"$real/example\",\"channel\":\"install.sh\",\"version\":\"$CI_TAG\"}" ] ||
    fail "info --json did not report channel install.sh and the resolved path"
  [ "$("$dir/xmpl" --version)" = "$line" ] || fail "xmpl --version differs from example --version"
  [ "$("$dir/xmpl" info --json)" = "$("$dir/example" info --json)" ] || fail "xmpl info --json differs from example info --json"
}

defaults_and_overrides() {
  mkdir -p "$RUNNER_TEMP/home"
  HOME="$RUNNER_TEMP/home" EXAMPLE_VERSION="$CI_TAG" sh generated/install.sh
  [ -x "$RUNNER_TEMP/home/.local/bin/example" ] || fail "default directory ~/.local/bin was not used"

  if EXAMPLE_VERSION=v9.9.9 EXAMPLE_INSTALL_DIR="$RUNNER_TEMP/pinned" sh generated/install.sh 2>"$RUNNER_TEMP/pinned.err"; then
    fail "an unknown EXAMPLE_VERSION installed"
  fi
  grep -qF v9.9.9 "$RUNNER_TEMP/pinned.err" || fail "EXAMPLE_VERSION was not the tag that was requested"
  [ ! -e "$RUNNER_TEMP/pinned" ] || fail "a failed install created its directory"

  if sh generated/install.sh 2>"$RUNNER_TEMP/unpinned.err"; then
    fail "install.sh ran against a mirror without EXAMPLE_VERSION"
  fi
  grep -qF "EXAMPLE_VERSION is required" "$RUNNER_TEMP/unpinned.err" || fail "missing EXAMPLE_VERSION message"
}

bad_checksums() {
  detect_host
  archive="example_${CI_TAG#v}_${host_os}_${host_arch}.tar.gz"

  for testcase in mismatch missing malformed; do
    mirror="$RUNNER_TEMP/bad-$testcase"
    mkdir -p "$mirror/$CI_TAG"
    cp dist/* "$mirror/$CI_TAG/"
    case "$testcase" in
      mismatch)
        awk -v a="$archive" '$2 == a { $1 = sprintf("%064d", 0) } { print $1 "  " $2 }' dist/checksums.txt >"$mirror/$CI_TAG/checksums.txt"
        want="checksum mismatch"
        ;;
      missing)
        grep -vF "$archive" dist/checksums.txt >"$mirror/$CI_TAG/checksums.txt"
        want="no line for $archive"
        ;;
      malformed)
        awk -v a="$archive" '$2 == a { $1 = substr($1, 1, 63) } { print $1 "  " $2 }' dist/checksums.txt >"$mirror/$CI_TAG/checksums.txt"
        want="malformed line for $archive"
        ;;
    esac

    dir="$RUNNER_TEMP/target-$testcase"
    tmpdir="$RUNNER_TEMP/tmp-$testcase"
    mkdir -p "$dir" "$tmpdir"
    echo old >"$dir/example"
    if TMPDIR="$tmpdir" EXAMPLE_DOWNLOAD_BASE_URL="file://$mirror" EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh 2>"$dir.err"; then
      fail "$testcase: install succeeded"
    fi
    cat "$dir.err"
    grep -qF "$want" "$dir.err" || fail "$testcase: unexpected error message"
    [ "$(cat "$dir/example")" = old ] || fail "$testcase: existing example was modified"
    [ "$(ls -A "$dir")" = example ] || fail "$testcase: install left files behind"
    [ -z "$(ls -A "$tmpdir")" ] || fail "$testcase: a failed install left temporary files behind"
  done

  mirror="$RUNNER_TEMP/bad-crlf"
  mkdir -p "$mirror/$CI_TAG"
  cp dist/* "$mirror/$CI_TAG/"
  awk '{ printf "%s\r\n", $0 }' dist/checksums.txt >"$mirror/$CI_TAG/checksums.txt"
  dir="$RUNNER_TEMP/target-crlf"
  tmpdir="$RUNNER_TEMP/tmp-crlf"
  mkdir -p "$tmpdir"
  TMPDIR="$tmpdir" EXAMPLE_DOWNLOAD_BASE_URL="file://$mirror" EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh ||
    fail "crlf: install with CRLF checksums failed"
  [ -x "$dir/example" ] || fail "crlf: example was not installed"
  [ -z "$(ls -A "$tmpdir")" ] || fail "crlf: a successful install left temporary files behind"
}

package_manager_dirs_refused() {
  refused() {
    if EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$1" sh generated/install.sh 2>"$RUNNER_TEMP/refused.err"; then
      fail "$1 was not refused"
    fi
    grep -qF "refusing to install" "$RUNNER_TEMP/refused.err" || fail "$1: unexpected error message"
  }

  for segment in Cellar Caskroom node_modules chocolatey CELLAR NODE_MODULES; do
    refused "$RUNNER_TEMP/managed/$segment/example/bin"
  done
  [ ! -e "$RUNNER_TEMP/managed" ] || fail "a refused install created directories"

  mkdir -p "$RUNNER_TEMP/real/node_modules/bin"
  ln -s "$RUNNER_TEMP/real/node_modules/bin" "$RUNNER_TEMP/via-link"
  refused "$RUNNER_TEMP/via-link"
  [ -z "$(ls -A "$RUNNER_TEMP/real/node_modules/bin")" ] || fail "a refused install wrote through a symlinked directory"

  mkdir -p "$RUNNER_TEMP/linked/bin"
  ln -s ../Cellar/example/0.0.0/bin/example "$RUNNER_TEMP/linked/bin/example"
  refused "$RUNNER_TEMP/linked/bin"
  [ "$(readlink "$RUNNER_TEMP/linked/bin/example")" = ../Cellar/example/0.0.0/bin/example ] || fail "a refused install changed the symlink"
}

directory_at_install_path_refused() {
  target="$RUNNER_TEMP/dir-target"
  mkdir -p "$target"
  for kind in directory symlink; do
    dir="$RUNNER_TEMP/dir-$kind"
    mkdir -p "$dir"
    case "$kind" in
      directory) mkdir "$dir/example" ;;
      symlink) ln -s "$target" "$dir/example" ;;
    esac
    if EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh 2>"$RUNNER_TEMP/dir.err"; then
      fail "$kind: install replaced a directory"
    fi
    cat "$RUNNER_TEMP/dir.err"
    grep -qF "is a directory or a symlink to one" "$RUNNER_TEMP/dir.err" || fail "$kind: unexpected error message"
    [ "$(ls -A "$dir")" = example ] || fail "$kind: install left files behind"
    [ -z "$(ls -A "$target")" ] || fail "$kind: the install wrote into the directory"
  done
}

windows_shells_refused() {
  mkdir -p "$RUNNER_TEMP/fakebin"
  printf '#!/bin/sh\necho MINGW64_NT-10.0\n' >"$RUNNER_TEMP/fakebin/uname"
  chmod +x "$RUNNER_TEMP/fakebin/uname"
  if PATH="$RUNNER_TEMP/fakebin:$PATH" EXAMPLE_VERSION="$CI_TAG" sh generated/install.sh 2>"$RUNNER_TEMP/msys.err"; then
    fail "install.sh ran in a Windows shell"
  fi
  grep -qF install.ps1 "$RUNNER_TEMP/msys.err" || fail "the refusal does not point at install.ps1"
  grep -qF npm "$RUNNER_TEMP/msys.err" || fail "the refusal does not point at npm"
}

piped_install() {
  dir="$RUNNER_TEMP/piped"
  # shellcheck disable=SC2002
  cat generated/install.sh | EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh
  case "$("$dir/example" --version)" in
    "example $CI_TAG (commit "*) ;;
    *) fail "piped install produced an unexpected version line" ;;
  esac
}

path_hint_and_shadow() {
  dir="$RUNNER_TEMP/path-dir"
  early="$RUNNER_TEMP/path-early"
  linked="$RUNNER_TEMP/path-linked"
  mkdir -p "$early" "$linked"
  printf '#!/bin/sh\n' >"$early/example"
  chmod +x "$early/example"

  run_install() {
    EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh 2>"$RUNNER_TEMP/path.err"
    cat "$RUNNER_TEMP/path.err"
  }

  run_install
  grep -qF "is not on your PATH" "$RUNNER_TEMP/path.err" || fail "missing the PATH hint"
  ! grep -qF "will shadow" "$RUNNER_TEMP/path.err" || fail "shadow warning without the directory on PATH"

  PATH="$early:$PATH" run_install
  grep -qF "is not on your PATH" "$RUNNER_TEMP/path.err" || fail "missing the PATH hint with an earlier example"
  ! grep -qF "will shadow" "$RUNNER_TEMP/path.err" || fail "shadow warning without the directory on PATH"

  PATH="$early:$dir:$PATH" run_install
  grep -qF "will shadow" "$RUNNER_TEMP/path.err" || fail "missing the shadow warning"
  ! grep -qF "is not on your PATH" "$RUNNER_TEMP/path.err" || fail "PATH hint with the directory on PATH"

  ln -s "$dir/example" "$linked/example"
  PATH="$linked:$dir:$PATH" run_install
  ! grep -qF "will shadow" "$RUNNER_TEMP/path.err" || fail "shadow warning for a symlink to the installed example"
}

install_apt_shells() {
  for attempt in 1 2 3; do
    sudo apt-get update && sudo apt-get install -y zsh fish && return 0
    echo "apt-get failed (attempt $attempt)."
    sleep $((attempt * 5))
  done
  echo "::error::Could not install zsh and fish."
  return 1
}

shell_profile() {
  unset EXAMPLE_NO_MODIFY_PATH ZDOTDIR XDG_CONFIG_HOME
  marker="# added by example install.sh"

  install_in() {
    home=$1
    shift
    rc=0
    env HOME="$home" EXAMPLE_VERSION="$CI_TAG" "$@" sh generated/install.sh 2>"$RUNNER_TEMP/profile.err" </dev/null || rc=$?
    cat "$RUNNER_TEMP/profile.err"
    return "$rc"
  }
  files_in() { find "$1" -type f | sort; }

  # setup: none, nonl (profile exists without a final newline), symlink (profile is a
  # symlink), zdotdir, xdg, or pre:<file> (that file exists first). On bash, expected is
  # bash:<file macOS writes>; Linux always writes .bashrc.
  while IFS='|' read -r shell runner subdir setup expected; do
    home=$(mktemp -d "$RUNNER_TEMP/profile-home.XXXXXX")
    dir="$RUNNER_TEMP/profile dirs/$subdir"
    label="SHELL=$shell dir=$subdir setup=$setup"
    case $expected in
      bash:*) if [ "$(uname -s)" = Darwin ]; then expected=${expected#bash:}; else expected=.bashrc; fi ;;
    esac
    file="$home/$expected"
    content=$file
    premade=
    zdotdir=
    xdg=
    case $setup in
      zdotdir) zdotdir="$home/zdot" ;;
      xdg) xdg="$home/xdg" ;;
      nonl)
        premade=$file
        printf '# mine' >"$file"
        ;;
      symlink)
        content="$home/real-profile"
        premade=$content
        printf '# mine\n' >"$content"
        ln -s "$content" "$file"
        ;;
      pre:*)
        premade="$home/${setup#pre:}"
        printf '# mine\n' >"$premade"
        ;;
    esac
    before=$(files_in "$home")

    run_case() { install_in "$home" SHELL="$shell" ZDOTDIR="$zdotdir" XDG_CONFIG_HOME="$xdg" EXAMPLE_INSTALL_DIR="$dir"; }
    run_case || fail "$label: install failed"
    [ "$(files_in "$home")" = "$(printf '%s\n%s\n' "$before" "$content" | grep . | sort -u)" ] || fail "$label: expected only $content to be added"
    [ "$setup" != symlink ] || [ -L "$file" ] || fail "$label: the symlinked profile was replaced"
    [ "$premade" != "$content" ] || [ "$(head -n 1 "$content")" = "# mine" ] || fail "$label: the existing profile content was not preserved"
    grep -qF "Added $dir to your PATH in $file" "$RUNNER_TEMP/profile.err" || fail "$label: missing the changed-file message"
    grep -qF "Open a new terminal" "$RUNNER_TEMP/profile.err" || fail "$label: missing the use-it-now message"
    ! grep -qF "is not on your PATH" "$RUNNER_TEMP/profile.err" || fail "$label: printed the hint after editing the profile"

    run_case || fail "$label: second install failed"
    [ "$(grep -cxF "$marker" "$content")" -eq 1 ] || fail "$label: the marker is not there exactly once"
    [ "$(grep -cF "$dir" "$content")" -eq 1 ] || fail "$label: the directory is not there exactly once"
    grep -qF "already adds $dir" "$RUNNER_TEMP/profile.err" || fail "$label: missing the already-added message"

    if command -v "$runner" >/dev/null 2>&1; then
      # shellcheck disable=SC2016
      case $runner in
        fish) got=$(F="$file" fish -c 'source $F; string join : $PATH') ;;
        *) got=$(F="$file" "$runner" -c '. "$F"; printf %s "$PATH"') ;;
      esac
      case ":$got:" in
        *":$dir:"*) ;;
        *) fail "$label: sourcing $file in $runner did not put the directory on PATH" ;;
      esac
    elif [ "$runner" = fish ] && [ "$(uname -s)" = Darwin ]; then
      echo "fish is not installed, skipped sourcing $file"
    else
      fail "$label: $runner is not installed"
    fi
  done <<'EOF'
/bin/zsh|zsh|bin|none|.zshrc
/bin/zsh|zsh|with space/bin|none|.zshrc
zsh|zsh|bin|none|.zshrc
/bin/zsh|zsh|bin|nonl|.zshrc
/bin/zsh|zsh|bin|symlink|.zshrc
/bin/zsh|zsh|bin|zdotdir|zdot/.zshrc
/bin/bash|bash|bin|none|bash:.bash_profile
/bin/bash|bash|with space/bin|none|bash:.bash_profile
bash|bash|bin|none|bash:.bash_profile
/bin/bash|bash|bin|pre:.profile|bash:.profile
/bin/bash|bash|bin|pre:.bash_login|bash:.bash_login
/usr/bin/fish|fish|bin|none|.config/fish/conf.d/example.fish
/usr/bin/fish|fish|with space/bin|none|.config/fish/conf.d/example.fish
/usr/bin/fish|fish|bin|xdg|xdg/fish/conf.d/example.fish
/bin/sh|sh|bin|none|.profile
/bin/sh|sh|with space/bin|none|.profile
/bin/dash|sh|bin|none|.profile
|sh|bin|none|.profile
EOF

  # No profile edit: shells without a rule, a quote in the directory, directory already on PATH.
  while IFS='|' read -r shell subdir pathmode hint; do
    home=$(mktemp -d "$RUNNER_TEMP/profile-home.XXXXXX")
    dir="$RUNNER_TEMP/profile dirs/$subdir"
    label="SHELL=$shell dir=$subdir path=$pathmode"
    case $pathmode in
      exact) path="$dir:$PATH" ;;
      slash) path="$dir/:$PATH" ;;
      *) path=$PATH ;;
    esac
    install_in "$home" SHELL="$shell" EXAMPLE_INSTALL_DIR="$dir" PATH="$path" || fail "$label: install failed"
    [ -z "$(files_in "$home")" ] || fail "$label: a profile was written"
    ! grep -qF "Added" "$RUNNER_TEMP/profile.err" || fail "$label: reported a profile edit"
    if [ "$hint" = yes ]; then
      grep -qF "$dir is not on your PATH" "$RUNNER_TEMP/profile.err" || fail "$label: missing the PATH hint"
    else
      ! grep -qF "is not on your PATH" "$RUNNER_TEMP/profile.err" || fail "$label: printed the PATH hint"
    fi
  done <<'EOF'
/bin/tcsh|bin|none|yes
/usr/bin/nu|bin|none|yes
/bin/zsh|it's/bin|none|yes
/bin/zsh|bin|exact|no
/bin/zsh|bin|slash|no
EOF

  home=$(mktemp -d "$RUNNER_TEMP/profile-home.XXXXXX")
  dir="$RUNNER_TEMP/profile-optout"
  install_in "$home" SHELL=/bin/zsh EXAMPLE_INSTALL_DIR="$dir" EXAMPLE_NO_MODIFY_PATH=1 || fail "opt-out: install failed"
  [ -z "$(files_in "$home")" ] || fail "opt-out: a profile was written"
  grep -qF "$dir is not on your PATH" "$RUNNER_TEMP/profile.err" || fail "opt-out: missing the PATH hint"

  mkdir "$home/.profile"
  install_in "$home" SHELL=/bin/sh EXAMPLE_INSTALL_DIR="$dir" || fail "unwritable profile: the install failed"
  grep -qF "$dir is not on your PATH" "$RUNNER_TEMP/profile.err" || fail "unwritable profile: missing the PATH hint"
}

unsupported_mirror_schemes() {
  for url in http://example.invalid/mirror ftp://example.invalid/mirror "$RUNNER_TEMP/mirror"; do
    dir="$RUNNER_TEMP/scheme-target"
    if EXAMPLE_DOWNLOAD_BASE_URL="$url" EXAMPLE_VERSION="$CI_TAG" EXAMPLE_INSTALL_DIR="$dir" sh generated/install.sh 2>"$RUNNER_TEMP/scheme.err"; then
      fail "$url was accepted as a mirror"
    fi
    cat "$RUNNER_TEMP/scheme.err"
    grep -qF "must start with https:// or file://" "$RUNNER_TEMP/scheme.err" || fail "$url: unexpected error message"
    [ ! -e "$dir" ] || fail "$url: a rejected mirror created the install directory"
  done
}

track_selection() {
  unset EXAMPLE_DOWNLOAD_BASE_URL
  detect_host

  # A stand-in for the downloader that serves the GitHub API and the release
  # assets from fixtures, so the real URLs and the default (non-mirror) path run.
  stub="$RUNNER_TEMP/track"
  mkdir -p "$stub/bin"
  cat >"$stub/bin/curl" <<'EOF'
#!/bin/sh
out=
url=
while [ $# -gt 0 ]; do
  case $1 in
    -o) out=$2; shift ;;
    https://*) url=$1 ;;
  esac
  shift
done
echo "$url" >>"$STUB_LOG"
case $url in
  https://api.github.com/repos/*/releases/latest) printf '{\n  "tag_name": "%s"\n}\n' "$STUB_LATEST" >"$out" ;;
  https://api.github.com/repos/*/releases\?*) cp "$STUB_RELEASES" "$out" ;;
  https://github.com/*/releases/download/*) cp "$STUB_MIRROR/${url#*/releases/download/}" "$out" ;;
  *) echo "stub: unexpected URL $url" >&2; exit 1 ;;
esac
EOF
  chmod +x "$stub/bin/curl"

  # Every release is the CI build under another tag, so only the tag differs.
  stage_tag() {
    mkdir -p "$stub/mirror/$1"
    cp "dist/example_${CI_TAG#v}_${host_os}_${host_arch}.tar.gz" "$stub/mirror/$1/example_${1#v}_${host_os}_${host_arch}.tar.gz"
    sed "s/example_${CI_TAG#v}_/example_${1#v}_/" dist/checksums.txt >"$stub/mirror/$1/checksums.txt"
  }
  for tag in v1.0.0 v1.5.0 v1.10.0 v1.2.0-rc.1 v1.3.0-beta.10 v1.4.0-alpha.2 "$CI_TAG"; do stage_tag "$tag"; done

  # tag:draft pairs. Every body holds an escaped copy of a release that must not be read.
  write_releases() {
    n=0
    echo '['
    for pair in "$@"; do
      [ "$n" -eq 0 ] || echo ','
      n=1
      printf '  {\n    "tag_name": "%s",\n    "draft": %s,\n    "body": "{\\"tag_name\\": \\"v9.9.9\\", \\"draft\\": false}"\n  }' "${pair%:*}" "${pair#*:}"
    done
    echo
    echo ']'
  }

  install_track() {
    dir=$(mktemp -d "$RUNNER_TEMP/track-dir.XXXXXX")
    : >"$stub/log"
    env PATH="$stub/bin:$PATH" STUB_LOG="$stub/log" STUB_LATEST=v1.5.0 STUB_RELEASES="$stub/releases.json" STUB_MIRROR="$stub/mirror" \
      EXAMPLE_INSTALL_DIR="$dir" "$@" sh generated/install.sh >"$stub/out" 2>"$stub/err" </dev/null
  }

  noise="v1.2.0-rc.0:false vfoo:false v9.9.9-ci:false"
  while IFS='|' read -r track releases want; do
    for layout in pretty compact crlf; do
      # shellcheck disable=SC2086
      write_releases $releases $noise | case $layout in
        compact) tr -d '\n ' ;;
        crlf) awk '{ printf "%s\r\n", $0 }' ;;
        *) cat ;;
      esac >"$stub/releases.json"
      install_track EXAMPLE_TRACK="$track" || { cat "$stub/err"; fail "$track $layout: install failed"; }
      [ "$(cat "$stub/out")" = "Installed example $want to $dir" ] || { cat "$stub/out"; fail "$track $layout: expected $want"; }
      real=$(cd "$dir" && pwd -P)
      [ "$("$dir/example" info --json)" = "{\"path\":\"$real/example\",\"channel\":\"install.sh\",\"version\":\"$CI_TAG\"}" ] ||
        fail "$track $layout $want: info --json did not report channel install.sh"
    done
  done <<'EOF'
beta|v1.2.0-beta.1:false v1.2.0-rc.1:false v1.5.0:false v1.0.0:false|v1.5.0
beta|v1.0.0:false v1.2.0-beta.1:false v1.2.0-rc.1:false|v1.2.0-rc.1
beta|v1.3.0-beta.9:false v1.3.0-beta.10:false v1.3.0-beta.2:false|v1.3.0-beta.10
alpha|v1.4.0-alpha.1:false v1.4.0-alpha.2:false v1.3.0-beta.10:false|v1.4.0-alpha.2
alpha|v1.3.0-alpha.7:false v1.3.0-beta.10:false|v1.3.0-beta.10
rc|v1.2.0-rc.1:false v1.3.0-beta.10:false v1.2.0-alpha.4:false|v1.2.0-rc.1
rc|v1.2.0-rc.1:false v1.5.0:false v1.4.0-alpha.2:false|v1.5.0
EOF

  write_releases v1.0.0:false v1.2.0-rc.1:false >"$stub/releases.json"
  install_track || fail "the default track failed"
  grep -qF "Installed example v1.5.0 to" "$stub/out" || fail "the default track did not use releases/latest"
  grep -qF "/releases/latest" "$stub/log" || fail "the default track did not ask for the latest release"
  ! grep -qF "/releases?" "$stub/log" || fail "the default track read the releases list"

  install_track EXAMPLE_TRACK=beta EXAMPLE_VERSION="$CI_TAG" || fail "EXAMPLE_VERSION with EXAMPLE_TRACK failed"
  grep -qF "Installed example $CI_TAG to" "$stub/out" || fail "EXAMPLE_VERSION did not win over EXAMPLE_TRACK"
  ! grep -qF api.github.com "$stub/log" || fail "EXAMPLE_VERSION still queried the API"

  # A draft flag that comes before its tag_name still belongs to that release.
  printf '[{"draft":true,"tag_name":"v1.5.0"},{"draft":false,"tag_name":"v1.0.0"}]' >"$stub/releases.json"
  install_track EXAMPLE_TRACK=beta || { cat "$stub/err"; fail "draft before tag_name: install failed"; }
  grep -qF "Installed example v1.0.0 to" "$stub/out" || fail "a draft before its tag_name was attached to the wrong release"

  write_releases v9.9.9-alpha.1:true vfoo:false >"$stub/releases.json"
  if install_track EXAMPLE_TRACK=beta; then fail "a list with only drafts and unparseable tags installed"; fi
  grep -qF "no release found on the beta track" "$stub/err" || fail "missing the no-release message"

  if install_track EXAMPLE_TRACK=Beta; then fail "an unknown track installed"; fi
  cat "$stub/err"
  grep -qF "EXAMPLE_TRACK must be one of stable, alpha, beta or rc, got: Beta" "$stub/err" || fail "unexpected unknown-track message"
}

case ${1:-} in
  stage_mirror) stage_mirror ;;
  install_and_info) install_and_info ;;
  defaults_and_overrides) defaults_and_overrides ;;
  bad_checksums) bad_checksums ;;
  package_manager_dirs_refused) package_manager_dirs_refused ;;
  directory_at_install_path_refused) directory_at_install_path_refused ;;
  windows_shells_refused) windows_shells_refused ;;
  piped_install) piped_install ;;
  path_hint_and_shadow) path_hint_and_shadow ;;
  install_apt_shells) install_apt_shells ;;
  shell_profile) shell_profile ;;
  unsupported_mirror_schemes) unsupported_mirror_schemes ;;
  track_selection) track_selection ;;
  *)
    echo "usage: install-sh-e2e.sh <check>" >&2
    exit 2
    ;;
esac

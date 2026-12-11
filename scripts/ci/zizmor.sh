#!/bin/sh
# Installs a checksum-verified zizmor and audits the workflows of the current
# repository with the shared config. Linux x86-64 only. Online audits read
# GH_TOKEN when it is set.
set -eu

version=1.33.1
# sha256 of the archive, from the release asset digest.
sha256=3e6a301c7a820a2501915f5a9de8c0486da82bdec7965f068477538a98743d43

dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/zizmor.XXXXXX")
archive="zizmor-x86_64-unknown-linux-gnu.tar.gz"

curl -fsSL --proto '=https' --tlsv1.2 -o "$dir/$archive" \
  "https://github.com/zizmorcore/zizmor/releases/download/v${version}/$archive"
echo "$sha256  $archive" | (cd "$dir" && sha256sum -c -)
tar -xzf "$dir/$archive" -C "$dir" zizmor

"$dir/zizmor" --color=always --config "$(dirname "$0")/zizmor.yml" -- .github/workflows

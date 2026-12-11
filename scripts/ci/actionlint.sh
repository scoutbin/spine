#!/bin/sh
# Installs a checksum-verified actionlint and lints the workflows of the
# current repository. Linux x86-64 only. Uses the shellcheck on the runner.
set -eu

version=1.7.12
# sha256 of the archive, from the checksums file of the release.
sha256=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8

dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/actionlint.XXXXXX")
archive="actionlint_${version}_linux_amd64.tar.gz"

curl -fsSL --proto '=https' --tlsv1.2 -o "$dir/$archive" \
  "https://github.com/rhysd/actionlint/releases/download/v${version}/$archive"
echo "$sha256  $archive" | (cd "$dir" && sha256sum -c -)
tar -xzf "$dir/$archive" -C "$dir" actionlint

"$dir/actionlint" -color

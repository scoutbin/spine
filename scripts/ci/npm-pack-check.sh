#!/bin/sh
# Packs the rendered npm package into pack/ and fails unless the tarball holds exactly the expected files.
# Run from the workspace root after package npm has rendered packages/npm.
set -eu

mkdir pack
tarball=$(npm pack ./packages/npm --pack-destination pack --silent)
want=$(printf 'package/%s\n' LICENSE README.md example.exe install.js package.json)
got=$(tar -tzf "pack/$tarball" | LC_ALL=C sort)
if [ "$got" != "$want" ]; then
  echo "::error::The tarball holds the wrong files:"
  echo "$got"
  exit 1
fi

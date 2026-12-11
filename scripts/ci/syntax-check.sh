#!/bin/sh
# Syntax-checks the rendered install.sh, npm and Homebrew packages and the action manifest.
# Run from the workspace root after gen and package have rendered them.
set -eu

sh -n generated/install.sh
node --check packages/npm/install.js
sh -n packages/npm/example.exe
shellcheck -s sh packages/npm/example.exe
ruby -c packages/homebrew/example.rb
ruby -ryaml -e 'YAML.load_file(ARGV.fetch(0))' generated/action.yml

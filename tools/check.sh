#!/usr/bin/env bash
# Check the same commit and payload that would go into a release.
set -euo pipefail

cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT

python3 tools/dependencies.py status
python3 tools/build.py --ref HEAD --distribution --package kindle.zip --output "$temp/first"
TZ=Pacific/Honolulu python3 tools/build.py --ref HEAD --distribution --package kindle.zip --output "$temp/second"
cmp "$temp/first/kindle.zip" "$temp/second/kindle.zip"
(cd "$temp/first" && shasum -a 256 -c SHA256SUMS && unzip -tq kindle.zip)
unzip -q "$temp/first/kindle.zip" -d "$temp/install"

find "$temp/install/koreader/patches" "$temp/install/koreader/plugins/koassistant.koplugin" \
    "$temp/install/optional-plugins" -name '*.lua' -print0 |
    while IFS= read -r -d '' file; do
        luajit -b "$file" "$temp/compiled"
    done
luajit -b "$temp/install/koreader/plugins/vocabbuilder.koplugin/main.lua" "$temp/compiled"
echo "Lua syntax and repeatable packaging verified"

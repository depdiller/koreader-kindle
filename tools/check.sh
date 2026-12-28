#!/usr/bin/env bash
# Check the same commit and payload that would go into a release.
set -euo pipefail

output=
if [[ $# -eq 1 && $1 == --core ]]; then
    output=core
elif [[ $# -eq 2 && $1 == --output && -n $2 ]]; then
    output_directory=$(cd -- "$(dirname -- "$2")" && pwd)
    output="$output_directory/$(basename -- "$2")"
elif [[ $# -ne 0 ]]; then
    echo "Usage: $0 [--core | --output NEW_DIRECTORY]" >&2
    exit 2
fi

cd "$(dirname "$0")/.."
python3 -B tools/check_module_boundaries.py
for contract in tools/test-*-contract.lua tools/test-kh1-*.lua; do
    luajit "$contract"
done
luajit tools/test-action-rows.lua
luajit tools/test-action-anchors.lua
if [[ $output == core ]]; then exit 0; fi

temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export KINDLEHF_ROLLBACK_CACHE=${KINDLEHF_ROLLBACK_CACHE:-$temp/rollback}

python3 tools/dependencies.py status
TZ=UTC python3 tools/build.py --ref HEAD --distribution --package kindle.zip --output "$temp/first"
TZ=Pacific/Honolulu python3 tools/build.py --ref HEAD --distribution --package kindle.zip --output "$temp/second"
cmp "$temp/first/kindle.zip" "$temp/second/kindle.zip"
(cd "$temp/first" && shasum -a 256 -c SHA256SUMS && unzip -tq kindle.zip)
unzip -q "$temp/first/kindle.zip" -d "$temp/install"
python3 tools/test-kual-update.py "$temp/first/kindle.zip"
python3 -B tools/test-rollback.py
python3 -B tools/test-rollback-install.py "$temp/first/kindle.zip"

{
    find "$temp/install/koreader/patches" "$temp/install/koreader/plugins/koassistant.koplugin" \
        "$temp/install/optional-plugins" -name '*.lua' -print0 || exit 1
    printf '%s\0' "$temp/install/koreader/plugins/vocabbuilder.koplugin/"{main,db}.lua
    printf '%s\0' "$temp/install/koreader/frontend/apps/cloudstorage/"{cloudstorage,dropbox,webdav,syncservice,webdavapi,dropboxapi}.lua
    printf '%s\0' "$temp/install/koreader/frontend/ui/otamanager.lua"
} | luajit tools/test-lua-sources.lua
sh -n "$temp/install/koreader/koreader.sh"
sh -n "$temp/install/extensions/koreader/bin/koreader-ext.sh"
luajit tools/test-scroll-reset.lua
luajit tools/test-locked-pdf-release.lua
luajit tools/test-pdf-write-block.lua "$temp/install/koreader"
luajit tools/test-dialog-ownership.lua --packaged "$temp/install/koreader"
luajit tools/test-assistant-compose-contract.lua --packaged "$temp/install/koreader"
luajit tools/test-assistant-selection-contract.lua --packaged "$temp/install/koreader"
luajit tools/test-reading-adapter.lua
luajit tools/test-action-layout-compat.lua "$temp/install/koreader" > "$temp/installed-rows.tsv"
python3 -B tools/ui/row_allocations.py "$temp/first/kindle.zip" > "$temp/replayed-rows.tsv"
cmp "$temp/installed-rows.tsv" "$temp/replayed-rows.tsv"
mkdir -p "$temp/module-bootstrap/patches/kindlehf/"{vocabulary,ui}
luajit tools/test-module-bootstrap.lua "$temp/install/koreader" "$temp/module-bootstrap"
luajit tools/test-ffi-subprocess.lua "$temp/install/koreader/ffi/util.lua" "$temp/install/koreader/frontend/util.lua"
mkdir "$temp/assistant-storage"
luajit tools/test-koassistant-storage.lua "$temp/install/koreader/frontend" \
    "$temp/install/koreader/plugins/koassistant.koplugin" "$temp/assistant-storage"
mkdir "$temp/assistant-action-ids"
luajit tools/test-koassistant-action-ids.lua "$temp/install/koreader/frontend" \
    "$temp/install/koreader/plugins/koassistant.koplugin" "$temp/assistant-action-ids"
luajit tools/test-vocab-queries.lua "$temp/install/koreader" "$temp/vocab-queries.sqlite3"
# Replay the isolated archive imports before starting any expensive UI jobs.
# The final evidence step also compares the traces with the released ZIP.
python3 -B tools/check_vocab_reads.py --check-archive "$temp/first/kindle.zip"
# CI reuses the already verified release for the mixed-client sync cases.
if [[ -n ${KINDLEHF_VOCAB_V2_PEER_ZIP:-} ]]; then
    unzip -q "$KINDLEHF_VOCAB_V2_PEER_ZIP" 'koreader/*' -d "$temp/peer"
    export KINDLEHF_VOCAB_V2_PEER="$temp/peer/koreader"
fi
mkdir "$temp/vocab-sync"
luajit tools/test-vocab-sync.lua "$temp/install/koreader" "$temp/vocab-sync"
if [[ -n "$output" ]]; then
    mkdir -- "$output"
    cp "$temp/first/kindle.zip" "$temp/first/SHA256SUMS" "$output/"
    cp "$temp/second/kindle.zip" "$output/repeat-kindle.zip"
fi
echo "Lua syntax and repeatable packaging verified"

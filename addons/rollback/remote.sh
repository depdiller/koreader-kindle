# Only the two packaged menu digests are interchangeable. Keep the ZIP
# identity in the header and record the actual installed menu in the manifest.
map_menu() {
    LC_ALL=C awk -v old="$2" -v new="$3" '
        $0 == old "  extensions/koreader/menu.json" { print new "  " $2; next }
        { print }
    ' "$1"
}

check_contract() {
    protected_files > "$stage/contract" || return 1
    map_menu "$1" "$integrated_menu" "$original_menu" > "$stage/check-menu" || return 1
    LC_ALL=C awk -v ref="$stage/contract" '
        FILENAME==ref { required[$2]=$1; next }
        $2 in required { if (required[$2]!=$1) exit 1; delete required[$2]; next }
        /^.*  extensions\// || $2 ~ /^koreader\/patches\/kindlehf\/vocabulary\/storage\// { exit 1 }
        END { for (file in required) exit 1 }
    ' "$stage/contract" "$stage/check-menu"
}

# For newer releases we cannot assume that files common to the offline
# profiles are also common to the current installation. Obtain a full base.
remote_payload() {
    remote_version=$target
    if [ "$target" -le 40 ]; then
        remote_version=40
        expected=$(awk '$1==40 {print $4}' "$stage/index")
    else
        expected=$(awk -v v="$target" '$1==v {print $2}' "$stage/published")
    fi
    [ -n "$expected" ] || return 1
    package=koreader-kindlehf-v2025.10-$remote_version.zip
    url=https://github.com/depdiller/koreader-kindle/releases/download/kindlehf-2025.10-$remote_version
    download "$url/SHA256SUMS" "$stage/remote.sum"
    [ "$(release_checksum "$stage/remote.sum")" = "$package" ] &&
        [ "$(cat "$stage/remote.sum")" = "$expected  $package" ] || return 1
    archive=$stage/$package
    download "$url/$package" "$archive"
    [ "$(digest "$archive")" = "$expected" ] && unpack_release &&
        check_contract "$stage/payload/$manifest" || return 1
    cat "$stage/remote.sum" "$stage/payload/$manifest" > "$stage/target.state"
}

load_target() {
    if [ "$source_version" -gt 40 ]; then
        remote_payload || stop 'Cannot verify the release or its sync compatibility.'
    fi
    if [ "$target" -le 40 ]; then
        cp "$bin/v3-$target.zip" "$stage/change.zip" &&
            [ "$(digest "$stage/change.zip")" = "$expected_hash" ] ||
            stop 'Damaged rollback kit. Copy it again over USB.'
        unzip -oq "$stage/change.zip" -d "$stage" ||
            stop 'Cannot unpack rollback files. Check free space.'
    fi
    # Preserve the integrated action across online and offline downgrades.
    # USB-only legacy installations keep their stock menu and separate kit.
    if grep -Fxq "$integrated_menu  extensions/koreader/menu.json" "$stage/before"; then
        map_menu "$stage/target.state" "$original_menu" "$integrated_menu" > "$stage/retained" &&
            mv "$stage/retained" "$stage/target.state" || return 1
    fi
    sed '1d' "$stage/target.state" > "$stage/after" || return 1
    LC_ALL=C awk -v before="$stage/before" '
        FILENAME==before { original[$2]=$1; spelling[tolower($2)]=$2; next }
        tolower($2) in spelling && spelling[tolower($2)]!=$2 { exit 1 }
        {
            if (!($2 in original) || original[$2]!=$1) print (($2 in original)?original[$2]:"-"), $1, $2
            delete original[$2]
        }
        END { for (path in original) print original[path], "-", path }
    ' "$stage/before" "$stage/after" > "$stage/plan" || return 1
    LC_ALL=C sort -k 3 "$stage/plan" > "$stage/sorted" && mv "$stage/sorted" "$stage/plan" &&
        [ -s "$stage/plan" ] && ! grep -q ' extensions/' "$stage/plan"
}

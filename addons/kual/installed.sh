read_install_manifest() {
    sed '1d' "$1" > "$2" && [ -s "$2" ] &&
        manifest_paths "$2" > "$stage/installed-paths" && validate_paths "$stage/installed-paths" 0
}

matches_manual_rollback() {
    read_install_manifest "$storage/$manual_state" "$stage/manual" || return 1
    # A stale USB record can survive Wi-Fi updates. Check one file that
    # distinguishes the releases before hashing all files from the USB record.
    sample=$(LC_ALL=C awk -v wifi="$stage/previous" '
        FILENAME == wifi { previous[$2] = $1; next }
        $2 in previous && previous[$2] != $1 { print; exit }
    ' "$stage/previous" "$stage/manual") || return 1
    [ -n "$sample" ] && (
        cd "$storage" &&
            printf '%s\n' "$sample" | sha256sum -c - >/dev/null 2>&1 &&
            sha256sum -c "$stage/manual" >/dev/null 2>&1
    )
}

read_install_state() {
    : > "$stage/previous" || return 1
    file_destination "$state" && file_destination "$manual_state" || return 1
    installed_record=
    manual_package=
    if [ -f "$storage/$state" ]; then
        installed_record=$storage/$state
        IFS= read -r previous_release < "$installed_record" || return 1
        previous_package=$(printf '%s\n' "$previous_release" | release_checksum -) || return 1
    fi
    if [ -f "$storage/$manual_state" ]; then
        # A newer USB installation supersedes an earlier update over Wi-Fi.
        IFS= read -r manual_release < "$storage/$manual_state" || return 1
        manual_package=$(printf '%s\n' "$manual_release" | release_checksum -) || return 1
        if [ -z "$previous_package" ] || release_is_older "$previous_package" "$manual_package"; then
            installed_record=$storage/$manual_state
            previous_release=$manual_release
            previous_package=$manual_package
        fi
    fi
    if [ -n "$installed_record" ]; then
        read_install_manifest "$installed_record" "$stage/previous" || return 1
    fi
    if [ "$installed_record" = "$storage/$state" ] && [ -n "$manual_package" ] &&
        release_is_older "$manual_package" "$previous_package" && matches_manual_rollback; then
        mv -f "$stage/manual" "$stage/previous" || return 1
        previous_release=$manual_release
        previous_package=$manual_package
    fi
}

# Releases copied before the USB instructions included a release record can adopt
# exact packaged files. Verify a pinned archive once and cache only its manifest.
matches_untracked_release() {
    [ ! -f "$storage/$state" ] && [ ! -f "$storage/$manual_state" ] || return 1
    bootstrap_path=$1
    bootstrap_hash=$2
    while read -r known_version known_hash; do
        known_zip=koreader-kindlehf-v$known_version.zip
        release_is_older "$known_zip" "$package" || continue
        known_manifest=$stage/$known_version.sha256
        if [ ! -f "$known_manifest" ]; then
            say "Checking files from KOReader $known_version..."
            download "$releases/download/kindlehf-$known_version/$known_zip" "$stage/$known_zip"
            printf '%s  %s\n' "$known_hash" "$known_zip" > "$stage/known.sum" || return 1
            (cd "$stage" && sha256sum -c known.sum >/dev/null) || return 1
            unzip -p "$stage/$known_zip" "$manifest" > "$known_manifest" || return 1
            rm -f "$stage/$known_zip" || return 1
        fi
        grep -Fxq "$bootstrap_hash  $bootstrap_path" "$known_manifest" && return 0
    done <<'KNOWN_RELEASES'
2025.10-7 bfc6fc13ebcca3193e178cc318f4ea531cf95076666408e8201d8e31ac8dc16e
2025.10-6 400394bcfffb2ed882fc28baf4b87d3f6956a79d497538b295d1bc52bc1a0efc
2025.10-5 ac373ba56d39108840896c600eda8f06b9a98f9097deac69fa003a0bb7ffb65f
2025.10-4 3f2336b4724809303f65a70bf49ce028837a92559556ee3262a0df4c15c5d424
KNOWN_RELEASES
    matches_legacy "$bootstrap_path"
}

# The last pre-updater release has no update manifest.
matches_legacy() {
    [ ! -f "$storage/$state" ] || return 1
    legacy=koreader-kindlehf-v$legacy_version.zip
    if [ ! -f "$stage/$legacy" ]; then
        say 'Checking files from the previous project release...'
        download "$releases/download/kindlehf-$legacy_version/$legacy" "$stage/$legacy"
        printf '%s  %s\n' "$legacy_sha" "$legacy" > "$stage/legacy.sum" || return 1
        (cd "$stage" && sha256sum -c legacy.sum >/dev/null) || return 1
    fi
    unzip -p "$stage/$legacy" "$1" > "$stage/legacy-file" 2>/dev/null &&
        cmp -s "$stage/legacy-file" "$storage/$1"
}

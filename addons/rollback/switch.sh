# The stock updater can select the manual manifest and keep the Wi-Fi path
# in installed_record. Compare the chosen header and manifest together.
select_record() {
    # The private profile and official 40 compare equal numerically. A manual
    # install can supersede either. Require the complete manual manifest.
    case "$previous_package:$manual_package" in
        *v2025.10.0-40.zip:*v2025.10-40.zip|*v2025.10-40.zip:*v2025.10.0-40.zip)
            if matches_manual_rollback; then
                mv -f "$stage/manual" "$stage/previous" || return 1
                previous_release=$manual_release
            fi ;;
    esac
    { printf '%s\n' "$previous_release" && cat "$stage/previous"; } > "$stage/selected"
}

check_space() {
    space=$(free_kib) && [ "$space" -ge 32768 ] ||
        stop 'Need 32 MiB free in addition to the data backup.'
}

# The SHA pins cover the complete patch (including paths and both manifests).
# Check the archived copy before extraction. No GitHub or Wi-Fi dependency.
open_transition() {
    check_space
    [ "$(digest "$bin/schema.lua")" = "$probe_hash" ] &&
        cp "$bin/to-$route.zip" "$stage/change.zip" &&
        [ "$(digest "$stage/change.zip")" = "$expected_hash" ] ||
        stop 'Damaged rollback kit. Copy it again over USB.'
    unzip -oq "$stage/change.zip" -d "$stage" ||
        stop 'Cannot unpack rollback files. Check free space.'
    manifest_paths "$stage/before" > "$stage/old-paths" && validate_paths "$stage/old-paths" 0 &&
        manifest_paths "$stage/after" > "$stage/new-paths" && validate_paths "$stage/new-paths" 0 ||
        stop 'Invalid release manifest.'
    previous_package=
    read_install_state || stop 'Cannot read installed release records.'
    if [ -n "$installed_record" ]; then
        select_record &&
            cmp -s "$stage/selected" "$stage/source.state" ||
            stop "Requires 2025.10-$source_version. Check installed version."
    fi
    [ ! -L "$storage/koreader" ] && [ ! -L "$storage/extensions" ] &&
        (cd "$storage" && sha256sum -c "$stage/before" >/dev/null) ||
        stop 'Installed files changed or missing. No switch.'
    while read -r was will path; do
        file_destination "$path" || stop 'Unsafe file' "$path"
        if [ "$was" = - ] && exists "$storage/$path"; then
            stop 'Local file in target path' "$path"
        fi
    done < "$stage/plan"
}

prepare_transition() {
    : > "$stage/journal" || return 1
    while read -r was will path; do
        if [ "$will" != - ]; then
            [ "$(digest "$stage/payload/$path")" = "$will" ] || return 1
        fi
        record_change "$was" "$will" "$path" || return 1
    done < "$stage/plan"
    cp "$stage/target.state" "$stage/payload/$state" &&
        cmp -s "$stage/target.state" "$stage/payload/$state" || return 1
    # Reserve room for recovery even on a full disk.
    cp "$stage/change.zip" "$stage/reserve" || return 1
    check_space
}

switch_release() {
    say 'Backing up settings and reading data...'
    save_personal_files || stop 'Data backup failed. Installation untouched.'
    prepare_transition || stop 'Could not back up release files. No switch.'
    reader_idle
    publish_backup || stop 'Cannot save data backup. No switch.'
    normalize_records || stop 'Cannot align installation records. No switch.'
    old_hash=$(digest "$stage/source.state") && new_hash=$(digest "$stage/target.state") &&
        record_change "$old_hash" "$new_hash" "$state" || stop 'Cannot journal release state.'
    reader_idle
    say "Switching to $target. Keep Kindle awake."
    sync && mv "$stage" "$pending" && sync || stop 'Cannot publish recovery journal.'
    apply_update &&
        (cd "$storage" && sha256sum -c "$pending/after" >/dev/null) &&
        cmp -s "$pending/target.state" "$storage/$state" ||
        stop 'Switch failed. Restoring previous release.'
    settle || stop 'Could not close recovery journal.'
    if [ "$target" = 39 ]; then
        say 'Installed 39 + Sync. Start KOReader.'
    else
        say 'Installed 40. Start KOReader.'
    fi
}

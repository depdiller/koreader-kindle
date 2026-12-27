# A backup belongs to the reader. Never include it in the extension or a release.
# Work relative to the storage root so the files can be copied back by hand.
list_personal_files() (
    cd "$storage" || exit 1
    for item in koreader/settings koreader/settings.reader.lua koreader/history.lua \
        koreader/history koreader/docsettings koreader/hashdocsettings documents; do
        exists "$item" || continue
        [ ! -L "$item" ] || exit 1
        # A newline cannot be represented in the copy list. Reject links and
        # special files before opening any member of a directory.
        bad=$(find "$item" \( -name '*
*' -o ! \( -type d -o -type f \) \) -print) || exit 1
        [ -z "$bad" ] || exit 1
        if [ "$item" = documents ]; then
            find "$item" -type f -path '*.sdr/*' -print || exit 1
        else
            find "$item" -type f -print || exit 1
        fi
    done
)

check_vocabulary() (
    # Never open the live files or the saved copy with SQLite. Even a read-only
    # connection may create an SHM file alongside an uncheckpointed database.
    cd "$storage/koreader" || exit 1
    unset LUA_INIT
    mkdir "$stage/probe" || exit 1
    for name in vocabulary_builder.sqlite3 vocabulary_builder.sqlite3.sync; do
        original=$snapshot/koreader/settings/$name
        scratch=$stage/probe/$name
        for suffix in '' -wal -shm -journal; do
            exists "$original$suffix" || continue
            [ -s "$original" ] && cp "$original$suffix" "$scratch$suffix" || exit 1
        done
        [ -f "$scratch" ] || continue
        ./luajit "$bin/schema.lua" ./libs/libsqlite3.so.0 "$scratch" || exit 1
    done
)

save_personal_files() {
    snapshot=$stage/snapshot
    mkdir "$snapshot" || return 1
    list_personal_files > "$stage/personal" || return 1
    while IFS= read -r name; do
        case "$name" in
            koreader/*|documents/*.sdr/*) ;;
            *) return 1 ;;
        esac
        file_destination "$name" || return 1
        mkdir -p "$snapshot/${name%/*}" &&
            cp "$storage/$name" "$snapshot/$name" &&
            cmp -s "$storage/$name" "$snapshot/$name" || return 1
    done < "$stage/personal"
    for record in "$state" "$manual_state"; do
        exists "$storage/$record" || continue
        cp "$storage/$record" "$snapshot/$record" &&
            cmp -s "$storage/$record" "$snapshot/$record" || return 1
    done
    check_vocabulary || stop 'Vocabulary DB incompatible or damaged. No switch.'
    list_personal_files > "$stage/recheck" &&
        cmp -s "$stage/personal" "$stage/recheck" || return 1
    while IFS= read -r name; do
        cmp -s "$storage/$name" "$snapshot/$name" || return 1
    done < "$stage/personal"
}

publish_backup() {
    parent_dir=$storage/.kindlehf-rollback-backups
    [ ! -L "$parent_dir" ] && mkdir -p "$parent_dir" || return 1
    backup_dir=$parent_dir/from-$source_version-$(date +%s)-$$
    ! exists "$backup_dir" && mv "$snapshot" "$backup_dir" && sync
}

normalize_records() {
    # Old Start and Update can recover the v1 journal, which has only one
    # private state path. Make the current release unambiguous BEFORE opening it.
    # A power loss at either rename still leaves a valid source installation.
    cp "$stage/source.state" "$stage/current" &&
        cmp -s "$stage/source.state" "$stage/current" && sync &&
        mv -f "$stage/current" "$storage/$state" && sync || return 1
    if exists "$storage/$manual_state"; then
        cmp -s "$backup_dir/$manual_state" "$storage/$manual_state" &&
            mv "$storage/$manual_state" "$stage/retired-usb-state" && sync || return 1
    fi
}

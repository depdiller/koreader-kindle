record_change() {
    # before/after hashes use '-' to denote absence.
    if [ "$1" != - ]; then
        mkdir -p "$stage/backup" || return 1
        case "$3" in
            */*) mkdir -p "$stage/backup/${3%/*}" || return 1 ;;
        esac
        cp -p "$storage/$3" "$stage/backup/$3" || return 1
        copied=$(digest "$stage/backup/$3") || return 1
        [ "$copied" = "$1" ] || return 1
    fi
    printf '%s %s %s\n' "$1" "$2" "$3" >> "$stage/journal"
}

prepare() {
    # Build the plan from the new and previous manifests. A local change at a
    # managed path aborts preparation even when that path has been retired.
    LC_ALL=C awk -v prior="$stage/previous" '
        FILENAME == prior { old[$2] = $1; spelling[tolower($2)] = $2; next }
        tolower($2) in spelling && spelling[tolower($2)] != $2 { exit 1 }
        {
            print (($2 in old) ? old[$2] : "-"), $1, $2
            delete old[$2]
        }
        END { for (path in old) print old[path], "-", path }
    ' "$stage/previous" "$stage/payload/$manifest" > "$stage/plan" ||
        stop 'A managed path changed letter case. Update blocked on Kindle storage.'

    : > "$stage/journal" || return 1
    while read -r was will path; do
        file_destination "$path" || stop 'Cannot safely replace' "$path"
        before=$(installed_digest "$path") || return 1
        [ "$before" != "$will" ] || continue
        if [ "$before" != - ] && [ "$before" != "$was" ] && ! matches_untracked_release "$path" "$before"; then
            stop 'Local file differs from the release' "$path"
        fi
        record_change "$before" "$will" "$path" || return 1
    done < "$stage/plan"

    # The release record participates in the same journal as the installed code.
    cat "$stage/remote.sum" "$stage/payload/$manifest" > "$stage/payload/$state" || return 1
    before=$(installed_digest "$state") || return 1
    after=$(digest "$stage/payload/$state") || return 1
    record_change "$before" "$after" "$state" || return 1
    # Reserve room for the largest recovery copy before any live writes.
    largest=0
    reserve=
    while read -r before after path; do
        [ "$before" != - ] || continue
        bytes=$(wc -c < "$stage/backup/$path") || return 1
        if [ "$bytes" -gt "$largest" ]; then
            largest=$bytes
            reserve=$path
        fi
    done < "$stage/journal"
    [ -z "$reserve" ] || cp "$stage/backup/$reserve" "$stage/reserve"
}

apply_update() {
    while read -r before after path; do
        file_destination "$path" || return 1
        current=$(installed_digest "$path") || return 1
        [ "$current" = "$before" ] || { say "Local file changed during installation: $path"; return 1; }
        if [ "$after" = - ]; then
            rm -f "$storage/$path" || return 1
        else
            case "$path" in
                */*) mkdir -p "$storage/${path%/*}" || return 1 ;;
            esac
            mv -f "$pending/payload/$path" "$storage/$path" || return 1
        fi
    done < "$pending/journal"
}

# Rename pending back to disposable staging before cleanup. An interruption
# during cleanup must never turn a partial cleanup into a pending transaction.
settle() {
    sync && mv "$pending" "$stage" && sync
}

recover() {
    if ! exists "$pending"; then
        return 0
    fi
    [ -d "$pending" ] && [ ! -L "$pending" ] && [ -f "$pending/journal" ] &&
        [ ! -L "$pending/journal" ] && [ ! -e "$stage" ] && [ ! -L "$stage" ] || return 1
    say 'Recovering the previous KOReader installation...'

    # Validate the journal and all backups before doing any recovery writes.
    LC_ALL=C awk '
        function hash(s) { return s == "-" || (length(s) == 64 && s ~ /^[0-9a-f]+$/) }
        NF != 3 || !hash($1) || !hash($2) { exit 1 }
        { print $3 }
        END { if (!NR) exit 1 }
    ' "$pending/journal" >/dev/null || return 1
    LC_ALL=C awk '{ print $3 }' "$pending/journal" | validate_paths - 1 || return 1
    if [ -d "$pending/backup" ] && [ ! -L "$pending/backup" ]; then
        LC_ALL=C awk '$1 != "-" { print $1 "  " $3 }' "$pending/journal" |
            (cd "$pending/backup" && sha256sum -c - >/dev/null) || return 1
    elif ! LC_ALL=C awk '$1 != "-" { exit 1 }' "$pending/journal"; then
        return 1
    fi
    # Free unused payload before copying anything. The journal and backups
    # stay intact even if recovery itself is interrupted.
    rm -f "$pending/reserve" && rm -rf "$pending/payload" || return 1
    [ ! -L "$pending/restore" ] || return 1
    while read -r before after path; do
        file_destination "$path" || return 1
        current=$(installed_digest "$path") || return 1
        [ "$current" != "$before" ] || continue
        if [ "$current" != - ] && [ "$current" != "$after" ]; then
            say "Local file changed during recovery: $path"
            return 1
        fi
        if [ "$before" = - ]; then
            rm -f "$storage/$path" || return 1
        else
            cp -p "$pending/backup/$path" "$pending/restore" &&
                mv -f "$pending/restore" "$storage/$path" || return 1
        fi
    done < "$pending/journal"
    settle
}

clean_staging() {
    if exists "$stage"; then
        [ -d "$stage" ] && [ ! -L "$stage" ] && sync && rm -rf "$stage"
    fi
}

finish_update() {
    result=$?
    trap - EXIT
    trap '' HUP INT TERM
    if ! recover; then
        say 'Recovery could not finish. Retry Start or Update after resolving the error.'
        exit 1
    fi
    if ! clean_staging; then
        say 'Cannot clean up the update staging directory.'
        exit 1
    fi
    exit "$result"
}

#!/bin/sh
# KOReader project updater v1
# Based on the KUAL KOReader actions helper from KOReader (AGPL-3.0).
# Keep the pending-v1 journal readable across updater releases.

storage=/mnt/us
lock=/tmp/koreader-project.lock
releases=https://github.com/depdiller/koreader-kindle/releases
stage=$storage/.koreader-project-staging-v1
pending=$storage/.koreader-project-pending-v1
state=.koreader-project-installed-v1
manual_state=KOReader-INSTALL.state
manifest=KOReader-UPDATE.sha256
legacy_version=2025.10-3
legacy_sha=041f017cdd32b07fe276dad92f0b5ada9bfde72247ff6573c23fd19ee06d9d38

show_status() (
    # Six padded lines replace the previous notice, including wrapped text.
    # Limit lines to 32 ASCII characters for the narrower Kindle profiles.
    frame=$(printf '%s\n' "$@" | LC_ALL=C awk '
        {
            while (length($0) > 32) {
                part = substr($0, 1, 32)
                if (match(part, /[\/ ][^\/ ]*$/) && RSTART >= 16)
                    part = substr(part, 1, RSTART)
                lines[++used] = part
                $0 = substr($0, length(part) + 1)
            }
            lines[++used] = $0
        }
        END {
            if (used > 6)
                lines[6] = "... " substr(lines[used], length(lines[used]) > 28 ? length(lines[used]) - 27 : 1)
            for (row = 1; row <= 6; row++)
                print length(lines[row]) ? lines[row] : " "
        }
    ' 2>/dev/null) || frame=$1

    if command -v has_fbink >/dev/null 2>&1 && has_fbink; then
        # The existing helper starts at row -4 minus the supplied offset.
        eips_print_bottom_centered "$frame" 5 >/dev/null 2>&1 || :
    elif command -v eips >/dev/null 2>&1; then
        row=0
        printf '%s\n' "$frame" | while IFS= read -r line; do
            eips 0 "$row" "$(printf '%-32s' "$line")" >/dev/null 2>&1 || :
            row=$((row + 1))
        done
    fi
)

say() {
    printf '%s\n' "$1"
    show_status "$1"
}

stop() {
    if [ "$#" -gt 1 ]; then
        printf '%s: %s\n' "$1" "$2"
        show_status "$1" "$2"
    else
        say "$1"
    fi
    exit 1
}

need() {
    for tool in "$@"; do
        command -v "$tool" >/dev/null 2>&1 || stop "Missing Kindle command: $tool."
    done
}

# Work from tmpfs. The launcher uses the same approach on Kindle's VFAT/FUSE
# volume because the release can replace the script that is running.
case "$0" in
    /tmp/koreader-project-worker.*) rm -f "$0" || stop 'Cannot remove temporary launcher.' ;;
    *)
        need mktemp cp rm
        worker=$(mktemp /tmp/koreader-project-worker.XXXXXX) || stop 'Cannot create temporary launcher.'
        trap 'rm -f "$worker"' EXIT
        trap 'exit 1' HUP INT TERM
        cp "$0" "$worker" || stop 'Cannot copy temporary launcher.'
        exec /bin/sh "$worker" "$@"
        ;;
esac

digest() {
    sum=$(sha256sum "$1") || return 1
    printf '%s\n' "${sum%% *}"
}

exists() {
    [ -e "$1" ] || [ -L "$1" ]
}

installed_digest() {
    if [ -f "$storage/$1" ]; then
        digest "$storage/$1"
    else
        printf '%s\n' -
    fi
}

# Inputs are plain relative paths, after checking names in the ZIP or journal.
file_destination() {
    parent=$1
    while [ "$parent" != "${parent%/*}" ]; do
        parent=${parent%/*}
        [ ! -L "$storage/$parent" ] || return 1
        if [ -e "$storage/$parent" ] && [ ! -d "$storage/$parent" ]; then
            return 1
        fi
    done
    [ ! -L "$storage/$1" ] && { [ ! -e "$storage/$1" ] || [ -f "$storage/$1" ]; }
}

# The release manifest is the allowlist. Reject mutable paths even if a build
# mistakenly lists them. The journal additionally holds our private state file.
validate_paths() {
    LC_ALL=C awk -v state="$state" -v internal="$2" '
        /^[A-Za-z0-9_.@+\/-]+$/ {
            path = tolower($0)
            if (seen[path]++ || path ~ /(^\/|\/\/|\/$|(^|\/)\.\.?($|\/)|\.sdr($|\/)|\.sqlite3?($|-|\/))/)
                exit 1
            if (internal && $0 == state) next
            if ($0 !~ /^(koreader\/|extensions\/koreader\/)/) exit 1
            if (path ~ /^koreader\/(settings|docsettings|hashdocsettings|history|statistics|cache|screenshots|clipboard|collections|styletweaks|koassistant_chats|koassistant_chats\.backup|koassistant_notebooks|defaults\.persistent\.lua|crash\.log)(\/|$)/ ||
                path ~ /^koreader\/(settings\.|history\.|data\/(dict|tessdata)(\/|$))/ ||
                path ~ /^koreader\/ota(\/|$)/ && path != "koreader/ota/package.index" ||
                path == "koreader/update_once.marker" ||
                path ~ /^koreader\/plugins\/koassistant\.koplugin\/(apikeys\.lua|configuration\.lua|custom_actions\.lua|behaviors|domains)(\/|$)/) exit 1
            next
        }
        { exit 1 }
    ' "$1"
}

manifest_paths() {
    LC_ALL=C awk 'NF != 2 || length($1) != 64 || $1 !~ /^[0-9a-f]+$/ { exit 1 } { print $2 }' "$1"
}

download() {
    curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --cacert "$storage/koreader/data/ca-bundle.crt" \
        --connect-timeout 15 --max-time 300 --output "$2" "$1"
    status=$?
    case $status in
        0) return 0 ;;
        2|4|48) stop 'Kindle curl does not support the required HTTPS options.' ;;
        23) stop 'Cannot write the download. Check free space.' ;;
        60|77) stop 'Cannot verify GitHub TLS. Check the Kindle clock and KOReader certificates.' ;;
        *) stop "Download failed (curl $status). Check Wi-Fi and the GitHub release." ;;
    esac
}

release_checksum() {
    LC_ALL=C awk '
        NR == 1 && NF == 2 && length($1) == 64 && $1 ~ /^[a-f0-9]+$/ &&
        $2 ~ /^koreader-kindlehf-v[0-9]+(\.[0-9]+)+-[1-9][0-9]*\.zip$/ { name = $2 }
        END { if (NR != 1 || !name) exit 1; print name }
    ' "$1"
}

# Compare numeric versions without relying on GNU sort -V on Kindle.
release_is_older() {
    LC_ALL=C awk -v offered="$1" -v installed="$2" '
        BEGIN {
            sub(/^koreader-kindlehf-v/, "", offered)
            sub(/^koreader-kindlehf-v/, "", installed)
            n = split(offered, a, "-")
            m = split(installed, b, "-")
            revision_a = a[n] + 0
            revision_b = b[m] + 0
            n = split(a[1], a_parts, ".")
            m = split(b[1], b_parts, ".")
            for (i = 1; i <= n || i <= m; i++) {
                if (a_parts[i] + 0 < b_parts[i] + 0) exit 0
                if (a_parts[i] + 0 > b_parts[i] + 0) exit 1
            }
            exit !(revision_a < revision_b)
        }
    '
}

free_kib() {
    df -Pk "$storage" | LC_ALL=C awk 'NR == 2 && $4 ~ /^[0-9]+$/ { print $4; ok = 1 } END { if (!ok) exit 1 }'
}

unpack_release() {
    # Release ZIPs contain regular files only. Verify names before extraction,
    # including ignored documentation and optional plugins.
    LC_ALL=C unzip -lqq "$archive" > "$stage/zip-list" || return 1
    LC_ALL=C awk '
        NF != 4 || $1 !~ /^[0-9]+$/ || $4 !~ /^[A-Za-z0-9_.@+\/-]+$/ { exit 1 }
        {
            path = tolower($4)
            if (seen[path]++ || path ~ /(^\/|\/\/|\/$|(^|\/)\.\.?($|\/))/) exit 1
            if ($4 == "KOReader-UPDATE.sha256") { have_manifest = 1; next }
            if ($4 == "README-KINDLE.md" || $4 == "koreader/update_once.marker" || $4 ~ /^optional-plugins\//) next
            print $4
        }
        END { if (!have_manifest) exit 1 }
    ' "$stage/zip-list" > "$stage/entries" || stop 'This release does not have a supported project update manifest.'
    validate_paths "$stage/entries" 0 || return 1
    available=$(free_kib) || return 1
    needed=$(awk '{ kib += int(($1 + 1023) / 1024) + 64 } END { print kib }' "$stage/zip-list")
    if [ "$available" -lt "$needed" ]; then
        stop "Insufficient space to unpack the release (need $needed KiB free)."
    fi

    unzip -oq "$archive" -d "$stage/payload" || return 1
    rm -f "$archive" || return 1
    links=$(find "$stage/payload" -type l -print) || return 1
    [ -z "$links" ] || return 1
    manifest_paths "$stage/payload/$manifest" > "$stage/manifest-paths" || return 1
    # Sorting on both sides permits any ZIP entry order. It also checks
    # completeness and rejects extra or duplicate manifest lines.
    LC_ALL=C sort "$stage/entries" > "$stage/entries.sorted" &&
        LC_ALL=C sort "$stage/manifest-paths" > "$stage/manifest-paths.sorted" &&
        cmp -s "$stage/entries.sorted" "$stage/manifest-paths.sorted" || return 1
    for required in koreader/koreader.sh extensions/koreader/menu.json extensions/koreader/bin/koreader-ext.sh; do
        grep -Fxq "$required" "$stage/entries" || return 1
    done
    grep -Fxq '# KOReader project updater v1' "$stage/payload/extensions/koreader/bin/koreader-ext.sh" || return 1
    (cd "$stage/payload" && sha256sum -c "$manifest" >/dev/null) || return 1
}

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

reader_idle() {
    pidof reader.lua koreader.sh >/dev/null 2>&1
    case $? in
        0) stop 'Exit KOReader before continuing.' ;;
        1) return 0 ;;
        *) stop 'Cannot check for an active KOReader process.' ;;
    esac
}

update() {
    need cmp curl date df find grep sed sort unzip wc
    [ -r "$storage/koreader/data/ca-bundle.crt" ] || stop 'The installed KOReader TLS certificate bundle is missing.'
    mkdir "$stage" || stop 'Cannot create update staging directory.'
    trap 'finish_update' EXIT
    trap 'exit 1' HUP INT TERM

    say 'Checking for a KOReader update...'
    # The latest redirect can be cached past publication of a new release.
    check_time=$(date +%s) || stop 'Cannot read the Kindle clock.'
    download "$releases/latest/download/SHA256SUMS?check=$check_time-$$" "$stage/remote.sum"
    package=$(release_checksum "$stage/remote.sum") || stop 'Invalid KOReader release checksum.'
    release_line=$(cat "$stage/remote.sum") || exit 1
    version=${package#koreader-kindlehf-v}
    version=${version%.zip}
    [ "$release_line" != "$legacy_sha  $package" ] || stop 'GitHub has no project release with Wi-Fi update support yet.'
    previous_release=
    previous_package=
    read_install_state || stop 'Cannot read the installed project manifest.'
    if [ -n "$previous_package" ] && release_is_older "$package" "$previous_package"; then
        installed_version=${previous_package#koreader-kindlehf-v}
        say "Keeping installed KOReader ${installed_version%.zip}. GitHub offered older $version."
        return 0
    fi
    if [ "$previous_release" = "$release_line" ] && [ -s "$stage/previous" ] &&
        (cd "$storage" && sha256sum -c "$stage/previous" >/dev/null 2>&1); then
        say "KOReader $version is already installed."
        return 0
    fi

    archive=$stage/$package
    say "Downloading KOReader $version..."
    download "$releases/download/kindlehf-$version/$package" "$archive"
    (cd "$stage" && sha256sum -c remote.sum >/dev/null) || stop 'KOReader ZIP checksum did not match.'
    unpack_release || stop 'KOReader package rejected before installation.'
    prepare || stop 'Cannot prepare the update. Existing files are intact.'
    rm -f "$stage"/legacy* "$stage/koreader-kindlehf-v$legacy_version.zip" || exit 1
    reader_idle

    say "Installing KOReader $version..."
    if ! { sync && mv "$stage" "$pending" && sync; }; then
        stop 'Cannot persist the update journal.'
    fi
    apply_update || stop 'KOReader installation failed. Restoring replaced files.'
    settle || stop 'Cannot finish the update transaction.'
    say "KOReader $version installed. Start KOReader in KUAL."
}

case "${1:-}" in
    install_koreader) stop 'Clean Install is disabled. Use the project ZIP for a new Kindle installation.' ;;
    start_koreader|update_koreader) ;;
    *) stop 'Unknown KOReader action.' ;;
esac

need awk cat cp flock mkdir mv pidof rm sha256sum sync
# Never unlink this file: every KUAL action must lock the same inode.
[ ! -L "$lock" ] || stop 'Invalid KOReader lock file.'
exec 9>>"$lock"
flock -n 9 || stop 'KOReader is running or an update is in progress.'
reader_idle

helper=$storage/extensions/koreader/bin/libkohelper.sh
if [ -f "$helper" ] && [ ! -L "$helper" ]; then
    # shellcheck source=/dev/null
    . "$helper"
fi

recover || stop 'Recovery could not finish. Existing recovery files were preserved.'
clean_staging || stop 'Cannot clean up the update staging directory.'
if exists "$storage/koreader/ota/koreader.updated.tar"; then
    stop 'An official KOReader OTA archive is pending. Action blocked to protect this installation.'
fi
for obsolete in "$storage"/.koreader-update.*; do
    if exists "$obsolete"; then
        stop 'An old updater left recovery files. Preserve them before continuing.'
    fi
done
case "$1" in
    update_koreader) update ;;
    start_koreader)
        shift
        # The launcher inherits the lock if this wrapper is terminated.
        # On normal exit release it explicitly, even if a plugin forked a child.
        KOREADER_PROJECT_LOCKED=1 "$storage/koreader/koreader.sh" "$@"
        result=$?
        flock -u 9
        exit "$result"
        ;;
esac

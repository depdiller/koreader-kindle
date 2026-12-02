#!/bin/sh
# KOReader project updater
# Based on the KUAL KOReader actions helper from KOReader (AGPL-3.0).

if [ ! -f ./bin/libkohelper.sh ]; then
    printf '%s\n' 'Cannot source the KUAL KOReader helper.' >&2
    exit 1
fi
# shellcheck source=/dev/null
. ./bin/libkohelper.sh

storage=/mnt/us
releases=https://github.com/depdiller/koreader-kindle/releases

logmsg() {
    if [ "$INIT_TYPE" = sysv ]; then
        msg "koreader: $1" I
    elif [ "$INIT_TYPE" = upstart ]; then
        f_log I koreader kual "" "$1"
    fi
    eips_print_bottom_centered "$1" 1
}

download() {
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --tlsv1.2 --cacert "$storage/koreader/data/ca-bundle.crt" \
        --connect-timeout 15 --max-time 300 --output "$2" "$1"
}

# Accept the filenames produced by tools/build.py. Decline an entire package
# if it includes user data, duplicates on a case-insensitive storage volume,
# or paths outside the full distribution's four top-level entries.
list_update_files() {
    LC_ALL=C unzip -lqq "$1" > "$stage/zip-list" || return 1
    LC_ALL=C awk '
        NF != 4 || $1 !~ /^[0-9]+$/ || $4 !~ /^[A-Za-z0-9_.@+\/-]+$/ { exit 1 }
        {
            name = $4
            path = tolower(name)
            if (path ~ /(^\/|\/\/|(^|\/)\.\.?($|\/)|\.sdr($|\/)|\.sqlite3($|[-\/]))/ ||
                seen[path]++) exit 1
            if (name == "README-KINDLE.md" || name ~ /^optional-plugins\//) next
            if (name !~ /^(koreader\/|extensions\/koreader\/)/) exit 1
            if (path ~ /^koreader\/(settings|docsettings|hashdocsettings|history|cache|screenshots|clipboard|collections|styletweaks|defaults\.persistent\.lua|crash\.log)(\/|$)/ ||
                path ~ /^koreader\/(settings\.|history\.|data\/(dict|tessdata)(\/|$))/ ||
                path ~ /^koreader\/ota\// && path != "koreader/ota/package.index" ||
                path ~ /^koreader\/plugins\/koassistant\.koplugin\/(apikeys\.lua|configuration\.lua|custom_actions\.lua|behaviors|domains)(\/|$)/) exit 1
            if (name !~ /\/$/) print name
        }
    ' "$stage/zip-list" > "$stage/files" || return 1
    grep -Fxq 'koreader/koreader.sh' "$stage/files"
}

finish_update() {
    if [ -n "$stage" ]; then
        rm -rf "$stage"
    fi
    rmdir "$lock"
}

prepare_install() {
    mkdir "$stage/payload" "$stage/backup" || return 1
    unzip -oq "$archive" -d "$stage/payload" || return 1
    links=$(find "$stage/payload" -type l -print) || return 1
    [ -z "$links" ] || return 1

    while IFS= read -r path; do
        source_file="$stage/payload/$path"
        destination="$storage/$path"
        [ -f "$source_file" ] || return 1
        # The first public ZIP predates this updater. Keep the bootstrap
        # script until a package ships the project updater itself.
        if [ "$path" = extensions/koreader/bin/koreader-ext.sh ] &&
            ! grep -Fxq '# KOReader project updater' "$source_file"; then
            continue
        fi

        parent=$path
        while [ "$parent" != "${parent%/*}" ]; do
            parent=${parent%/*}
            if [ -L "$storage/$parent" ] ||
                { [ -e "$storage/$parent" ] && [ ! -d "$storage/$parent" ]; }; then
                return 1
            fi
        done
        if [ -L "$destination" ] || { [ -e "$destination" ] && [ ! -f "$destination" ]; }; then
            return 1
        fi
        if [ -f "$destination" ]; then
            if cmp -s "$source_file" "$destination"; then
                continue
            fi
            mkdir -p "$stage/backup/${path%/*}" || return 1
            cp -p "$destination" "$stage/backup/$path" || return 1
        fi
        printf '%s\n' "$path" >> "$stage/changes" || return 1
    done < "$stage/files"
}

install_update() {
    while IFS= read -r path; do
        mkdir -p "$storage/${path%/*}" || return 1
        printf '%s\n' "$path" >> "$stage/applied" || return 1
        mv -f "$stage/payload/$path" "$storage/$path" || return 1
    done < "$stage/changes"
}

rollback_update() {
    restored=true
    while IFS= read -r path; do
        if [ -f "$stage/backup/$path" ]; then
            mv -f "$stage/backup/$path" "$storage/$path" || restored=false
        elif [ ! -f "$stage/payload/$path" ]; then
            rm -f "$storage/$path" || restored=false
        fi
    done < "$stage/applied"
    "$restored"
}

update_from_github() (
    lock=/tmp/koreader-kual-update.lock
    stage=
    if ! mkdir "$lock"; then
        logmsg 'A KOReader update is in progress.'
        exit 1
    fi
    trap 'finish_update' EXIT
    trap 'exit 1' HUP INT TERM

    if pidof reader.lua >/dev/null 2>&1; then
        logmsg 'Exit KOReader before updating.'
        exit 1
    fi
    stage=$(mktemp -d "$storage/.koreader-update.XXXXXX") || exit 1
    logmsg 'Checking for a KOReader update...'
    sums="$stage/SHA256SUMS"
    if ! download "$releases/latest/download/SHA256SUMS" "$sums"; then
        logmsg 'Cannot reach the KOReader release. Check Wi-Fi.'
        exit 1
    fi
    package=$(LC_ALL=C awk '
        NR == 1 && NF == 2 && length($1) == 64 && $1 ~ /^[a-f0-9]+$/ &&
            $2 ~ /^koreader-kindlehf-v[0-9]+(\.[0-9]+)+-[1-9][0-9]*\.zip$/ { name = $2 }
        END { if (NR != 1 || !name) exit 1; print name }
    ' "$sums") || {
        logmsg 'Invalid KOReader release checksum.'
        exit 1
    }
    version=${package#koreader-kindlehf-v}
    version=${version%.zip}
    if [ "$(cat "$storage/koreader/ota/project-release" 2>/dev/null)" = "$version" ]; then
        logmsg "KOReader $version is already installed."
        exit 0
    fi
    printf '%s\n' "$version" > "$stage/release" || exit 1
    archive="$stage/$package"
    logmsg "Downloading KOReader $version..."
    if ! download "$releases/download/kindlehf-$version/$package" "$archive" ||
        ! (cd "$stage" && sha256sum -c SHA256SUMS); then
        logmsg 'KOReader download failed or checksum did not match.'
        exit 1
    fi
    if ! list_update_files "$archive" ||
        ! (: > "$stage/changes" && : > "$stage/applied" && prepare_install); then
        logmsg 'KOReader package rejected. Existing files are intact.'
        exit 1
    fi
    if [ -L "$storage/koreader/ota" ] || [ -L "$storage/koreader/ota/project-release" ] ||
        [ -d "$storage/koreader/ota/project-release" ] ||
        pidof reader.lua >/dev/null 2>&1; then
        logmsg 'Cannot install the update. Exit KOReader and retry.'
        exit 1
    fi

    logmsg "Installing KOReader $version..."
    # During replacement, handle a terminating signal like a write failure.
    trap 'if ! rollback_update; then logmsg "Restore files from $stage"; stage=; fi; finish_update' EXIT
    if ! install_update || ! sync; then
        logmsg 'KOReader installation failed. Restoring replaced files.'
        exit 1
    fi
    trap '' HUP INT TERM
    if ! mkdir -p "$storage/koreader/ota" ||
        ! mv -f "$stage/release" "$storage/koreader/ota/project-release"; then
        logmsg 'Could not record the update. Restoring replaced files.'
        exit 1
    fi
    trap 'finish_update' EXIT
    logmsg "KOReader $version installed. Start KOReader in KUAL."
)

install_local_package() {
    case "$1" in
        *.targz) tar -C "$storage" -xzf "$1" ;;
        *.zip) unzip -oq "$1" -d "$storage" ;;
    esac
}

install_koreader() {
    package=
    for local_package in "$storage"/koreader-kindle*.targz "$storage"/koreader-kindle*.zip; do
        if [ -f "$local_package" ]; then
            package=$local_package
        fi
    done

    if [ -z "$package" ]; then
        logmsg 'No local KOReader package found.'
        return 1
    fi

    logmsg 'Removing the current KOReader directory...'
    rm -rf "$storage/koreader" || return 1
    logmsg 'Installing the local KOReader package...'
    if ! install_local_package "$package"; then
        logmsg 'Local KOReader installation failed.'
        return 1
    fi
    rm -f "$package"
    sync
    logmsg 'Local KOReader installation completed.'
}

case "${1:-}" in
    update_koreader) update_from_github ;;
    install_koreader) install_koreader ;;
    *) logmsg "Invalid action (${1:-})"; exit 1 ;;
esac

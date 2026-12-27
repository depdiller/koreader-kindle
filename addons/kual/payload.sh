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

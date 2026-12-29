# Identify the active installation by the full saved record. An installation
# without a record must match one of the packaged manifests in its entirety.
resolve_source() {
    write_index > "$stage/index" || return 1
    previous_package=
    read_install_state || stop 'Cannot read installed release records.'
    if [ -n "$installed_record" ]; then
        select_record || return 1
        # Identify retained-menu profiles against the original offline index.
        # The actual record remains unchanged for verification and recovery.
        map_menu "$stage/selected" "$integrated_menu" "$original_menu" > "$stage/identity" || return 1
        selected=$(digest "$stage/identity") || return 1
        profile=$(awk -v h="$selected" '$2==h {print $1}' "$stage/index")
        if [ -z "$profile" ]; then
            profile=$(printf '%s\n' "$previous_package" | sed -n 's/^koreader-kindlehf-v2025\.10-\([1-9][0-9]*\)\.zip$/\1/p')
            [ -n "$profile" ] && [ "$profile" -gt 40 ] && [ "$profile" -le 99999999 ] ||
                stop 'Unknown or incomplete installation record.'
        fi
        cp "$stage/selected" "$stage/source.state" || return 1
    else
        profile=
        while read -r candidate state_sum unused origin; do
            key=$candidate
            entry=target.state
            if [ "$candidate" = stock ]; then key=40; entry=stock.state; fi
            unzip -p "$bin/v3-$key.zip" "$entry" > "$stage/source.state" &&
                [ "$(digest "$stage/source.state")" = "$state_sum" ] || continue
            sed '1d' "$stage/source.state" > "$stage/previous" || return 1
            if (cd "$storage" && sha256sum -c "$stage/previous" >/dev/null 2>&1); then
                profile=$candidate
                break
            fi
        done < "$stage/index"
        [ -n "$profile" ] || stop 'No complete supported installation found.'
    fi
    case "$profile" in
        stock) source_version=39; label='39 (stock)' ;;
        *) source_version=$profile; label=$profile
            if [ "$profile" -lt 40 ]; then label="$profile + Sync"; fi ;;
    esac
    cp "$stage/previous" "$stage/before"
}

list_versions() {
    [ "$(digest "$bin/catalog-v4.lua")" = "$catalog_hash" ] || return 1
    # A missing network is normal. Ignore partial pages, never follow asset URLs
    # from JSON, and keep the verified local cache available on transport errors.
    if curl -q --silent --fail --proto '=https' --tlsv1.2 --connect-timeout 3 --max-time 7 \
        --max-filesize 2097152 --cacert "$storage/koreader/data/ca-bundle.crt" \
        --output "$stage/page" 'https://api.github.com/repos/depdiller/koreader-kindle/releases?per_page=100'; then
        mv "$stage/page" "$stage/releases.json" || return 1
    fi
    (cd "$storage/koreader" && unset LUA_INIT && ./luajit "$bin/catalog-v4.lua" "$stage" "$source_version") ||
        return 1
    if [ "$source_version" -gt 40 ]; then
        grep -Fxq "$source_version ${previous_release%% *}" "$stage/published" ||
            stop 'Cannot verify this release. Check Wi-Fi.'
        check_contract "$stage/before" || stop 'This release needs a newer rollback kit.'
    fi
}

# Use a private copy of the exact Kindle wrapper to handle the window manager,
# input and screen restoration. Never boot reader.lua or open the user's profile.
pick_version() {
    [ "$(digest "$bin/picker-v4.lua")" = "$picker_hash" ] &&
        [ "$(digest "$bin/dialog-v4.lua")" = "$dialog_hash" ] &&
        [ "$(digest "$storage/koreader/koreader.sh")" = "$launcher_hash" ] || return 1
    mkdir "$stage/home" || return 1
    sed -e 's|^    \./reader\.lua "\$@" >>crash\.log 2>\&1$|    ./luajit "$@" >>"$KO_HOME/picker.log" 2>\&1|' \
        -e 's|^if \[ -e crash\.log \]; then$|if false; then|' \
        -e '/^[[:space:]]*iptables /s/.*/    :/' \
        -e '/^if .*userpasswdenabled.*then$/s/.*/if false; then/' \
        -e 's/Starting KOReader/KOReader Rollback/g' \
        "$storage/koreader/koreader.sh" > "$stage/launcher.sh" || return 1
    grep -Fq './luajit "$@"' "$stage/launcher.sh" || return 1
    KO_HOME="$stage/home" KOREADER_PROJECT_LOCKED=1 /bin/sh "$stage/launcher.sh" --kual \
        "$bin/picker-v4.lua" "$stage/choices" "$stage/choice"
}

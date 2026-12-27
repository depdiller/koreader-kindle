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

. "${0%/*}/status.sh" || exit 1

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

. "${0%/*}/payload.sh" || exit 1

. "${0%/*}/installed.sh" || exit 1

. "${0%/*}/transaction.sh" || exit 1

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

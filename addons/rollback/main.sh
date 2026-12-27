storage=/mnt/us
lock=/tmp/koreader-project.lock
ticket=/tmp/kindlehf-rollback-confirm
stage=$storage/.koreader-project-staging-v1
pending=$storage/.koreader-project-pending-v1
state=.koreader-project-installed-v1
manual_state=KOReader-INSTALL.state
bin=$(CDPATH= cd -P "$(dirname "$0")" && pwd) || exit 1

reader_idle() {
    pidof reader.lua koreader.sh >/dev/null 2>&1
    case $? in
        0) stop 'Exit KOReader before switching.' ;;
        1) return 0 ;;
        *) stop 'Cannot check for an active KOReader process.' ;;
    esac
}

# A choice expires on reboot, on another action, or after two minutes.
consume_choice() {
    [ -f "$ticket" ] && [ ! -L "$ticket" ] || return 1
    saved=$(cat "$ticket") || return 1
    rm -f "$ticket" || return 1
    now=$(date +%s) || return 1
    printf '%s\n' "$saved" | awk -v t="$now" -v hash="$profile-$expected_hash" '
        NR == 1 && NF == 2 && $1 == hash && $2 ~ /^[0-9]+$/ && t >= $2 && t - $2 <= 120 { ok=1 }
        END { exit !(NR==1 && ok) }'
}

need awk cat cmp cp date df dirname find flock grep mkdir mv pidof rm sed sha256sum sort sync unzip wc
[ ! -L "$lock" ] || stop 'Invalid lock file.'
exec 9>>"$lock"
flock -n 9 || stop 'KOReader or another operation is running.'
reader_idle
helper=$storage/extensions/koreader/bin/libkohelper.sh
if [ -f "$helper" ] && [ ! -L "$helper" ] && [ "$(digest "$helper")" = "$helper_hash" ]; then
    . "$helper"
fi
if exists "$pending"; then
    rm -f "$ticket"
    recover && clean_staging || stop 'Recovery blocked. Keep all recovery files.'
    say 'Previous release recovered. Please choose again.'
    exit 0
fi
clean_staging || stop 'Cannot clean up previous staging files.'
if [ "${1:-}" != confirm ]; then rm -f "$ticket" || exit 1; fi
case "${1:-}" in
    cancel) say 'Selection cancelled.'; exit 0 ;;
    open|status|choose|confirm) ;;
    *) stop 'Unknown rollback action.' ;;
esac
[ -z "${KO_HOME:-}" ] || stop 'Custom KO_HOME needs a manual backup and USB install.'
! exists "$storage/koreader/ota/koreader.updated.tar" || stop 'Official OTA pending. No switch.'
for obsolete in "$storage"/.koreader-update.*; do
    ! exists "$obsolete" || stop 'Old update files found. Recover first.'
done
mkdir "$stage" || stop 'Cannot create staging directory.'
trap 'finish_update' EXIT
trap 'exit 1' HUP INT TERM
manifest=KOReader-UPDATE.sha256
resolve_source || stop 'Cannot identify installed release.'
case "$1" in
    status)
        (cd "$storage" && sha256sum -c "$stage/before" >/dev/null) ||
            stop 'Installed files differ from recorded release.'
        say "Verified KOReader 2025.10-$label. No pending recovery."
        exit 0 ;;
    open)
        list_versions || stop 'Could not load compatible releases.'
        pick_version || stop 'Could not open the rollback picker.'
        [ -f "$stage/choice" ] || exit 0
        target=$(cat "$stage/choice") || exit 1
        case "$target" in ''|*[!0-9]*) stop 'Invalid release choice.' ;; esac
        [ "$target" -lt "$source_version" ] && grep -Fxq "$target" "$stage/choices" ||
            stop 'Release not available for rollback.' ;;
    *)
        # Retain the two-step command contract for v2 callers. Neither command
        # is a KUAL item. The new picker confirms in a single locked session.
        target=${2:-}
        case "$target" in
            39|40) ;;
            *) stop 'Unsupported release.' ;;
        esac ;;
esac
expected_hash=$(awk -v n="$target" '$1==n {print $3}' "$stage/index")
if [ "$1" = confirm ]; then
    consume_choice || stop "Prepare $target again before confirming."
fi

if [ "$1" != open ]; then
    case "$target" in
        39) [ "$source_version" = 40 ] || stop 'Requires 2025.10-40. Check installed version.' ;;
        40) [ "$source_version" -lt 40 ] || stop 'Requires 2025.10-39. Check installed version.' ;;
    esac
fi
say "Checking installed release $source_version..."
open_transition
if [ "$1" = choose ]; then
    now=$(date +%s) || exit 1
    (set -C; printf '%s %s\n' "$profile-$expected_hash" "$now" > "$ticket") || stop 'Cannot save selection.'
    if [ "$target" = 39 ]; then
        say '40 to 39 + Sync. Confirm 39 within 2 min. Vocabulary sync stays available.'
    else
        say '39 to 40. Confirm 40 within 2 min to back up and switch.'
    fi
else
    switch_release
fi

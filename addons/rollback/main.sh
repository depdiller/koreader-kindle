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

show_current() {
    previous_package=
    read_install_state || stop 'Cannot read installed release records.'
    [ -n "$installed_record" ] || stop 'No installation record. Choose a version to check files.'
    select_record || stop 'Cannot read installed release records.'
    case "$(digest "$stage/selected")" in
        "$state39") label="2025.10-39 + Sync" ;;
        "$stock39") label="2025.10-39 (stock). Upgrade to 40 for sync safety" ;;
        "$state40") label="2025.10-40" ;;
        *) stop 'Unknown or incomplete installation record.' ;;
    esac
    (cd "$storage" && sha256sum -c "$stage/previous" >/dev/null) ||
        stop 'Installed files differ from recorded release.'
    say "Verified KOReader $label. No pending recovery."
}

# A choice expires on reboot, on another action, or after two minutes.
consume_choice() {
    [ -f "$ticket" ] && [ ! -L "$ticket" ] || return 1
    saved=$(cat "$ticket") || return 1
    rm -f "$ticket" || return 1
    now=$(date +%s) || return 1
    printf '%s\n' "$saved" | awk -v t="$now" -v hash="$expected_hash" '
        NR == 1 && NF == 2 && $1 == hash && $2 ~ /^[0-9]+$/ && t >= $2 && t - $2 <= 120 { ok=1 }
        END { exit !(NR==1 && ok) }'
}

need awk cat cmp cp date df dirname find flock mkdir mv pidof rm sed sha256sum sync unzip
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
    status) ;;
    choose|confirm)
        case "${2:-}" in
            39) target=39; source_version=40; expected_hash=$hash39; route=39 ;;
            40)
                target=40; source_version=39; expected_hash=$hash40; route=40
                db=$storage/koreader/plugins/vocabbuilder.koplugin/db.lua
                if [ -f "$db" ] && [ "$(digest "$db")" = "$old_db" ]; then
                    expected_hash=$hashstock; route=stock
                fi ;;
            *) stop 'Unsupported release.' ;;
        esac
        if [ "$1" = confirm ]; then
            consume_choice || stop "Prepare $target again before confirming."
        fi
        ;;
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
[ "$1" != status ] || { show_current; exit 0; }
say "Checking installed release $source_version..."
open_transition
if [ "$1" = choose ]; then
    now=$(date +%s) || exit 1
    (set -C; printf '%s %s\n' "$expected_hash" "$now" > "$ticket") || stop 'Cannot save selection.'
    if [ "$target" = 39 ]; then
        say '40 to 39 + Sync. Confirm 39 within 2 min. Vocabulary sync stays available.'
    else
        say '39 to 40. Confirm 40 within 2 min to back up and switch.'
    fi
else
    switch_release
fi

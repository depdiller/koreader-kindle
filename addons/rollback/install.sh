#!/bin/sh
# Invoked from the installed reader, inside the v1 Start transaction.
set -eu
umask 077
export LC_ALL=C
storage=/mnt/us
lock=/tmp/koreader-project.lock
kit=kindlehf-rollback
folder=extensions/kindlehf-rollback
target=$storage/$folder
# Each generation has its own entry point and menu. Never reuse a published
# program name for different bytes. The last rename is the version marker.
v2=e4eaf6cfea3ccee17bdac2c8ce86a115603bc37774be8681e1b6b9a58de6f32a
v3=ffd1f0a3bcfb54aacb7089167237b7f607fce86a8d226be6e423e6f9938c609e
v4=4d450e07984c2ba9ab6391a8bd021b9eda31c95cd5a0fc01fa0b7eeca59ffa7f
v5=691ad96d04eabac4f7e79fdeb9652d0932b567e3cf03bad725351c1264383823
files="bin/schema.lua bin/rollback-v5.sh bin/catalog-v4.lua bin/picker-v4.lua bin/dialog-v4.lua"
files="$files bin/v3-36.zip bin/v3-37.zip bin/v3-38.zip bin/v3-39.zip bin/v3-40.zip config.xml"

regular() {
    [ ! -L "$1" ] && [ -f "$1" ]
}

absent() {
    [ ! -L "$1" ] && [ ! -e "$1" ]
}

digest() {
    value=$(sha256sum "$1") || return 1
    printf '%s\n' "${value%% *}"
}

installed_files_present() {
    for name in $files; do [ -s "$target/$name" ] || return 1; done
    [ -x "$target/bin/rollback-v5.sh" ]
}

check_paths() {
    for dir in "$storage/extensions" "$target" "$target/bin"; do
        [ ! -L "$dir" ] && { [ ! -e "$dir" ] || [ -d "$dir" ]; } || return 1
    done
    for name in $files menu.json; do
        absent "$target/$name" || regular "$target/$name" || return 1
    done
}

menu_version() {
    if absent "$target/menu.json"; then
        printf 'none\n'
    else
        regular "$target/menu.json" && digest "$target/menu.json"
    fi
}

# A newer USB installation can coexist with an old Wi-Fi record and vice versa.
# Require one record to own all three files. Never execute commands from it.
owns_kit() {
    regular "$1" && awk -v installer="$2" -v archive="$3" -v checksum="$4" '
        NR == 1 {
            if (NF != 2 || length($1) != 64 || $1 !~ /^[0-9a-f]+$/ ||
                $2 !~ /^koreader-kindlehf-v[0-9.]+-[1-9][0-9]*\.zip$/) exit 1
        }
        $2 == "koreader/kindlehf-rollback/install.sh" { if ($1 != installer) exit 1; i++ }
        $2 == "koreader/kindlehf-rollback/kit.zip" { if ($1 != archive) exit 1; a++ }
        $2 == "koreader/kindlehf-rollback/kit.sha256" { if ($1 != checksum) exit 1; c++ }
        END { if (i != 1 || a != 1 || c != 1) exit 1 }
    ' "$1"
}

[ "${KOREADER_PROJECT_LOCKED:-}" = 1 ] && [ "$(pwd -P)" = "$storage/koreader" ] || exit 1
[ "${KO_HOME-$storage/koreader}" = "$storage/koreader" ] || exit 1
regular "$lock" && [ /proc/$$/fd/9 -ef "$lock" ] && flock -n 9 || exit 1
absent "$storage/.koreader-project-pending-v1" || exit 1
check_paths || exit 1
old=$(menu_version)
case "$old" in
    "$v5") if installed_files_present; then exit 0; fi ;;
    "$v2"|"$v3"|"$v4"|none) ;;
    *) exit 1 ;;
esac

[ ! -L "$kit" ] && regular "$kit/kit.sha256" && regular "$kit/kit.zip" || exit 1
IFS= read -r expected < "$kit/kit.sha256"
case "$expected" in *[!0-9a-f]*) exit 1 ;; esac
[ "${#expected}" = 64 ] && [ "$(wc -c < "$kit/kit.sha256")" -eq 65 ] || exit 1
checksum=$(digest "$kit/kit.sha256")
owns_kit "$storage/.koreader-project-installed-v1" "$1" "$expected" "$checksum" ||
    owns_kit "$storage/KOReader-INSTALL.state" "$1" "$expected" "$checksum" || exit 1
[ "$(digest "$kit/kit.zip")" = "$expected" ] || exit 1

# Only this operation uses the reserved temporary name. Its contents can be
# incomplete after a lost write. Never follow a link at the staging path.
part=$storage/.kindlehf-rollback-$expected.part
absent "$part" || regular "$part" || exit 1
work=$(mktemp -d /tmp/kindlehf-rollback.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
unzip -lqq "$kit/kit.zip" > "$work/list"
awk -v folder="$folder/" -v names="$files menu.json" '
    BEGIN { count=split(names, entries, /[[:space:]]+/)
            for (i=1; i<=count; i++) allowed[folder entries[i]]=1 }
    NF != 4 || $1 !~ /^[0-9]+$/ || $1 < 1 || !allowed[$4] || seen[$4]++ { exit 1 }
    END { if (NR != count) exit 1 }
' "$work/list"
unzip -oq "$kit/kit.zip" -d "$work"
source=$work/$folder
for name in $files menu.json; do regular "$source/$name" || exit 1; done
[ "$(digest "$source/menu.json")" = "$v5" ] || exit 1

# Refuse conflicts before the first write, including the shared v2/v3
# configuration, schema, v3 offline profiles and v4 Lua modules.
for name in $files; do
    absent "$target/$name" || cmp -s "$source/$name" "$target/$name" || exit 1
done
mkdir -p "$target/bin"
check_paths || exit 1
rm -f "$part"
trap 'rm -f "$part"; rm -rf "$work"' EXIT

stage_file() {
    (set -C; cat "$source/$1" > "$part") &&
        regular "$part" && cmp -s "$source/$1" "$part"
}

for name in $files; do
    if absent "$target/$name"; then
        stage_file "$name" || exit 1
        if [ "$name" = bin/rollback-v5.sh ] && [ ! -x "$part" ]; then
            chmod 755 "$part"
        fi
        absent "$target/$name" || exit 1
        mv "$part" "$target/$name"
    fi
done

if [ "$old" != "$v5" ]; then stage_file menu.json || exit 1; fi
sync
check_paths || exit 1
for name in $files; do
    regular "$target/$name" && cmp -s "$source/$name" "$target/$name" || exit 1
done
# Also repair an otherwise identical script copied without execute permission.
if [ ! -x "$target/bin/rollback-v5.sh" ]; then
    chmod u+x "$target/bin/rollback-v5.sh"
    sync
fi
installed_files_present || exit 1
if [ "$old" = "$v5" ]; then
    [ "$(menu_version)" = "$v5" ]
    exit 0
fi
regular "$part" && [ "$(digest "$part")" = "$v5" ] || exit 1
[ "$(menu_version)" = "$old" ] || exit 1
mv -f "$part" "$target/menu.json"
sync
[ "$(menu_version)" = "$v5" ]

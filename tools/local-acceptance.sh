#!/usr/bin/env bash
# Usage: bash tools/local-acceptance.sh GROUP PROFILE [PROFILE...]
set -euo pipefail
cd "$(dirname "$0")/.."
group=${1:?group}
shift
common=$(git rev-parse --path-format=absolute --git-common-dir)
gitdir=$(git rev-parse --absolute-git-dir)
# A linked checkout has a private HEAD and index under the shared Git directory.
case "$gitdir" in
    "$common") container_gitdir=/git ;;
    "$common"/*) container_gitdir="/git/${gitdir#"$common"/}" ;;
    *) echo "Git directory $gitdir is outside $common" >&2; exit 1 ;;
esac
cache=${KINDLE_UI_CACHE:-"$(dirname "$common")/builds/ui-cache"}
image="$cache/koreader-appimage-$(uname -m | sed 's/arm64/aarch64/')-v2025.10.AppImage"
tmp=$(mktemp -d /tmp/kindlehf-accept.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
ref=$(git rev-parse --verify 'HEAD^{commit}')
base=$(python3 -c 'import json; print(json.load(open("tools/regression/catalog.json"))["mainBase"])')
pair=${KINDLE_ACCEPT_ZIPS:-"$tmp/zips"}
if [[ ! -f "$image" ]]; then echo "Missing $image" >&2; exit 1; fi
if [[ "$pair" == "$tmp/zips" ]]; then
    for side in base candidate; do
        source_ref="$ref"
        if [[ "$side" == base ]]; then source_ref="$base"; fi
        TZ=UTC python3 -B tools/build.py --ref "$source_ref" --distribution --package kindle.zip --output "$pair/$side" |tail -1
    done
fi
mkdir "$tmp/profiles"
if [[ $# -eq 0 ]]; then set -- compact paperwhite12 paperwhite12-landscape; fi
for profile; do
    docker run --rm --pull=never --tmpfs /tmp:exec,size=650m --network none --user "$(id -u):$(id -g)" \
        -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/repo \
        -e "GIT_DIR=$container_gitdir" -e GIT_COMMON_DIR=/git -e GIT_WORK_TREE=/repo -e GIT_OPTIONAL_LOCKS=0 \
        -v "$PWD:/repo:ro" -v "$common:/git:ro" -v "$image:/appimage:ro" \
        -v "$pair:/zips:ro" -v "$tmp/profiles:/out" -w /repo koreader-ui-test \
        python3 -B tools/run_acceptance.py --group "$group" --profile "$profile" \
        --base-zip /zips/base/kindle.zip --candidate-zip /zips/candidate/kindle.zip \
        --candidate "$ref" --output "/out/$profile" --appimage /appimage
done

#!/bin/bash
# bash desktop.sh ARCH ARM_INPUTS EXTRACTED_APPIMAGE NATIVE_DIR NEW_OUTPUT [AARCH64_DEBS_OR_X86_QEMU]
set -euo pipefail
arch=$1
recipe=$(cd "$(dirname "$0")" && pwd)
inputs=$(cd "$2" && pwd)
app=$(cd "$3" && pwd)
native=$(cd "$4" && pwd)
mkdir "$5"
out=$(cd "$5" && pwd)
img=koreader/kokindle@sha256:7cdf21972cc3a8b9021cafcc0c4934354b37ea998e210bf234cd307301e68742
case "$arch" in
aarch64) expected=66d4adf8b7b0d2442af38fd01cc3010d82d13c8e98ca564cccd383c93b306732
 build_image=koreader-ui-test:latest
 opts=(--platform linux/arm64 -v "$(cd "$6" && pwd):/debs:ro");;
x86_64) expected=ca00b1434befa4ae0cf8093af99ef61e49e52851d51fab066068c9c218fce9f4
 build_image=$img
 opts=(--platform linux/amd64)
 if [ -n "${6:-}" ]; then opts+=(-v "$6:/q64:ro"); fi;;
*) exit 2;;
esac
test "$(shasum -a 256 "$app/libs/libwrap-mupdf.so" | cut -d' ' -f1)" = "$expected"
docker run --rm --platform linux/amd64 --network none -v "$inputs:/in:ro" -v "$out:/out" -v "$recipe:/recipe:ro" "$img" bash -ec '
sed "/^if \\[ -x \\/q64 /,\$d" /recipe/compile.sh > /tmp/prepare.sh
. /tmp/prepare.sh
mkdir -p /tmp/prepared/base/build/$tc/thirdparty
cp -R "$t/mupdf" "$t/minizip" "/tmp/prepared/base/build/$tc/thirdparty/"
cp -R ffi-cdecl utils wrap-mupdf.c wrap-mupdf.h origin.ldflags /tmp/prepared/base/
cp -R "$inc" /tmp/prepared/inc
tar cf /out/desktop-base.tar -C /tmp/prepared base inc
'
docker run --rm --network none "${opts[@]}" -v "$out:/prepared:ro" -v "$out:/dest" -v "$app/libs:/libs:ro" -v "$native:/tx:ro" -v "$recipe:/recipe:ro" --entrypoint bash "$build_image" /recipe/desktop-build.sh

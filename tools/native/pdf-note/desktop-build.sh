#!/bin/bash
set -euo pipefail
cd /dest
if [ -d /debs ]; then
 (
  cd /debs
  sha256sum --quiet -c /recipe/aarch64.sha256
  mapfile -t packages < <(awk '{print $2}' /recipe/aarch64.sha256)
  DEBIAN_FRONTEND=noninteractive dpkg -i "${packages[@]}" > /dest/install.log
 )
fi
mkdir -p /tmp/staged
tar xf /prepared/desktop-base.tar -C /tmp/staged
command -v gcc g++ make ar ld
gcc --version | head -1
export LC_ALL=C
uname -m
mkdir -p build aes
if [ -x /q64 ]; then
 mkdir -p bin
 for tool in gcc g++; do
  printf '#!/bin/sh\nexec /q64 /usr/bin/%s -wrapper /q64 "$@"\n' "$tool" > bin/$tool
  chmod +x bin/$tool
 done
 export PATH=/dest/bin:$PATH
fi
src=/tmp/staged/base/build/arm-kindlehf-linux-gnueabihf/thirdparty
flags="-O2 -g -pipe -fomit-frame-pointer -DNDEBUG -fdata-sections -ffunction-sections -ffile-prefix-map=/tmp/staged/base/= -fPIC"
make -j4 -C "$src/mupdf/source" AR=ar CC=gcc CXX=g++ LDFLAGS= \
 "XCFLAGS=$flags -fvisibility=hidden -DNOBUILTINFONT -DFZ_PLOTTERS_CMYK=0 -DHAVE_LIBAES=1 -DHAVE_LIBARCHIVE=1 -DHAVE_WEBP=1" USE_ARGUMENT_FILE=no barcode=no brotli=no mujs=no tesseract=no USE_SYSTEM_CURL=yes HAVE_SYS_CURL=no USE_SYSTEM_FREETYPE=yes SYS_FREETYPE_CFLAGS=-I/tmp/staged/inc/freetype2 SYS_FREETYPE_LIBS= USE_SYSTEM_HARFBUZZ=yes SYS_HARFBUZZ_CFLAGS=-I/tmp/staged/inc/harfbuzz SYS_HARFBUZZ_LIBS= USE_SYSTEM_LIBARCHIVE=yes SYS_LIBARCHIVE_CFLAGS=-I/tmp/staged/inc SYS_LIBARCHIVE_LIBS= USE_SYSTEM_LIBJPEG=yes SYS_LIBJPEG_LIBS= USE_SYSTEM_ZLIB=yes SYS_ZLIB_CFLAGS=-I/tmp/staged/inc SYS_ZLIB_LIBS= ZLIB_CFLAGS=-I/tmp/staged/inc OUT=/dest/build OS=Other build=release shared=no verbose=no libs
for c in "$src"/minizip/source/aes/*.c; do
 gcc $flags -DHAVE_AES -c "$c" -o "aes/$(basename "$c" .c).o"
done
ar rcs libaes.a aes/*.o
gcc $flags -Wall -fvisibility=hidden -I"$src/mupdf/source/include" -c /tmp/staged/base/wrap-mupdf.c -o wrap.o
gcc $flags -Wall -Wextra -Werror -fvisibility=hidden -I"$src/mupdf/source/include" -c /tx/note-transaction.c -o tx.o
cp /tmp/staged/base/ffi-cdecl/wrap-mupdf_cdecl.c /dest/combined.c
printf '\ncdecl_func(kindlehf_note_%s_v1)\n' begin update restore commit drop >> /dest/combined.c
for mode in control production; do
 cdecl=/tmp/staged/base/ffi-cdecl/wrap-mupdf_cdecl.c
 obj=
 if [ "$mode" = production ]; then cdecl=/dest/combined.c; obj=tx.o; fi
 mkdir -p "$mode"
 /tmp/staged/base/utils/gen_linker_exports.sh ld "$mode/args" "$mode/exports" "$cdecl"
 gcc -shared -Wl,-O1,--as-needed,--gc-sections -Wl,@/tmp/staged/base/origin.ldflags -Wl,--build-id=none -Wl,-soname,libwrap-mupdf.so -Wl,@"$mode/args" -Wl,-z,defs -o "$mode/libwrap-mupdf.so.raw" wrap.o $obj build/libmupdf.a build/libmupdf-third.a libaes.a /libs/lib{archive,freetype,harfbuzz,jpeg,webp,webpdemux,z}.so.* -lm
 objcopy --strip-unneeded "$mode/libwrap-mupdf.so.raw" "$mode/libwrap-mupdf.so"
 nm -D --defined-only "$mode/libwrap-mupdf.so" | awk '{print $NF}' | sort -u > "$mode/symbols"
 nm -D --defined-only /libs/libwrap-mupdf.so | awk '{print $NF}' | sort -u > original-symbols
 (cat original-symbols; if [ "$mode" = production ]; then printf 'kindlehf_note_%s_v1\n' begin commit drop restore update; fi) | sort | diff -u - "$mode/symbols"
 for f in /libs/libwrap-mupdf.so "$mode/libwrap-mupdf.so"; do readelf -d "$f" | grep -E 'NEEDED|SONAME|RPATH'; done
 wc -l "$mode/symbols"
 sha256sum "$mode/libwrap-mupdf.so"
done


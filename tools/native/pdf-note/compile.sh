#!/bin/bash
source /home/ko/.bashrc
set -euo pipefail
export LC_ALL=C
tc=arm-kindlehf-linux-gnueabihf
mkdir -p /home/ko/base /out/{prod,build,aes,staging/lib,staging/include}
cd /home/ko/base
tar xf /in/base.tar
dir=build/$tc
t=$dir/thirdparty
mkdir -p "$t"
ln -s /out/staging "$dir/staging"
for dep in zlib libwebp libarchive freetype2 harfbuzz mupdf libjpeg-turbo minizip; do
 s="$t/$dep/source"
 mkdir -p "$s"
 if [ -f "/in/$dep.tar" ]; then
  tar xf "/in/$dep.tar" -C "$s"
 elif [ "$dep" = mupdf ]; then
  (cd "$t/mupdf" && cmake -E tar xf /in/mupdf && mv mupdf-1.26.10-source/* source/)
 else
  tar xf "/in/$dep" -C "$s" --strip-components=1
 fi
done
mapfile -t patches < <(sed -nE 's/^ +([^ ]+\.patch)$/\1/p' thirdparty/mupdf/CMakeLists.txt)
test "${#patches[@]}" = 10
for f in "${patches[@]}"; do patch --batch --fuzz=0 -p1 -d "$t/mupdf/source" < "thirdparty/mupdf/$f"; done
ln -s /out/build "$t/mupdf/build"
inc=/out/staging/include
cp -R "$t/freetype2/source/include" "$inc/freetype2"
mkdir -p "$inc"/{aes,webp,harfbuzz}
cp "$t/harfbuzz/source/src/"*.h "$inc/harfbuzz/"
cp "$t/libjpeg-turbo/source/src/"j*.h "$inc/"
cp "$t/libwebp/source/src/webp/"*.h "$inc/webp/"
cp "$t/libarchive/source/libarchive/"archive*.h "$inc/"
cp "$t/minizip/source/aes/"*.h "$inc/aes/"
cp "$t/zlib/source/zlib.h" "$inc/"
mkdir -p "$inc/contrib/minizip"
cp "$t/zlib/source/contrib/minizip/crypt.h" "$inc/contrib/minizip/"
cat >/tmp/config.cmake <<EOS
set(Z_HAVE_UNISTD_H 1)
set(JPEG_LIB_VERSION 80)
set(VERSION 3.1.2)
set(LIBJPEG_TURBO_VERSION_NUMBER 3001002)
set(C_ARITH_CODING_SUPPORTED 1)
set(D_ARITH_CODING_SUPPORTED 1)
set(WITH_SIMD 1)
configure_file("$PWD/$t/zlib/source/zconf.h.cmakein" "$inc/zconf.h")
configure_file("$PWD/$t/libjpeg-turbo/source/src/jconfig.h.in" "$inc/jconfig.h")
EOS
cmake -P /tmp/config.cmake
echo "44a87ce50d69cb5a52f5f84099a862f0814eb9912f65bde939ddda3daf74cce2  $inc/jconfig.h
4824af6045d35a80f6bf61d218073ffaff3e8638de7ed2e05303457a7c99340d  $inc/zconf.h" | sha256sum -c -
if [ -x /q64 ]; then
 mkdir /tmp/wrappers
 for tool in gcc g++; do
  printf '#!/bin/sh\nexec /q64 %s -wrapper /q64 "$@"\n' "$(command -v "$tc-$tool")" > "/tmp/wrappers/$tc-$tool"
  chmod +x "/tmp/wrappers/$tc-$tool"
 done
 export PATH=/tmp/wrappers:$PATH
fi
"$tc-gcc" --version
flags='-O2 -g -pipe -fomit-frame-pointer -DNDEBUG -fdata-sections -ffunction-sections -ffile-prefix-map=/home/ko/base/= -march=armv7-a -mtune=cortex-a9 -mfpu=neon -mthumb -mfloat-abi=hard -fPIC'
for n in archive freetype harfbuzz jpeg webp webpdemux z; do cp /libs/lib"$n".so.* /out/staging/lib/lib"$n".so; done
cp /native/note-transaction.{c,h} /out/prod/
sha256sum /out/prod/note-transaction.{c,h}
cp ffi-cdecl/wrap-mupdf_cdecl.c /out/prod/combined.c
printf '\ncdecl_func(kindlehf_note_%s_v1)\n' begin update restore commit drop >> /out/prod/combined.c
utils/gen_linker_exports.sh "$tc-ld" /out/prod/link_args /out/prod/link_exports /out/prod/combined.c
utils/gen_linker_exports.sh "$tc-ld" /out/wrap-mupdf.link_args /out/wrap-mupdf.link_exports ffi-cdecl/wrap-mupdf_cdecl.c
"$tc-gcc" $flags -fvisibility=hidden -Wall -I"$t/mupdf/source/include" -c wrap-mupdf.c -o /out/wrap-mupdf-1.o
"$tc-gcc" $flags -fvisibility=hidden -Wall -Wextra -Werror -I"$t/mupdf/source/include" -c /out/prod/note-transaction.c -o /out/prod/transaction.o
if [ ! -f /out/staging/lib/libaes.a ]; then
 mkdir -p /out/aes
 for src in "$dir"/thirdparty/minizip/source/aes/*.c; do
  "$tc-gcc" $flags -DHAVE_AES -Wno-error=implicit-function-declaration -c "$src" -o "/out/aes/$(basename "$src" .c).o"
 done
 "$tc-ar" qc /out/staging/lib/libaes.a /out/aes/*.o
 "$tc-ranlib" /out/staging/lib/libaes.a
fi
make -j4 -C /home/ko/base/build/arm-kindlehf-linux-gnueabihf/thirdparty/mupdf/source AR=arm-kindlehf-linux-gnueabihf-ar CC=arm-kindlehf-linux-gnueabihf-gcc CXX=arm-kindlehf-linux-gnueabihf-g++ LDFLAGS= 'XCFLAGS= -O2 -g -pipe -fomit-frame-pointer -DNDEBUG -fdata-sections -ffunction-sections -ffile-prefix-map=/home/ko/base/= -march=armv7-a -mtune=cortex-a9 -mfpu=neon -mthumb -mfloat-abi=hard -fPIC -fvisibility=hidden -DNOBUILTINFONT -DFZ_PLOTTERS_CMYK=0 -DHAVE_LIBAES=1 -DHAVE_LIBARCHIVE=1 -DHAVE_WEBP=1' USE_ARGUMENT_FILE=no barcode=no brotli=no mujs=no tesseract=no USE_SYSTEM_CURL=yes HAVE_SYS_CURL=no USE_SYSTEM_FREETYPE=yes SYS_FREETYPE_CFLAGS=-I/home/ko/base/build/arm-kindlehf-linux-gnueabihf/staging/include/freetype2 SYS_FREETYPE_LIBS= USE_SYSTEM_HARFBUZZ=yes SYS_HARFBUZZ_CFLAGS=-I/home/ko/base/build/arm-kindlehf-linux-gnueabihf/staging/include/harfbuzz SYS_HARFBUZZ_LIBS= USE_SYSTEM_LIBARCHIVE=yes SYS_LIBARCHIVE_CFLAGS=-I/home/ko/base/build/arm-kindlehf-linux-gnueabihf/staging/include SYS_LIBARCHIVE_LIBS= USE_SYSTEM_LIBJPEG=yes SYS_LIBJPEG_LIBS= USE_SYSTEM_ZLIB=yes SYS_ZLIB_CFLAGS=-I/home/ko/base/build/arm-kindlehf-linux-gnueabihf/staging/include SYS_ZLIB_LIBS= ZLIB_CFLAGS=-I/home/ko/base/build/arm-kindlehf-linux-gnueabihf/staging/include OUT=/home/ko/base/build/arm-kindlehf-linux-gnueabihf/thirdparty/mupdf/build OS=Other build=release shared=no verbose=no libs
cd /out
"$tc-gcc" -shared -Wl,-O1,--as-needed,--gc-sections -Wl,@/home/ko/base/origin.ldflags -Wl,--build-id=none -Wl,-soname,libwrap-mupdf.so -Wl,@wrap-mupdf.link_args -o libwrap-mupdf.so.raw wrap-mupdf-1.o build/libmupdf.a build/libmupdf-third.a staging/lib/libaes.a staging/lib/lib{archive,freetype,harfbuzz,jpeg,webp,webpdemux,z}.so -lm
"$tc-objcopy" --only-keep-debug libwrap-mupdf.so.raw libwrap-mupdf.so.dbg
"$tc-objcopy" --add-gnu-debuglink=libwrap-mupdf.so.dbg --strip-unneeded libwrap-mupdf.so.raw libwrap-mupdf.so
sha256sum libwrap-mupdf.so
for f in /libs/libwrap-mupdf.so libwrap-mupdf.so; do
 "$tc-objcopy" --remove-section=.gnu_debuglink "$f" "/tmp/$(basename "$(dirname "$f")")-stripped"
done
cmp /tmp/libs-stripped /tmp/.-stripped
echo STOCK_MATCH_EXCEPT_DEBUGLINK
cd /out
"$tc-gcc" -shared -Wl,-O1,--as-needed,--gc-sections -Wl,@/home/ko/base/origin.ldflags -Wl,--build-id=none -Wl,-soname,libwrap-mupdf.so -Wl,@prod/link_args -o prod/libwrap-mupdf.so.raw wrap-mupdf-1.o prod/transaction.o build/libmupdf.a build/libmupdf-third.a staging/lib/libaes.a staging/lib/lib{archive,freetype,harfbuzz,jpeg,webp,webpdemux,z}.so -lm
"$tc-objcopy" --only-keep-debug prod/libwrap-mupdf.so.raw prod/libwrap-mupdf.so.dbg
"$tc-objcopy" --add-gnu-debuglink=prod/libwrap-mupdf.so.dbg --strip-unneeded prod/libwrap-mupdf.so.raw prod/libwrap-mupdf.so
sha256sum prod/libwrap-mupdf.so
( "$tc-nm" -D --defined-only /libs/libwrap-mupdf.so | awk '{print $NF}'; printf 'kindlehf_note_%s_v1\n' begin update restore commit drop ) | sort > expected
"$tc-nm" -D --defined-only prod/libwrap-mupdf.so | awk '{print $NF}' | sort | diff -u expected -
echo EXPORT_CHECK_OK

#!/bin/sh
# libxml2.so.2 without ICU for the AppImage. Ubuntu's libxml2 links ICU (libicuuc + a 30 MB
# libicudata, ~8 MB compressed) only for extra character encodings; mldr and darlingserver just
# parse UTF-8 entitlement plists. Same upstream version as the container's libxml2 (2.9.14), so the
# soname and symbol versions match what Darling was linked against. Runs inside the build container.
set -eu
V=2.9.14
OUT=/build/libxml2-min
[ -f "$OUT/lib/libxml2.so.2" ] && exit 0
cd /build
[ -d libxml2-$V ] || curl -sL https://download.gnome.org/sources/libxml2/2.9/libxml2-$V.tar.xz | tar xJ
cd libxml2-$V
./configure --prefix=$OUT --disable-static --without-icu --without-python --without-lzma \
	--without-http --without-ftp --without-debug CFLAGS="-O2 -march=x86-64-v2"
make -j"$(nproc)"
make install

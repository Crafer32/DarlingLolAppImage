#!/bin/sh
# Minimal libLLVM for Iridium (Darling's Metal shader compiler), which only uses ~80 functions of
# the LLVM C API: read bitcode, walk the IR and run a few passes. Ubuntu's libLLVM brings every
# backend plus z3, libxml2 and ICU (~195 MB in the AppImage); this one has no backends and no
# external libraries. Built from the exact commit of the container's libllvm23, so it behaves the
# same. Runs inside the build container.
# Only the C API functions Iridium looks up (scripts/llvm-exports.txt) are exported, and unused code is
# dropped at link time (57 -> 30 MB). Regenerate that list when darling-lol's Iridium changes:
#   strings -a libiridium.dylib | grep -E '^_?LLVM[A-Z][A-Za-z0-9]+$' | sed 's/^_//' | sort -u
set -eu
COMMIT=$(dpkg-query -W -f '${Version}' libllvm23 | sed -n 's/.*+\([0-9a-f]\{12\}\)-.*/\1/p')
[ -n "$COMMIT" ] || { echo "Could not read the LLVM commit from libllvm23" >&2; exit 1; }
OUT=/build/llvm-min
STAMP="$COMMIT $(sha256sum /repo/scripts/llvm-exports.txt | cut -c1-12) tag-darlinglol"
[ -f "$OUT/.commit" ] && [ "$(cat "$OUT/.commit")" = "$STAMP" ] && exit 0
cd /build
# llvm/ also includes headers from libc/ (shared math) and third-party/
SRC=$(ls -d /build/llvm-project-$COMMIT*/ 2>/dev/null | head -1)
if [ -z "$SRC" ] || [ ! -d "$SRC/libc" ]; then
	curl -sL "https://github.com/llvm/llvm-project/archive/$COMMIT.tar.gz" |
		tar xz --wildcards --no-wildcards-match-slash "llvm-project-$COMMIT*/llvm" "llvm-project-$COMMIT*/cmake" "llvm-project-$COMMIT*/third-party" "llvm-project-$COMMIT*/libc"
	SRC=$(ls -d /build/llvm-project-$COMMIT*/ | head -1)
fi
cmake -S "$SRC/llvm" -B /build/llvm-min-exports-build -G Ninja \
	-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$OUT" \
	-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
	-DCMAKE_C_FLAGS='-march=x86-64-v2 -mtune=generic -ffunction-sections -fdata-sections' \
	-DCMAKE_CXX_FLAGS='-march=x86-64-v2 -mtune=generic -ffunction-sections -fdata-sections' \
	-DCMAKE_SHARED_LINKER_FLAGS='-Wl,--gc-sections' -DLLVM_DYLIB_EXPORTED_SYMBOL_FILE= \
	-DLLVM_TARGETS_TO_BUILD= -DLLVM_ENABLE_PROJECTS= \
	-DLLVM_BUILD_LLVM_DYLIB=ON -DLLVM_LINK_LLVM_DYLIB=OFF \
	-DLLVM_ENABLE_Z3_SOLVER=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
	-DLLVM_ENABLE_TERMINFO=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_FFI=OFF -DLLVM_ENABLE_LIBPFM=OFF \
	-DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF \
	-DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF
# LLVM's own version script exports everything ("global: *"); replace it, before linking, with one that
# exports only Iridium's functions and keeps the same version tag (LLVM_DYLIB_EXPORTED_SYMBOL_FILE
# can't be used: it adds a second version script and ld rejects the duplicate tag)
MAP=/build/llvm-min-exports-build/lib/tools/llvm-shlib/simple_version_script.map
TAG=$(sed -n 's/^\([A-Za-z0-9_.]*\) *{.*/\1/p' "$MAP" | head -1)
[ -n "$TAG" ] || { echo "Could not read the version tag from $MAP" >&2; exit 1; }
# Our own tag instead of LLVM's (LLVM_23.1): distros whose Mesa links the same LLVM major (Fedora 45:
# libLLVM.so.23.1) must never bind their LLVM symbols to this cut-down copy, or the other way round
TAG=DARLINGLOL_LLVM_23
{ echo "$TAG { global:"; sed 's/$/;/' /repo/scripts/llvm-exports.txt; echo "local: *; };"; } > "$MAP"
# ninja does not track the version script: force the relink so a changed export list or tag is applied
rm -f /build/llvm-min-exports-build/lib/libLLVM.so*
ninja -C /build/llvm-min-exports-build -j"$(nproc)" LLVM
mkdir -p "$OUT/lib"
rm -f "$OUT"/lib/libLLVM.so.*
cp -L /build/llvm-min-exports-build/lib/libLLVM.so.* "$OUT/lib/"
strip --strip-unneeded "$OUT"/lib/libLLVM.so.*
echo "$STAMP" > "$OUT/.commit"
ls -l "$OUT/lib"

#!/bin/sh
# Builds the darling-lol AppImage from scratch in a rootless podman container.
#   scripts/build.sh            full build (sources ~5 GB, build ~1-2 h)
#   STEP=compile scripts/build.sh    resume at the Darling compile (sources already fetched and patched)
#   STEP=appimage scripts/build.sh   only re-assemble the AppImage
# Needs: podman, ~60 GB free, network. The container uses Ubuntu 24.04 (glibc 2.39) + LLVM 23,
# so the result runs on any x86-64 distro with glibc >= 2.39.
set -eu
REPO=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${WORK:-$REPO/work}
DARLING_LOL_REF=${DARLING_LOL_REF:-152173b}
# open upstream pull requests applied on top, in this order (diffs in patches/upstream-prs/, each on top of the previous);
# none since 1.6: all the ones 1.5 needed are merged (the 1.5 diffs are in patches/old/)
UPSTREAM_PRS=${UPSTREAM_PRS-}
JOBS=${JOBS:-$(nproc)}
IMAGE=darling-lol-appimage-build:noble
mkdir -p "$WORK" "$REPO/release"
podman image exists $IMAGE || podman build -t $IMAGE "$REPO/container"
run() { podman run --rm --cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt label=disable \
	-v "$WORK:/build" -v "$REPO:/repo:ro" -w /build/darling-lol \
	-v "$WORK/usr-local:/usr/local" $IMAGE sh -euc "$1"; }
mkdir -p "$WORK/usr-local"

if [ "${STEP:-all}" = all ]; then
	[ -d "$WORK/darling-lol" ] || git clone https://github.com/lucannez64/darling-lol.git "$WORK/darling-lol"
	git -C "$WORK/darling-lol" checkout -q "$DARLING_LOL_REF"
	# portable build: darling-lol's tools compile with -march=native, which would only run on CPUs like the builder's
	grep -rlZ -e '-march=native' "$WORK/darling-lol/tools" | xargs -0r sed -i 's/-march=native/-march=x86-64-v2/g'
	# the X11 transport library path is read at run time (the AppImage mounts at a different path each run)
	git -C "$WORK/darling-lol" apply "$REPO/patches/darling-lol-xshm-env.patch"
	for pr in $UPSTREAM_PRS; do
		git -C "$WORK/darling-lol" apply "$REPO/patches/upstream-prs/pr$pr.diff"
		echo "applied upstream PR #$pr"
	done
	run 'git lfs install --skip-repo >/dev/null; python3 scripts/configure.py --guest-user lol --prefix /build/prefix && python3 scripts/prepare.py'
	patch -d "$WORK/darling-lol/build/darling-src" -p1 < "$REPO/patches/darling-rootless.patch"
	# soft FD limit fallback; darling-lol PR #107 makes the same change, so skip it when that's in
	if patch -d "$WORK/darling-lol/build/darling-src" -p1 --dry-run -s -f < "$REPO/patches/darling-rootless-fdlimit.patch" >/dev/null; then
		patch -d "$WORK/darling-lol/build/darling-src" -p1 < "$REPO/patches/darling-rootless-fdlimit.patch"
	fi
	# darling-lol >= 6505ecf drags client-drawn windows natively (#87); keep ours only for older refs
	if patch -d "$WORK/darling-lol/build/darling-src" -p1 --dry-run -s -f < "$REPO/patches/darling-window-drag.patch" >/dev/null; then
		patch -d "$WORK/darling-lol/build/darling-src" -p1 < "$REPO/patches/darling-window-drag.patch"
	else
		echo "darling-window-drag.patch does not apply (darling-lol has native window drag): skipped"
	fi
	# darlingserver's cs_verify.cpp includes libxml2 (and so ICU's C++ templates) inside extern "C"
	if patch -d "$WORK/darling-lol/build/darling-src" -p1 --dry-run -s -f < "$REPO/patches/darling-cs-verify-icu.patch" >/dev/null; then
		patch -d "$WORK/darling-lol/build/darling-src" -p1 < "$REPO/patches/darling-cs-verify-icu.patch"
	fi
	# Riot Client 143 imports the sandbox_extension_* calls from libSystem (libsystem_sandbox), not only
	# libsandbox.1.dylib; stubs posted by BaGutti on darling-lol #171. darling-lol >= 73a43cd has them
	# (the patch still applies there, since it only appends, and would define them twice)
	if ! grep -q sandbox_extension_issue_file "$WORK/darling-lol/build/darling-src/src/sandbox/sandbox.c" &&
		patch -d "$WORK/darling-lol/build/darling-src" -p1 --dry-run -s -f < "$REPO/patches/darling-sandbox-extensions-143.patch" >/dev/null; then
		patch -d "$WORK/darling-lol/build/darling-src" -p1 < "$REPO/patches/darling-sandbox-extensions-143.patch"
	fi
fi
if [ "${STEP:-all}" = all ] || [ "$STEP" = compile ]; then
	# COMPONENTS and DARLING_SKIP_*: same as darling-lol scripts/build.sh; since 2026-12 prepare.py does not fetch the submodules of the parts left out
	run "cmake -S build/darling-src -B build/darling-src/build -G 'Unix Makefiles' -DCMAKE_BUILD_TYPE= -DTARGET_i386=OFF \
		-DCMAKE_INSTALL_PREFIX=/usr/local -DENABLE_METAL=ON -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
		-DCOMPONENTS=cli,gui_frameworks,gui_stubs -DDARLING_SKIP_LEGACY_LIBRESSL=ON -DDARLING_SKIP_OPENJDK=ON -DDARLING_FAST_STUBS=ON \
		-DCMAKE_C_FLAGS='-O3 -march=x86-64-v2 -mtune=generic -pipe' -DCMAKE_CXX_FLAGS='-O3 -march=x86-64-v2 -mtune=generic -pipe' \
		&& cmake --build build/darling-src/build --parallel $JOBS && cmake --install build/darling-src/build \
		&& python3 -m venv build/venv && build/venv/bin/pip install -q -r requirements.txt \
		&& DPREFIX=/build/prefix sh scripts/install-runtime.sh"
fi

# MAJOR.MINOR: bump MINOR for each release, MAJOR for big changes (1.0, 1.1, ... 2.0)
VERSION=${VERSION:-$(cat "$REPO/VERSION")}
run 'sh /repo/scripts/build-llvm-min.sh'
run 'sh /repo/scripts/build-libxml2-min.sh'
run 'sh /repo/scripts/build-ffmpeg.sh'
run "VERSION=$VERSION sh /repo/scripts/build-appdir.sh"
# Maximum compression: usr/ goes into the AppImage as one xz -9e tarball (x86 BCJ filter, 128 MiB
# dictionary), ~12% smaller than zstd -22. The official AppImage runtime only reads zstd/zlib squashfs,
# but AppRun unpacks usr/ to ~/.darling-lol/runtime on first run anyway, so it unpacks this instead.
# VERSION and BUILD stay outside: AppRun reads them before unpacking. XZ=0 skips it.
if [ "${XZ:-1}" = 1 ]; then
	tar -C "$WORK/AppDir/usr" --owner=0 --group=0 --numeric-owner -cf - . |
		xz -T1 --x86 --lzma2=preset=9e,dict=128MiB > "$WORK/AppDir/payload.tar.xz"
	find "$WORK/AppDir/usr" -mindepth 1 -depth ! -path "$WORK/AppDir/usr/share" ! -path "$WORK/AppDir/usr/share/darling-lol" \
		! -path "$WORK/AppDir/usr/share/darling-lol/VERSION" ! -path "$WORK/AppDir/usr/share/darling-lol/BUILD" -exec rm -rf {} +
fi
[ -x "$WORK/appimagetool" ] || curl -sL -o "$WORK/appimagetool" https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage
[ -f "$WORK/runtime-x86_64" ] || curl -sL -o "$WORK/runtime-x86_64" https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64
chmod +x "$WORK/appimagetool"
# zstd level 22 (the maximum) with 1 MiB blocks. appimagetool's bundled mksquashfs only has zstd, so
# xz isn't an option. The AppImage is read once per version (AppRun unpacks the runtime on first run)
# update information for AppImageUpdate / Gear Lever: the .zsync next to each GitHub release asset
UPDATE_INFO=${UPDATE_INFO-"gh-releases-zsync|Crafer32|DarlingLolAppImage|latest|DarlingLol-*x86_64.AppImage.zsync"}
(cd "$REPO/release" && ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$WORK/appimagetool" --runtime-file "$WORK/runtime-x86_64" --comp zstd \
	${UPDATE_INFO:+-u "$UPDATE_INFO"} \
	--mksquashfs-opt -Xcompression-level --mksquashfs-opt 22 --mksquashfs-opt -b --mksquashfs-opt 1M \
	"$WORK/AppDir" "$REPO/release/DarlingLol-$VERSION-x86_64.AppImage")
python3 "$REPO/scripts/check-appimage.py" "$REPO/release/DarlingLol-$VERSION-x86_64.AppImage"
echo "Done: release/DarlingLol-$VERSION-x86_64.AppImage"

#!/bin/sh
# Runs INSIDE the build container (see scripts/build.sh). Assembles /build/AppDir.
set -eu
V=${VERSION:?}
A=/build/AppDir
P=/build/darling-lol
rm -rf $A; mkdir -p $A/usr/bin $A/usr/lib/darling-lol $A/usr/share/darling-lol
# Darling (sin setuid: el modo rootless se activa solo)
install -m755 /usr/local/bin/darling /usr/local/bin/darlingserver /usr/local/bin/darling-coredump $A/usr/bin/
mkdir -p $A/usr/libexec; cp -a /usr/local/libexec/darling $A/usr/libexec/
find $A/usr/libexec/darling -perm /6000 -exec chmod u-s,g-s {} + 2>/dev/null || true
chmod -R a+rX $A/usr/libexec/darling
# Darling's userland ships man pages and vim; nothing in the game path uses them (~80 MB)
rm -rf $A/usr/libexec/darling/usr/share/man $A/usr/libexec/darling/usr/share/vim
# More command-line userland the Riot Client and the game never call (vim, BIND and Berkeley DB tools,
# groff, file's magic database, the word list and docs): ~8 MB. zsh, bash and terminfo stay for --shell
for b in vi vim view ex rview rvim vimdiff xxd dig host nslookup nsupdate delv file groff groffer nroff troff \
	db_archive db_checkpoint db_codegen db_deadlock db_dump db_hotbackup db_load db_printlog db_recover db_stat \
	db_upgrade db_verify; do rm -f $A/usr/libexec/darling/usr/bin/$b; done
rm -rf $A/usr/libexec/darling/usr/share/groff $A/usr/libexec/darling/usr/share/dict \
	$A/usr/libexec/darling/usr/share/doc $A/usr/libexec/darling/usr/share/file
# macOS's bundled Ruby 2.6 and Python 2.7 (~112 MB): nothing in the Riot Client or the game uses
# them, and the launcher scripts run on the host's python3
D=$A/usr/libexec/darling
rm -rf $D/System/Library/Frameworks/Ruby.framework $D/System/Library/Frameworks/Python.framework \
	$D/usr/lib/ruby $D/usr/lib/libruby*.dylib $D/Library/Ruby $D/Library/Python
# macOS's Perl 5.18 and 5.28 (~16 MB): same as Ruby and Python, nothing in the game path runs perl
rm -rf $D/System/Library/Perl $D/Library/Perl
for b in perl perl5.18 perl5.28 perlbug perlbug5.18 perlbug5.28 perldoc perldoc5.18 perldoc5.28 \
	perlivp perlivp5.18 perlivp5.28 perlthanks perlthanks5.18 perlthanks5.28; do rm -f $D/usr/bin/$b; done
for b in erb gem irb rake rdoc ri ruby testrb python python2.7 python2.7-config python-config pydoc pydoc2.7; do rm -f $D/usr/bin/$b; done
# Librerías del host de ABI variable, empaquetadas junto a mldr
B=$A/usr/libexec/darling/usr/lib/host-bundle; mkdir -p $B
# libGLU: Darling's OpenGL framework loads it, and without it the Riot installer aborts at launch
# (seen on a Void laptop with no glu package)
# libxml2.so.2: mldr and darlingserver parse entitlements with it since darling-lol cf1fc55; distros on
# libxml2 >= 2.14 only ship libxml2.so.16 (Arch), so without it darlingserver doesn't start
# (built without ICU by scripts/build-libxml2-min.sh, see there)
LIBS="libjpeg.so.8 libgif.so.7 libtiff.so.6 libfuse.so.2 libGLU.so.1"
LIBXML2=$(readlink -f /build/libxml2-min/lib/libxml2.so.2)
# ffmpeg 6.1 built with decoders/demuxers only and no external libraries (scripts/build-ffmpeg.sh):
# same sonames Darling expects, ~15 MB instead of ~160 MB of distro codecs
FFMPEG=${FFMPEG:-/build/ffmpeg-min/lib}
# Minimal libLLVM for Iridium (scripts/build-llvm-min.sh): no backends, no z3/libxml2/ICU
LLVM=$(readlink -f /build/llvm-min/lib/libLLVM.so.23.1)
EXCL='/(libc|libm|libdl|libpthread|librt|ld-linux-x86-64|libresolv|libutil|libgcc_s|libstdc\+\+|libGL|libEGL|libGLX|libGLdispatch|libgbm|libdrm|libvulkan|libX11|libX11-xcb|libXext|libXau|libXdmcp|libXfixes|libXrender|libxcb[^/]*|libwayland[^/]*|libasound|libpulse[^/]*|libdbus-1|libsystemd|libudev|libfontconfig|libfreetype|libexpat|libz|libbsd|libmd|libcap|libgpg-error|libgcrypt|liblzma|libzstd|libbz2|libcrypto|libssl|libselinux|libpcre2-8|libglib-2.0|libgobject-2.0|libgio-2.0|libgmodule-2.0|libblkid|libmount|liblz4)\.so'
{ for l in $LIBS; do p=$(ldconfig -p | grep -m1 -P "^\s$l " | sed 's/.*=> //'); echo $p; ldd $p | awk '{print $3}'; done
  echo $LIBXML2; ldd $LIBXML2 | awk '{print $3}'
  echo $LLVM; ldd $LLVM | awk '{print $3}'; } | grep / | sort -u | grep -v -E "$EXCL" | while read f; do cp -L "$f" $B/; done
# Own file name and SONAME: with LLVM's libLLVM.so.23.1, a host Mesa built on the same LLVM major (Fedora 45)
# takes this cut-down copy instead of the system one and EGL fails (eglGetDisplay -> NO_DISPLAY, CGL 10017)
mv $B/$(basename $LLVM) $B/libLLVM-darlinglol.so.23
patchelf --set-soname libLLVM-darlinglol.so.23 $B/libLLVM-darlinglol.so.23
ln -sf libLLVM-darlinglol.so.23 $B/libLLVM-23.so
mv $B/$(basename $LIBXML2) $B/libxml2.so.2
for l in libavcodec.so.60 libavformat.so.60 libavutil.so.58 libswresample.so.4; do cp -L "$FFMPEG/$l" $B/; done
for f in $B/*.so*; do [ -L "$f" ] || patchelf --set-rpath '$ORIGIN' "$f"; done
patchelf --set-rpath '$ORIGIN/../../lib/host-bundle' $A/usr/libexec/darling/usr/libexec/darling/mldr
patchelf --set-rpath '$ORIGIN/../libexec/darling/usr/lib/host-bundle' $A/usr/bin/darlingserver
# libcrypto.so.3 for distros on OpenSSL 4 (Fedora 45). Not in host-bundle: AppRun copies it there only
# when the system has no libcrypto.so.3, so a newer system OpenSSL 3 is never shadowed
mkdir -p $A/usr/lib/darling-lol/fallback
cp -L $(ldconfig -p | grep -m1 -P '^\slibcrypto.so.3 ' | sed 's/.*=> //') $A/usr/lib/darling-lol/fallback/libcrypto.so.3
ldd $A/usr/lib/darling-lol/fallback/libcrypto.so.3
# Transporte X11 SHM de darling-lol
install -m755 $P/build/libdarling-xshm.so $A/usr/lib/darling-lol/
# Iridium lleva la ruta absoluta del LLVM de Ubuntu: dejar solo el nombre (lo resuelve el RUNPATH de mldr)
python3 /repo/scripts/fix-llvm-path.py $(grep -rl -a /usr/lib/llvm-23/lib/libLLVM-23.so /build/prefix/Users/lol $A/usr/libexec/darling 2>/dev/null) || true
# Runtime por usuario (overlays) + system_profiler
tar -C /build/prefix/Users/lol -cf $A/usr/share/darling-lol/guest-runtime.tar RuntimeFrameworks RuntimeLibraries libDarlingXShm.dylib
install -m755 /build/prefix/usr/sbin/system_profiler $A/usr/share/darling-lol/system_profiler
# Proyecto (scripts y plantillas; se renderiza en el PC del usuario)
mkdir -p $A/usr/share/darling-lol/project
cp -a $P/scripts $P/tools $P/upstream $P/requirements.txt $P/LICENSE $P/NOTICE.md $A/usr/share/darling-lol/project/
rm -rf $A/usr/share/darling-lol/project/scripts/__pycache__
cp /repo/appdir/fonts.conf $A/usr/share/darling-lol/
mkdir -p $A/usr/share/darling-lol/fonts && cp /usr/share/fonts/truetype/dejavu/DejaVuSans.ttf /usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf $A/usr/share/darling-lol/fonts/
install -m755 /repo/appdir/watch.py $A/usr/share/darling-lol/watch.py
install -m755 /repo/appdir/autoplay.py $A/usr/share/darling-lol/autoplay.py
echo "$V" > $A/usr/share/darling-lol/VERSION
# Build ID: two builds of the same version get different runtime folders, so testing a rebuild
# never reuses a stale unpacked runtime
echo "$V-$(date -u +%Y%m%d%H%M%S)" > $A/usr/share/darling-lol/BUILD
# Lanzador + escritorio
install -m755 /repo/appdir/AppRun $A/AppRun
cp $P/darling-lol.png $A/darling-lol.png; cp $P/darling-lol.png $A/.DirIcon
cat > $A/darling-lol.desktop <<D
[Desktop Entry]
Type=Application
Name=League of Legends (darling-lol)
Comment=League of Legends for macOS on Darling, rootless
Exec=AppRun
Icon=darling-lol
Terminal=false
Categories=Game;
D
du -sh $A $B

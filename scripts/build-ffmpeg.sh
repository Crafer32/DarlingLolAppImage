#!/bin/sh
# Minimal ffmpeg 6.1 for the AppImage: only the decoders, demuxers and parsers for the formats the Riot
# Client and League play (MP4/MOV and WebM/Matroska video with H.264, HEVC, VP8, VP9; AAC, MP3, Opus,
# Vorbis, FLAC and PCM audio), no external libraries. Same sonames as Ubuntu 24.04's ffmpeg
# (libavcodec.so.60...), which is what Darling's native wrappers were built against. Runs inside the
# build container; rebuilt only when this script changes.
set -eu
V=6.1.1
OUT=/build/ffmpeg-min
STAMP=$(sha256sum "$0" | cut -c1-12)
[ -f "$OUT/.stamp" ] && [ "$(cat "$OUT/.stamp")" = "$STAMP" ] && exit 0
cd /build
[ -d ffmpeg-$V ] || curl -sL https://ffmpeg.org/releases/ffmpeg-$V.tar.xz | tar xJ
cd ffmpeg-$V
make distclean >/dev/null 2>&1 || true
rm -rf "$OUT"
./configure --prefix=$OUT --enable-shared --disable-static --disable-programs \
	--disable-doc --disable-network --disable-autodetect --disable-everything \
	--disable-postproc --disable-avdevice --disable-avfilter --enable-swresample --enable-swscale --enable-zlib \
	--enable-decoder=h264,hevc,vp8,vp9,aac,aac_latm,mp3,mp3float,opus,vorbis,flac,pcm_s16le,pcm_s16be,pcm_s24le,pcm_f32le,pcm_u8 \
	--enable-demuxer=mov,matroska,mp3,ogg,wav,aac,flac \
	--enable-parser=h264,hevc,vp8,vp9,aac,aac_latm,mpegaudio,opus,vorbis,flac \
	--enable-protocol=file --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,vp9_superframe_split \
	--extra-cflags="-O2 -march=x86-64-v2"
make -j"$(nproc)"
make install
echo "$STAMP" > "$OUT/.stamp"

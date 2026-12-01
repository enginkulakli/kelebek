#!/bin/bash
set -euo pipefail
revision=f46e514491172d15bd74b4abb1814cd2f05a763e
mkdir -p build/ffmpeg-src build/media
cd build/ffmpeg-src
curl --fail --location --retry 3 "https://codeload.github.com/FFmpeg/FFmpeg/tar.gz/$revision" -o ../ffmpeg-source.tar.gz
tar xzf ../ffmpeg-source.tar.gz --strip-components=1
cp RELEASE VERSION
extra=()
tls=--enable-securetransport
if [[ ${1:-} == windows-x64 ]]; then
    tls=--enable-schannel
    extra+=(--enable-cross-compile --target-os=mingw32 --arch=x86_64 --cross-prefix=x86_64-w64-mingw32- --extra-ldflags=-static)
else
    export MACOSX_DEPLOYMENT_TARGET=13.0
    extra+=(--extra-cflags=-mmacosx-version-min=13.0 --extra-ldflags=-mmacosx-version-min=13.0)
fi
./configure --disable-autodetect "$tls" ${extra[@]+"${extra[@]}"} --disable-debug --disable-doc --disable-ffplay --disable-avdevice --disable-encoders --enable-encoder=aac,alac,pcm_s16le,mpeg4 --disable-filters --enable-filter=aresample,anull,null,scale,format,aformat --disable-x86asm
make -j4
if [[ -f ffmpeg.exe ]]; then cp ffmpeg.exe ffprobe.exe ../media/; else cp ffmpeg ffprobe ../media/; fi
cp COPYING.LGPLv2.1 ../media/

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/cache
set -e
swiftc -swift-version 5 -module-cache-path build/cache -parse-as-library shared/*.swift mac/{App,Engine,Host,SafariBridge,SafariStatus}.swift safari/Channel.swift tests/mac-handoff.swift -o build/mac-handoff
url=https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/gear1/prog_index.m3u8
curl -fsSL --max-time 25 "$url" >build/list25
awk '/^#EXTINF/{if(++n>5)exit} {print} END {print "#EXT-X-ENDLIST"}' build/list25 >build/short25
node tests/mac-handoff.cjs "$url" build/short25 build/messages25
CFFIXED_USER_HOME=$(mktemp -d "$PWD/build/home25-XXXXXX") build/mac-handoff build/messages25
url=https://test-streams.mux.dev/x36xhzz/url_2/193039199_mp4_h264_aac_ld_7.m3u8
curl -fsSL --max-time 25 "$url" >build/mux25
node tests/mac-handoff.cjs "$url" build/mux25 build/mux-messages25
CFFIXED_USER_HOME=$(mktemp -d "$PWD/build/muxhome-XXXXXX") build/mac-handoff build/mux-messages25

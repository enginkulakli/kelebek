#!/bin/bash
set -euo pipefail
target=$1/Resources
mkdir -p "$target"
opts=()
if [[ ${KELEBEK_SIGN_ID:--} != - ]]; then opts+=(--codesign-identity "$KELEBEK_SIGN_ID"); fi
"${KELEBEK_BUILD_PYTHON:-python3}" -m PyInstaller --clean --noconfirm --onedir --name yt-dlp --specpath build --workpath build/freeze --distpath "$target" --collect-all yt_dlp --collect-all yt_dlp_ejs ${opts[@]+"${opts[@]}"} scripts/engine-entry.py
mkdir -p "$target/media"
cp build/media/{ffmpeg,ffprobe,COPYING.LGPLv2.1} "$target/media/"
cp "$(command -v deno)" "$target/media/deno"
for tool in ffmpeg ffprobe; do scripts/sign-mac.sh "$target/media/$tool"; done
scripts/sign-mac.sh "$target/media/deno" --entitlements scripts/deno-entitlements.plist
for tool in "$target/yt-dlp/yt-dlp" "$target/media/"{ffmpeg,ffprobe,deno}; do
    lipo -verify_arch arm64 "$tool"
    codesign --verify --strict "$tool"
done
"$target/yt-dlp/yt-dlp" --version
"$target/media/ffmpeg" -version
"$target/media/ffprobe" -version
"$target/media/deno" eval 'if (2+2 !== 4) Deno.exit(1)'

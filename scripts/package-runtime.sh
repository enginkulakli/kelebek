#!/bin/bash
set -euo pipefail
target=$1/Resources
mkdir -p "$target"
opts=()
if [[ ${KELEBEK_SIGN_ID:--} != - ]]; then opts+=(--codesign-identity "$KELEBEK_SIGN_ID"); fi
"${KELEBEK_BUILD_PYTHON:-python3}" -m PyInstaller --paths windows --clean --noconfirm --onedir --name yt-dlp --specpath build --workpath build/freeze --distpath "$target" --collect-all yt_dlp --collect-all yt_dlp_ejs ${opts[@]+"${opts[@]}"} scripts/engine-entry.py
"${KELEBEK_BUILD_PYTHON:-python3}" scripts/runtime-licenses.py "$target/Lisanslar"
curl -fsSL --retry 3 https://raw.githubusercontent.com/denoland/deno/v2.9.8/LICENSE.md -o "$target/Lisanslar/Deno.txt"
mkdir -p "$target/media"
cp build/media/{ffmpeg,ffprobe,COPYING.LGPLv2.1} "$target/media/"
cp "$(command -v deno)" "$target/media/deno"
for tool in ffmpeg ffprobe; do scripts/sign-mac.sh "$target/media/$tool"; done
scripts/sign-mac.sh "$target/media/deno" --entitlements scripts/deno-entitlements.plist
for tool in "$target/yt-dlp/yt-dlp" "$target/media/"{ffmpeg,ffprobe,deno}; do
    lipo "$tool" -verify_arch arm64
    codesign --verify --strict "$tool"
done
"$target/yt-dlp/yt-dlp" --version
"$target/media/ffmpeg" -version
"$target/media/ffprobe" -version
"$target/media/deno" eval 'if (2+2 !== 4) Deno.exit(1)'

while IFS= read -r -d '' binary; do
    if file -b "$binary" | grep -q 'Mach-O'; then
        lipo "$binary" -verify_arch arm64
        codesign --verify --strict "$binary"
        if otool -L "$binary" | tail -n +2 | grep -Eq '^[[:space:]]+/(Users|opt|usr/local|Library/Frameworks)/'; then
            echo "Paket dışı kitaplık: $binary" >&2
            exit 1
        fi
    fi
done < <(find "$target/yt-dlp" "$target/media" -type f -print0)

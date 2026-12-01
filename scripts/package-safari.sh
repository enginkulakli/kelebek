#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
appex=build/root/Kelebek.app/Contents/PlugIns/KelebekSafari.appex
mkdir -p "$appex/Contents"/{MacOS,Resources}
swiftc -swift-version 5 -O -target arm64-apple-macos13 -module-cache-path build/cache -parse-as-library -application-extension \
    -module-name KelebekSafari -Xlinker -e -Xlinker _NSExtensionMain safari/Channel.swift safari/Handler.swift -o "$appex/Contents/MacOS/KelebekSafari"
python3 scripts/safari-resources.py "$appex/Contents"
codesign --force --sign "${KELEBEK_SIGN_ID:--}" --timestamp=none --entitlements safari/entitlements.plist "$appex"
codesign --verify --strict "$appex"

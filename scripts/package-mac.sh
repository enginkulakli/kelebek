#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/root/Kelebek.app/Contents
mkdir -p "$app"/{Resources,MacOS} build/cache
swiftc -swift-version 5 -O -target arm64-apple-macos13 -module-cache-path build/cache mac/*.swift safari/Channel.swift -o "$app/MacOS/Kelebek"
cp -R extension "$app/Resources/"
cp extension-id.txt LICENSE assets/Kelebek.icns "$app/Resources/"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIdentifier</key><string>tr.kelebek.indir</string>
<key>CFBundleExecutable</key><string>Kelebek</string>
<key>CFBundleName</key><string>Kelebek</string>
<key>CFBundleDevelopmentRegion</key><string>tr</string>
<key>CFBundleIconFile</key><string>Kelebek.icns</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
scripts/package-safari.sh
plutil -lint "$app/Info.plist"
codesign --force --sign "${KELEBEK_SIGN_ID:--}" --timestamp=none build/root/Kelebek.app
codesign --verify --deep --strict build/root/Kelebek.app
pkgbuild --component build/root/Kelebek.app --install-location /Applications --identifier tr.kelebek.indir.pkg --version 0.2.0 build/Kelebek-0.2.0-macOS-arm64.pkg

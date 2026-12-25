#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/root/Kelebek.app/Contents
export KELEBEK_MAC_VERSION=0.4.0 KELEBEK_MAC_BUILD=23
export KELEBEK_GIT_COMMIT="${KELEBEK_GIT_COMMIT:-$(git rev-parse HEAD)}"
export KELEBEK_SIGN_ID="${KELEBEK_SIGN_ID:--}"
if [[ -n ${KELEBEK_NOTARY_PROFILE:-} && ( $KELEBEK_SIGN_ID != 'Developer ID Application:'* || ${KELEBEK_INSTALLER_ID:-} != 'Developer ID Installer:'* ) ]]; then
    echo 'Noter onayı için Developer ID Application ve Developer ID Installer kimlikleri gerekli.' >&2
    exit 1
fi
mkdir -p "$app"/{Resources,MacOS} build/cache
swiftc -swift-version 5 -O -target arm64-apple-macos13 -module-cache-path build/cache shared/*.swift mac/*.swift safari/Channel.swift -o "$app/MacOS/Kelebek"
cp -R extension "$app/Resources/"
cp extension-id.txt LICENSE assets/Kelebek.icns "$app/Resources/"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIdentifier</key><string>tr.kelebek.indir</string>
<key>CFBundleExecutable</key><string>Kelebek</string>
<key>CFBundleName</key><string>Kelebek</string>
<key>CFBundleDevelopmentRegion</key><string>tr</string>
<key>CFBundleIconFile</key><string>Kelebek.icns</string>
<key>CFBundleShortVersionString</key><string>$KELEBEK_MAC_VERSION</string>
<key>KelebekGitCommit</key><string>$KELEBEK_GIT_COMMIT</string>
<key>CFBundleVersion</key><string>$KELEBEK_MAC_BUILD</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
python3 scripts/sound.py "$app/Resources/kelebek.wav"
scripts/package-runtime.sh "$app"
scripts/package-safari.sh
plutil -lint "$app/Info.plist"
scripts/sign-mac.sh build/root/Kelebek.app
codesign --verify --deep --strict build/root/Kelebek.app
pkg="build/Kelebek-$KELEBEK_MAC_VERSION-macOS-arm64.pkg"
pkgbuild --analyze --root build/root build/components.plist
python3 - <<'PY'
import plistlib
from pathlib import Path
p=Path("build/components.plist")
entries=plistlib.loads(p.read_bytes())
app=next(entry for entry in entries if entry["RootRelativeBundlePath"]=="Kelebek.app")
app["BundleIsRelocatable"]=False
app["BundleOverwriteAction"]="upgrade"
p.write_bytes(plistlib.dumps([app]))
PY
args=()
if [[ -n ${KELEBEK_INSTALLER_ID:-} ]]; then args+=(--sign "$KELEBEK_INSTALLER_ID"); fi
pkgbuild --root build/root --component-plist build/components.plist --install-location /Applications \
    --identifier tr.kelebek.indir.pkg --version "$KELEBEK_MAC_VERSION.$KELEBEK_MAC_BUILD" ${args[@]+"${args[@]}"} "$pkg"
if [[ -n ${KELEBEK_NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$pkg" --keychain-profile "$KELEBEK_NOTARY_PROFILE" --wait
    xcrun stapler staple "$pkg"
    spctl --assess --type install --verbose "$pkg"
fi

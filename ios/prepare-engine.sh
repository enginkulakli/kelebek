#!/bin/bash
set -e
cd "$(dirname "$0")/.."
mkdir -p build/pyios build/packages
fetch() {
    if ! test -f "$1"; then curl -fsSL --retry 2 "$2" -o "$1.tmp"; mv "$1.tmp" "$1"; fi
    echo "$3  $1" | shasum -a 256 -c -
}
fetch build/pyios.tgz https://github.com/beeware/Python-Apple-support/releases/download/3.13-b20/Python-3.13-iOS-support.b20.tar.gz 817b564fc4cc89be39ae1b165c8e1840efcbbfa3dfdd4e66dc2937319ce229a5
fetch build/yt.whl https://files.pythonhosted.org/packages/30/1e/f4bf64ca733135e609696c6df77a6c22c6d4909b6e293e4563ae51ea335c/yt_dlp-2026.11.23-py3-none-any.whl e9188e0c559905f7ee05acc1ba0b6fb3f310e7565bf6dea5f62b5300e0775e35
fetch build/ca.whl https://files.pythonhosted.org/packages/6d/39/5eec3296860b94ac20bb8ed807725b88f6adfab3f343df592afd975f5f86/certifi-2026.11.20-py3-none-any.whl 7422df25243767b9877031a2248cb14d09ddac9beee846f4cef3d5c9191d488f
tar xzf build/pyios.tgz -C build/pyios
unzip -qo build/yt.whl -d build/packages
unzip -qo build/ca.whl -d build/packages
set -e
cd ios
export PROJECT_DIR=$PWD PLATFORM_FAMILY_NAME=iOS PRODUCT_BUNDLE_IDENTIFIER=tr.kelebek.indir.mobile
for platform in iphoneos iphonesimulator; do
export EFFECTIVE_PLATFORM_NAME=-$platform CODESIGNING_FOLDER_PATH="$PWD/../build/engine/$platform"
bash embed-engine.sh
done
bash prepare-player.sh

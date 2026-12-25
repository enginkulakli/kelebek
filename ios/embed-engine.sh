#!/bin/bash
set -e
cd "$PROJECT_DIR"
root=../build/pyios/Python.xcframework
source "$root/build/utils.sh"
export EXPANDED_CODE_SIGN_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
export ARCHS=arm64
install_python "$root"
dest="$CODESIGNING_FOLDER_PATH/Frameworks/Python.framework"
mkdir -p "$dest"
rsync -a --exclude Headers "$root/$SLICE_FOLDER/Python.framework/" "$dest/"
codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$dest"
lib="$CODESIGNING_FOLDER_PATH/python/lib/python3.13"
mkdir -p "$lib/site-packages"
rsync -a --exclude __pycache__ ../build/packages/ "$lib/site-packages/"
cp kelebek_extract.py "$lib/site-packages/"
rm -rf "$lib/test" "$lib/idlelib" "$lib/tkinter"

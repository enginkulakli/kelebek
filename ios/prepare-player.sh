#!/bin/bash
set -e
cd "$(dirname "$0")/.."
mkdir -p build
{
  echo '(()=>{'
  echo 'const muxjs=(()=>{const globalThis={window:{}};'
  echo '/* mux.js 6.3.0'
  cat ios/vendor/mux/LICENSE
  echo '*/'
  cat ios/vendor/mux/mux-mp4.min.js
  echo ';return globalThis.muxjs})();'
  cat safari/browser-download.js ios/Safari/transmux.js ios/Safari/player.js
  echo '})();'
} >build/ios-player.js

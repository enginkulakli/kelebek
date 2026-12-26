#!/bin/bash
set -e
cd "$(dirname "$0")/.."
mkdir -p build
{
  echo '(()=>{'
  cat safari/browser-download.js ios/Safari/player.js
  echo '})();'
} >build/ios-player.js

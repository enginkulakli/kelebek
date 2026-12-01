#!/bin/bash
set -euo pipefail
bundle=$1
shift
identity=${KELEBEK_SIGN_ID:--}
args=(--timestamp=none)
if [[ $identity == 'Developer ID Application:'* ]]; then args=(--timestamp --options runtime); fi
codesign --force --sign "$identity" "${args[@]}" "$@" "$bundle"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-pad}" in
  mac)
    scheme=AnyScribbleMac
    destination="platform=macOS,arch=$(uname -m)"
    signing="CODE_SIGN_IDENTITY=-"
    # Preserve stable development signing on configured machines.
    if [[ -f Local.xcconfig ]] && grep -Eq '^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*[A-Za-z0-9]+' Local.xcconfig; then
      signing="CODE_SIGN_IDENTITY=Apple Development"
    fi
    ;;
  pad)
    scheme=AnyScribble
    destination="generic/platform=iOS Simulator"
    signing="CODE_SIGNING_ALLOWED=NO"
    ;;
  *)
    echo "Usage: $0 [mac|pad]" >&2
    exit 2
    ;;
esac
xcodebuild -quiet -project AnyScribble.xcodeproj -scheme "$scheme" -destination "$destination" \
  -derivedDataPath "build/$scheme" "$signing" build

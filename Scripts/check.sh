#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

swift test
common=(-project DeepDesk.xcodeproj -scheme DeepDesk -configuration Release)
xcodebuild "${common[@]}" -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath build/mac CODE_SIGN_IDENTITY=- build
xcodebuild "${common[@]}" -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/ios ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" build

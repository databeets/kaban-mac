#!/bin/sh
# Builds Kaban.app (Release) into build/DerivedData/Build/Products/Release/Kaban.app.
# Extra arguments are passed to xcodebuild, for example a build setting.
set -eu
cd "$(dirname "$0")/.."
xcodebuild -project KabanMac.xcodeproj -scheme KabanMac -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath build/DerivedData "$@" build
echo "Built build/DerivedData/Build/Products/Release/Kaban.app"

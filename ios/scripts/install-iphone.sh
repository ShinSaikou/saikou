#!/usr/bin/env bash
# Build, sign and install on the specified paired iPhone. Use the same team on subsequent installs.
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 TEAM_ID DEVICE_ID" >&2
    exit 64
fi
team="$1"
device="$2"
cd "$(dirname "$0")/.."
if [ ! -f Embedded/lib/iphoneos/libopenj9.a ]; then
    echo "Build the Java VM for iphoneos first. See ios/vm/README.md." >&2
    exit 66
fi

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
xcodegen generate
xcodebuild -project Saikou.xcodeproj -scheme Saikou -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
    DEVELOPMENT_TEAM="$team" SAIKOU_PERSONAL_BUILD=YES build
app="build/DerivedData/Build/Products/Release-iphoneos/Saikou.app"
xcrun devicectl device install app --device "$device" "$app"
xcrun devicectl device process launch --device "$device" com.shinsaikou

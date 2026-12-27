#!/bin/bash
# make-swift-app.sh: build the SwiftUI front end and wrap it, with the engine
# bundle inside, into a self-contained app.
#
#   make-swift-app.sh <engine rapidSTORM.app> <output-dir>
#
# The engine app (the wxWidgets build) is copied whole to
# Contents/Helpers/rapidSTORM Engine.app; the front end starts its launcher
# with --SimparmControl and talks the simparm text protocol over pipes.
set -euo pipefail
ENGINE=${1:?usage: $0 <engine rapidSTORM.app> <output-dir>}
OUT=${2:?usage: $0 <engine rapidSTORM.app> <output-dir>}
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$HERE/tier3/RapidSTORM

( cd "$PKG" && swift build -c release --arch arm64 2>&1 | tail -3 )
BIN=$(cd "$PKG" && swift build -c release --arch arm64 --show-bin-path)/RapidSTORM

APP=$OUT/rapidSTORM.app
C=$APP/Contents
rm -rf "$APP"
mkdir -p "$C/MacOS" "$C/Resources" "$C/Helpers"
cp "$BIN" "$C/MacOS/RapidSTORM"
cp "$PKG/Resources/Info.plist" "$C/Info.plist"
# Version and macOS floor follow the engine bundle (set VERSION/BUILD_NUMBER to override).
EV=$(plutil -extract CFBundleShortVersionString raw "$ENGINE/Contents/Info.plist")
EB=$(plutil -extract CFBundleVersion raw "$ENGINE/Contents/Info.plist")
EM=$(plutil -extract LSMinimumSystemVersion raw "$ENGINE/Contents/Info.plist")
plutil -replace CFBundleShortVersionString -string "${VERSION:-$EV}" "$C/Info.plist"
plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-$EB}" "$C/Info.plist"
plutil -replace LSMinimumSystemVersion -string "$EM" "$C/Info.plist"
printf 'APPL????' > "$C/PkgInfo"
[ -f "$ENGINE/Contents/Resources/rapidSTORM.icns" ] && cp "$ENGINE/Contents/Resources/rapidSTORM.icns" "$C/Resources/"
cp -R "$ENGINE" "$C/Helpers/rapidSTORM Engine.app"
codesign --force --deep --sign - "$C/Helpers/rapidSTORM Engine.app"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "built $APP ($(du -sh "$APP" | cut -f1))"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate
xcodebuild -project PocketRoom.xcodeproj -scheme PocketRoom -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
APP=build/Build/Products/Release-iphoneos/PocketRoom.app
[ -f "$APP/PocketRoom" ]
mkdir -p dist
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/Payload"
ditto "$APP" "$TMP/Payload/PocketRoom.app"
OUT="$PWD/dist/PocketRoom-0.1.0-unsigned.ipa"
rm -f "$OUT"
(cd "$TMP" && zip -qry "$OUT" Payload)
unzip -tq "$OUT"
echo "Unsigned IPA: $OUT"

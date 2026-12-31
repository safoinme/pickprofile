#!/bin/sh
# Builds and signs an app in build/. "build-app.sh" makes PickProfile.app; "build-app.sh e2e" makes the
# test copy, which has its own identifier and never starts a browser.
set -eu
cd "$(dirname "$0")"
BLOOD="${BLOOD:-$HOME/.blood/bin/blood}"
if [ "${1:-}" = e2e ]; then NAME="PickProfile E2E"; MAIN=pickprofile_e2e.main; ID=local.PickProfile.e2e; else NAME=PickProfile; MAIN=pickprofile.main; ID=local.PickProfile; fi
APP="build/$NAME.app"
# A steady signature keeps PickProfile the same app for macOS between builds. "-" signs without a certificate.
SIGN="${SIGN:-$(security find-identity -v -p codesigning | awk '/^ *1\)/ {print $2}')}"
V="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
grep -qF "version: \"$V\"" package.blood && grep -qF "VERSION: str = \"$V\"" home.blood || { echo "Info.plist, package.blood and home.blood give different versions" >&2; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
sed "s/local\.PickProfile/$ID/" Info.plist > "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp assets/PickProfile.icns LICENSE THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"
"$BLOOD" build "$MAIN" --release -o "$APP/Contents/MacOS/PickProfile"
codesign --force --options runtime --timestamp=none --sign "${SIGN:--}" "$APP"
codesign --verify --strict "$APP"
echo "built $APP"

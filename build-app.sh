#!/bin/sh
# Builds and signs an app in build/. "build-app.sh" makes PickProfile.app; "build-app.sh e2e" makes the
# test copy, which has its own identifier and never starts a browser.
# For a public release: SIGN="Developer ID Application: ..." ./build-app.sh
set -eu
cd "$(dirname "$0")"
BLOOD="${BLOOD:-$(command -v blood || echo "$HOME/.blood/bin/blood")}"
ID="$(plutil -extract CFBundleIdentifier raw Info.plist)"
case "${1:-}" in
  "") NAME=PickProfile; MAIN=pickprofile.main ;;
  e2e) NAME="PickProfile E2E"; MAIN=pickprofile_e2e.main; ID="$ID.e2e" ;;
  *) echo "usage: build-app.sh [e2e]" >&2; exit 1 ;;
esac
APP="build/$NAME.app"
# A steady signature keeps PickProfile the same app for macOS between builds. "-" signs without a certificate.
# Apple accepts only a signature with a timestamp from its server.
case "${SIGN:--}" in -) STAMP=--timestamp=none ;; *) STAMP=--timestamp ;; esac
SIGN="${SIGN:-$(security find-identity -v -p codesigning | awk '/^ *1\)/ {print $2}')}"
V="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
grep -qF "version: \"$V\"" package.blood && grep -qF "VERSION: str = \"$V\"" src/windows/home.blood || { echo "Info.plist, package.blood and home.blood give different versions" >&2; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$ID" "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp assets/PickProfile.icns src/mac/update.sh LICENSE THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"
"$BLOOD" build "$MAIN" --release -o "$APP/Contents/MacOS/PickProfile"
codesign --force --options runtime "$STAMP" --sign "${SIGN:--}" "$APP"
codesign --verify --strict "$APP"
echo "built $APP"

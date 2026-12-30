#!/bin/sh
# Builds and signs an app in build/. "build-app.sh" makes Hatpeg.app; "build-app.sh e2e" makes the
# test copy, which has its own identifier and never starts a browser.
set -eu
cd "$(dirname "$0")"
BLOOD="${BLOOD:-$HOME/.blood/bin/blood}"
if [ "${1:-}" = e2e ]; then NAME="Hatpeg E2E"; MAIN=hatpeg_e2e.main; ID=local.Hatpeg.e2e; else NAME=Hatpeg; MAIN=hatpeg.main; ID=local.Hatpeg; fi
APP="build/$NAME.app"
# A steady signature lets macOS remember folder access between builds. "-" signs without a certificate.
SIGN="${SIGN:-$(security find-identity -v -p codesigning | awk '/^ *1\)/ {print $2}')}"
mkdir -p "$APP/Contents/MacOS"
sed "s/local\.Hatpeg/$ID/" Info.plist > "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp assets/Hatpeg.icns "$APP/Contents/Resources/"
"$BLOOD" build "$MAIN" --release -o "$APP/Contents/MacOS/Hatpeg"
codesign --force --options runtime --timestamp=none --sign "${SIGN:--}" "$APP"
codesign --verify --strict "$APP"
echo "built $APP"

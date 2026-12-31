#!/bin/sh
# Puts PickProfile.app in build/PickProfile.dmg. For a public release, with a Developer ID and the
# name of a profile saved by "xcrun notarytool store-credentials":
#   SIGN="Developer ID Application: ..." NOTARY=<profile> ./build-dmg.sh
set -eu
cd "$(dirname "$0")"
./build-app.sh
DMG=build/PickProfile.dmg
STAGE="$(mktemp -d)"; chmod 755 "$STAGE"
trap 'rm -rf "$STAGE"' EXIT
ditto build/PickProfile.app "$STAGE/PickProfile.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
cp assets/dmg.png "$STAGE/.background/dmg.png"
# Where Finder puts the icons and the picture.
cp assets/dmg.DS_Store "$STAGE/.DS_Store"
rm -f "$DMG" "$DMG.sha256"
hdiutil create -quiet -volname PickProfile -srcfolder "$STAGE" -fs HFS+ -format ULFO "$DMG"
if [ -n "${NOTARY:-}" ]; then
  codesign --force --timestamp --sign "$SIGN" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY" --wait
  xcrun stapler staple "$DMG"
fi
(cd build && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "built $DMG"

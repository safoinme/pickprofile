#!/bin/sh
# Looks for a new version of PickProfile and gets it ready. It runs by itself, only when asked, so the app that
# waits for links has no network code in it. curl reads no settings of the person's (-q) and sends nothing of theirs.
#   update.sh look <releases>                       prints the newest version
#   update.sh get <releases> <version> <folder> <requirement>
#       puts PickProfile.app in the folder and prints "ready" if it has that version and that signature
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
SITE="$2"
fetch() { curl -q --silent --fail --proto "=${SITE%%:*}" --user-agent PickProfile --connect-timeout 15 "$@"; }

if [ "$1" = look ]; then
  # The page of the newest version has its number in the address. The page itself is not read.
  PAGE="$(fetch --max-time 30 --output /dev/null --write-out '%{redirect_url}' "$SITE/latest")"
  case "$PAGE" in "$SITE"/tag/v*) printf %s "${PAGE#"$SITE"/tag/v}" ;; *) exit 1 ;; esac
  exit 0
fi

VERSION="$3"; DIR="$4"; APP="$DIR/PickProfile.app"; DISK="$DIR/disk"
trap 'hdiutil detach -quiet -force "$DISK" 2>/dev/null || true; rm -f "$DIR/PickProfile.dmg"' EXIT
fetch --location --max-redirs 5 --max-time 600 --max-filesize 100000000 --output "$DIR/PickProfile.dmg" "$SITE/download/v$VERSION/PickProfile.dmg"
mkdir "$DISK"
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$DISK" "$DIR/PickProfile.dmg"
ditto "$DISK/PickProfile.app" "$APP"
# What is checked is the copy that will run.
[ -d "$APP" ] && [ ! -L "$APP" ]
codesign --verify --strict --deep --all-architectures -R "=$5" "$APP"
fact() { plutil -extract "$1" raw "$APP/Contents/Info.plist"; }
[ "$(fact CFBundleShortVersionString)" = "$VERSION" ]
NEEDS="$(fact LSMinimumSystemVersion)"
[ "$(printf '%s\n' "$NEEDS" "$(sw_vers -productVersion)" | sort -V | head -1)" = "$NEEDS" ]
printf ready

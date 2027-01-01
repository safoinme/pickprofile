#!/bin/bash
# copies.sh: real links through macOS while two copies of the test app exist, and after an update. It starts no browser.
# No other test copy may run meanwhile: it would get the link.
cd "$(dirname "$0")/.."
T=$(mktemp -d); SRC="build/PickProfile E2E.app"; NAME="PickProfile E2E.app"; B=$T/base
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
trap 'pkill -f "$T/"; "$LS" -u "$T/A/$NAME"; "$LS" -u "$T/B/$NAME"; rm -rf "$T"' EXIT 2>/dev/null
mkdir -p "$T/A" "$T/B" "$B/Google/Chrome/Default"; mkdir -m 700 "$B/PickProfile"
ditto "$SRC" "$T/A/$NAME"; ditto "$SRC" "$T/B/$NAME"
echo '{"setup_done":true,"hint_seen":true,"default_target":"com.google.Chrome/Default"}' > "$B/PickProfile/settings.json"
echo '{}' > "$B/Google/Chrome/Default/Preferences"; echo '{"profile":{"info_cache":{"Default":{"name":"Personal"}}}}' > "$B/Google/Chrome/Local State"
send() { open -g --env PICKPROFILE_E2E="$B" -a "$T/$1/$NAME" ${2:+"https://example.com/$2"} 2>/dev/null; }
opened() { # opened <name>: within 10 seconds
  for _ in $(seq 100); do grep -q "/$1$" "$B/opened.txt" 2>/dev/null && { echo "ok   a link arrives: $1"; return; }; sleep 0.1; done
  echo "FAIL a link was lost: $1"; BAD=1; }
send A cold; opened cold
send A warm; opened warm
send B second-copy; opened second-copy
send B
# The first copy opens its menu then, which closes when someone clicks elsewhere. Layer 101 is that of menus.
shows() { osascript -l JavaScript -e "ObjC.import('CoreGraphics'); ObjC.deepUnwrap(ObjC.castRefToObject(\$.CGWindowListCopyWindowInfo(1, 0))).filter(w => w.kCGWindowOwnerPID == $(pgrep -f "$T/A/") && w.kCGWindowLayer == 101 && w.kCGWindowBounds.Width > 100).length" | grep -q '^[1-9]'; }
for _ in $(seq 15); do shows && { SEEN=1; break; }; sleep 0.1; done
[ -n "$SEEN" ] && echo "ok   opening a second copy opens the menu" || { echo "FAIL opening a second copy opens no menu"; BAD=1; }
sleep 1
[ "$(pgrep -f "$T/" | wc -l)" -eq 1 ] && echo "ok   one copy runs" || { echo "FAIL more than one copy runs"; BAD=1; }
rm -rf "$T/A/$NAME"; ditto "$SRC" "$T/A/$NAME"; send A replaced-while-running; opened replaced-while-running
send B second-after-that; opened second-after-that
pkill -f "$T/A/"; rm -rf "$T/A/$NAME"; ditto "$SRC" "$T/A/$NAME"; send A; send A updated; opened updated
[ "$(sort "$B/opened.txt" | uniq -d | wc -l)" -eq 0 ] || { echo "FAIL a link opened twice"; BAD=1; }
[ -z "$BAD" ] && echo "copies: all passed" || { echo "copies: FAILED"; exit 1; }

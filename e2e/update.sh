#!/bin/bash
# update.sh: real updates of the test app, from a page on this Mac: one that works, and seven that must change nothing.
# It needs a signing certificate. No other test copy may run meanwhile. Takes about two minutes.
set -u
cd "$(dirname "$0")/.."
NAME="PickProfile E2E.app"; NEW=99.0.0; OLD="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
LS=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"; R="$T/releases"; mkdir "$R" "$T/next"
trap 'kill $(jobs -p) 2>/dev/null; pkill -f "$T/"; for a in "$T"/*/"$NAME"; do "$LS" -u "$a"; done; rm -rf "$T"' EXIT 2>/dev/null
CERT="${SIGN:-$(security find-identity -v -p codesigning | awk '/^ *1\)/ {print $2}')}"
[ -n "$CERT" ] || { echo "update: needs a signing certificate"; exit 1; }
SIGN="$CERT" ./build-app.sh e2e > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }
# The next version, from the same code.
cp -R assets e2e src LICENSE THIRD-PARTY-NOTICES.md Info.plist package.blood package.lock workspace.blood build-app.sh site "$T/next/"
sed -i '' "s/$OLD/$NEW/" "$T/next/Info.plist" "$T/next/package.blood" "$T/next/src/windows/home.blood"
SIGN="$CERT" "$T/next/build-app.sh" e2e > "$T/build.log" 2>&1 || { cat "$T/build.log"; exit 1; }

ID="$(plutil -extract CFBundleIdentifier raw "build/$NAME/Contents/Info.plist")"
sign() { codesign --force --options runtime --timestamp=none "$@" 2>/dev/null; }
offer() { # offer <case>: the next version as a download, after what the case does to it
  local D="$R/$1" A="$R/$1/stage/PickProfile.app"; mkdir -p "$D/stage"; echo "$NEW" > "$D/version"
  ditto "$T/next/build/$NAME" "$A"
  case "$1" in
    changed) echo more >> "$A/Contents/Resources/LICENSE" ;;
    unsigned) sign --sign - "$A" ;;
    other-app) sign --sign "$CERT" --identifier "$ID.other" "$A" ;;
    older) rm -rf "$A"; ditto "build/$NAME" "$A" ;;
    newer-macos) plutil -replace LSMinimumSystemVersion -string 99.0 "$A/Contents/Info.plist"; sign --sign "$CERT" "$A" ;;
    cut) touch "$D/cut" ;;
  esac
  if [ "$1" = no-disk ]; then echo nonsense > "$D/PickProfile.dmg"; else hdiutil create -quiet -volname PickProfile -srcfolder "$D/stage" -fs HFS+ -format ULFO "$D/PickProfile.dmg"; fi
  rm -rf "$D/stage"
}
CASES="changed unsigned other-app older newer-macos cut no-disk"
for c in $CASES good daily quit; do offer "$c" & done; wait
python3 -I e2e/releases.py "$R" & while [ ! -s "$R/port" ]; do sleep 0.1; done
AT="http://127.0.0.1:$(cat "$R/port")"

install() { # install <case> <settings>
  local B="$T/$1/base"; mkdir -p "$B/Google/Chrome/Default"; mkdir -m 700 "$B/PickProfile"; ditto "build/$NAME" "$T/$1/$NAME"; echo "$B" > "$T/$1/base.txt"
  echo "{\"setup_done\":true$2}" > "$B/PickProfile/settings.json"
  echo '{"rules":[{"pattern":"ruled.example","target":"com.google.Chrome/Default"}]}' > "$B/PickProfile/rules.json"
  echo '{}' > "$B/Google/Chrome/Default/Preferences"; echo '{"profile":{"info_cache":{"Default":{"name":"Personal"}}}}' > "$B/Google/Chrome/Local State"
}
run() { PICKPROFILE_E2E="$T/$1/base" PICKPROFILE_SCRIPT="$(cat)" "$T/$1/$NAME/Contents/MacOS/PickProfile" > "$T/$1/out" 2>&1; }
# Settings open with a key, because open menus of several copies close each other.
ask() { printf 'releases %s\nlink https://kept.example/\ncmd ,\nwait 0.8\nuse Settings\nscroll 2000\nwait 0.4\nclick Look for updates\nwait 1.5\n'"${3:-}"'click Update\nwait 0.1\nleft during\nwait %s\nleft after\nax\n' "$AT/$1" "$2"; }
version() { plutil -extract CFBundleShortVersionString raw "$T/$1/$NAME/Contents/Info.plist"; }
good() { if "${@:2}"; then echo "ok   $1"; else echo "FAIL $1"; BAD=1; fi; }
opened() { for _ in $(seq 100); do grep -q "$2" "$T/$1/base/opened.txt" 2>/dev/null && return 0; sleep 0.1; done; return 1; }

# A bad download changes nothing, and this version goes on working.
for c in $CASES; do install "$c" ""; { ask "$c" 12; echo "link https://ruled.example/after"; } | run "$c" & sleep 0.3; PIDS="${PIDS:-} $!"; done
# Someone who quits meanwhile wants it to end, not to come back.
install quit ',"quit_quietly":true'; { ask quit 0 | sed '/^wait 0$/,$d'; echo "cmd q"; echo "wait 15"; } | run quit & PIDS="$PIDS $!"
install daily ',"updates":true'; { echo "releases $AT/daily"; echo "use notice"; for _ in $(seq 13); do echo "wait 6"; echo ax; done; } | run daily & DAILY=$!
wait $PIDS
[ -z "${SHOW:-}" ] || tail -n 40 "$T"/*/out
for c in $CASES; do
  good "$c: says so" grep -q "The update did not work. Nothing changed" "$T/$c/out"
  good "$c: the same version is there" [ "$(version "$c")" = "$OLD" ]
  good "$c: its signature is whole" codesign --verify --strict "$T/$c/$NAME"
  good "$c: a link opens" opened "$c" ruled.example/after
  good "$c: nothing is left of it" grep -q "^after: left=0" "$T/$c/out"
  good "$c: it was downloaded" grep -q "^/$c/download/v$NEW/PickProfile.dmg PickProfile$" "$R/asked"
done

good "quit: it ended" [ -z "$(pgrep -f "$T/quit/")$(grep '^end$' "$T/quit/out")" ]
good "quit: the download was there" grep -q "^during: left=1" "$T/quit/out"
good "quit: it is gone" [ ! -e "$(sed -n 's/^folder //p' "$T/quit/out")" ]
good "quit: the same version is there" [ "$(version quit)" = "$OLD" ]

# These two fail too soon to see it.
for c in $CASES; do case "$c" in cut | no-disk) ;; *) good "$c: it was on the disk before" grep -q "^during: left=1" "$T/$c/out" ;; esac; done

# A good one replaces the app, which starts again with everything it had.
wait $DAILY
good "every day: it says that a version is out" grep -q "PickProfile $NEW is out" "$T/daily/out"
good "every day: it asked once" [ "$(grep -c '^/daily/' "$R/asked")" -eq 1 ]
install good ""; ask good 20 'stream https://ruled.example/during-\n' | run good
ENDED=$?
good "the old one ends by itself" [ "$ENDED" -eq 0 -a -z "$(grep '^end$' "$T/good/out")" ]
started() { for _ in $(seq 100); do grep -q '"updated":""' "$T/good/base/PickProfile/settings.json" && return 0; sleep 0.1; done; return 1; }
good "the new one starts by itself and knows it is new" started
good "one copy runs" [ "$(pgrep -f "$T/good/" | wc -l)" -eq 1 ]
good "the new version is there" [ "$(version good)" = "$NEW" ]
good "its signature is whole" codesign --verify --strict "$T/good/$NAME"
good "the link that waited still waits" grep -q kept.example "$T/good/base/PickProfile/waiting.json"
open -g -a "$T/good/$NAME" https://ruled.example/new 2>/dev/null
good "a link opens in the new one" opened good ruled.example/new
good "links kept opening during the update" [ "$(grep -c ruled.example/during- "$T/good/base/opened.txt")" -gt 20 ]
good "each link opened once" [ -z "$(sort "$T/good/base/opened.txt" | uniq -d)" ]
good "nothing is left on the disk" [ -z "$(hdiutil info | grep "$T")$(ls "$T/good" | grep -v -e base -e out -e "$NAME")" ]
[ -z "${BAD:-}" ] && echo "update: all passed" || { echo "update: FAILED"; exit 1; }

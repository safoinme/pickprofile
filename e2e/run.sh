#!/bin/bash
# Drives the test copy of Hatpeg (./build-app.sh e2e) with real links and checks what it would have opened.
# Pictures go to $1 (default build/shots). It uses made-up browsers in a temporary folder.
set -u
cd "$(dirname "$0")/.."
SHOTS="${1:-$PWD/build/shots}"; mkdir -p "$SHOTS"; SHOTS="$(cd "$SHOTS" && pwd)"
APP="$PWD/build/Hatpeg E2E.app/Contents/MacOS/Hatpeg"
LOGS="$(mktemp -d)"
# Every scene is its own copy of the app with its own folder. Scene 1 runs alone, because macOS hands its
# link to any copy that is open; the rest run at once.

# profiles <browser folder> <name>...   The first is Default, the others Profile 1, 2, ...
profiles() {
  local root="$BASE/$1" cache="" folder=Default n=0; shift
  for name in "$@"; do
    mkdir -p "$root/$folder"; echo '{}' > "$root/$folder/Preferences"
    cache="$cache${cache:+,}\"$folder\":{\"name\":\"$name\"}"
    n=$((n + 1)); folder="Profile $n"
  done
  echo "{\"profile\":{\"info_cache\":{$cache}}}" > "$root/Local State"
}
begin() { NAME="$1"; BASE="$(mktemp -d)"; }
again() { OUT="$(HATPEG_E2E="$BASE" HATPEG_SCRIPT="$(cat)" "$APP" 2>&1)"; }
opened() {
  local got; got="$(cat "$BASE/opened.txt" 2>/dev/null)"
  if [ "$got" = "$1" ]; then echo "ok   $NAME"; else echo "FAIL $NAME"; echo "  wanted: $1"; echo "  got:    $got"; echo "$OUT" | sed 's/^/  | /'; touch "$LOGS/failed"; fi
}
says() { if ! grep -qF -- "$1" <<< "$OUT"; then echo "FAIL $NAME: no \"$1\""; echo "$OUT" | sed 's/^/  | /'; touch "$LOGS/failed"; fi; }
end() { rm -r "$BASE"; }

six() { profiles Google/Chrome Fernhill Personal Studio; profiles "Microsoft Edge" Tidewater Accounts; }

# The only scene that goes through macOS; the others hand the app the same event themselves.
scene_1() {
begin "a number opens the link in that profile"; six
again <<S
look dark
open https://github.com/fernhill/app/pull/418
info picker
shot $SHOTS/six-dark.png
ax
look light
wait 0.4
shot $SHOTS/six-light.png
key 2
info after
S
opened "com.google.Chrome/Profile 1 https://github.com/fernhill/app/pull/418"
says "picker: visible=1"; says "after: visible=0"; [ -n "${SHOW:-}" ] && echo "$OUT"
end
}

scene_2() {
begin "eleven profiles"
profiles Google/Chrome Fernhill Personal Studio "Northwind Trading Company" Research Teaching
profiles "Microsoft Edge" Tidewater Accounts "Client portal" Archive
again <<S
look dark
link https://www.notion.so/fernhill/Roadmap-2027
shot $SHOTS/eleven-dark.png
look light
wait 0.4
shot $SHOTS/eleven-light.png
key 9
S
opened "com.microsoft.edgemac/Profile 2 https://www.notion.so/fernhill/Roadmap-2027"
end
}

scene_3() {
begin "two profiles"; profiles Google/Chrome Fernhill
again <<S
look dark
link http://intranet.example.com/holiday
shot $SHOTS/two-dark.png
look light
wait 0.4
shot $SHOTS/two-light.png
key 1
S
opened "com.google.Chrome/Default http://intranet.example.com/holiday"
end
}

scene_4() {
begin "arrows, Always and Return make a rule that opens the next link"; six
again <<S
look dark
link https://github.com/a/b
key right
key space
ax
shot $SHOTS/always-dark.png
key enter
link https://github.com/a/c
info second
S
opened "com.google.Chrome/Profile 1 https://github.com/a/b
com.google.Chrome/Profile 1 https://github.com/a/c"
says "second: visible=0"; [ -n "${SHOW:-}" ] && echo "$OUT"
end
}

scene_5() {
begin "Esc keeps the link and opens nothing"; six
again <<S
link https://example.com/later
key esc
info closed
S
opened ""; says "closed: visible=0"
grep -q "example.com/later" "$BASE/Hatpeg/waiting.json" || { echo "FAIL the put-off link was lost"; touch "$LOGS/failed"; }
end
}

scene_6() {
begin "several links are asked one after another"; six
again <<S
look dark
link https://one.example.com/ https://two.example.com/ https://three.example.com/
shot $SHOTS/three-links-dark.png
key 1
key 2
key 3
info done
S
opened "com.google.Chrome/Default https://one.example.com/
com.google.Chrome/Profile 1 https://two.example.com/
com.google.Chrome/Profile 2 https://three.example.com/"
end
}

scene_7() {
begin "a click opens on release inside the same tile"; six
again <<S
link https://example.com/click
press 150 200
release 420 200
info slid-away
S
opened ""; says "slid-away: visible=1"
end
}

scene_1 > "$LOGS/scene_1" 2>&1
for scene in $(compgen -A function scene_ | grep -v '_1$'); do $scene > "$LOGS/$scene" 2>&1 & done
wait
cat "$LOGS"/scene_*
if [ -e "$LOGS/failed" ]; then echo "e2e: FAILED"; RESULT=1; else echo "e2e: all passed"; RESULT=0; fi
rm -r "$LOGS"
exit $RESULT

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
begin() { BAD=""; NAME="$1"; BASE="$(mktemp -d)"; }
again() { OUT="$(HATPEG_E2E="$BASE" HATPEG_SCRIPT="$(cat)" "$APP" 2>&1)"; }
opened() {
  local got; got="$(cat "$BASE/opened.txt" 2>/dev/null)"
  if [ "$got" = "$1" ]; then echo "ok   $NAME"; else echo "FAIL $NAME"; echo "  wanted: $1"; echo "  got:    $got"; BAD=1; touch "$LOGS/failed"; fi
}
says() { if ! grep -qF -- "$1" <<< "$OUT"; then echo "FAIL $NAME: no \"$1\""; BAD=1; touch "$LOGS/failed"; fi; }
end() { [ -z "$BAD" ] || sed 's/^/  | /' <<< "$OUT"; rm -r "$BASE"; }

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

rules() { mkdir -p "$BASE/Hatpeg"; echo "{\"rules\":[$1]}" > "$BASE/Hatpeg/rules.json"; }
file_has() { grep -qF -- "$2" "$BASE/Hatpeg/$1" || { echo "FAIL $NAME: no \"$2\" in $1"; cat "$BASE/Hatpeg/$1"; touch "$LOGS/failed"; }; }
file_lacks() { ! grep -qF -- "$2" "$BASE/Hatpeg/$1" || { echo "FAIL $NAME: \"$2\" still in $1"; touch "$LOGS/failed"; }; }

scene_8() {
begin "holding Command ticks the box, Command and a number make the rule, and Undo removes it"; six
again <<S
look dark
link https://www.figma.com/design/Qm4t?token=secret
hold cmd
shot $SHOTS/command-dark.png
ax
cmd 3
hold none
use notice
info notice
shot $SHOTS/notice-dark.png
ax
look light
wait 0.4
shot $SHOTS/notice-light.png
press 343 30
release 343 30
info undone
S
opened "com.google.Chrome/Profile 2 https://www.figma.com/design/Qm4t?token=secret"
says 'here" value="1"'; says "figma.com now opens in Studio"; says "undone: visible=0"
file_lacks rules.json figma.com
end
}

scene_9() {
begin "the menu beside Always chooses which links"; six
again <<S
link https://github.com/fernhill/site
key tab
key tab
key space
wait 0.5
shot-menu $SHOTS/scope-menu.png
menu Everything from Hatpeg E2E
wait 0.4
ax
key 1
S
opened "com.google.Chrome/Default https://github.com/fernhill/site"
says "github.com/fernhill, only from Hatpeg E2E"; says "All of github.com"; says "Always open links from Hatpeg E2E here"
file_has rules.json local.Hatpeg.e2e
end
}

scene_10() {
begin "one choice opens all links, but not one that came later"; six
again <<S
look dark
link https://figma.com/1 https://docs.google.com/2 https://figma.com/3
shot $SHOTS/three-dark.png
key a
shot $SHOTS/all-dark.png
link https://late.example.com/4
key 2
info late
ax
S
opened "com.google.Chrome/Profile 1 https://figma.com/1
com.google.Chrome/Profile 1 https://docs.google.com/2
com.google.Chrome/Profile 1 https://figma.com/3"
says "late: visible=1"; says "late.example.com"
end
}

scene_11() {
begin "Delete puts off one link and shows the next; a click brings another to the front"; six
again <<S
link https://one.example.com/ https://two.example.com/ https://three.example.com/
key delete
key tab
key tab
key tab
key tab
key tab
key tab
key tab
key enter
ax
key 1
S
opened "com.google.Chrome/Default https://three.example.com/"
says "Open three.example.com first"
end
}

scene_12() {
begin "a rule for a deleted profile asks, Return does nothing, and one choice repairs every rule that used it"; six
rules '{"pattern":"tidewater.example","target":"com.google.Chrome/Profile 9"},{"pattern":"other.example","target":"com.google.Chrome/Profile 9"}'
again <<S
look dark
link https://app.tidewater.example/invoices
shot $SHOTS/missing-dark.png
ax
key enter
info still
key 4
use notice
ax
S
opened "com.microsoft.edgemac/Default https://app.tidewater.example/invoices"
says "still: visible=1"; says "no longer exists"; says "2 rules now open in Tidewater"
file_lacks rules.json "Profile 9"
end
}

scene_13() {
begin "a rules file with a mistake is said so, and the last good copy comes back"; six
rules '{"pattern":"good.example","target":"com.google.Chrome/Default"}'
again <<S
link https://good.example/first
S
printf '{\n"rules":[oops]}' > "$BASE/Hatpeg/rules.json"
again <<S
look light
link https://good.example/second
shot $SHOTS/broken-light.png
ax
key tab
key tab
key tab
key tab
key tab
key tab
key enter
wait 0.4
info restored
S
says "on line 2"; says "Use last good copy"
file_has rules.json good.example; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_14() {
begin "a browser that does not start is named, and the link stays"; six
again <<S
look dark
link https://figma.com/fail-once
key 1
shot $SHOTS/failed-dark.png
ax
key 4
S
opened "com.microsoft.edgemac/Default https://figma.com/fail-once"
says "Google Chrome did not open. Your link is still here."
end
}

scene_15() {
begin "the full address shows on request and Copy takes all of it"; six
again <<S
look light
link https://accounts.example.com/callback?code=abcdefghijklmnopqrstuvwxyz0123456789&state=abcdefghijklmnopqrstuvwxyz0123456789&next=https%3A%2F%2Fexample.com
ax
press 200 95
release 200 95
shot $SHOTS/address-light.png
ax
key esc
S
opened ""; says "&next=https"
if [ "$(grep -c 'code=abc' <<< "$OUT")" != 1 ]; then echo "FAIL $NAME: the hidden part was shown before asking"; touch "$LOGS/failed"; fi
end
}

scene_16() {
begin "typing while 20 links arrive picks nothing; after a pause numbers work"; six
again <<S
storm
info typing
wait 0.6
key 1
S
opened "com.google.Chrome/Default https://storm0.example.com/"
says "typing: visible=1"
end
}

scene_17() {
begin "a held key pauses the numbers, a click works at once"; six
again <<S
look dark
key-held yes
link https://example.com/held
wait 0.5
shot $SHOTS/paused-dark.png
key 1
info held
press 170 200
release 170 200
S
opened "com.google.Chrome/Default https://example.com/held"
says "held: visible=1"
end
}

scene_18() {
begin "a click in another app after typing means no pause"; six
again <<S
typed
clicked
link https://example.com/clicked
key 2
S
opened "com.google.Chrome/Profile 1 https://example.com/clicked"
end
}

scene_19() {
begin "Fn asks although a rule matches, and Return carries on"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Profile 2"}'
again <<S
look dark
link https://figma.com/ruled
fn yes
link https://figma.com/asked
fn no
shot $SHOTS/fn-dark.png
ax
key enter
S
opened "com.google.Chrome/Profile 2 https://figma.com/ruled
com.google.Chrome/Profile 2 https://figma.com/asked"
says "A rule would open this in Studio."
end
}

scene_1 > "$LOGS/scene_1" 2>&1
for scene in $(compgen -A function scene_ | grep -v '_1$'); do $scene > "$LOGS/$scene" 2>&1 & done
wait
cat "$LOGS"/scene_*
if [ -e "$LOGS/failed" ]; then echo "e2e: FAILED"; RESULT=1; else echo "e2e: all passed"; RESULT=0; fi
rm -r "$LOGS"
exit $RESULT

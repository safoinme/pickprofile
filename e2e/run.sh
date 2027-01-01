#!/bin/bash
# Drives the test copy of PickProfile (./build-app.sh e2e) with real links and checks what it would have opened.
# Pictures go to $1 (default build/shots). It uses made-up browsers in a temporary folder.
set -u
SHOW="${SHOW:-}"
cd "$(dirname "$0")/.."
SHOTS="${1:-$PWD/build/shots}"; mkdir -p "$SHOTS"; SHOTS="$(cd "$SHOTS" && pwd)"
APP="$PWD/build/PickProfile E2E.app/Contents/MacOS/PickProfile"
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
# A scene starts after the first day: setup is done and links come to PickProfile. `newcomer` takes that back.
begin() { BAD=""; NAME="$1"; BASE="$(mktemp -d)"; mkdir -m 700 "$BASE/PickProfile"; echo "{\"setup_done\":true,\"theme\":\"${THEME:-}\"}" > "$BASE/PickProfile/settings.json"; }
newcomer() { rm "$BASE/PickProfile/settings.json"; export PICKPROFILE_AWAY=1; }
again() { OUT="$(PICKPROFILE_E2E="$BASE" PICKPROFILE_SCRIPT="$(cat)" "$APP" 2>&1)" || { echo "FAIL $NAME: the app ended with $?"; BAD=1; touch "$LOGS/failed"; }; }
opened() {
  local got; got="$(cat "$BASE/opened.txt" 2>/dev/null)"
  if [ "$got" = "$1" ]; then echo "ok   $NAME"; else echo "FAIL $NAME"; echo "  wanted: $1"; echo "  got:    $got"; BAD=1; touch "$LOGS/failed"; fi
}
says() { if ! grep -qF -- "$1" <<< "$OUT"; then echo "FAIL $NAME: no \"$1\""; BAD=1; touch "$LOGS/failed"; fi; }
end() { [ -z "$BAD$SHOW" ] || sed 's/^/  | /' <<< "$OUT"; rm -rf "$BASE"; }

# What macOS 27 does to a browser's folder: nothing in it can be listed or read, only looked for.
nameless() {
  local root="$BASE/$1" days folder=Default n=0; shift
  for days in "$@"; do
    mkdir -p "$root/$folder"; echo '{}' > "$root/$folder/Preferences"; TZ=UTC touch -t "$(TZ=UTC date -v-"$days"d +%Y%m%d%H%M)" "$root/$folder/History"
    n=$((n + 1)); folder="Profile $n"
  done
  echo '{}' > "$root/Local State"
  chmod 000 "$root/Local State" "$root"/*/*; chmod 311 "$root"
}
named() { chmod 700 "$BASE/$1"; }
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
says "picker: visible=1 key=1 over-everything=1"; says "after: visible=0"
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
says "second: visible=0"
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
grep -q "example.com/later" "$BASE/PickProfile/waiting.json" || { echo "FAIL the put-off link was lost"; touch "$LOGS/failed"; }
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

rules() { mkdir -p "$BASE/PickProfile"; echo "{\"rules\":[$1]}" > "$BASE/PickProfile/rules.json"; }
file_has() { tr -d " \n" < "$BASE/PickProfile/$1" | grep -qF -- "${2// /}" || { echo "FAIL $NAME: no \"$2\" in $1"; cat "$BASE/PickProfile/$1"; BAD=1; touch "$LOGS/failed"; }; }
file_lacks() { ! grep -qF -- "$2" "$BASE/PickProfile/$1" || { echo "FAIL $NAME: \"$2\" still in $1"; BAD=1; touch "$LOGS/failed"; }; }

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
menu Everything from PickProfile E2E
wait 0.4
ax
key 1
S
opened "com.google.Chrome/Default https://github.com/fernhill/site"
says "github.com/fernhill, only from PickProfile E2E"; says "All of github.com"; says "Always open links from PickProfile E2E here"
file_has rules.json io.github.safoinme.pickprofile.e2e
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
printf '{\n"rules":[oops]}' > "$BASE/PickProfile/rules.json"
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
local url="https://accounts.example.com/callback?code=abcdefghijklmnopqrstuvwxyz0123456789&state=abcdefghijklmnopqrstuvwxyz0123456789&next=https%3A%2F%2Fexample.com"
again <<S
look light
link $url
ax
click accounts.example.com
shot $SHOTS/address-light.png
ax
cmd c
copied
key esc
S
opened ""
grep -Fxq "copied $url" <<< "$OUT" || { echo "FAIL $NAME: incomplete copy"; BAD=1; touch "$LOGS/failed"; }
# The address runs over several lines, which break anywhere.
OUT="$(sed -n 's/^ax AXStaticText "" value="\(.*\)"$/\1/p' <<< "$OUT" | tr -d '\n')
$OUT"; says "&next=https%3A%2F%2Fexample.com"
if [ "$(grep -c '^ax.*code=abc' <<< "$OUT")" != 1 ]; then echo "FAIL $NAME: the hidden part was shown before asking"; touch "$LOGS/failed"; fi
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
click Fernhill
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

scene_20() {
begin "the panel shows the last link, its rule and the rules"; six
rules '{"pattern":"localhost","target":"com.microsoft.edgemac/Profile 1"},{"pattern":"docs.google.com","app":"com.apple.mail","target":"com.google.Chrome/Default"},{"pattern":"github.com/fernhill-studio","target":"com.google.Chrome/Default"}'
again <<S
look dark
link https://github.com/fernhill-studio/site/pull/12
panel
use panel
info panel
shot $SHOTS/panel-plain-dark.png
click Recent links
click github.com
shot $SHOTS/panel-dark.png
ax
look light
wait 0.4
shot $SHOTS/panel-light.png
key esc
info closed
S
opened "com.google.Chrome/Default https://github.com/fernhill-studio/site/pull/12"
says "panel: visible=1"; says "closed: visible=0"; says "Your rule opened it in Fernhill."
end
}

scene_21() {
begin "the panel on the first day"; six
again <<S
look dark
panel
use panel
shot $SHOTS/panel-new-dark.png
ax
S
opened ""; says "PickProfile asks you about every link."
end
}

scene_22() {
begin "a wrong pick is opened again and becomes a rule in three clicks"; six
again <<S
look dark
link https://figma.com/wrong
key 2
panel
use panel
click Recent links
click figma.com
shot $SHOTS/panel-wrong-dark.png
ax
click Open in Fernhill
shot $SHOTS/panel-corrected-dark.png
ax
click Always open figma.com
shot $SHOTS/panel-ruled-dark.png
S
opened "com.google.Chrome/Profile 1 https://figma.com/wrong
com.google.Chrome/Default https://figma.com/wrong"
says "You opened it in"; says "The first tab is still open in"; file_has rules.json figma.com
end
}

scene_23() {
begin "a pasted link opens by number, and is never opened by a rule"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Profile 2"}'
again <<S
look dark
clipboard https://www.figma.com/file/abc?x=1
panel
use panel
cmd v
shot $SHOTS/panel-pasted-dark.png
ax
key 1
wait 0.4
clipboard sentinel
cmd c
copied
S
opened "com.google.Chrome/Default https://www.figma.com/file/abc?x=1"
says "Would open in Studio: rule for figma.com."; says "copied https://www.figma.com/file/abc?x=1"
end
}

scene_24() {
begin "numbers typed into the field are text, and a link that must ask waits quietly"; six
again <<S
look dark
panel
use panel
click Open a link
type 192.168.1.2/x
ax
link https://meanwhile.example.com/
info typing
shot $SHOTS/panel-typed-dark.png
use picker
info picker
S
opened ""; says 'value="192.168.1.2/x"'; says "typing: visible=1"; says "picker: visible=0"
file_has waiting.json meanwhile.example.com
end
}

scene_25() {
begin "links not opened wait behind one row, one opens from there, Clear forgets the rest"; six
again <<S
look dark
link https://one.example.com/a https://two.example.com/b https://three.example.com/c
key esc
panel
use panel
shot $SHOTS/panel-waiting-dark.png
key 1
ax
click Links not opened
wait 0.3
shot $SHOTS/panel-waiting-list-dark.png
click two.example.com
wait 0.3
shot $SHOTS/panel-waiting-link-dark.png
key 4
wait 0.3
click ‹ Back
click Links not opened
wait 0.3
click Clear
wait 0.4
ax
S
opened "com.microsoft.edgemac/Default https://two.example.com/b"
says "Links not opened, 3"; file_lacks waiting.json example.com
end
}

scene_26() {
begin "rules are changed, removed, brought back, added and replaced in the panel"; six
rules '{"pattern":"tidewater.example","target":"com.microsoft.edgemac/Default"},{"pattern":"figma.com","target":"com.google.Chrome/Default"}'
again <<S
look dark
panel
use panel
click tidewater.example
wait 0.5
shot-menu $SHOTS/panel-rule-menu.png
menu Studio  (Chrome)
wait 0.4
click figma.com
wait 0.5
menu Remove rule
wait 0.4
use notice
ax
shot $SHOTS/removed-dark.png
click Undo
use panel
click + Add
click github.com or
type docs.google.com
click Open in: 
wait 0.5
menu Tidewater  (Edge)
wait 0.4
shot $SHOTS/panel-add-dark.png
ax
click Add rule
wait 0.4
click + Add
click github.com or
type figma.com
click Open in: 
wait 0.5
menu Personal  (Chrome)
wait 0.4
shot $SHOTS/panel-replace-dark.png
ax
click Replace rule
wait 0.4
click Everything else
wait 0.5
menu Safari  (opens its last used profile)
wait 0.4
shot $SHOTS/panel-rules-dark.png
S
opened ""
says "Rule for figma.com removed"; says "Links to docs.google.com from any app open in Tidewater."; says "This rule exists and opens in Fernhill."
file_has rules.json '"pattern":"tidewater.example","target":"com.google.Chrome/Profile 2"'
file_has rules.json '"pattern":"docs.google.com","target":"com.microsoft.edgemac/Default"'
file_has rules.json '"pattern":"figma.com","target":"com.google.Chrome/Profile 1"'
file_has settings.json com.apple.Safari
end
}

scene_27() {
begin "the panel says a rules file has a mistake, and Recent lists what was opened"; six
rules '{"pattern":"good.example","target":"com.google.Chrome/Default"}'
again <<S
look light
link https://good.example/first
panel
use panel
click Recent
shot $SHOTS/panel-recent-light.png
S
printf '{"rules":[oops]}' > "$BASE/PickProfile/rules.json"
again <<S
look light
panel
use panel
shot $SHOTS/panel-broken-light.png
ax
click Use last good copy
wait 0.4
S
opened "com.google.Chrome/Default https://good.example/first"
says "Your rules are safe but cannot be read."; file_has rules.json good.example
end
}

scene_28() {
begin "a double-click answers one link only, and Command-Q does nothing in the picker"; six
again <<S
link https://one.example.com/ https://two.example.com/
cmd q
double-click Personal
info second
S
opened "com.google.Chrome/Profile 1 https://one.example.com/"
says "second: visible=1"
end
}

scene_29() {
begin "a rule that is already there offers no Undo"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Default"}'
again <<S
fn yes
link https://figma.com/same
fn no
cmd 1
use notice
ax
S
opened "com.google.Chrome/Default https://figma.com/same"
says "figma.com now opens in Fernhill"; ! grep -q Undo <<< "$OUT" || { echo "FAIL $NAME: Undo was offered"; touch "$LOGS/failed"; }
end
}

scene_30() {
begin "setup: refused, then accepted, then done at the first link"; six; newcomer
again <<S
look light
use setup
info setup
shot $SHOTS/setup-light.png
ax
answer no
click Open my links here
shot $SHOTS/setup-refused-light.png
ax
answer later
click Open my links here
shot $SHOTS/setup-waiting-light.png
S
says "setup: visible=1"; says "Your links still open in Safari."
again <<S
look dark
use setup
shot $SHOTS/setup-dark.png
click Start PickProfile when I log in
click Open my links here
shot $SHOTS/setup-ready-dark.png
ax
link https://first.example.com/
use picker
key 1
use setup
info after
S
opened "com.google.Chrome/Default https://first.example.com/"
says "Ready. Now click any link"; says "after: visible=0"; file_has settings.json '"setup_done":true'; file_has settings.json com.apple.Safari
end
}

scene_31() {
begin "setup where macOS hides the names, and with one profile only"; nameless Google/Chrome 0 1 45; newcomer
again <<S
look light
use setup
shot $SHOTS/setup-nameless-light.png
ax
S
says "Chrome 1, Used today, key 1"; says "Chrome 3, 45 days ago, key 3"; says "macOS keeps the names of your profiles private."
named Google/Chrome; rm -rf "$BASE/Google" "$BASE/PickProfile"
again <<S
look light
use setup
shot $SHOTS/setup-one-light.png
click Keep it anyway
ax
S
says "Open my links here"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_32() {
begin "settings: order, hide, shortcut, privacy"; six
again <<S
look dark
panel
use panel
click Settings
use Settings
info settings
shot $SHOTS/settings-dark.png
ax
drag Move Fernhill 90
wait 0.4
click Show Tidewater
shot $SHOTS/settings-changed-dark.png
click Open the menu with
wait 0.5
menu ⌃⌘J
scroll 900
wait 0.4
click Privacy
scroll 900
wait 0.4
shot $SHOTS/settings-end-dark.png
ax
look light
wait 0.4
shot $SHOTS/settings-light.png
link https://order.example.com/
use picker
key 3
S
opened "com.google.Chrome/Default https://order.example.com/"
says "settings: visible=1"; file_has settings.json '"shortcut":"J"'
end
}

scene_33() {
begin "links that go elsewhere are said so, and come back"; six
again <<S
look dark
away
panel
use panel
shot $SHOTS/panel-away-dark.png
ax
click Use PickProfile again
use setup
wait 0.4
shot $SHOTS/setup-again-dark.png
ax
S
says "Your links now open in Safari."; says "Ready. Now click any link"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_34() {
begin "Quit explains itself, and leaving gives the links back and deletes on request"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Default"}'
again <<S
look dark
panel
use panel
click Quit
wait 0.6
shot-alert $SHOTS/quit-dark.png
alert Cancel
click Quit
wait 0.6
alert Stop using PickProfile…
wait 0.5
use Settings
shot $SHOTS/leave-dark.png
ax
answer no
click Give links back
ax
answer half
click Give links back
ax
answer yes
click Give links back
wait 0.4
shot $SHOTS/left-dark.png
ax
click Keep it installed
info kept
S
says "macOS is asked to use Safari.app"; says "Your links still open in PickProfile."; says "Only some of your links open in Safari now."; says "Done. Your links open in Safari."; says "kept: visible=0"; file_has rules.json figma.com
echo mine > "$BASE/PickProfile/rules-personal.json"
again <<S
panel
use panel
click Settings
use Settings
scroll 900
wait 0.4
click Stop using PickProfile
click Give links back
wait 0.4
click Also delete
click Quit and show in Finder
wait 1
info still-here
S
says "Finder shows PickProfile E2E.app"
if grep -q still-here <<< "$OUT" || [ "$(ls "$BASE/PickProfile" | grep json)" != rules-personal.json ]; then echo "FAIL $NAME: it did not quit, or files are left"; BAD=1; touch "$LOGS/failed"; fi
[ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_35() {
begin "after a crash every link is still there and none opens by itself"; six
OUT="$(PICKPROFILE_E2E="$BASE" PICKPROFILE_SCRIPT="link https://one.example.com/
link https://two.example.com/
crash" "$APP" 2>&1)"
# Not even with a rule for it, because nobody clicked it now.
rules '{"pattern":"one.example.com","target":"com.google.Chrome/Default"}'
again <<S
panel
use panel
click Links not opened
wait 0.3
ax
use picker
info picker
S
says "one.example.com"; says "two.example.com"; says "picker: visible=0"; [ ! -e "$BASE/opened.txt" ] || { echo "FAIL $NAME: something opened"; BAD=1; touch "$LOGS/failed"; }
[ -n "$BAD" ] || echo "ok   $NAME"
end
}

# "THEME=signs ONLY=theme e2e/run.sh <folder>" takes every picture of one theme and checks that the keys and
# clicks do the same as in the others. "THEME=signs e2e/run.sh" runs all scenes in that theme.
theme() {
  theme_one one & theme_one two 1 & theme_one six 1 2 3 4 5 & theme_one nine 1 2 3 4 5 6 7 8 & theme_one twelve 1 2 3 4 5 6 7 8 9 10 11 &
  theme_odd & theme_panel & theme_tall & theme_nameless & wait
  [ ! -e "$LOGS/failed" ]
}
NAMES=("Fernhill Studio" Quillmark "Personal and family matters" "Tidewater Labs" Testing Wwwwwwwwwwwwwwwwwwwwww Research Élodie "Client portal" Archive Teaching)
theme_one() {
local size="$1" list=() n count next; shift
for n in "$@"; do list+=("${NAMES[$((n - 1))]}"); done
# Safari is always there as well.
count=$(($# + 1)); next="com.apple.Safari"; [ $count -lt 3 ] || next="com.google.Chrome/Profile 1"
begin "$THEME with $size"; [ $count = 1 ] || profiles Google/Chrome "${list[@]}"
again <<S
look light
fn yes
link https://www.figma.com/design/Qm4tR8/Spring-catalogue
shot $SHOTS/$THEME-$size-light.png
look dark
wait 0.4
shot $SHOTS/$THEME-$size-dark.png
key right
wait 0.2
shot $SHOTS/$THEME-$size-next-dark.png
ax
key enter
S
opened "$next https://www.figma.com/design/Qm4tR8/Spring-catalogue"
[ "$(grep -c "^ax .*, [0-9]* of $count" <<< "$OUT")" = $count ] && [ "$(grep -c "^ax .* of .*SELECTED" <<< "$OUT")" = 1 ] || { echo "FAIL $NAME: not $count profiles with one selected"; BAD=1; touch "$LOGS/failed"; }
end
}
# Everything at once on the smallest screen: the picker stays on it, and the arrows still reach the last profile.
theme_tall() {
begin "$THEME with 14 profiles and a long address on a small screen"; profiles Google/Chrome "${NAMES[@]}" Garden Harbour
again <<S
screen 700
link https://www.figma.com/design/$(printf 'long%.0s' {1..200})
click figma.com
wait 0.3
info picker
shot $SHOTS/$THEME-tall-light.png
where figma.com
hover =https://www
where =https://www
scroll 20
wait 0.4
where figma.com
where =https://www
$(for n in {1..13}; do echo "key right"; done)
wait 0.3
shot $SHOTS/$THEME-tall-end-light.png
in-view Safari
in-view Not now
hover Safari
scroll -900
wait 0.3
in-view figma.com
key left
wait 0.3
in-view Harbour
key tab
wait 0.3
in-view Always
key right
key enter
S
says "picker: visible=1"; says "on-screen=1"; # The wheel over the address moves the address, not the picker.
[ "$(grep -o ' at -*[0-9]*$' <<< "$OUT" | awk '{a[NR]=$2} END {print a[1]-a[3], a[2]-a[4]}')" = "0 20" ] || { echo "FAIL $NAME: the address did not scroll"; BAD=1; touch "$LOGS/failed"; }
for n in Safari "Not now" figma.com Harbour Always; do says "$n: in-view=1"; done
grep -q "^com.apple.Safari " "$BASE/opened.txt" && echo "ok   $NAME" || { echo "FAIL $NAME: the last profile did not open"; BAD=1; touch "$LOGS/failed"; }
end
}
theme_odd() {
begin "$THEME with a deleted and a blocked profile, and a click"; six
again <<S
wait 0.1
S
profiles Google/Chrome Fernhill; rm -rf "$BASE/Google/Chrome/Profile 1"
chmod 000 "$BASE/Microsoft Edge"
again <<S
look light
link https://github.com/fernhill/app/pull/418
shot $SHOTS/$THEME-odd-light.png
look dark
hover Safari
wait 0.4
shot $SHOTS/$THEME-odd-hover-dark.png
link https://second.example.com/a/long/path
key a
wait 0.3
shot $SHOTS/$THEME-several-dark.png
key a
click Tidewater
panel
use panel
wait 0.4
shot $SHOTS/$THEME-odd-panel-dark.png
S
chmod 700 "$BASE/Microsoft Edge"
opened "com.microsoft.edgemac/Default https://github.com/fernhill/app/pull/418"
end
}
theme_nameless() {
begin "$THEME with profiles that have no names yet"; nameless Google/Chrome 0 1 45 200
again <<S
look light
link https://www.figma.com/design/Qm4tR8
wait 0.3
shot $SHOTS/$THEME-nameless-light.png
look dark
key 3
wait 0.5
use notice
shot $SHOTS/$THEME-name-dark.png
S
opened "com.google.Chrome/Profile 2 https://www.figma.com/design/Qm4tR8"
named Google/Chrome
end
}
theme_panel() {
begin "$THEME in the panel and in Settings"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Default"},{"pattern":"docs.example.com","target":"com.microsoft.edgemac/Default"}'
again <<S
look dark
link https://www.figma.com/design/Qm4tR8
panel
use panel
wait 0.4
shot $SHOTS/$THEME-panel-dark.png
look light
wait 0.4
shot $SHOTS/$THEME-panel-light.png
click Settings
use Settings
wait 0.6
shot $SHOTS/$THEME-settings-light.png
scroll 420
wait 0.4
shot $SHOTS/$THEME-looks-light.png
look dark
wait 0.6
shot $SHOTS/$THEME-looks-dark.png
S
opened "com.google.Chrome/Default https://www.figma.com/design/Qm4tR8"
end
}

scene_36() {
begin "a half-typed or wrong address opens nothing, and any of six waiting links can be chosen"; six
again <<S
look dark
link https://one.example.com/
link https://two.example.com/
link https://three.example.com/
link https://four.example.com/
link https://five.example.com/
link https://six.example.com/
key esc
panel
use panel
clipboard ftp://files.example.com
cmd v
wait 0.3
key 1
ax
key esc
wait 0.3
click Links not opened
wait 0.3
click two.example.com
wait 0.3
click ‹ Back
wait 0.3
shot $SHOTS/panel-six-waiting-dark.png
click six.example.com
wait 0.2
click Open in Studio
S
opened "com.google.Chrome/Profile 2 https://six.example.com/"
end
}

scene_37() {
begin "looking for a rule is typing too: a link waits quietly"; six
rules "$(for n in $(seq 12); do printf '%s{"pattern":"r%s.example.com","target":"com.google.Chrome/Default"}' "$([ "$n" = 1 ] || echo ,)" "$n"; done)"
again <<S
panel
use panel
click Find a rule
type r1
link https://ask.example.com/
use picker
info picker
S
says "picker: visible=0"
file_has waiting.json ask.example.com
opened ""
end
}

scene_38() {
begin "correcting a pick leaves an older rule alone"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Default"}'
again <<S
fn yes
link https://figma.com/a
fn no
use picker
cmd 1
wait 0.6
panel
use panel
click Recent links
click figma.com
click Open in Studio
wait 0.3
S
file_has rules.json '"target":"com.google.Chrome/Default"'
file_lacks rules.json "Profile 2"
opened "com.google.Chrome/Default https://figma.com/a
com.google.Chrome/Profile 2 https://figma.com/a"
end
}

scene_39() {
begin "links that cannot be saved are not lost by quitting without a word"; six
again <<< "wait 0.1"
chmod 500 "$BASE/PickProfile"
again <<S
look dark
link https://keep.example.com/
key esc
panel
use panel
click Quit
wait 0.6
alert Quit
wait 0.6
shot-alert $SHOTS/quit-loss-dark.png
alert Keep running
info still-here
S
chmod 700 "$BASE/PickProfile"
says "still-here: visible=1"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_40() {
begin "a rule made in the panel opens the link in the picker, and ⌘Z takes the rule back"; six
again <<S
look dark
link https://github.com/a/b
panel
use panel
click + Add
click github.com or
type github.com
click Open in: 
wait 0.5
menu Personal  (Chrome)
wait 0.4
click Add rule
wait 0.4
use picker
info picker
use panel
shot $SHOTS/panel-undo-dark.png
cmd z
wait 0.3
ax
S
opened "com.google.Chrome/Profile 1 https://github.com/a/b"; says "picker: visible=0"; says "PickProfile asks you about every link."; file_lacks rules.json github.com
end
}

scene_41() {
begin "a hidden profile comes back with the last number, and the others keep theirs"; six
again <<S
look dark
panel
use panel
click Settings
use Settings
ax
click Show Personal
wait 0.3
click Show Personal
wait 0.3
ax
S
says "Move Personal, key 2"; says "Move Personal, key 6"; says "Move Accounts, key 4"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_42() {
begin "waiting for macOS can be stopped, and half of the links still counts when quitting"; six
again <<S
look dark
panel
use panel
click Settings
use Settings
scroll 1200
wait 0.4
click Stop using PickProfile
answer later
click Give links back
wait 0.3
shot $SHOTS/leave-waiting-dark.png
click Cancel
answer half
click Give links back
wait 0.3
click Cancel
wait 0.3
ax
panel
use panel
wait 0.3
shot $SHOTS/panel-half-dark.png
ax
click Quit
wait 0.6
alert Cancel
info still-here
S
says "Only some of your links open in Safari now."; says "Only some of your links come to PickProfile."; says "still-here: visible=1"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

# On the dial the lines decide, not the box around a name: left and right of the line between 1 and 2.
scene_43() {
local THEME=aperture
begin "on the dial a click beside a line opens the side it is on"; six
again <<S
link https://left.example.com/
press 205 245
release 205 245
wait 0.3
link https://right.example.com/
press 260 245
release 260 245
wait 0.3
link https://near-left.example.com/
press 296 283
release 296 283
wait 0.3
link https://near-right.example.com/
press 308 283
release 310 276
S
opened "com.google.Chrome/Default https://left.example.com/
com.google.Chrome/Profile 1 https://right.example.com/
com.google.Chrome/Default https://near-left.example.com/
com.google.Chrome/Profile 1 https://near-right.example.com/"
end
}

scene_44() {
begin "a full panel on a small screen scrolls to its last button"; six
local many="" n
for n in {1..12}; do many="$many${many:+,}{\"pattern\":\"site$n.example.com\",\"target\":\"com.google.Chrome/Default\"}"; done
rules "$many"
again <<S
screen 480
link https://one.example.com/
key esc
panel
use panel
wait 0.4
info panel
shot $SHOTS/panel-tall.png
hover Copy
scroll 600
wait 0.5
shot $SHOTS/panel-tall-end.png
click Settings
use Settings
info settings
S
says "panel: visible=1"; says "on-screen=1"; says "settings: visible=1"; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_45() {
begin "a profile without a name is asked about once, after its link is open"; nameless Google/Chrome 0 1 45
again <<S
look light
link https://one.example.com/
ax
key 2
wait 0.4
use notice
ax
shot $SHOTS/name-light.png
look dark
wait 0.3
shot $SHOTS/name-dark.png
click Work
wait 0.3
info answered
use picker
link https://two.example.com/
ax
key 2
wait 0.4
use notice
info second-time
use picker
link https://three.example.com/
key 3
wait 0.4
link https://four.example.com/
use notice
info next-link
use picker
key 3
wait 0.4
use notice
click Type a name
use Settings
wait 0.5
shot $SHOTS/name-settings-dark.png
type Lab
key enter
wait 0.3
ax
click Rename Work
wait 0.4
key delete
key enter
wait 0.3
click Rename Chrome 1
wait 0.4
type x
key esc
wait 0.3
info settings
ax
use picker
link https://five.example.com/
cmd 1
wait 0.3
link https://six.example.com/
key 1
wait 0.3
use notice
info with-undo
ax
S
opened "com.google.Chrome/Profile 1 https://one.example.com/
com.google.Chrome/Profile 1 https://two.example.com/
com.google.Chrome/Profile 2 https://three.example.com/
com.google.Chrome/Profile 2 https://four.example.com/
com.google.Chrome/Default https://five.example.com/
com.google.Chrome/Default https://six.example.com/"
says "next-link: visible=0"; says "with-undo: visible=1"; says 'AXButton "Undo"'
says "Chrome 2, Yesterday"; says "Chrome 3, 45 days ago"; says "Opened in Chrome 2. What do you call it?"
says "answered: visible=0"; says "second-time: visible=0"; says "Rename Lab"; says "Rename Wor"; says "Rename Chrome 1"; says "settings: visible=1"
grep -q '"Lab"' "$BASE"/PickProfile/*.json || { echo "FAIL $NAME: Lab was not kept"; BAD=1; touch "$LOGS/failed"; }
named Google/Chrome
end
}

scene_46() {
begin "a link that comes as macOS ends the app is kept"; six
again <<S
link https://one.example.com/
last https://two.example.com/
wait 2
S
file_has waiting.json one.example.com; file_has waiting.json two.example.com
grep -qx end <<< "$OUT" && { echo "FAIL $NAME: the app did not end"; BAD=1; touch "$LOGS/failed"; }
opened ""
end
}

scene_47() {
begin "a question left open keeps no link and no click waiting"; six
again <<S
panel
use panel
click Quit
wait 0.6
link https://one.example.com/
wait 0.6
use picker
info link
key 1
wait 0.4
use panel
click Quit
wait 0.6
icon
wait 0.6
alert Cancel
S
says "link: visible=1"; says "no alert with Cancel"
opened "com.google.Chrome/Default https://one.example.com/"
end
}

scene_48() {
begin "the menu bar icon opens a menu: a link that waited and one opened before are asked about again"; six
again <<S
link https://one.example.com/a https://two.example.com/b
key esc
icon
wait 0.6
shot-menu $SHOTS/menu.png
menu Links Not Opened › two.example.com/b
wait 0.5
use picker
info waited
key 1
wait 0.4
icon
wait 0.5
menu Recent Links › two.example.com/b
wait 0.5
info again
key 2
wait 0.4
icon
wait 0.5
menu Links Not Opened › Clear
clipboard https://copied.example.com/
icon
wait 0.5
menu Open Copied Link
wait 0.5
info copied
key 3
wait 0.4
icon
wait 0.5
menu Quit
wait 0.5
alert Cancel
S
says "waited: visible=1"; says "again: visible=1"; says "copied: visible=1"
file_lacks waiting.json example.com
opened "com.google.Chrome/Default https://two.example.com/b
com.google.Chrome/Profile 1 https://two.example.com/b
com.google.Chrome/Profile 2 https://copied.example.com/"
end
}

scene_49() {
begin "rules are added and changed from the menu, the shortcut and opening the app again show it, and a link closes it"; six
rules '{"pattern":"figma.com","target":"com.google.Chrome/Default"}'
again <<S
icon
wait 0.5
shot-menu $SHOTS/menu-rules.png
menu Fernhill › figma.com › Personal
wait 0.4
shortcut
wait 0.5
menu Everything Else › Studio
wait 0.4
reopen
wait 0.5
menu Tidewater › Add Site
wait 0.5
use panel
info form
shot $SHOTS/menu-add-rule.png
click Cancel
wait 0.3
info gone
icon
wait 0.5
link https://figma.com/x https://else.example.com/
wait 0.5
menu none
S
says "form: visible=1"; says "gone: visible=0"; says "menu: none open"
opened "com.google.Chrome/Profile 1 https://figma.com/x
com.google.Chrome/Profile 2 https://else.example.com/"
end
}

# Settings has a window only while it shows.
scene_50() {
begin "Settings closes, a link comes, and it opens again where it was"; six
again <<S
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
info first
move 300 800
wait 0.3
close
wait 0.5
info closed
use picker
link https://a.example.com/
wait 0.5
info asks
key 2
wait 0.3
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
info second
corner second
shot $SHOTS/settings-again.png
ax
S
says "first: visible=1"; says "closed: visible=0"; says "asks: visible=1"; says "second: visible=1 key=1"; says "second: corner 300 800"
opened "com.google.Chrome/Profile 1 https://a.example.com/"
end
}

# Firefox as it writes its files: Work and the empty first profile in the older list, and a group of two.
firefox() {
  local root="$BASE/Firefox" p; mkdir -p "$root/Profile Groups"
  for p in a1.default-release b2.Work c3.side; do mkdir -p "$root/Profiles/$p"; touch "$root/Profiles/$p/prefs.js"; done
  mkdir "$root/Profiles/d4.default"
  printf '[Install0]\nDefault=Profiles/a1.default-release\n\n[Profile0]\nName=Work\nIsRelative=1\nPath=Profiles/b2.Work\n\n[Profile1]\nName=default\nIsRelative=1\nPath=Profiles/d4.default\n\n[Profile2]\nName=default-release\nIsRelative=1\nPath=Profiles/a1.default-release\nStoreID=95579334\n\n[General]\nStartWithLastProfile=1\nVersion=2\n' > "$root/profiles.ini"
  sqlite3 "$root/Profile Groups/95579334.sqlite" "PRAGMA journal_mode=WAL; CREATE TABLE \"Profiles\" (id INTEGER NOT NULL, path TEXT NOT NULL UNIQUE, name TEXT NOT NULL, avatar TEXT NOT NULL, themeId TEXT NOT NULL, themeFg TEXT NOT NULL, themeBg TEXT NOT NULL, PRIMARY KEY(id)); INSERT INTO Profiles VALUES (1,'Profiles/a1.default-release','Home','a','t','f','b'),(2,'Profiles/c3.side','Side job','a','t','f','b');" > /dev/null
}
scene_51() {
begin "Firefox profiles of both kinds are found, by their own names, and a rule opens one"; firefox
again <<S
look light
link https://one.example.com/
shot $SHOTS/firefox-light.png
ax
key 4
wait 0.3
link https://two.example.com/
wait 0.3
cmd 2
wait 0.3
link https://two.example.com/again
wait 0.3
S
says "Firefox"; says "Work"; says "Home"; says "Side job"
opened "org.mozilla.firefox/Profiles/c3.side https://one.example.com/
org.mozilla.firefox/Profiles/b2.Work https://two.example.com/
org.mozilla.firefox/Profiles/b2.Work https://two.example.com/again"
end
}

scene_52() {
begin "macOS hides the Firefox profiles, so the person adds them, and a deleted one is noticed"; firefox
local F="$BASE/Firefox"; chmod 000 "$F/profiles.ini" "$F/Profile Groups"; chmod 311 "$F" "$F/Profiles"
again <<S
look light
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
shot $SHOTS/firefox-hidden.png
folders $F/Profile Groups
click Add Firefox profiles
wait 0.4
ax
folders $F/Profiles/b2.Work|$F/Profiles/a1.default-release
click Add Firefox profiles
wait 0.5
shot $SHOTS/firefox-added.png
ax
use picker
link https://one.example.com/
wait 0.4
key 3
S
says "asks for folders in Profiles"; says "That folder is not a Firefox profile"; says "Rename Work"; says "Rename Default"
opened "org.mozilla.firefox/Profiles/b2.Work https://one.example.com/"
chmod 700 "$F" "$F/Profiles"; rm -r "$F/Profiles/b2.Work"; chmod 311 "$F" "$F/Profiles"
again <<S
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
ax
S
says "Deleted, its number stays free"; says "Rename Default"
# Another profile in the folder of the deleted one does not get its links.
rules '{"pattern":"work.example","target":"org.mozilla.firefox/Profiles/b2.Work"}'
chmod 700 "$F" "$F/Profiles"; mkdir "$F/Profiles/b2.Work"; echo > "$F/Profiles/b2.Work/prefs.js"; chmod 311 "$F" "$F/Profiles"
again <<S
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
folders $F/Profiles/b2.Work
click Add Firefox profiles
wait 0.5
use picker
link https://work.example/new
wait 0.4
info reused
S
says "reused: visible=1"; file_has rules.json "(deleted)"
chmod 700 "$F" "$F/Profiles" "$F/Profile Groups"
end
}

scene_53() {
begin "two Slack workspaces have rules of their own, and a rule for Slack covers the rest"; six
rules '{"pattern":"figma.com","app":"com.tinyspeck.slackmacgap/Acme","target":"com.google.Chrome/Default"},{"pattern":"figma.com","app":"com.tinyspeck.slackmacgap","target":"com.google.Chrome/Profile 1"}'
again <<S
look light
from com.tinyspeck.slackmacgap
slack
link https://figma.com/not-allowed
slack general (Channel) - Acme - 2 new items - Slack
link https://figma.com/acme
slack Jo - Lee (DM) - Birch & Co - Slack
link https://figma.com/birch
slack Huddle
link https://figma.com/huddle
slack general (Channel) - Acme/Design - Slack
link https://figma.com/longer-name
slack general (Channel) - Sales - Acme - 1 new item - Slack
link https://figma.com/dash
slack Sales - Acme - Design - Slack
link https://figma.com/unclear
slack general (Channel) - Acme - 7 Seas - Slack
link https://figma.com/seas
slack plans (Channel) - Birch & Co - Slack
link https://docs.google.com/document/d/1
wait 0.4
shot $SHOTS/slack-light.png
ax
cmd 3
wait 0.3
slack general (Channel) - Acme - Slack
link https://docs.google.com/document/d/2
wait 0.4
key 1
S
says "from Birch & Co in Slack"
opened "com.google.Chrome/Profile 1 https://figma.com/not-allowed
com.google.Chrome/Default https://figma.com/acme
com.google.Chrome/Profile 1 https://figma.com/birch
com.google.Chrome/Profile 1 https://figma.com/huddle
com.google.Chrome/Profile 1 https://figma.com/longer-name
com.google.Chrome/Profile 1 https://figma.com/dash
com.google.Chrome/Profile 1 https://figma.com/unclear
com.google.Chrome/Profile 1 https://figma.com/seas
com.google.Chrome/Profile 2 https://docs.google.com/document/d/1
com.google.Chrome/Default https://docs.google.com/document/d/2"
file_has rules.json 'slackmacgap/Birch & Co'
end
}

scene_54() {
begin "settings ask macOS for the title of Slack only when told to"; six
again <<S
look light
slack
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
scroll 500
wait 0.4
shot $SHOTS/slack-off.png
ax
click Turn on
wait 0.4
shot $SHOTS/slack-on.png
ax
S
says "Tell Slack workspaces apart"; says "macOS is asked for Accessibility"; says "On. To stop"; [ "$(grep -c 'asked for Accessibility' <<< "$OUT")" -eq 1 ] && [ -z "$BAD" ] && echo "ok   $NAME"
end
}

scene_55() {
begin "trackers come off when that is turned on, and a signed link or any other part stays as it came"; six
rules '{"pattern":"shop.example","target":"com.google.Chrome/Default"}'
again <<S
link https://shop.example/a?utm_source=x&id=7
icon
wait 0.5
menu Settings…
wait 0.8
use Settings
scroll 300
wait 0.4
shot $SHOTS/clean.png
click Remove trackers
wait 0.4
ax
link https://shop.example/b?utm_source=x&id=7&q=a%20b%26c&fbclid=z#part?utm_source=x
link https://shop.example/c?UTM_Medium=x&gclid=1
link https://shop.example/d?utm_source=x&X-Amz-Signature=9
link https://shop.example/e#a?utm_source=x
link https://shop.example/g?utm_source=x&%73ig=9
link https://shop.example/f?ref=x&&source=y&utm=1
S
says 'Remove trackers from links'
opened "com.google.Chrome/Default https://shop.example/a?utm_source=x&id=7
com.google.Chrome/Default https://shop.example/b?id=7&q=a%20b%26c#part?utm_source=x
com.google.Chrome/Default https://shop.example/c
com.google.Chrome/Default https://shop.example/d?utm_source=x&X-Amz-Signature=9
com.google.Chrome/Default https://shop.example/e#a?utm_source=x
com.google.Chrome/Default https://shop.example/g?utm_source=x&%73ig=9
com.google.Chrome/Default https://shop.example/f?ref=x&&source=y&utm=1"
end
}

scene_56() {
begin "the third same choice in a row offers a rule, once, and one click makes it"; six
pick() { printf 'use picker\nlink %s\nwait 0.3\nkey %s\nwait 0.4\nuse notice\ninfo %s\n' "$1" "$2" "$3"; }
again < <(
  echo "look light"
  pick https://a.example/1 1 one; pick https://a.example/2 1 two; pick https://a.example/3 2 other
  pick https://a.example/4 1 again-one; pick https://a.example/5 1 again-two; pick https://b.example/1 1 elsewhere
  pick https://a.example/6 1 third
  printf 'shot %s\nax\nclick Always\nwait 0.5\nax\n' "$SHOTS/offer.png"
  printf 'use picker\nlink https://a.example/7\ninfo ruled\nwait 6\n'
  pick https://b.example/2 1 b-two; pick https://b.example/3 1 b-three
  printf 'wait 12.5\ninfo gone\n'; pick https://b.example/4 1 b-four
)
for n in one two other again-one again-two elsewhere b-two gone b-four; do says "$n: visible=0"; done
says "third: visible=1"; says 'Always open a.example in Fernhill?'; says 'a.example now opens in Fernhill'; says "ruled: visible=0"; says "b-three: visible=1"
file_has rules.json '"pattern":"a.example","target":"com.google.Chrome/Default"'; file_lacks rules.json b.example
file_lacks settings.json example; [ -n "$BAD" ] || echo "ok   $NAME"
end
}

scene_57() {
begin "settings look for a new version only when asked, and say what came of it"; six
local R; R="$(mktemp -d)"; mkdir "$R/none" "$R/same" "$R/new" "$R/odd"
echo 0.0.1 > "$R/same/version"; echo 99.0.0 > "$R/new/version"; echo '99.0.0-$(x)' > "$R/odd/version"
python3 -I e2e/releases.py "$R" & local SERVER=$!
while [ ! -s "$R/port" ]; do sleep 0.1; done
local AT; AT="http://127.0.0.1:$(cat "$R/port")"
look() { printf 'releases %s\nclick Look for updates\nwait 1\nax\n' "$AT/$1"; }
again < <(
  printf 'look light\nicon\nwait 0.5\nmenu Settings…\nwait 0.8\nuse Settings\nscroll 2000\nwait 0.4\nshot %s\n' "$SHOTS/update.png"
  look none; look odd; look same; look new; printf 'shot %s\nclick Look for updates every day\nwait 0.4\nicon\nwait 0.5\nmenu Nothing\n' "$SHOTS/update-out.png"
)
kill "$SERVER"
says "GitHub did not answer"; says "This is the newest version"; says "Version 99.0.0 is out"; says "menu Update to 99.0.0"
[ "$(grep -c latest "$R/asked")" -eq 4 ] || { echo "FAIL $NAME: it asked $(grep -c latest "$R/asked") times"; BAD=1; touch "$LOGS/failed"; }
[ "$(grep -o 'did not answer' <<< "$OUT" | wc -l)" -ge 2 ] || { echo "FAIL $NAME: an odd version was believed"; BAD=1; touch "$LOGS/failed"; }
file_has settings.json '"updates":true'; [ -n "$BAD" ] || echo "ok   $NAME"
rm -rf "$R"
end
}

# Not a check: "ONLY=speed e2e/run.sh" prints how long 30 pickers took to appear, fastest first.
speed() {
begin "speed"; six
again < <(echo "use picker"; for n in $(seq 30); do printf 'speed https://s%d.example.com/\nwait 0.3\nkey 1\nwait 0.6\n' "$n"; done)
grep -o 'after [0-9.]* ms' <<< "$OUT" | awk 'NR==1 {print "the first, cold: " $2 " ms"} NR>1' | tee >(grep cold >&2) | grep -v cold | sort -k2 -n | awk '{a[NR]=$2} END {print NR " more until the window is there: median " a[int((NR+1)/2)] " ms, slowest " a[NR] " ms"}'
end
}

# "ONLY=scene_34 SHOW=1 e2e/run.sh" runs one scene and prints what the app said.
if [ -n "${ONLY:-}" ]; then
  $ONLY
  RESULT=$?
  [ ! -e "$LOGS/failed" ] || RESULT=1
  rm -rf "$LOGS"
  exit "$RESULT"
fi
scene_1 > "$LOGS/scene_1" 2>&1
# Too many at once and the Mac is too busy to answer in time. An open menu closes when another app opens
# one, so scenes with a menu take turns.
MENUS=""
for scene in $(compgen -A function scene_ | grep -v '_1$'); do
  if declare -f "$scene" | grep -q '^menu '; then MENUS="$MENUS $scene"; continue; fi
  while [ "$(jobs -rp | wc -l)" -ge 14 ]; do sleep 0.1; done
  $scene > "$LOGS/$scene" 2>&1 &
done
wait
for scene in $MENUS; do $scene > "$LOGS/$scene" 2>&1; done
cat "$LOGS"/scene_*
if [ -e "$LOGS/failed" ]; then echo "e2e: FAILED"; RESULT=1; else echo "e2e: all passed"; RESULT=0; fi
rm -rf "$LOGS"
exit $RESULT

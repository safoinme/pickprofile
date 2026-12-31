# PickProfile

Click a link in Slack or Mail, press a number, and it opens in the right browser profile.

![The picker: six profiles, each with a number](docs/picker.png)

A free browser profile picker for the Mac menu bar, written in [Blood](https://github.com/anomalyco/blood).

**Early version.** The automatic checks pass, but nobody has used it every day yet. It is not notarized by Apple.

## What it does

- **Asks once, then remembers.** Hold ⌘ while you choose and that site always opens there. A rule can cover a whole site, part of it, or only links from one app.
- **Asks again when you want.** Hold Fn while you click a link, until the picker shows.
- **Loses nothing.** Close the picker and the link waits in the menu bar for a day.
- **Fixes mistakes.** Open the panel (⌃⌘L) and send the last link to another profile. One more click changes its rule.
- **Nine looks**, each in light and dark.

![All nine looks](docs/looks.png)

## What it needs

- A Mac with Apple silicon and macOS 15 or later. It has only been run on macOS 27.
- Profiles work in Chrome, Edge, Brave, Vivaldi, Comet, Helium and Chromium. So far this was checked with made-up profiles, not with each real browser.
- macOS 27 keeps profile names from other apps. PickProfile then calls them "Chrome 1", "Chrome 2", and asks what you call a profile the first time you use it. It needs no extra permission.
- Safari, Firefox and other browsers open as a whole: PickProfile cannot choose a profile inside them. Arc is not offered.
- Two Slack workspaces look the same to it.

## Install

While this repository is private, with the [GitHub command line tool](https://cli.github.com) signed in:

```sh
cd "$(mktemp -d)"
gh release download v0.2.1 --repo safoinme/pickprofile
shasum -a 256 -c PickProfile.dmg.sha256
open PickProfile.dmg
```

If you are updating, quit PickProfile first; your rules and settings stay. Drag PickProfile onto Applications, then open it from there. Coming from 0.2.0 or older, choose **Open my links here** once more and set starting at login again: the app has a new identifier, so macOS sees a different app.

A copy downloaded with a web browser is blocked by macOS, because Apple has not checked this version.

The first window shows your profiles. **Open my links here** makes PickProfile the app that receives web links; macOS asks you to confirm.

## Stop using it

1. Click the menu bar icon, then **Settings…**, then **Stop using PickProfile…**. Your links go back to the browser you choose. Tick **Also delete** there to remove your rules, settings and saved links.
2. Quit it and move it to the Trash.

If you already deleted it: System Settings > Desktop & Dock > Default web browser, and choose your browser.

## Privacy

It looks for which browser profiles exist and when each was last used, and reads their names where macOS allows it. It does not read your history, passwords or pages. It has no code that uses the network; your browser gets the link, and nobody else.

Rules and settings are files in `~/Library/Application Support/PickProfile`, which other accounts on the Mac cannot open. A link is saved there when you click it, so a crash cannot lose it, and removed once your browser has it. Links you do not open are deleted after a day, or at the next start if PickProfile was not running then. The last ten opened links are only kept in memory.

## Build it

You need [Blood](https://github.com/anomalyco/blood) 0.0.26 and Apple's command line tools.

```sh
./build-app.sh                          # build/PickProfile.app
./build-dmg.sh                          # build/PickProfile.dmg
blood check && blood test               # the logic
./build-app.sh e2e && ./e2e/run.sh      # every window, in a test copy that opens no browser
```

Most of it is Blood. `mac_host.m` is Objective-C, for the few things only macOS can do.

## Report a problem

Please do not attach your rules or browser files: they can name your employer or clients.

If the problem lets someone else read your links or open a profile you did not choose, report it privately: the repository's **Security** tab, then **Report a vulnerability**.

## Licence

[MIT](LICENSE). Parts of Blood are included; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

# PickProfile

Click a link in Messages, Mail or Slack, press a number, and it opens in the right browser profile. [Website and video](https://pickprofile.pages.dev)

![The picker: six profiles, each with a number](docs/picker.png)

A free browser profile picker for the Mac menu bar, written in [Blood](https://github.com/anomalyco/blood).

**Early version.** The automatic checks pass, but nobody has used it every day yet. It is not notarized by Apple.

## What it does

- **Asks once, then remembers.** Hold ⌘ while you choose and that site always opens there. A rule can cover a whole site, part of it, or only links from one app.
- **Asks again when you want.** Hold Fn while you click a link, until the picker shows.
- **Loses nothing.** Close the picker and the link waits in the menu bar for a day.
- **Fixes mistakes.** Open the panel (⌃⌘L) and send the last link to another profile. One more click changes its rule.
- **Fast.** About 34 ms from the link to a finished picker, and about 0.1% of one processor core while it waits (measured on an M1 Max).
- **Ten looks**, each in light and dark.

![All ten looks](docs/looks.png)

## What it needs

- A Mac with Apple silicon and macOS 15 or later. It has only been run on macOS 27.
- Profiles work in Chrome, Edge, Brave, Vivaldi, Comet, Helium and Chromium. So far this was checked with made-up profiles, not with each real browser.
- macOS 27 keeps profile names from other apps. PickProfile then calls them "Chrome 1", "Chrome 2", and asks what you call a profile the first time you use it. It needs no extra permission.
- Safari, Firefox and other browsers open as a whole: PickProfile cannot choose a profile inside them. Arc is not offered.
- Two Slack workspaces look the same to it.

## Install

1. Download [PickProfile.dmg](https://github.com/safoinme/pickprofile/releases/latest/download/PickProfile.dmg), open it and drag PickProfile onto Applications.
2. Open PickProfile. macOS says it could not check it, because this version is not notarized by Apple. Choose **Done**.
3. Open System Settings > Privacy & Security, scroll down to PickProfile and choose **Open Anyway**. You do this once for each version.

To check the download first, compare `shasum -a 256 PickProfile.dmg` with `PickProfile.dmg.sha256` on the [release page](https://github.com/safoinme/pickprofile/releases/latest). You can also [build it yourself](#build-it).

If you are updating, quit PickProfile first; your rules and settings stay.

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

The website is a Blood program too: `blood run pickprofile_site.main` writes it to `build/site`.

Most of it is Blood. `mac_host.m` is Objective-C, for the few things only macOS can do.

## Report a problem

Please do not attach your rules or browser files: they can name your employer or clients.

If the problem lets someone else read your links or open a profile you did not choose, report it privately: the repository's **Security** tab, then **Report a vulnerability**.

## Licence

[MIT](LICENSE). Parts of Blood are included; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

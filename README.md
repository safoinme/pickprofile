# PickProfile

Open links in the right browser and profile. Click a link in Slack, Mail or Messages, press a number, and it opens in Work Chrome, Personal Chrome, Safari or another browser. [Website and video](https://pickprofile.pages.dev)

![The picker: Personal, Work and Family in Chrome, and Safari, each with a number](docs/picker.png)

A free Mac app, written in [Blood](https://github.com/anomalyco/blood). It is the same kind of app as Choosy and Velja. They do more; this one is free, open source and simple. With one browser and one profile you don't need it.

**Early version.** The automatic checks pass, but nobody has used it every day yet.

## What it does

- **Asks once, then remembers.** Hold ⌘ while you choose and that site always opens there. A rule can cover a whole site, part of it, or only links from one app.
- **Notices habits.** Choose the same profile for a site three times in a row and it offers to remember it.
- **Asks again when you want.** Hold Fn while you click a link, until the picker shows.
- **Loses nothing.** Close the picker and the link waits in the menu bar for a day.
- **Fixes mistakes.** Click the menu bar icon, choose the link under **Recent Links** and pick another profile.
- **Fast.** About 15 ms from the link to the picker, and about 0.1% of one processor core while it waits (measured on an M1 Max).
- **Cleans links, if you want.** Turn on **Remove trackers from links** in Settings, and parts such as `utm_source` and `fbclid` come off before a link opens. A link that looks signed is left alone.
- **Updates itself when you say so.** Settings has **Look for updates**, and can look once a day.
- **Shows your browsers' own icons.** Ten more looks are in Settings, each in light and dark.

![The ten other looks](docs/looks.png)

## What it needs

- A Mac with Apple silicon and macOS 15 or later. It has only been run on macOS 27.
- Profiles work in Chrome, Edge, Brave, Vivaldi, Comet, Helium and Chromium. So far this was checked with made-up profiles, not with each real browser.
- macOS 27 keeps profile names from other apps. PickProfile then calls them "Chrome 1", "Chrome 2", and asks what you call a profile the first time you use it. That needs no extra permission.
- Firefox profiles work too, both kinds. On macOS 27 you add them once: **Settings…**, then **Add profiles…** beside Firefox.
- Safari and other browsers open as a whole: PickProfile cannot choose a profile inside them. Arc is not offered.
- To tell Slack workspaces apart, turn that on in Settings. macOS then asks you to allow Accessibility, which PickProfile only uses to read the title of Slack's window. Everything else works without it.

## Install

1. Download [PickProfile.dmg](https://github.com/safoinme/pickprofile/releases/latest/download/PickProfile.dmg), open it and drag PickProfile onto Applications.
2. Open PickProfile. macOS asks because it came from the internet. Choose **Open**. It is notarized by Apple.

Or with [Homebrew](https://brew.sh):

```sh
brew install --cask safoinme/tap/pickprofile
```

To check the download first, compare `shasum -a 256 PickProfile.dmg` with `PickProfile.dmg.sha256` on the [release page](https://github.com/safoinme/pickprofile/releases/latest). You can also [build it yourself](#build-it).

To update later, open **Settings…** and choose **Look for updates**. Your rules and settings stay. Version 0.3.3 and older cannot do that yet: quit PickProfile and install the new one over it.

The first window shows your profiles. **Open my links here** makes PickProfile the app that receives web links; macOS asks to make it your default browser. You still browse in Chrome or Safari.

## Stop using it

1. Click the menu bar icon, then **Settings…**, then **Stop using PickProfile…**. Your links go back to the browser you choose. Tick **Also delete** there to remove your rules, settings and saved links.
2. Quit it and move it to the Trash.

If you already deleted it: System Settings > Desktop & Dock > Default web browser, and choose your browser.

## Privacy

It looks for which browser profiles exist and when each was last used, and reads their names where macOS allows it. It does not read your history, passwords or pages. If you turn on Slack workspaces, it reads the title of Slack's window when you click a link there, and keeps the name of the workspace. Your browser gets the link, and nobody else. To offer a rule, it counts your last choices in memory; the count is gone when you quit.

PickProfile goes online for one thing only: new versions. It asks GitHub when you click **Look for updates**, or once a day if you turn that on. GitHub then sees your internet address, as any website does, and nothing about you or your links. A new version is installed only when you click **Update**, and only if it has the same Apple signature as the one you have.

Rules and settings are files in `~/Library/Application Support/PickProfile`, which other accounts on the Mac cannot open. A link is saved there when you click it, so a crash cannot lose it, and removed once your browser has it. Links you do not open are deleted after a day, or at the next start if PickProfile was not running then. The last ten opened links are only kept in memory.

## Build it

You need [Blood](https://github.com/anomalyco/blood) 0.0.26 and Apple's command line tools.

```sh
./build-app.sh                          # build/PickProfile.app
./build-dmg.sh                          # build/PickProfile.dmg
blood check && blood test               # the logic
./build-app.sh e2e && ./e2e/run.sh      # every window, in a test copy that opens no browser
./e2e/copies.sh                         # real links through macOS, with two copies and after an update
./e2e/update.sh                         # the app replaces itself, and refuses seven bad downloads
```

The website is a Blood program too: `blood run pickprofile_site.main` writes it to `build/site`.

Most of it is Blood. `src/mac/mac_host.m` is Objective-C, for the few things only macOS can do, and `src/mac/update.sh` gets new versions.

| Folder | What is in it |
| --- | --- |
| `src/` | where the app starts, and its state |
| `src/links/` | reading links, your rules, and the links waiting to be opened |
| `src/browsers/` | finding browsers and profiles, and opening them |
| `src/windows/` | the picker, settings, the notice and the menu bar menu |
| `src/themes/` | the 11 looks |
| `src/mac/` | the macOS part |
| `e2e/` | the window tests |
| `site/` | the website |

## Report a problem

Please do not attach your rules or browser files: they can name your employer or clients.

If the problem lets someone else read your links or open a profile you did not choose, report it privately: the repository's **Security** tab, then **Report a vulnerability**.

## Licence

[MIT](LICENSE). Parts of Blood are included; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Made by [Safoine El Khabich](https://x.com/safoinme). Built with [Blood](https://blood-lang.org/).

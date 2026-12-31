---
name: verify-pickprofile
description: Prove PickProfile behaviour by driving it. Use after changing links, rules, profiles, waiting links or any window.
---

# Verify PickProfile

**Status: every window is driven. The real keyboard, the Fn key, macOS's own questions and the real link handler are not: they need a person at an unlocked Mac.**

## Launch
Logic: nothing to start. `blood check && blood test` from the repository root; ready means `failed=0 refused=0`.
App: `./build-app.sh e2e` makes the test copy; `./e2e/run.sh [pictures folder]` starts it once per scene.

## Doctor
`blood --version` must say 0.0.26.

## Drive
The tests use real files, rules and profile folders in a temporary folder. Only starting a browser is replaced by a stand-in that records what it was asked to open.
App: `e2e/run.sh` sends links, keys and clicks to the test copy, which has its own folder and only writes down what it would open. Add a scene there for new behaviour. Look at the pictures. Scenes run at once, those with a menu one by one: keep other full-screen or menu work off the Mac meanwhile. `THEME=signs` picks a look, `ONLY=theme` takes only its pictures. `ONLY=scene_34 SHOW=1 e2e/run.sh` runs one scene and prints what the app said. Stop when the build fails, or an old copy is tested. `e2e/copies.sh` sends real links through macOS with two copies there. No other test copy may run then.
Everything that would change the Mac (link handler, login item, shortcut key, Finder) has a stand-in in `e2e/drive.m`. A new call of that kind needs one before the test copy runs.

## Safety
Never touch `~/Library/Application Support/PickProfile` or the Mac's default link handler. Changing the handler needs the owner's yes each time.

## Evidence
The last line of `blood test`, the last line of `e2e/run.sh`, and a screenshot per window. Keep it outside the repository.

## Cleanup
Tests remove their own temporary folders. Stop only what you started, by process ID.

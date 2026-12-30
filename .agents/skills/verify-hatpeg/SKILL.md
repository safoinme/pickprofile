---
name: verify-hatpeg
description: Prove Hatpeg behaviour by driving it. Use after changing links, rules, profiles, waiting links or any window.
---

# Verify Hatpeg

**Status: the picker is driven; panel and settings are pending.**

## Launch
Logic: nothing to start. `blood check && blood test` from the repository root; ready means `failed=0 refused=0`.
App: `./build-app.sh e2e` makes the test copy; `./e2e/run.sh [pictures folder]` starts it once per scene.

## Doctor
`blood --version` must say 0.0.26.

## Drive
The tests use real files, rules and profile folders in a temporary folder. Only starting a browser is replaced by a stand-in that records what it was asked to open.
App: `e2e/run.sh` sends links, keys and clicks to the test copy, which has its own folder and only writes down what it would open. Add a scene there for new behaviour. Look at the pictures.

## Safety
Never touch `~/Library/Application Support/Hatpeg`, `~/.config/profile-picker` or the Mac's default link handler. Changing the handler needs the owner's yes each time.

## Evidence
The last line of `blood test`, plus a screenshot per window once there are windows. Keep it outside the repository.

## Cleanup
Tests remove their own temporary folders. Stop only what you started, by process ID.

Features: [features/README.md](features/README.md)

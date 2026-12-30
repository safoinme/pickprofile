---
name: verify-hatpeg
description: Prove Hatpeg behaviour by driving it. Use after changing links, rules, profiles, waiting links or any window. Draft until the app itself exists.
---

# Verify Hatpeg

**Status: draft.** Only the logic exists. The app sections are pending until a build has been driven once from start to finish.

## Launch
Logic: nothing to start. `blood check && blood test` from the repository root; ready means `failed=0 refused=0`.
App: pending.

## Doctor
`blood --version` must say 0.0.26.

## Drive
The tests use real files, rules and profile folders in a temporary folder. Only starting a browser is replaced by a stand-in that records what it was asked to open.
App: pending. It must run with its own data folder and stand-in browser.

## Safety
Never touch `~/Library/Application Support/Hatpeg`, `~/.config/profile-picker` or the Mac's default link handler. Changing the handler needs the owner's yes each time.

## Evidence
The last line of `blood test`, plus a screenshot per window once there are windows. Keep it outside the repository.

## Cleanup
Tests remove their own temporary folders. Stop only what you started, by process ID.

Features: [features/README.md](features/README.md)

# Eaves

A free shelf for the top of your Mac screen: music controls with scrubbing, sound output switching, battery and meeting alerts, file shelf, clipboard history, focus timer,
keep awake, notes, app launcher, agenda, camera mirror, mic mute and Claude Code usage.

Download: https://github.com/hunch62212-blip/eaves/releases/latest/download/Eaves.dmg

## Build

`./build.sh` (needs only the Xcode Command Line Tools). The app and DMG land in `~/Library/Caches/eaves-build`.
No `@State` or other SwiftUI macros: the Command Line Tools can't expand them.

The DMG is ad-hoc signed, not notarized. MIT licence.

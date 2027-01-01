# DynoNotch

A free shelf for the top of your Mac screen: music controls with scrubbing, sound output switching, battery and meeting alerts, file shelf, clipboard history, focus timer,
keep awake, notes, app launcher, agenda, camera mirror, mic mute and Claude Code usage.

Website: https://dynonotch.vercel.app  Download: https://github.com/hunch62212-blip/DynoNotch/releases/latest/download/DynoNotch.dmg

## Build

`./build.sh` (needs only the Xcode Command Line Tools). The app and DMG land in `~/Library/Caches/dynonotch-build`.
No `@State` or other SwiftUI macros: the Command Line Tools can't expand them.

The DMG is ad-hoc signed, not notarized. MIT licence.

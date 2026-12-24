# Motch (v1.0)

A small, always-running macOS notch island built with Swift, SwiftUI, and AppKit (macOS 14+).
No Xcode is required — builds directly with Swift Command Line Tools.

## Features

- **Hardware-matched notch island**: straight vertical edges sitting flush against the top bezel, rounded bottom corners (`14 / 18 / 28 pt`), bottom edge aligned with the visible menu bar, plus automatic floating-pill fallback on non-notched displays.
- **Illuminated progress rim** (`IslandEdgePath`): lights up the visible outer perimeter in the active activity's color to show exact **charge %**, **time remaining**, **song progress**, or **volume level**.
- **Island states**: `idle`, `peek`, `compact`, `minimal` (detached circle for the 2nd activity), `dropTarget`, and `expanded` (`Shelf` | `Activities`).
- **Five Live Activities** (zero polling when idle, toggleable in **Settings → Live Activities**):
  1. **Timer** (orange): presets (`1m`, `5m`, `10m`, `25m`), iOS-style **hours / min / sec wheel picker**, `+1m`, Pause/Resume, and continuous ringing alarm until clicked to stop.
  2. **Battery** (IOKit): charging / plugged-in (green) and low battery ≤ 20% (amber/red).
  3. **Now Playing** (Apple Music, Spotify, YouTube Music, YouTube, Spotify Web): album art on the right wing, full player card, draggable scrubber, and Previous / Play-Pause / Next controls. Powered by the [Motch Media Bridge extension](file:///Users/abhinavaabhilash/Documents/project/motch/Extension) over `127.0.0.1:17924` (with automatic native & tab-title fallbacks).
  4. **AirPods & Audio** (CoreAudio): `3.5 s` connected banner when Bluetooth audio or headphones connect.
  5. **Volume HUD** (CoreAudio): `1.8 s` volume & mute indicator + live slider inside **Activities**.
- **Temporary Shelf**: drag files/images/links/text onto the notch, click & `⌘V`, or press `⌥⌘V` silently anywhere. Local copies in `~/Library/Application Support/Motch/Shelf/`, atomic `index.json`, 30 items / 500 MB caps, pinning, expiry (`1 hour` / `24 hours` / `Until quit`), and refusal of concealed password-manager entries.
- **Accessibility & Launch at Login**: respects Reduce Motion, supports VoiceOver labels, and registers via `SMAppService` once moved to `/Applications`.

## Build & Package

```bash
./scripts/build_app.sh          # debug build -> build/Motch.app
./scripts/build_app.sh release  # optimized release build -> build/Motch.app
./scripts/package_dmg.sh        # release .app + .dmg installer + extension .zip
```

See [RELEASE.md](file:///Users/abhinavaabhilash/Documents/project/motch/RELEASE.md) for signing, notarization, Chrome Web Store publishing, and the v1.0 QA checklist.

> Note: Boring Notch and Atoll are GPL-3.0 open-source apps. Motch is written from scratch to keep licensing clean.

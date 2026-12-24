# Motch (v0.1 Prototype)

A lightweight macOS notch island built with Swift, SwiftUI, and AppKit (macOS 14+).
No Xcode is required for this Swift Package setup — it builds directly with Swift Command Line Tools.

## What's in v0.1

- **Dynamic notch measurement** (`safeAreaInsets` + `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), with automatic **floating pill** fallback on non-notched displays.
- **Borderless, non-activating `NSPanel`** floating above the menu bar across all Spaces and over full-screen apps, never stealing focus by accident.
- **Strict click-through** on all transparent areas (and everywhere while idle).
- **Continuous morphing black shape** (`IslandShape` + `IslandView`) with concave top ears and spring animation (`0.38 s`, slight bounce).
- **Event-driven state machine** (`idle` → `peek` → `expanded`) with configurable hover delay (`0.15 s`), collapse delay (`0.30 s`), peek zone (`20 pt`), and light trackpad haptic tap on peek.
- **Accessibility**: respects Reduce Motion and includes VoiceOver labels.
- **Menu bar item** (no Dock icon) for expanding/collapsing, toggling hover, quick timing tweaks, Settings (`⌘,`), and Quit (`⌘Q`).
- **Settings window** with live controls, display geometry readout, and Launch at Login (`SMAppService`).

## Build & Run

```bash
chmod +x scripts/build_app.sh
./scripts/build_app.sh        # debug build -> build/Motch.app
open build/Motch.app
```

For an optimized release bundle:

```bash
./scripts/build_app.sh release
open build/Motch.app
```

## Interactions

- Move cursor within ~20 pt of the notch → **Peek** (slight growth + light tap).
- Keep hovering for `0.15 s` (or click while peeking) → **Expanded**.
- Move away for `0.30 s`, click outside, swipe up with two fingers, click `⌃`, or press `Esc` (when focused) → **Collapse**.

## Project Layout

```text
Package.swift
scripts/build_app.sh
Sources/Motch/
  MotchMain.swift               # @main AppKit entry point (.accessory policy)
  AppDelegate.swift             # Startup, display/wake/Reduce Motion observers, Settings window
  Models/
    AppSettings.swift           # UserDefaults-backed @Observable settings
    NotchGeometry.swift         # Dynamic notch / floating pill measurements
  State/
    IslandStateMachine.swift    # idle / peek / expanded state machine + timers + haptics
  Input/
    HoverMonitor.swift          # Global & local event monitors (no polling timers)
  Window/
    IslandPanel.swift           # Transparent, borderless, non-activating NSPanel
    IslandPanelController.swift # Panel placement, SwiftUI hosting, click-through sync
  Views/
    IslandShape.swift           # Animatable concave-ear notch / floating pill shape
    IslandView.swift            # Continuous morphing black card & v0.1 content
    StatusBarController.swift   # Monochrome menu bar icon & menu
    SettingsView.swift          # Grouped macOS Settings UI
```

## Roadmap

- **v0.2 (Shelf MVP):** Drag-and-drop onto the notch, `⌘V` paste after clicking, global `⌥⌘V` stash shortcut, Application Support storage with expiry (1h / 24h / quit), pinning, 30-item / 500 MB caps, and refusal of concealed password-manager entries.
- **v0.3 (Activities):** Provider protocol + Timer & Battery (IOKit) with compact and minimal (detached circle) states.
- **v0.4 (Media & Audio):** Bluetooth audio device notifications, volume/brightness feedback, and optional music adapter.
- **v1.0:** Edge-case QA, Developer ID signing, notarization, and DMG packaging.

> Note: Boring Notch and Atoll are GPL-3.0 open-source apps. Motch is written from scratch to keep licensing clean.

# Motch (v0.3 — Activities, Compact & Minimal States)

A lightweight macOS notch island built with Swift, SwiftUI, and AppKit (macOS 14+).
No Xcode is required for this Swift Package setup — it builds directly with Swift Command Line Tools.

## What's in v0.3

- **Dynamic notch measurement** (`safeAreaInsets` + `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), with automatic **floating pill** fallback on non-notched displays.
- **Borderless, non-activating `NSPanel`** floating above the menu bar across all Spaces and over full-screen apps, never stealing focus by accident.
- **Continuous morphing black shape** (`IslandShape` + `IslandView`) with concave top ears and spring animation (`0.38 s`, slight bounce).
- **All core island states**:
  - `idle`: invisible inside the physical notch (or a quiet pill on non-notched displays).
  - `peek`: slight growth + light haptic tap when cursor comes within ~20 pt.
  - `compact`: 1 active activity — icon on the left wing, value on the right wing.
  - `minimal`: 2+ active activities — primary attached to the notch, secondary in a **detached black circle** to the right.
  - `dropTarget`: drag files/images/links/text toward the notch to open immediately and highlight.
  - `expanded`: clean **`Shelf` | `Activities`** tab header with interactive controls and storage tiles.
- **Activity Provider architecture**:
  - `ActivityProvider` protocol (`start`, `stop`, `priority`, `openSourceApp`, compact/minimal/expanded views).
  - `ActivityManager` coordinates priority ordering, per-activity Settings toggles, and sideways swipe cycling.
- **Live Activities**:
  - **Timer** (priority 100, orange accent): presets (`1m`, `5m`, `10m`, `25m`), Start/Pause/Resume, `+1m`, Reset, progress ring badge, completion chime + haptic. Zero CPU when idle or paused.
  - **Battery** (priority 60, IOKit notifications — zero polling): activates automatically while charging/plugged in (green) or on low battery ≤ 20% (amber/red). Click `↗` to open Battery Settings.
- **Temporary Shelf**:
  - Drag onto notch, click & `⌘V` (or **Paste** button), or press `⌥⌘V` silently anywhere.
  - Local file copying in `~/Library/Application Support/Motch/Shelf/`, atomic `index.json`, 30 items / 500 MB caps, pinning, expiry (`1 hour` / `24 hours` / `Until quit`), and refusal of concealed password-manager entries.
- **Accessibility**: respects Reduce Motion and includes VoiceOver labels.

## Build & Run

```bash
./scripts/build_app.sh        # debug build -> build/Motch.app
open build/Motch.app
```

For an optimized release bundle:

```bash
./scripts/build_app.sh release
open build/Motch.app
```

## Interactions

- Hover near the notch → **Peek** → **Expanded** (`0.15 s`).
- Start a timer from the **Activities** tab or the menu bar (`Timer` submenu) → **Compact** wings wrapping the notch.
- Plug in your MacBook while a timer is running → **Minimal** state (Timer attached + Battery detached circle to the right!).
- **Two-finger swipe sideways**: swaps active activities in `.minimal`, or toggles between **Shelf** and **Activities** when expanded.
- **Click the detached circle**: focuses that activity and expands.
- **Drag files/images/links/text** toward the notch → **Drop Target**.
- **Press `⌥⌘V`** anywhere → silently stashes clipboard with a brief toast under the notch.
- **Swipe up**, move away (`0.30 s`), click outside, click `⌃`, or press `Esc` (when focused) → collapses back to resting state (`idle`, `compact`, or `minimal`).

## Project Layout

```text
Package.swift
scripts/build_app.sh
Sources/Motch/
  MotchMain.swift                     # @main AppKit entry point (.accessory policy)
  AppDelegate.swift                   # Startup, Shelf, ActivityManager, hotkey, observers
  Activities/
    ActivityProvider.swift            # Shared interface for all live activities
    ActivityManager.swift             # Priority ordering, toggles, sideways swipe cycling
    TimerActivityProvider.swift       # Built-in countdown timer (orange accent)
    BatteryActivityProvider.swift     # IOKit power source notifications (green/amber/red)
  Models/
    AppSettings.swift                 # UserDefaults-backed @Observable settings
    NotchGeometry.swift               # Dynamic notch / floating pill / wing / badge metrics
    ShelfItem.swift                   # ShelfItem, ShelfExpiry, ShelfFeedback models
  Shelf/
    ShelfStore.swift                  # Disk persistence, caps, expiry, pinning, concealed check
  State/
    IslandStateMachine.swift          # idle / peek / compact / minimal / dropTarget / expanded
  Input/
    HoverMonitor.swift                # Mouse, drag, scroll, sideways swipe, ⌘V, and Esc monitors
    GlobalHotKey.swift                # Carbon RegisterEventHotKey for global ⌥⌘V
  Window/
    IslandPanel.swift                 # Transparent, borderless, non-activating NSPanel
    IslandDropView.swift              # Native NSDraggingDestination container
    IslandPanelController.swift       # Panel placement, drop handling, click-through sync
  Views/
    IslandShape.swift                 # Animatable concave-ear notch / floating pill shape
    ShelfTileView.swift               # Compact tile with click-to-copy, drag-out, pin, delete
    IslandView.swift                  # Morphing shape, compact wings, detached circle & tabs
    StatusBarController.swift         # Menu bar item with Timer, Battery, Shelf & timing controls
    SettingsView.swift                # Grouped macOS Settings UI (includes activity toggles)
```

## Roadmap

- **v0.4 (Media & Audio):** AirPods / Bluetooth audio connected notifications, volume & brightness feedback, and optional music now-playing adapter.
- **v1.0:** Edge-case QA, Developer ID signing, notarization, and DMG packaging.

> Note: Boring Notch and Atoll are GPL-3.0 open-source apps. Motch is written from scratch to keep licensing clean.

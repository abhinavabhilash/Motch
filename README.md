# Motch (v0.2 — Temporary Shelf MVP)

A lightweight macOS notch island built with Swift, SwiftUI, and AppKit (macOS 14+).
No Xcode is required for this Swift Package setup — it builds directly with Swift Command Line Tools.

## What's in v0.2

- **Dynamic notch measurement** (`safeAreaInsets` + `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`), with automatic **floating pill** fallback on non-notched displays.
- **Borderless, non-activating `NSPanel`** floating above the menu bar across all Spaces and over full-screen apps, never stealing focus by accident.
- **Continuous morphing black shape** (`IslandShape` + `IslandView`) with concave top ears and spring animation (`0.38 s`, slight bounce).
- **States**: `idle` → `peek` → `dropTarget` → `expanded`, plus a brief toast banner beneath the notch when stashing silently via `⌥⌘V`.
- **Temporary Shelf**:
  - **Drag onto the notch**: files, images, links, or text. Opens immediately into a highlighted drop target (`NSDraggingDestination`).
  - **Open, click, press `⌘V`** (or click the **Paste** button).
  - **Press `⌥⌘V` anywhere** (Carbon `RegisterEventHotKey`, no Accessibility permissions required) to stash the current clipboard silently without opening the card.
  - **Tile actions**: click to copy back (with checkmark flash), drag out to Finder or another app, pin to keep past expiry/limits, or close (`×`) to delete.
  - **Safe local storage**: files and images are **copied** into `~/Library/Application Support/Motch/Shelf/files/` with an atomic `index.json` index so moving or deleting originals never breaks items.
  - **Limits & expiry**: 30 items and 500 MB max (oldest unpinned evicted first); expiry defaults to **24 hours** (choices: **1 hour**, **24 hours**, **Until quit**). Pinned items stay.
  - **Privacy**: nothing captured automatically, nothing leaves the Mac, and clipboard entries marked concealed/transient by password managers (`org.nspasteboard.ConcealedType`, `org.nspasteboard.TransientType`, `com.agilebits.onepassword`, `de.petermaurer.TransientPasteboardType`) are refused.
- **Accessibility**: respects Reduce Motion and includes VoiceOver labels.
- **Menu bar item** (no Dock icon) for expanding/collapsing, stashing clipboard, Shelf usage & expiry, clearing unpinned items, hover timing, Settings (`⌘,`), and Quit (`⌘Q`).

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

- Move cursor within ~20 pt of the notch → **Peek** (slight growth + light tap).
- Keep hovering for `0.15 s` (or click while peeking) → **Expanded Shelf**.
- Drag files, images, links, or text toward the notch → **Drop Target** (opens at once and highlights).
- Press `⌥⌘V` from any app → silently stashes the clipboard with a brief confirmation toast under the notch.
- Move away for `0.30 s`, click outside, swipe up with two fingers, click `⌃`, or press `Esc` (when focused) → **Collapse**.

## Project Layout

```text
Package.swift
scripts/build_app.sh
Sources/Motch/
  MotchMain.swift               # @main AppKit entry point (.accessory policy)
  AppDelegate.swift             # Startup, ShelfStore, hotkey, observers, Settings window
  Models/
    AppSettings.swift           # UserDefaults-backed @Observable settings
    NotchGeometry.swift         # Dynamic notch / floating pill measurements
    ShelfItem.swift             # ShelfItem, ShelfExpiry, ShelfFeedback models
  Shelf/
    ShelfStore.swift            # Disk persistence, caps, expiry, pinning, concealed check
  State/
    IslandStateMachine.swift    # idle / peek / dropTarget / expanded + toast + timers
  Input/
    HoverMonitor.swift          # Global & local mouse, drag, scroll, ⌘V, and Esc monitors
    GlobalHotKey.swift          # Carbon RegisterEventHotKey for global ⌥⌘V
  Window/
    IslandPanel.swift           # Transparent, borderless, non-activating NSPanel
    IslandDropView.swift        # Native NSDraggingDestination container
    IslandPanelController.swift # Panel placement, drop handling, click-through sync
  Views/
    IslandShape.swift           # Animatable concave-ear notch / floating pill shape
    ShelfTileView.swift         # Compact tile with click-to-copy, drag-out, pin, delete
    IslandView.swift            # Continuous morphing black card, drop highlight & Shelf UI
    StatusBarController.swift   # Monochrome menu bar icon & Shelf menu
    SettingsView.swift          # Grouped macOS Settings UI
```

## Roadmap

- **v0.3 (Activities):** Provider protocol + Timer & Battery (IOKit) with compact and minimal (detached circle) states.
- **v0.4 (Media & Audio):** Bluetooth audio device notifications, volume/brightness feedback, and optional music adapter.
- **v1.0:** Edge-case QA, Developer ID signing, notarization, and DMG packaging.

> Note: Boring Notch and Atoll are GPL-3.0 open-source apps. Motch is written from scratch to keep licensing clean.

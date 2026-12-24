# Motch Media Bridge (Browser Extension)

A tiny Manifest V3 extension that sends **exact album art, song name, artist, real-time progress bar, scrubbing, and Play/Pause/Previous/Next controls** from **YouTube Music**, **YouTube**, and **Spotify Web** directly to **Motch** over `127.0.0.1` (localhost).

- **100% public Web & macOS APIs** — zero private `MediaRemote` workarounds, zero Accessibility permissions, zero "Allow JavaScript from Apple Events" flags.
- **Private & local**: data never leaves your Mac (`http://127.0.0.1:17924`).

## Install Locally (Brave / Chrome / Edge / Arc / Vivaldi / Opera)

1. Open your browser's Extensions page:
   - Brave: `brave://extensions`
   - Chrome: `chrome://extensions`
   - Edge: `edge://extensions`
2. Turn on **Developer mode** (top-right toggle).
3. Click **Load unpacked** and select this `Extension/` folder:
   ```text
   /Users/abhinavaabhilash/Documents/project/motch/Extension
   ```
4. Reload your **YouTube Music** tab — Motch automatically detects the extension and switches off AppleScript polling.

## Distributing to Other Users

When you ship Motch to others:
- Publish this `Extension/` folder once on the **Chrome Web Store** (one-time \$5 developer registration) — it installs cleanly in Chrome, Brave, Edge, Arc, Vivaldi, and Opera.
- Even if a user doesn't install the extension, Motch automatically falls back to Apple Music / Spotify notifications and browser tab-title detection.

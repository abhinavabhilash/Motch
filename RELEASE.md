# Motch v1.0 — Release & QA Guide

## Build Release Artifacts

```bash
chmod +x scripts/build_app.sh scripts/package_dmg.sh
./scripts/package_dmg.sh
```

This outputs:
- `build/Motch.app` — optimized Apple silicon (`arm64`) release bundle with `AppIcon.icns`
- `build/Motch-1.0.0-arm64.dmg` — drag-to-`/Applications` installer containing `Motch.app`, `/Applications` symlink, the browser extension folder, and `Install & Setup.txt`
- `build/Motch-Media-Bridge-1.0.0.zip` — ready to share or upload to the Chrome Web Store

## Signing & Notarization (for public distribution with zero Gatekeeper warning)

Requires an Apple Developer Program membership (\$99/yr):

1. Install your **Developer ID Application** certificate into Keychain Access.
2. Save a `notarytool` keychain profile once:
   ```bash
   xcrun notarytool store-credentials "motch-notary" \
     --apple-id "you@example.com" \
     --team-id "YOURTEAMID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```
3. Build, sign, notarize, and staple in one command:
   ```bash
   MOTCH_SIGN_IDENTITY="Developer ID Application: Your Name (YOURTEAMID)" \
   MOTCH_NOTARY_PROFILE="motch-notary" \
   ./scripts/package_dmg.sh
   ```

> Without a Developer ID certificate, recipients can still install the ad-hoc build by dragging `Motch.app` to `/Applications` and approving it once in **System Settings → Privacy & Security → Open Anyway** (or running `xattr -dr com.apple.quarantine /Applications/Motch.app`).

## Publishing the Companion Browser Extension

Upload `build/Motch-Media-Bridge-1.0.0.zip` to the **Chrome Web Store** (one-time \$5 developer fee). One listing covers **Chrome, Brave, Edge, Arc, Vivaldi, and Opera**.

## v1.0 QA Checklist

- [ ] **Idle fit**: sits straight and flush against top bezel; bottom edge meets app windows cleanly when menu bar is visible; falls back cleanly when menu bar is auto-hidden.
- [ ] **External display / non-notched Mac**: renders as a centered floating pill; monitor plug/unplug repositions automatically.
- [ ] **Spaces & Full Screen**: visible across multiple Spaces, over full-screen apps, and unaffected by Mission Control.
- [ ] **Sleep / wake & lid close**: repositions and refreshes Battery state cleanly on wake.
- [ ] **Click-through & focus**: clicks pass straight through transparent areas; hovering never steals focus; `⌘V` works only after clicking inside the expanded Shelf.
- [ ] **Shelf limits & privacy**: drag file + delete original (still works), `⌥⌘V` toast without opening card, concealed password-manager copy refused, `1h`/`24h`/`Until quit` expiry, 30 items / 500 MB caps.
- [ ] **Activities**: Timer (presets, wheel picker, draining orange rim, continuous alarm until clicked to stop), Battery (green charging / amber-red low), Now Playing (album art on right wing, full card, draggable scrubber, controls), AirPods/Bluetooth connect banner, Volume HUD + slider.
- [ ] **Accessibility**: VoiceOver labels read cleanly; Reduce Motion switches to simplified fade.
- [ ] **Performance targets**: idle CPU under `0.5%`, memory under `100 MB`.
  Quick check in Terminal while idle:
  ```bash
  ps -o pid,%cpu,rss,comm -p "$(pgrep -x Motch)"
  ```
- [ ] **Naming**: keep "Dynamic Island" out of the app name and store listing.

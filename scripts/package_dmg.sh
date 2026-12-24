#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Motch"
APP_VERSION="${MOTCH_VERSION:-1.0.0}"
ARCH="$(uname -m)"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
STAGING_DIR="${ROOT_DIR}/build/dmg-staging"
DMG_PATH="${ROOT_DIR}/build/${APP_NAME}-${APP_VERSION}-${ARCH}.dmg"
EXT_ZIP_PATH="${ROOT_DIR}/build/${APP_NAME}-Media-Bridge-${APP_VERSION}.zip"

# 1. Build optimized release .app bundle.
"${ROOT_DIR}/scripts/build_app.sh" release

# 2. Prepare clean drag-to-Applications DMG staging directory.
echo "Staging DMG contents..."
rm -rf "$STAGING_DIR" "$DMG_PATH" "$EXT_ZIP_PATH"
mkdir -p "$STAGING_DIR"

cp -R "$APP_BUNDLE" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"
cp -R "${ROOT_DIR}/Extension" "${STAGING_DIR}/Motch Media Bridge Extension"

cat > "${STAGING_DIR}/Install & Setup.txt" <<EOF
MOTCH v${APP_VERSION} — QUICK START
================================

1. Drag "Motch.app" into the "Applications" folder.
2. Open Motch from Applications (look for the small icon in your menu bar — no Dock icon).
   - If macOS shows an "unidentified developer" warning (unsigned beta build):
     Open System Settings -> Privacy & Security -> click "Open Anyway".
     (Or run: xattr -dr com.apple.quarantine /Applications/Motch.app)

OPTIONAL: LAUNCH AT LOGIN
- Click the Motch menu bar icon -> Settings... -> toggle "Launch at login".

OPTIONAL: BROWSER MUSIC EXTENSION (YouTube Music, YouTube, Spotify Web)
- Open brave://extensions or chrome://extensions (also works in Edge, Arc, Vivaldi, Opera).
- Turn on "Developer mode" -> click "Load unpacked".
- Select the "Motch Media Bridge Extension" folder included in this DMG.
- Reload your music tab for real-time album art, exact song bar, scrubbing, and instant controls.

PRIVACY
- Everything stays local on your Mac.
- Clipboard items are never captured automatically, and password-manager concealed entries are refused.
EOF

# 3. Create compressed DMG using macOS hdiutil.
echo "Creating ${DMG_PATH}..."
hdiutil create \
  -volname "${APP_NAME} ${APP_VERSION}" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

rm -rf "$STAGING_DIR"

# 4. Sign the DMG if a Developer ID identity is configured.
if [[ -n "${MOTCH_SIGN_IDENTITY:-}" ]]; then
  echo "Signing ${DMG_PATH}..."
  codesign --force --timestamp --sign "$MOTCH_SIGN_IDENTITY" "$DMG_PATH"
fi

# 5. Notarize & staple if a notarytool keychain profile is configured.
if [[ -n "${MOTCH_NOTARY_PROFILE:-}" ]]; then
  echo "Submitting ${DMG_PATH} for notarization (profile: ${MOTCH_NOTARY_PROFILE})..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$MOTCH_NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
fi

# 6. Zip the companion browser extension for easy sharing / Chrome Web Store upload.
echo "Packaging extension zip at ${EXT_ZIP_PATH}..."
(cd "${ROOT_DIR}/Extension" && zip -r -q "$EXT_ZIP_PATH" manifest.json content.js popup.html popup.js README.md)

echo ""
echo "Release artifacts ready:"
echo "  App:       ${APP_BUNDLE}"
echo "  DMG:       ${DMG_PATH}"
echo "  Extension: ${EXT_ZIP_PATH}"

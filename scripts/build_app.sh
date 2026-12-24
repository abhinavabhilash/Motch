#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-debug}" # Pass "release" for an optimized build

case "$CONFIG" in
  debug|release) ;;
  *)
    echo "Usage: $0 [debug|release]" >&2
    exit 1
    ;;
esac

APP_NAME="Motch"
APP_VERSION="${MOTCH_VERSION:-1.0.0}"
APP_BUILD="${MOTCH_BUILD:-10}"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
ICON_PATH="${ROOT_DIR}/Resources/AppIcon.icns"

echo "Building ${APP_NAME} v${APP_VERSION} (${CONFIG})..."
cd "$ROOT_DIR"

BUILD_ARGS=(-c "$CONFIG")
if [[ ! -w "${HOME}/Library/org.swift.swiftpm" ]] && [[ ! -w "${HOME}/Library" ]]; then
  export CLANG_MODULE_CACHE_PATH="${TMPDIR:-/tmp}/motch-clang-cache"
  export SWIFT_MODULECACHE_PATH="${TMPDIR:-/tmp}/motch-swift-cache"
  mkdir -p "$CLANG_MODULE_CACHE_PATH" "$SWIFT_MODULECACHE_PATH"
  BUILD_ARGS+=(
    --disable-sandbox
    --cache-path "${TMPDIR:-/tmp}/motch-spm-cache"
    --config-path "${TMPDIR:-/tmp}/motch-spm-config"
    --security-path "${TMPDIR:-/tmp}/motch-spm-security"
  )
fi

swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "$EXECUTABLE" ]]; then
  echo "Expected executable not found at: $EXECUTABLE" >&2
  exit 1
fi

echo "Packaging ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$EXECUTABLE" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

if [[ -f "$ICON_PATH" ]]; then
  cp "$ICON_PATH" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Motch</string>
    <key>CFBundleIdentifier</key>
    <string>com.motch.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Motch</string>
    <key>CFBundleDisplayName</key>
    <string>Motch</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Motch uses Apple Events only to read track info and control playback when the browser extension is not installed.</string>
</dict>
</plist>
EOF

if [[ -n "${MOTCH_SIGN_IDENTITY:-}" ]]; then
  echo "Signing ${APP_BUNDLE} with Developer ID: ${MOTCH_SIGN_IDENTITY}..."
  codesign --force --deep --options runtime --timestamp --sign "$MOTCH_SIGN_IDENTITY" "$APP_BUNDLE"
else
  echo "Ad-hoc signing ${APP_BUNDLE} (set MOTCH_SIGN_IDENTITY for Developer ID signing)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "Done! Launch with:"
echo "  open \"${APP_BUNDLE}\""

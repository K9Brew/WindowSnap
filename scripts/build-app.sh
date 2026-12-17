#!/usr/bin/env bash
#
# Compile WindowSnap with swiftc (no SwiftPM needed) and wrap it in a menu-bar .app bundle.
#
#   bash scripts/build-app.sh              # optimized build -> build/WindowSnap.app (ad-hoc signed)
#   CONFIG=debug bash scripts/build-app.sh # unoptimized build with debug info
#   SIGN_IDENTITY="Apple Development: Your Name (TEAMID)" bash scripts/build-app.sh
#
# Signing with a real identity (list them with `security find-identity -v -p codesigning`)
# keeps the Accessibility permission valid across rebuilds. With the default ad-hoc
# signature ("-"), macOS treats every rebuild as a different app, so the Accessibility entry
# has to be removed and re-added after rebuilding (see README).
#
# Only build/ inside this project is written. The app is not launched.
#
# Status: run once end to end on 2026-12-17 (macOS 26.7.1, Apple Silicon, Swift 6.2.3,
# Command Line Tools only): exit code 0, and the bundle passed codesign --verify --strict.
# That bundle has not been launched. The builds tested interactively were made with the same
# swiftc commands run by hand; see README › "Building by hand".
# In a folder synced by iCloud Drive, codesign can refuse the bundle because of a
# com.apple.FinderInfo attribute; see README › Troubleshooting.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="WindowSnap"
CONFIG="${CONFIG:-release}"
BUNDLE_ID="${BUNDLE_ID:-local.WindowSnap}"
VERSION="${VERSION:-0.3.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
MIN_MACOS="13.0"

OUT_DIR="$ROOT/build"
OBJ_DIR="$OUT_DIR/obj"
APP="$OUT_DIR/$APP_NAME.app"

case "$CONFIG" in
  release) OPT_FLAGS=(-O -wmo) ;;
  debug)   OPT_FLAGS=(-Onone -g) ;;
  *) echo "CONFIG must be 'release' or 'debug' (got '$CONFIG')" >&2; exit 2 ;;
esac

SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos${MIN_MACOS}"
COMMON_FLAGS=(-swift-version 5 -target "$TARGET" -sdk "$SDK" "${OPT_FLAGS[@]}")

cd "$ROOT"
rm -rf "$OBJ_DIR"
mkdir -p "$OBJ_DIR"

echo "==> Compiling WindowSnapCore ($CONFIG, $TARGET)"
swiftc "${COMMON_FLAGS[@]}" \
  -parse-as-library \
  -module-name WindowSnapCore \
  -emit-module -emit-module-path "$OBJ_DIR/WindowSnapCore.swiftmodule" \
  -emit-library -static -o "$OBJ_DIR/libWindowSnapCore.a" \
  Sources/WindowSnapCore/*.swift

echo "==> Compiling WindowSnap"
swiftc "${COMMON_FLAGS[@]}" \
  -module-name WindowSnap \
  -I "$OBJ_DIR" -L "$OBJ_DIR" -lWindowSnapCore \
  -framework AppKit -framework ApplicationServices -framework Carbon -framework ServiceManagement \
  Sources/WindowSnap/*.swift Sources/WindowSnap/Editor/*.swift \
  -o "$OBJ_DIR/$APP_NAME"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OBJ_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Signing (identity: ${SIGN_IDENTITY})"
codesign --force --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict "$APP"

echo
echo "Built: $APP"
echo "Launch with:  open \"$APP\""

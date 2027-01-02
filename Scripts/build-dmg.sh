#!/usr/bin/env bash
set -euo pipefail

# Builds a native release arm64 Strata.app bundle and packages it into a real,
# fast-mounting styled macOS DMG (Strata.app -> Applications drag window).
# Run on macOS 14+ (or GitHub Actions macos-15 arm64 runner).

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${STRATA_VERSION:-3.2.0}"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Strata.app"
DMG_PATH="$DIST_DIR/Strata-${VERSION}-arm64.dmg"

echo "=== Building Strata v${VERSION} (Release · Universal Apple Silicon + Intel) ==="
cd "$ROOT_DIR"
if swift build -c release --arch arm64 --arch x86_64; then
  BIN_PATH="$ROOT_DIR/.build/apple/Products/Release/Strata"
else
  echo "Universal build unavailable on this SDK, building arm64..."
  swift build -c release --arch arm64
  BIN_PATH="$ROOT_DIR/.build/arm64-apple-macosx/release/Strata"
fi
if [[ ! -x "$BIN_PATH" ]]; then
  BIN_PATH="$ROOT_DIR/.build/release/Strata"
fi

rm -rf "$APP_BUNDLE" "$DMG_PATH"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/Strata"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/AppIcon.png" "$APP_BUNDLE/Contents/Resources/AppIcon.png"
cp "$ROOT_DIR/Resources/AppIcon.svg" "$APP_BUNDLE/Contents/Resources/AppIcon.svg"

# Bundle real official Marketplace / Discover icons directly into Strata.app for 0ms instant loading
if [[ -d "$ROOT_DIR/Resources/CatalogIcons" ]] && [[ -n "$(ls -A "$ROOT_DIR/Resources/CatalogIcons" 2>/dev/null)" ]]; then
  echo "Bundling real Marketplace app icons into Strata.app..."
  cp -R "$ROOT_DIR/Resources/CatalogIcons" "$APP_BUNDLE/Contents/Resources/CatalogIcons"
fi

# Bundle native Windows CEF helper wrapper (fixes Wine 11 + Steam CEF 126 black window)
if [[ -d "$ROOT_DIR/Resources/Helpers" ]] && [[ -n "$(ls -A "$ROOT_DIR/Resources/Helpers" 2>/dev/null)" ]]; then
  echo "Bundling Windows CEF helpers into Strata.app..."
  cp -R "$ROOT_DIR/Resources/Helpers" "$APP_BUNDLE/Contents/Resources/Helpers"
fi

# Bundle DXMT + DXVK (+ Wine if present on host) directly inside Strata.app
HOST_RUNTIME="$HOME/Library/Application Support/Strata/Runtime"
REPO_RUNTIME="$ROOT_DIR/Runtime"
mkdir -p "$APP_BUNDLE/Contents/Resources/Runtime"

for comp in wine dxmt dxvk; do
  if [[ -d "$REPO_RUNTIME/$comp" ]] && [[ -n "$(ls -A "$REPO_RUNTIME/$comp" 2>/dev/null)" ]]; then
    echo "Bundling pre-packaged $comp from repo into Strata.app..."
    cp -cR "$REPO_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp" 2>/dev/null || cp -R "$REPO_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp"
  elif [[ -d "$HOST_RUNTIME/$comp" ]] && [[ -n "$(ls -A "$HOST_RUNTIME/$comp" 2>/dev/null)" ]]; then
    echo "Bundling $comp from host Strata runtime into Strata.app..."
    cp -cR "$HOST_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp" 2>/dev/null || cp -R "$HOST_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp"
  fi
done

# Stamp Info.plist metadata
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable Strata" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.strata.app" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION}" "$APP_BUNDLE/Contents/Info.plist"

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing Strata.app with Developer ID: $DEVELOPER_ID_APP"
  codesign --force --options runtime \
    --entitlements "$ROOT_DIR/Resources/Strata.entitlements" \
    --sign "$DEVELOPER_ID_APP" \
    "$APP_BUNDLE"
else
  echo "Ad-hoc signing Strata.app for macOS..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "=== Packaging flagship Apple Silicon ULFO macOS DMG at $DMG_PATH ==="
STAGING="$DIST_DIR/dmg-staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -cR "$APP_BUNDLE" "$STAGING/Strata.app" 2>/dev/null || cp -R "$APP_BUNDLE" "$STAGING/Strata.app"

BG_IMG="$ROOT_DIR/Resources/dmg-background.png"
if [[ -f "$ROOT_DIR/Resources/dmg-background@2x.png" ]]; then
  BG_IMG="$ROOT_DIR/Resources/dmg-background@2x.png"
fi

if command -v create-dmg >/dev/null 2>&1; then
  create-dmg \
    --volname "Strata" \
    --volicon "$ROOT_DIR/Resources/AppIcon.icns" \
    --background "$BG_IMG" \
    --window-pos 200 140 \
    --window-size 660 420 \
    --icon-size 124 \
    --text-size 14 \
    --icon "Strata.app" 175 212 \
    --hide-extension "Strata.app" \
    --app-drop-link 485 212 \
    --format ULFO \
    --no-internet-enable \
    "$DMG_PATH" \
    "$STAGING"
else
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "Strata" \
    -srcfolder "$STAGING" \
    -ov -format ULFO \
    "$DMG_PATH"
fi

rm -rf "$STAGING"

# Mirror DMG into Website/downloads/
WEB_DOWNLOADS="$ROOT_DIR/Website/downloads"
mkdir -p "$WEB_DOWNLOADS"
cp "$DMG_PATH" "$WEB_DOWNLOADS/Strata-${VERSION}-arm64.dmg"
shasum -a 256 "$WEB_DOWNLOADS/Strata-${VERSION}-arm64.dmg" > "$WEB_DOWNLOADS/SHA256SUMS.txt"

echo "[OK] Built native macOS $APP_BUNDLE and styled $DMG_PATH"

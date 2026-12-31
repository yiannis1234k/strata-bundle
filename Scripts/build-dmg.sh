#!/usr/bin/env bash
set -euo pipefail

# Builds a release arm64 Strata.app bundle and packages it into a distributable DMG.
# Run on macOS 14+ with Xcode 15/16+ installed.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/Strata.app"
DMG_PATH="$DIST_DIR/Strata-1.6.0-arm64.dmg"

echo "=== Building Strata (Release · Apple Silicon arm64) ==="
cd "$ROOT_DIR"
swift build -c release --arch arm64

BIN_PATH="$ROOT_DIR/.build/arm64-apple-macosx/release/Strata"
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

# Bundle Wine + DXMT + DXVK directly inside Strata.app so the DMG is completely self-contained
HOST_RUNTIME="$HOME/Library/Application Support/Strata/Runtime"
REPO_RUNTIME="$ROOT_DIR/Runtime"
mkdir -p "$APP_BUNDLE/Contents/Resources/Runtime"

for comp in wine dxmt dxvk; do
  if [[ -d "$REPO_RUNTIME/$comp" ]] && [[ -n "$(ls -A "$REPO_RUNTIME/$comp" 2>/dev/null)" ]]; then
    echo "Bundling pre-packaged $comp from repo into Strata.app (APFS fast clone)..."
    cp -cR "$REPO_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp" 2>/dev/null || cp -R "$REPO_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp"
  elif [[ -d "$HOST_RUNTIME/$comp" ]] && [[ -n "$(ls -A "$HOST_RUNTIME/$comp" 2>/dev/null)" ]]; then
    echo "Bundling $comp from host Strata runtime into Strata.app (APFS fast clone)..."
    cp -cR "$HOST_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp" 2>/dev/null || cp -R "$HOST_RUNTIME/$comp" "$APP_BUNDLE/Contents/Resources/Runtime/$comp"
  fi
done

# Replace Xcode build variables in Info.plist for SwiftPM packaging
/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable Strata" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.strata.app" "$APP_BUNDLE/Contents/Info.plist"

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  echo "Signing Strata.app with Developer ID: $DEVELOPER_ID_APP"
  codesign --force --options runtime \
    --entitlements "$ROOT_DIR/Resources/Strata.entitlements" \
    --sign "$DEVELOPER_ID_APP" \
    "$APP_BUNDLE"
else
  echo "Ad-hoc signing Strata.app for local Mac testing (set DEVELOPER_ID_APP for notarized release)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "Creating DMG installer at $DMG_PATH ..."
STAGING="$DIST_DIR/dmg-staging"
rm -rf "$STAGING"
mkdir -p "$STAGING"
cp -R "$APP_BUNDLE" "$STAGING/Strata.app"
ln -s /Applications "$STAGING/Applications"

hdiutil create -volname "Strata" \
  -srcfolder "$STAGING" \
  -ov -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGING"

# Mirror DMG into Website/downloads/ so the landing page serves the real installer immediately
WEB_DOWNLOADS="$ROOT_DIR/Website/downloads"
mkdir -p "$WEB_DOWNLOADS"
cp "$DMG_PATH" "$WEB_DOWNLOADS/Strata-1.6.0-arm64.dmg"
shasum -a 256 "$WEB_DOWNLOADS/Strata-1.6.0-arm64.dmg" > "$WEB_DOWNLOADS/SHA256SUMS.txt"

echo "[OK] Built $APP_BUNDLE and $DMG_PATH"
echo "[OK] Copied installer to $WEB_DOWNLOADS/Strata-1.6.0-arm64.dmg"

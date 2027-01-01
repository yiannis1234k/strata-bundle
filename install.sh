#!/usr/bin/env bash
set -euo pipefail

# Strata One-Step macOS Installer
# Run from inside the strata-bundle folder (or after unzipping Strata-Bundle-v2.6.0.zip).
# Automatically installs Wine + DXMT + DXVK, compiles Strata.app, copies it to /Applications,
# generates Strata-2.6.0-arm64.dmg, and opens Strata.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

echo "=== Strata One-Step Mac Installer ==="

if ! command -v swift >/dev/null 2>&1; then
  echo "Installing Apple Command Line Tools (one-time macOS requirement)..."
  xcode-select --install || true
  echo "Once Apple finishes installing Command Line Tools, run ./install.sh again."
  exit 1
fi

chmod +x Scripts/*.sh "Build and Open Strata.command" "Open Strata Website.command" 2>/dev/null || true

echo "[1/4] Setting up Wine + DXMT + DXVK runtime..."
./Scripts/bootstrap-runtime.sh

echo "[2/4] Building Strata.app and Strata-2.6.0-arm64.dmg..."
./Scripts/build-dmg.sh

echo "[3/4] Installing Strata.app into /Applications..."
rm -rf /Applications/Strata.app
cp -R "$ROOT_DIR/dist/Strata.app" /Applications/Strata.app

echo "[4/4] Launching Strata..."
open /Applications/Strata.app

echo ""
echo "All done! Strata is now installed in your Applications folder."
echo "DMG installer ready at: $ROOT_DIR/dist/Strata-2.6.0-arm64.dmg"

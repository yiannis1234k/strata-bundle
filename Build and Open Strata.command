#!/usr/bin/env bash
set -euo pipefail

# Double-click this file in Finder on macOS to build Strata.app,
# create Strata-1.0.0-arm64.dmg, and launch Strata automatically.

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

echo "=========================================="
echo "   Strata — One-Click macOS App Builder   "
echo "=========================================="
echo ""

if ! command -v swift >/dev/null 2>&1; then
  echo "Xcode Command Line Tools are required to compile Strata."
  echo "Starting Apple's installer now..."
  xcode-select --install || true
  echo ""
  echo "After installation finishes, double-click 'Build and Open Strata.command' again."
  read -r -p "Press Enter to close..."
  exit 1
fi

chmod +x Scripts/*.sh

echo "[1/3] Checking & setting up Wine + DXMT + DXVK runtime..."
./Scripts/bootstrap-runtime.sh

echo ""
echo "[2/3] Building Strata.app and Strata-1.0.0-arm64.dmg..."
./Scripts/build-dmg.sh

echo ""
echo "[3/3] Opening Strata.app..."
open "$ROOT_DIR/dist/Strata.app"

echo ""
echo "Done! Your app is at: $ROOT_DIR/dist/Strata.app"
echo "Your installer DMG is at: $ROOT_DIR/dist/Strata-1.0.0-arm64.dmg"

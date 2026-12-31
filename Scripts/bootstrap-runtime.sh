#!/usr/bin/env bash
set -euo pipefail

# Strata Runtime Bootstrapper (macOS Apple Silicon)
# Installs commercially safe, open-source Wine + DXMT (D3D11 -> Metal) + DXVK into:
#   ~/Library/Application Support/Strata/Runtime/
#
# Note: Apple D3DMetal (Game Porting Toolkit) is intentionally NOT downloaded here
# because Apple's license prohibits commercial redistribution. Users who want DX12
# can optionally import their own local GPTK folder inside Strata -> Performance.

RUNTIME_DIR="$HOME/Library/Application Support/Strata/Runtime"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== Strata Runtime Setup ==="
echo "Target directory: $RUNTIME_DIR"
mkdir -p "$RUNTIME_DIR/wine" "$RUNTIME_DIR/dxmt" "$RUNTIME_DIR/dxvk"

# 1. Verify Apple Silicon & Rosetta 2
ARCH="$(uname -m)"
if [[ "$ARCH" != "arm64" ]]; then
  echo "Warning: Strata is optimized for Apple Silicon (arm64); detected $ARCH."
fi

if [[ ! -f "/Library/Apple/usr/libexec/oah/libRosettaRuntime" ]] && [[ ! -f "/usr/libexec/rosetta/runtime" ]]; then
  echo "Installing Rosetta 2..."
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license || true
else
  echo "[OK] Rosetta 2 is installed."
fi

# 2. Fetch latest open-source DXMT release (Direct3D 11 -> Metal native)
echo "Fetching latest DXMT release metadata..."
DXMT_URL="$(curl -fsSL https://api.github.com/repos/3Shain/dxmt/releases/latest \
  | grep -Eo 'https://[^"]+\.tar\.gz' | head -n 1 || true)"

if [[ -n "$DXMT_URL" ]]; then
  echo "Downloading DXMT from $DXMT_URL ..."
  curl -fsSL "$DXMT_URL" -o "$TMP_DIR/dxmt.tar.gz"
  tar -xzf "$TMP_DIR/dxmt.tar.gz" -C "$RUNTIME_DIR/dxmt" --strip-components=1
  echo "[OK] DXMT installed."
else
  echo "[WARN] Could not resolve DXMT archive automatically. Download manually from https://github.com/3Shain/dxmt/releases into $RUNTIME_DIR/dxmt"
fi

# 3. Fetch latest open-source DXVK release (Direct3D 9/10/11 -> Vulkan/MoltenVK)
echo "Fetching latest DXVK release metadata..."
DXVK_URL="$(curl -fsSL https://api.github.com/repos/doitsujin/dxvk/releases/latest \
  | grep -Eo 'https://[^"]+dxvk-[^"]+\.tar\.gz' | head -n 1 || true)"

if [[ -n "$DXVK_URL" ]]; then
  echo "Downloading DXVK from $DXVK_URL ..."
  curl -fsSL "$DXVK_URL" -o "$TMP_DIR/dxvk.tar.gz"
  tar -xzf "$TMP_DIR/dxvk.tar.gz" -C "$RUNTIME_DIR/dxvk" --strip-components=1
  echo "[OK] DXVK installed."
else
  echo "[WARN] Could not resolve DXVK archive automatically. Download manually from https://github.com/doitsujin/dxvk/releases into $RUNTIME_DIR/dxvk"
fi

# 4. Install Wine macOS runtime (via Homebrew cask wine-stable if not already present)
if [[ -x "$RUNTIME_DIR/wine/bin/wine64" ]] || [[ -x "$RUNTIME_DIR/wine/bin/wine" ]]; then
  echo "[OK] Strata Wine runtime already installed."
elif [[ -d "/Applications/Wine Stable.app/Contents/Resources/wine" ]]; then
  echo "Linking Wine Stable runtime into Strata..."
  cp -R "/Applications/Wine Stable.app/Contents/Resources/wine/." "$RUNTIME_DIR/wine/"
  echo "[OK] Wine runtime copied to $RUNTIME_DIR/wine."
elif command -v brew >/dev/null 2>&1; then
  echo "Installing wine-stable via Homebrew (LGPL open-source build)..."
  brew install --cask --no-quarantine wine-stable
  if [[ -d "/Applications/Wine Stable.app/Contents/Resources/wine" ]]; then
    cp -R "/Applications/Wine Stable.app/Contents/Resources/wine/." "$RUNTIME_DIR/wine/"
    echo "[OK] Wine runtime installed into Strata."
  fi
else
  echo "[ACTION REQUIRED] Install Homebrew (https://brew.sh) or download a macOS Wine build into $RUNTIME_DIR/wine/bin/wine64"
fi

echo ""
echo "=== Strata Runtime Bootstrap Complete ==="
echo "Launch Strata and open Performance -> Re-check to confirm all green checks."

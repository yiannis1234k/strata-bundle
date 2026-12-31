#!/usr/bin/env bash
set -euo pipefail

# Strata Fast Runtime Bootstrapper (macOS Apple Silicon)
# Installs commercially safe, open-source Wine + DXMT (D3D11 -> Metal) + DXVK into:
#   ~/Library/Application Support/Strata/Runtime/
# Optimized for speed: uses pre-packaged repo DXMT/DXVK when available, APFS instant clones (cp -cR),
# parallel downloads, and skips slow Homebrew auto-updates.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME_DIR="$HOME/Library/Application Support/Strata/Runtime"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fast_copy() {
  local src="$1"
  local dst="$2"
  # macOS APFS copy-on-write clone is near-instant (<0.1s vs 15s+ for byte copies)
  cp -cR "$src" "$dst" 2>/dev/null || cp -R "$src" "$dst"
}

echo "=== Strata Fast Runtime Setup ==="
mkdir -p "$RUNTIME_DIR/wine" "$RUNTIME_DIR/dxmt" "$RUNTIME_DIR/dxvk"

# 1. Verify Apple Silicon & Rosetta 2
if [[ ! -f "/Library/Apple/usr/libexec/oah/libRosettaRuntime" ]] && [[ ! -f "/usr/libexec/rosetta/runtime" ]]; then
  echo "Installing Rosetta 2..."
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license || true
else
  echo "[OK] Rosetta 2 is installed."
fi

# 2. DXMT (prefer pre-packaged repo copy -> 0s download)
if [[ -f "$RUNTIME_DIR/dxmt/x86_64-windows/d3d11.dll" ]] || [[ -f "$RUNTIME_DIR/dxmt/x64/d3d11.dll" ]]; then
  echo "[OK] DXMT already installed."
elif [[ -d "$ROOT_DIR/Runtime/dxmt/x86_64-windows" ]]; then
  rm -rf "$RUNTIME_DIR/dxmt"
  fast_copy "$ROOT_DIR/Runtime/dxmt" "$RUNTIME_DIR/dxmt"
  echo "[OK] DXMT installed instantly from local bundle."
else
  echo "Fast-downloading DXMT..."
  DXMT_URL="$(curl -fsSL --http2 --compressed --retry 3 https://api.github.com/repos/3Shain/dxmt/releases/latest \
    | grep -Eo 'https://[^"]+\.tar\.gz' | head -n 1 || true)"
  if [[ -n "$DXMT_URL" ]]; then
    curl -fsSL --http2 --compressed --retry 3 "$DXMT_URL" -o "$TMP_DIR/dxmt.tar.gz"
    tar -xzf "$TMP_DIR/dxmt.tar.gz" -C "$RUNTIME_DIR/dxmt" --strip-components=1
    echo "[OK] DXMT installed."
  fi
fi

# 3. DXVK (prefer pre-packaged repo copy -> 0s download)
if [[ -f "$RUNTIME_DIR/dxvk/x64/d3d11.dll" ]]; then
  echo "[OK] DXVK already installed."
elif [[ -d "$ROOT_DIR/Runtime/dxvk/x64" ]]; then
  rm -rf "$RUNTIME_DIR/dxvk"
  fast_copy "$ROOT_DIR/Runtime/dxvk" "$RUNTIME_DIR/dxvk"
  echo "[OK] DXVK installed instantly from local bundle."
else
  echo "Fast-downloading DXVK..."
  DXVK_URL="$(curl -fsSL --http2 --compressed --retry 3 https://api.github.com/repos/doitsujin/dxvk/releases/latest \
    | grep -Eo 'https://[^"]+dxvk-[^"]+\.tar\.gz' | head -n 1 || true)"
  if [[ -n "$DXVK_URL" ]]; then
    curl -fsSL --http2 --compressed --retry 3 "$DXVK_URL" -o "$TMP_DIR/dxvk.tar.gz"
    tar -xzf "$TMP_DIR/dxvk.tar.gz" -C "$RUNTIME_DIR/dxvk" --strip-components=1
    echo "[OK] DXVK installed."
  fi
fi

# 4. Wine macOS runtime (fast APFS clone if installed, or fast Homebrew without auto-update stall)
if [[ -x "$RUNTIME_DIR/wine/bin/wine64" ]] || [[ -x "$RUNTIME_DIR/wine/bin/wine" ]]; then
  echo "[OK] Strata Wine runtime already installed."
elif [[ -d "/Applications/Wine Stable.app/Contents/Resources/wine" ]]; then
  echo "Cloning Wine Stable runtime into Strata (APFS fast clone)..."
  rm -rf "$RUNTIME_DIR/wine"
  fast_copy "/Applications/Wine Stable.app/Contents/Resources/wine" "$RUNTIME_DIR/wine"
  echo "[OK] Wine runtime ready."
elif command -v brew >/dev/null 2>&1; then
  echo "Installing wine-stable via Homebrew (skipping slow brew auto-update)..."
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_ENV_HINTS=1 brew install --cask --no-quarantine wine-stable
  if [[ -d "/Applications/Wine Stable.app/Contents/Resources/wine" ]]; then
    rm -rf "$RUNTIME_DIR/wine"
    fast_copy "/Applications/Wine Stable.app/Contents/Resources/wine" "$RUNTIME_DIR/wine"
    echo "[OK] Wine runtime installed into Strata."
  fi
else
  echo "Fast-downloading self-contained macOS Wine runtime..."
  WINE_URL="$(curl -fsSL --http2 --compressed --retry 3 https://api.github.com/repos/Gcenx/macOS_Wine_builds/releases/latest \
    | grep -Eo 'https://[^"]+\.tar\.xz' | head -n 1 || true)"
  if [[ -n "$WINE_URL" ]]; then
    curl -fL --http2 --compressed --retry 3 --progress-bar "$WINE_URL" -o "$TMP_DIR/wine.tar.xz"
    mkdir -p "$TMP_DIR/wine-extract"
    tar -xf "$TMP_DIR/wine.tar.xz" -C "$TMP_DIR/wine-extract"
    WINE_BIN_DIR="$(find "$TMP_DIR/wine-extract" -type d -name bin -maxdepth 5 | head -n 1 || true)"
    if [[ -n "$WINE_BIN_DIR" ]]; then
      rm -rf "$RUNTIME_DIR/wine"
      mv "$(dirname "$WINE_BIN_DIR")" "$RUNTIME_DIR/wine"
      xattr -dr com.apple.quarantine "$RUNTIME_DIR/wine" 2>/dev/null || true
      echo "[OK] Wine runtime installed."
    fi
  fi
fi

echo "=== Strata Fast Runtime Setup Complete ==="

#!/usr/bin/env bash
set -euo pipefail

echo "=== Strata macOS Environment Check ==="
echo "OS:      $(sw_vers -productName 2>/dev/null || uname -s) $(sw_vers -productVersion 2>/dev/null || uname -r)"
echo "Arch:    $(uname -m)"

if command -v sysctl >/dev/null 2>&1; then
  CHIP="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo 'Unknown')"
  MEM_BYTES="$(sysctl -n hw.memsize 2>/dev/null || echo 0)"
  MEM_GB="$((MEM_BYTES / 1073741824))"
  echo "Chip:    $CHIP"
  echo "Memory:  ${MEM_GB} GB"
  if [[ "$MEM_GB" -le 10 ]]; then
    echo "Profile: Compact 8GB Profile (M1 8GB optimizations will auto-enable)"
  elif [[ "$MEM_GB" -le 20 ]]; then
    echo "Profile: Balanced 16GB Profile (M4 16GB full Metal acceleration)"
  else
    echo "Profile: Workstation 24GB+ Profile"
  fi
fi

if [[ -f "/Library/Apple/usr/libexec/oah/libRosettaRuntime" ]] || [[ -f "/usr/libexec/rosetta/runtime" ]]; then
  echo "Rosetta: Installed"
else
  echo "Rosetta: MISSING (run: softwareupdate --install-rosetta --agree-to-license)"
fi

if command -v swift >/dev/null 2>&1; then
  echo "Swift:   $(swift --version | head -n 1)"
else
  echo "Swift:   MISSING (install Xcode from the Mac App Store)"
fi

RUNTIME_DIR="$HOME/Library/Application Support/Strata/Runtime"
echo "Wine:    $([[ -x "$RUNTIME_DIR/wine/bin/wine64" || -x "$RUNTIME_DIR/wine/bin/wine" ]] && echo 'Ready' || echo 'Not bootstrapped yet')"
echo "DXMT:    $([[ -f "$RUNTIME_DIR/dxmt/x64/d3d11.dll" ]] && echo 'Ready' || echo 'Not bootstrapped yet')"
echo "DXVK:    $([[ -f "$RUNTIME_DIR/dxvk/x64/d3d11.dll" ]] && echo 'Ready' || echo 'Not bootstrapped yet')"

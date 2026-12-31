#!/usr/bin/env bash
set -euo pipefail

# Double-click this file in Finder on macOS to open the Strata landing page
# in your default browser (Safari / Chrome) so you can preview & download the .dmg.

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
open "$ROOT_DIR/Website/index.html"

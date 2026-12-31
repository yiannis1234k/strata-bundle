# Strata Bundle — All-in-One Windows-on-Mac Package

**Strata Bundle** (`strata-bundle`) is the complete, all-in-one repository for **Strata** (€15/year Windows compatibility app for Apple Silicon M1 8GB & M4 16GB Macs).

### What Comes Pre-Included in This Repo
- **Native macOS 14+ SwiftUI App** (`Sources/StrataApp/`) + **Core Engine** (`Sources/StrataCore/`) + **Unit Tests** (`Tests/StrataCoreTests/`)
- **Pre-Packaged `Runtime/dxmt/`** — Open-source **DXMT v0.81** (DirectX 11 → Metal native) ready out of the box
- **Pre-Packaged `Runtime/dxvk/`** — Open-source **DXVK v3.2.1** (DirectX 9/10/11 → Vulkan/MoltenVK) ready out of the box
- **Automatic In-App Rosetta 2 & Wine Installer** — First launch inside `Strata.app` automatically installs Apple Rosetta 2 + macOS Wine (or run `Build and Open Strata.command` to bundle Wine directly inside `Strata.app` & `.dmg`)
- **Scroll-Animated Landing Page** (`Website/index.html`) with `.dmg` download & €15/yr checkout preview
- **One-Click Mac Builder** (`Build and Open Strata.command`) — double-click in Finder on your Mac to build a completely self-contained `dist/Strata.app` and `dist/Strata-1.0.0-arm64.dmg`

### Quick Start on Your Mac
1. Clone or download `strata-bundle` on your Mac.
2. **Double-click `Build and Open Strata.command`** in Finder (or run in Terminal):
   ```bash
   ./Scripts/bootstrap-runtime.sh
   ./Scripts/build-dmg.sh
   open dist/Strata.app
   ```
3. `dist/Strata-1.0.0-arm64.dmg` is now a self-contained installer with **Strata.app + Wine + DXMT v0.81 + DXVK v3.2.1** bundled inside—and automatically installs Rosetta 2 on first launch on any Apple Silicon Mac (M1 8GB through M4 16GB).

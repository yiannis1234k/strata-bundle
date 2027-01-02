import Foundation

public enum BottleError: LocalizedError, Sendable {
    case bottleAlreadyExists(String)
    case bottleNotFound(UUID)
    case executableMissing(String)

    public var errorDescription: String? {
        switch self {
        case .bottleAlreadyExists(let name):
            return "A container named \"\(name)\" already exists."
        case .bottleNotFound:
            return "The selected Strata container could not be found on disk."
        case .executableMissing(let path):
            return "Windows executable not found at \(path)."
        }
    }
}

public struct LaunchResult: Sendable {
    public let pid: Int32
    public let logFileURL: URL
    public let resolvedBottle: Bottle
}

/// Manages isolated Windows bottles (Wine prefixes), graphics DLL deployment (DXMT + app-local DXVK-macOS),
/// registry tuning, Steam/Epic launcher fixes, game scanning, and M-Series 8GB memory reclamation.
public actor BottleManager {
    private let runtimeManager: RuntimeManager
    private let runner: ProcessRunner
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Wine's 16-byte PE builtin signature located at offset 0x40 of Wine-built DLLs.
    private static let wineBuiltinMarkerOffset = 0x40
    private static let wineBuiltinSignature: [UInt8] = Array("Wine builtin DLL".utf8)

    /// Steam flags that are dead or known to cause solid black CEF windows on macOS Wine 11.
    private static let harmfulSteamFlags: Set<String> = [
        "-cef-disable-gpu",
        "-cef-disable-gpu-compositing",
        "-cef-single-process",
        "-cef-in-process-gpu",
        "-cef-force-32bit",
        "-no-browser",
        "-noreactlogin",
        "-nochatui",
        "-noverifyfiles",
        "-nobootstrapupdate"
    ]

    public init(
        runtimeManager: RuntimeManager = RuntimeManager(),
        runner: ProcessRunner = ProcessRunner()
    ) {
        self.runtimeManager = runtimeManager
        self.runner = runner

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    // MARK: - Persistence

    public func loadAllBottles() throws -> [Bottle] {
        try StrataPaths.ensureBaseDirectoriesExist()
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(
            at: StrataPaths.bottlesDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var bottles: [Bottle] = []
        for dir in items {
            let metaURL = dir.appendingPathComponent("strata-bottle.json")
            guard fm.fileExists(atPath: metaURL.path) else { continue }
            if let data = try? Data(contentsOf: metaURL),
               let bottle = try? decoder.decode(Bottle.self, from: data) {
                bottles.append(bottle)
            }
        }
        return bottles.sorted { ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt) }
    }

    public func save(_ bottle: Bottle) throws {
        try StrataPaths.ensureBaseDirectoriesExist()
        let fm = FileManager.default
        if !fm.fileExists(atPath: bottle.directoryURL.path) {
            try fm.createDirectory(at: bottle.directoryURL, withIntermediateDirectories: true)
        }
        let data = try encoder.encode(bottle)
        try data.write(to: bottle.metadataURL, options: .atomic)
    }

    public func delete(_ bottle: Bottle) async throws {
        try? await reclaimMemory(for: bottle)
        let fm = FileManager.default
        if fm.fileExists(atPath: bottle.directoryURL.path) {
            try fm.removeItem(at: bottle.directoryURL)
        }
    }

    // MARK: - Creation & Prefix Initialization

    public func createBottle(
        name: String,
        preset: BottlePreset,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        settingsOverride: BottleSettings? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> Bottle {
        try StrataPaths.ensureBaseDirectoriesExist()

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = try loadAllBottles()
        if existing.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            throw BottleError.bottleAlreadyExists(trimmed)
        }

        let settings = settingsOverride ?? BottleSettings.recommended(for: preset, hardware: hardware)
        let bottle = Bottle(name: trimmed, preset: preset, settings: settings)
        try save(bottle)

        let status = await runtimeManager.inspectRuntime()
        if let wineBinary = status.wineBinaryURL {
            onLog?("Fast-initializing Windows container \"\(bottle.name)\" (\(settings.windowsVersion.displayName))...\n")

            var initEnv = buildEnvironment(for: bottle, hardware: hardware, runtime: status)
            initEnv["WINEDLLOVERRIDES"] = "mscoree,mshtml,winemenubuilder.exe=d"

            let initResult = try await runner.run(
                executableURL: wineBinary,
                arguments: ["wineboot", "--init"],
                environment: initEnv,
                workingDirectory: bottle.directoryURL,
                onOutput: onLog
            )
            if !initResult.succeeded {
                onLog?("Note: wineboot returned status \(initResult.exitCode); continuing configuration.\n")
            }

            installMacOSCertificates(in: bottle)
            installMacOSFonts(in: bottle)
            try await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status, onLog: onLog)
            try deployGraphicsBackend(for: bottle, runtime: status, onLog: onLog)
        } else {
            try FileManager.default.createDirectory(at: bottle.driveCURL, withIntermediateDirectories: true)
            onLog?("Created container scaffold. Set up the Strata Engine to finish initialization.\n")
        }

        return bottle
    }

    /// Pre-warms `wineserver -p=60` using the EXACT same bottle environment (matching WINEMSYNC/WINEESYNC
    /// and DYLD_FALLBACK_LIBRARY_PATH) so subsequent launches start fast without ever triggering sync mismatches.
    public func warmUpServer(
        for bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac()
    ) async {
        let status = await runtimeManager.inspectRuntime()
        guard status.isCoreReady, let server = status.wineServerURL else { return }
        let env = buildEnvironment(for: bottle, hardware: hardware, runtime: status)
        _ = try? await runner.launchDetached(
            executableURL: server,
            arguments: ["-p=60"],
            environment: env,
            workingDirectory: bottle.directoryURL
        )
    }

    // MARK: - Environment & Graphics DLL Deployment

    /// Constructs the full Wine + Metal + Rosetta environment dictionary for a given bottle.
    public nonisolated func buildEnvironment(
        for bottle: Bottle,
        hardware: MacHardwareProfile,
        runtime: RuntimeStatus? = nil,
        enableGameMetalFX: Bool = false
    ) -> [String: String] {
        // Only enable MSync if the active Wine engine actually supports it; avoids silent exit-code-1 mismatches.
        let effectiveSync: SyncMode
        if bottle.settings.syncMode == .msync && runtime?.supportsMSync == false {
            effectiveSync = .none
        } else {
            effectiveSync = bottle.settings.syncMode
        }

        var env = hardware.recommendedWineEnvironment(
            backend: bottle.settings.graphicsBackend,
            syncMode: effectiveSync,
            metalHUD: bottle.settings.metalHUD,
            lowMemoryMode: bottle.settings.lowMemoryMode,
            performanceProfile: bottle.settings.performanceProfile,
            enableGameMetalFX: enableGameMetalFX && !bottle.settings.retinaMode
        )

        env["WINEPREFIX"] = bottle.directoryURL.path

        if let wineBinDir = runtime?.wineBinaryURL?.deletingLastPathComponent() {
            let currentPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
            env["PATH"] = "\(wineBinDir.path):\(currentPath)"

            let wineRoot = wineBinDir.deletingLastPathComponent()
            let fm = FileManager.default
            var libPaths: [String] = []

            let frameworksDir = wineRoot.appendingPathComponent("frameworks")
            if fm.fileExists(atPath: frameworksDir.path) {
                libPaths.append(frameworksDir.path)
                let fwGstLib = frameworksDir.appendingPathComponent("GStreamer.framework/Versions/1.0/lib")
                if fm.fileExists(atPath: fwGstLib.path) {
                    libPaths.append(fwGstLib.path)
                }
                let fwGstPlugins = fwGstLib.appendingPathComponent("gstreamer-1.0")
                if fm.fileExists(atPath: fwGstPlugins.path) {
                    env["GST_PLUGIN_PATH"] = fwGstPlugins.path
                }
                env["DYLD_FALLBACK_FRAMEWORK_PATH"] = frameworksDir.path
            } else {
                env["DYLD_FALLBACK_FRAMEWORK_PATH"] = wineRoot.appendingPathComponent("lib").path
            }

            libPaths.append(wineRoot.appendingPathComponent("lib").path)
            libPaths.append(wineRoot.appendingPathComponent("lib/external").path)

            if env["GST_PLUGIN_PATH"] == nil {
                let gstDir = wineRoot.appendingPathComponent("lib/gstreamer-1.0")
                if fm.fileExists(atPath: gstDir.path) {
                    env["GST_PLUGIN_PATH"] = gstDir.path
                }
            }

            // Critical for macOS 14/15 universal Wine 11.23: Khronos libvulkan.dylib needs explicit
            // MoltenVK_icd.json path after relocation, otherwise Vulkan finds 0 GPUs and DXVK renders black!
            let mvkICD = wineRoot.appendingPathComponent("share/vulkan/icd.d/MoltenVK_icd.json")
            if fm.fileExists(atPath: mvkICD.path) {
                env["VK_ICD_FILENAMES"] = mvkICD.path
                env["VK_DRIVER_FILES"] = mvkICD.path
                env["VK_LOADER_LAYERS_DISABLE"] = "~implicit~"
            }

            if bottle.settings.graphicsBackend == .d3dMetalUserSupplied {
                let d3dmExt = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external").path
                libPaths.insert(d3dmExt, at: 0)
                let libd3dshared = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external/libd3dshared.dylib")
                if fm.fileExists(atPath: libd3dshared.path) {
                    env["CX_APPLEGPTK_LIBD3DSHARED_PATH"] = libd3dshared.path
                }
            }
            libPaths.append("/usr/lib")
            env["DYLD_FALLBACK_LIBRARY_PATH"] = libPaths.joined(separator: ":")
        } else if bottle.settings.graphicsBackend == .d3dMetalUserSupplied {
            let extLib = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external").path
            env["DYLD_FALLBACK_LIBRARY_PATH"] = extLib
        }

        for (k, v) in bottle.settings.customEnvironment {
            env[k] = v
        }

        return env
    }

    /// Generates and imports a Windows `.reg` file configuring Windows version, Retina mode, DPI scaling,
    /// ClearType font smoothing, NSIS Steam path, and Steam hardware-accelerated WebView (required for DXVK UI).
    public func applyRegistryConfiguration(
        for bottle: Bottle,
        hardware: MacHardwareProfile,
        runtime: RuntimeStatus,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws {
        guard let wineBinary = runtime.wineBinaryURL else { return }

        let dpiHex = String(format: "%08x", bottle.settings.dpiScale)
        let retinaValue = (bottle.preset == .gaming) ? "n" : (bottle.settings.retinaMode ? "y" : "n")
        let winVer = bottle.settings.windowsVersion

        let globalDllOverrides: String
        switch bottle.settings.graphicsBackend {
        case .dxmt:
            globalDllOverrides = """
            "d3d11"="native,builtin"
            "d3d10core"="native,builtin"
            "dxgi"="native,builtin"
            "d3d12"="builtin"
            "nvapi64"=""
            "nvngx"=""
            "gameoverlayrenderer64"=""
            "gameoverlayrenderer"=""
            """
        case .dxvk:
            globalDllOverrides = """
            "d3d10core"="native,builtin"
            "d3d11"="native,builtin"
            "dxgi"="builtin"
            "d3d12"="builtin"
            "nvapi64"=""
            "nvngx"=""
            "gameoverlayrenderer64"=""
            "gameoverlayrenderer"=""
            """
        case .d3dMetalUserSupplied:
            globalDllOverrides = """
            "d3d11"="native,builtin"
            "d3d12"="native,builtin"
            "dxgi"="native,builtin"
            "gameoverlayrenderer64"=""
            "gameoverlayrenderer"=""
            """
        case .wineD3D:
            globalDllOverrides = """
            "d3d11"="builtin"
            "d3d10core"="builtin"
            "dxgi"="builtin"
            "gameoverlayrenderer64"=""
            "gameoverlayrenderer"=""
            """
        }

        let regContent = """
        Windows Registry Editor Version 5.00

        [HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion]
        "ProductName"="\(winVer.registryProductName)"
        "CurrentBuild"="\(winVer.registryBuildNumber)"
        "CurrentBuildNumber"="\(winVer.registryBuildNumber)"

        [HKEY_LOCAL_MACHINE\\Software\\Wow6432Node\\Valve\\Steam\\NSIS]
        "Path"="C:\\\\Program Files (x86)\\\\Steam"

        [HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]
        "RetinaMode"="\(retinaValue)"
        "LeftCommandIsCtrl"="N"
        "RightCommandIsCtrl"="N"
        "CaptureDisplaysForFullscreen"="N"
        "AllowVerticalSync"="N"

        [HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]
        \(globalDllOverrides)

        [HKEY_CURRENT_USER\\Control Panel\\Desktop]
        "LogPixels"=dword:\(dpiHex)
        "FontSmoothing"="2"
        "FontSmoothingType"=dword:00000002

        [HKEY_CURRENT_USER\\Control Panel\\Mouse]
        "MouseSpeed"="0"
        "MouseThreshold1"="0"
        "MouseThreshold2"="0"

        [HKEY_CURRENT_USER\\Software\\Valve\\Steam]
        "GPUWebView"=dword:00000001
        "H264HWAccel"=dword:00000000
        "DWriteEnable"=dword:00000001

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steam.exe\\DllOverrides]
        "d3d11"="native,builtin"
        "d3d10core"="native,builtin"
        "dxgi"="builtin"
        "d3d9"="builtin"
        "d3d12"="builtin"

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper.exe\\DllOverrides]
        "d3d11"="native,builtin"
        "d3d10core"="native,builtin"
        "dxgi"="builtin"
        "d3d9"="builtin"
        "d3d12"="builtin"

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicGamesLauncher.exe\\DllOverrides]
        "d3d11"="native,builtin"
        "d3d10core"="native,builtin"
        "dxgi"="builtin"
        "d3d9"="builtin"
        "d3d12"="builtin"

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicWebHelper.exe\\DllOverrides]
        "d3d11"="native,builtin"
        "d3d10core"="native,builtin"
        "dxgi"="builtin"
        "d3d9"="builtin"
        "d3d12"="builtin"
        """

        let tempRegURL = bottle.directoryURL.appendingPathComponent("strata-tuning.reg")
        try regContent.write(to: tempRegURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempRegURL) }

        onLog?("Applying Windows \(winVer.displayName) & macOS Metal/DXVK registry tuning...\n")
        let env = buildEnvironment(for: bottle, hardware: hardware, runtime: runtime)
        _ = try await runner.run(
            executableURL: wineBinary,
            arguments: ["regedit", "/S", tempRegURL.path],
            environment: env,
            workingDirectory: bottle.directoryURL,
            onOutput: onLog
        )
    }

    /// Strips Wine's 16-byte `"Wine builtin DLL"` PE marker at offset `0x40` so Wine loads the DLL as native (`n,b`).
    private nonisolated static func stripWineBuiltinMarker(_ data: inout Data) {
        let start = wineBuiltinMarkerOffset
        let end = start + wineBuiltinSignature.count
        guard data.count >= end else { return }
        let slice = Array(data[start..<end])
        if slice == wineBuiltinSignature {
            data.replaceSubrange(start..<end, with: [UInt8](repeating: 0, count: wineBuiltinSignature.count))
        }
    }

    /// Copies a DLL cleanly, optionally stripping the Wine builtin PE marker.
    /// Uses an instant `stat()` file-size fast path so repeated launches do zero redundant disk reads.
    private nonisolated static func copyDLL(from src: URL, to dst: URL, stripBuiltinMarker: Bool) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path),
           let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.int64Value,
           let dstSize = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value,
           srcSize == dstSize, srcSize > 0 {
            if !stripBuiltinMarker {
                return
            }
            // Verify builtin marker is already stripped by reading just the first 80 bytes (0x50)
            if let handle = try? FileHandle(forReadingFrom: dst) {
                defer { try? handle.close() }
                let head = handle.readData(ofLength: wineBuiltinMarkerOffset + wineBuiltinSignature.count)
                if head.count >= wineBuiltinMarkerOffset + wineBuiltinSignature.count {
                    let slice = Array(head[wineBuiltinMarkerOffset..<(wineBuiltinMarkerOffset + wineBuiltinSignature.count)])
                    if slice != wineBuiltinSignature {
                        return
                    }
                }
            }
        }
        var bytes = try Data(contentsOf: src)
        if stripBuiltinMarker {
            stripWineBuiltinMarker(&bytes)
        }
        let parent = dst.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try bytes.write(to: dst, options: .atomic)
    }

    private nonisolated static func resolveDXVKRoot() -> URL? {
        let fm = FileManager.default
        let candidates = [
            StrataPaths.dxvkDirectory,
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxvk")
        ]
        return candidates.first { RuntimeManager.containsDLL("d3d11.dll", in: $0) }
    }

    private nonisolated static func resolveDXMTRoot() -> URL? {
        let fm = FileManager.default
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxmt"),
            StrataPaths.dxmtDirectory
        ]
        return candidates.first { fm.fileExists(atPath: $0.path) && RuntimeManager.containsDLL("d3d11.dll", in: $0) }
    }

    /// Copies DXMT or DXVK translation DLLs into the bottle's `system32` and `syswow64` directories,
    /// stripping the Wine builtin marker for Direct3D DLLs and installing DXMT's `winemetal.so` bridge when needed.
    public func deployGraphicsBackend(
        for bottle: Bottle,
        runtime: RuntimeStatus? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        let system32 = bottle.driveCURL.appendingPathComponent("windows/system32", isDirectory: true)
        let syswow64 = bottle.driveCURL.appendingPathComponent("windows/syswow64", isDirectory: true)

        let sourceRoot: URL?
        switch bottle.settings.graphicsBackend {
        case .dxmt:
            sourceRoot = Self.resolveDXMTRoot()
        case .dxvk:
            sourceRoot = Self.resolveDXVKRoot()
        case .d3dMetalUserSupplied:
            sourceRoot = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/wine")
        case .wineD3D:
            sourceRoot = nil
        }

        guard let sourceRoot, fm.fileExists(atPath: sourceRoot.path) else {
            return
        }

        // For DXMT: always sync `winemetal.so` AND `winemetal.dll` into `<wine>/lib/wine/` so the Wine builtin
        // unix-call bridge matches DXMT v0.80's `d3d11.dll` / `dxgi.dll` (prevents 10–20s D3D11 crashes!).
        if bottle.settings.graphicsBackend == .dxmt,
           let wineRoot = runtime?.wineBinaryURL?.deletingLastPathComponent().deletingLastPathComponent() {
            let winePairs: [(String, String)] = [
                ("x86_64-unix/winemetal.so", "lib/wine/x86_64-unix/winemetal.so"),
                ("x86_64-windows/winemetal.dll", "lib/wine/x86_64-windows/winemetal.dll"),
                ("i386-windows/winemetal.dll", "lib/wine/i386-windows/winemetal.dll")
            ]
            for (srcRel, dstRel) in winePairs {
                let srcFile = sourceRoot.appendingPathComponent(srcRel)
                let dstFile = wineRoot.appendingPathComponent(dstRel)
                if fm.fileExists(atPath: srcFile.path), fm.fileExists(atPath: dstFile.deletingLastPathComponent().path) {
                    try? Self.copyDLL(from: srcFile, to: dstFile, stripBuiltinMarker: false)
                }
            }
        }

        let x64Candidate = fm.fileExists(atPath: sourceRoot.appendingPathComponent("x86_64-windows").path)
            ? sourceRoot.appendingPathComponent("x86_64-windows")
            : sourceRoot.appendingPathComponent("x64")
        let x32Candidate = fm.fileExists(atPath: sourceRoot.appendingPathComponent("i386-windows").path)
            ? sourceRoot.appendingPathComponent("i386-windows")
            : sourceRoot.appendingPathComponent("x32")

        let mappings: [(URL, URL)] = [
            (x64Candidate, system32),
            (x32Candidate, syswow64)
        ]

        // Never deploy NVIDIA-spoof DLLs (nvapi64.dll / nvngx.dll) into system32 for DXMT — they cause Unity/Unreal games to crash probing DLSS/NVAPI
        let skipNVAPI: Set<String> = ["nvapi64.dll", "nvngx.dll"]

        for (srcDir, dstDir) in mappings {
            guard fm.fileExists(atPath: srcDir.path), fm.fileExists(atPath: dstDir.path) else { continue }
            if bottle.settings.graphicsBackend == .dxmt {
                for stale in skipNVAPI {
                    let stalePath = dstDir.appendingPathComponent(stale)
                    if fm.fileExists(atPath: stalePath.path) {
                        try? fm.removeItem(at: stalePath)
                    }
                }
            }
            let dlls = try fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "dll" }
            for dll in dlls {
                let lowerName = dll.lastPathComponent.lowercased()
                if bottle.settings.graphicsBackend == .dxmt && skipNVAPI.contains(lowerName) {
                    continue
                }
                let target = dstDir.appendingPathComponent(dll.lastPathComponent)
                // Keep winemetal.dll's Wine builtin marker intact; strip marker on D3D/DXGI DLLs so `n,b` loads them natively
                let isWinemetal = lowerName == "winemetal.dll"
                try Self.copyDLL(from: dll, to: target, stripBuiltinMarker: !isWinemetal)
            }
        }

        onLog?("Deployed \(bottle.settings.graphicsBackend.displayName) translation libraries.\n")
    }

    /// Deploys app-local DXVK-macOS (`d3d11.dll` + `d3d10core.dll`, builtin marker stripped) directly into a
    /// Chromium/CEF launcher folder (Steam `bin/cef/cef.win64` or Epic `Binaries/Win64`) so the launcher UI renders
    /// crisply on MoltenVK while `system32` remains free for DXMT games!
    private func deployAppLocalDXVK(into directories: [URL], is32Bit: Bool = false) {
        guard let dxvkRoot = Self.resolveDXVKRoot() else { return }
        let fm = FileManager.default
        let archDir: URL
        if is32Bit {
            archDir = fm.fileExists(atPath: dxvkRoot.appendingPathComponent("i386-windows").path)
                ? dxvkRoot.appendingPathComponent("i386-windows")
                : dxvkRoot.appendingPathComponent("x32")
        } else {
            archDir = fm.fileExists(atPath: dxvkRoot.appendingPathComponent("x86_64-windows").path)
                ? dxvkRoot.appendingPathComponent("x86_64-windows")
                : dxvkRoot.appendingPathComponent("x64")
        }

        for dir in directories {
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            for dllName in ["d3d11.dll", "d3d10core.dll"] {
                let src = archDir.appendingPathComponent(dllName)
                guard fm.fileExists(atPath: src.path) else { continue }
                let dst = dir.appendingPathComponent(dllName)
                try? Self.copyDLL(from: src, to: dst, stripBuiltinMarker: true)
            }
        }
    }

    /// Restores Valve's real `steamwebhelper.exe` from any old `steamwebhelper_real.exe` wrapper backup left by v2.0–v2.5.
    private func restoreOriginalSteamWebHelper(in steamDir: URL) {
        let fm = FileManager.default
        let cefRoot = steamDir.appendingPathComponent("bin/cef", isDirectory: true)
        guard fm.fileExists(atPath: cefRoot.path),
              let enumerator = fm.enumerator(at: cefRoot, includingPropertiesForKeys: nil) else {
            return
        }
        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent.caseInsensitiveCompare("steamwebhelper_real.exe") == .orderedSame {
                let originalPath = fileURL.deletingLastPathComponent().appendingPathComponent("steamwebhelper.exe")
                let realSize = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                if realSize > 500_000 {
                    try? fm.removeItem(at: originalPath)
                    try? fm.moveItem(at: fileURL, to: originalPath)
                } else {
                    try? fm.removeItem(at: fileURL)
                }
            }
        }
    }

    // MARK: - Launching & Memory Reclamation

    /// Runs a Windows `.exe` or `.msi` inside the bottle (for installers or synchronous commands).
    public func runInstaller(
        at fileURL: URL,
        arguments: [String] = [],
        in bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        let status = await runtimeManager.inspectRuntime()
        guard status.isRosettaReady else { throw RuntimeError.rosettaRequired }
        guard let wineBinary = status.wineBinaryURL else { throw RuntimeError.wineMissing }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw BottleError.executableMissing(fileURL.path)
        }

        var env = buildEnvironment(for: bottle, hardware: hardware, runtime: status)
        // Web/GUI installers (Firefox stub, NSIS, InnoSetup, MSI, Electron) should never hit DXMT or Windows sandboxes
        env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,dxgi=b;winemenubuilder.exe=d"
        env["MOZ_DISABLE_CONTENT_SANDBOX"] = "1"
        env["MOZ_DISABLE_GMP_SANDBOX"] = "1"
        env["MOZ_DISABLE_RDD_SANDBOX"] = "1"
        env["MOZ_DISABLE_GPU_SANDBOX"] = "1"
        env["MOZ_DISABLE_NPAPI_SANDBOX"] = "1"
        env["MOZ_WEBRENDER"] = "0"
        installMacOSCertificates(in: bottle)

        let isMSI = fileURL.pathExtension.lowercased() == "msi"
        let wineArgs = isMSI
            ? ["msiexec", "/i", fileURL.path] + arguments
            : [fileURL.path] + arguments

        onLog?("Launching \(fileURL.lastPathComponent) inside \"\(bottle.name)\"...\n")
        return try await runner.run(
            executableURL: wineBinary,
            arguments: wineArgs,
            environment: env,
            workingDirectory: fileURL.deletingLastPathComponent(),
            onOutput: onLog
        )
    }

    /// Resolves the actual executable URL on disk, automatically recovering if Steam installed to `Program Files/Steam`
    /// or Epic installed to `Program Files/Epic Games` vs `Program Files (x86)/Epic Games`.
    private func resolveExecutableURL(for app: WindowsApp, in bottle: Bottle) -> (url: URL, updatedRelPath: String?)? {
        let fm = FileManager.default
        let direct = app.executableURL(in: bottle)
        if fm.fileExists(atPath: direct.path) {
            return (direct, nil)
        }

        let lower = app.relativeExecutablePath.lowercased()
        let fallbacks: [String]
        if lower.hasSuffix("steam.exe") {
            fallbacks = [
                "Program Files (x86)/Steam/steam.exe",
                "Program Files (x86)/Steam/Steam.exe",
                "Program Files/Steam/steam.exe",
                "Program Files/Steam/Steam.exe"
            ]
        } else if lower.hasSuffix("epicgameslauncher.exe") {
            fallbacks = [
                "Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
                "Program Files/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe",
                "Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win32/EpicGamesLauncher.exe"
            ]
        } else {
            fallbacks = []
        }

        for rel in fallbacks {
            let candidate = bottle.driveCURL.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return (candidate, rel)
            }
        }
        return nil
    }

    /// Launches an installed Windows app (Steam, Epic, Steam game, or work app) asynchronously,
    /// writes a full diagnostic log, and notifies `onExit` when the process terminates.
    @discardableResult
    public func launchApp(
        _ app: WindowsApp,
        in bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        virtualDesktopSize: String? = nil,
        onExit: (@Sendable (Int32) -> Void)? = nil
    ) async throws -> LaunchResult {
        let status = await runtimeManager.inspectRuntime()
        guard status.isRosettaReady else { throw RuntimeError.rosettaRequired }
        guard let wineBinary = status.wineBinaryURL else { throw RuntimeError.wineMissing }

        guard let resolved = resolveExecutableURL(for: app, in: bottle) else {
            throw BottleError.executableMissing(app.executableURL(in: bottle).path)
        }
        let exeURL = resolved.url
        var updatedBottle = bottle
        if let newRel = resolved.updatedRelPath,
           let idx = updatedBottle.pinnedApps.firstIndex(where: { $0.id == app.id }) {
            updatedBottle.pinnedApps[idx].relativeExecutablePath = newRel
        }

        let lowerExe = exeURL.lastPathComponent.lowercased()
        let isSteam = lowerExe == "steam.exe"
        let isEpic = lowerExe == "epicgameslauncher.exe"
        let isGame = !isSteam && !isEpic && (app.category == .gaming || app.steamAppID != nil)

        var env = buildEnvironment(
            for: updatedBottle,
            hardware: hardware,
            runtime: status,
            enableGameMetalFX: isGame
        )

        var args: [String] = []

        if isSteam {
            let steamDir = exeURL.deletingLastPathComponent()

            // One-time v3.6 migration: restore d3d12=builtin so Unity 6000.3.6f1 delay-load falls back cleanly to DX11/DXMT
            let regMarker = updatedBottle.directoryURL.appendingPathComponent(".strata-reg-v36")
            if !FileManager.default.fileExists(atPath: regMarker.path) {
                if let server = status.wineServerURL {
                    _ = try? await runner.run(
                        executableURL: server,
                        arguments: ["-k"],
                        environment: env
                    )
                }
                restoreOriginalSteamWebHelper(in: steamDir)
                clearLauncherWebCaches(in: updatedBottle)
                installMacOSCertificates(in: updatedBottle)
                installMacOSFonts(in: updatedBottle)
                try? await applyRegistryConfiguration(for: updatedBottle, hardware: hardware, runtime: status)
                try? deployGraphicsBackend(for: updatedBottle, runtime: status)
                try? "v36".write(to: regMarker, atomically: true, encoding: .utf8)
            }

            // Always ensure fast HTTP/1.1 download config + original webhelper + synced DXMT/winemetal.so + app-local DXVK-macOS
            restoreOriginalSteamWebHelper(in: steamDir)
            ensureSteamDownloadConfig(in: steamDir)
            try? deployGraphicsBackend(for: updatedBottle, runtime: status)
            deployAppLocalDXVK(into: [
                steamDir.appendingPathComponent("bin/cef/cef.win64", isDirectory: true),
                steamDir.appendingPathComponent("bin/cef/cef.win7x64", isDirectory: true),
                steamDir
            ])

            // Filter out legacy harmful flags that caused black screens on Wine 11
            var cleanFlags = app.arguments.filter { !Self.harmfulSteamFlags.contains($0.lowercased()) }
            if updatedBottle.settings.steamLeanMode && !cleanFlags.contains("-nofriendsui") {
                cleanFlags.append("-nofriendsui")
            }

            if updatedBottle.settings.useVirtualDesktop {
                let desktop = virtualDesktopSize ?? "1440x900"
                args = ["explorer.exe", "/desktop=Strata-Steam,\(desktop)", windowsPath(for: exeURL, in: updatedBottle)] + cleanFlags
            } else {
                args = [exeURL.path] + cleanFlags
            }

            // CRITICAL: Do NOT put dxgi=b in WINEDLLOVERRIDES! WINEDLLOVERRIDES leaks to every game launched from
            // inside Steam and breaks DXMT's d3d11.dll (causing "Failed to initialize graphics / DirectX 11").
            // Instead, Steam's dxgi=b lives in Registry AppDefaults, while games inherit DXMT + disabled Steam Overlay/NVAPI.
            env["WINEDLLOVERRIDES"] = "winemenubuilder.exe,gameoverlayrenderer64,gameoverlayrenderer,nvapi64,nvngx=d"
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
            env["DXVK_ASYNC"] = "1"
            env["DXVK_STATE_CACHE"] = "1"
            env["DXVK_STATE_CACHE_PATH"] = StrataPaths.shaderCacheDirectory.path
            env["MVK_CONFIG_RESUME_LOST_DEVICE"] = "1"
        } else if isEpic {
            let epicBinDir = exeURL.deletingLastPathComponent()
            let regMarker = updatedBottle.directoryURL.appendingPathComponent(".strata-reg-v36")
            if !FileManager.default.fileExists(atPath: regMarker.path) {
                if updatedBottle.settings.syncMode != .none {
                    updatedBottle.settings.syncMode = .none
                }
                if let server = status.wineServerURL {
                    _ = try? await runner.run(
                        executableURL: server,
                        arguments: ["-k"],
                        environment: env
                    )
                }
                env["WINEMSYNC"] = "0"
                env["WINEESYNC"] = "0"
                clearLauncherWebCaches(in: updatedBottle)
                installMacOSCertificates(in: updatedBottle)
                installMacOSFonts(in: updatedBottle)
                try? await applyRegistryConfiguration(for: updatedBottle, hardware: hardware, runtime: status)
                try? deployGraphicsBackend(for: updatedBottle, runtime: status)
                try? "v36".write(to: regMarker, atomically: true, encoding: .utf8)
            }

            // Apply any pending Epic SelfUpdateStaging update cleanly so Epic stops looping "Restart to Update"
            applyStagedEpicSelfUpdate(in: updatedBottle)
            ensureEpicWritablePermissions(in: updatedBottle)
            try? deployGraphicsBackend(for: updatedBottle, runtime: status)

            // Deploy app-local DXVK-macOS right next to EpicGamesLauncher.exe & EpicWebHelper.exe (fixes Epic black window!)
            let isWin32 = epicBinDir.lastPathComponent.lowercased() == "win32"
            deployAppLocalDXVK(into: [epicBinDir], is32Bit: isWin32)

            var epicFlags = app.arguments.filter { $0.lowercased() != "-opengl" }
            for requiredFlag in ["-SkipBuildPatchPrereq", "-http=wininet"] {
                if !epicFlags.contains(where: { $0.caseInsensitiveCompare(requiredFlag) == .orderedSame }) {
                    epicFlags.append(requiredFlag)
                }
            }
            if updatedBottle.settings.useVirtualDesktop {
                let desktop = virtualDesktopSize ?? "1440x900"
                args = ["explorer.exe", "/desktop=Strata-Epic,\(desktop)", windowsPath(for: exeURL, in: updatedBottle)] + epicFlags
            } else {
                args = [exeURL.path] + epicFlags
            }

            // Keep dxgi=b scoped to Epic's Registry AppDefaults so games launched from Epic get full DXMT DirectX 11
            env["WINEDLLOVERRIDES"] = "winemenubuilder.exe,nvapi64,nvngx=d"
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
            env["DXVK_ASYNC"] = "1"
            env["MVK_CONFIG_RESUME_LOST_DEVICE"] = "1"
        } else {
            // Regular Windows app, web-downloaded browser/Electron app, or direct-launched Steam game
            let lowerName = lowerExe
            let isGeckoBrowser = ["firefox.exe", "librewolf.exe", "waterfox.exe", "thunderbird.exe", "zen.exe"].contains(lowerName)
            let isChromiumOrElectron = ["chrome.exe", "msedge.exe", "brave.exe", "opera.exe", "vivaldi.exe", "discord.exe", "code.exe", "slack.exe", "notion.exe", "spotify.exe", "zoom.exe"].contains(lowerName)

            if isGeckoBrowser {
                // Firefox/Gecko sandboxes & WebRender crash under Wine — disable sandboxes & use safe WineD3D
                env["MOZ_DISABLE_CONTENT_SANDBOX"] = "1"
                env["MOZ_DISABLE_GMP_SANDBOX"] = "1"
                env["MOZ_DISABLE_RDD_SANDBOX"] = "1"
                env["MOZ_DISABLE_GPU_SANDBOX"] = "1"
                env["MOZ_DISABLE_NPAPI_SANDBOX"] = "1"
                env["MOZ_WEBRENDER"] = "0"
                env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
                env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,d3d12,d3d9,dxgi=b;winemenubuilder.exe=d"
                args = [exeURL.path] + app.arguments
            } else if isChromiumOrElectron {
                env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
                env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,d3d12,d3d9,dxgi=b;winemenubuilder.exe=d"
                var appArgs = app.arguments
                for flag in ["--no-sandbox", "--disable-gpu-sandbox"] where !appArgs.contains(flag) {
                    appArgs.append(flag)
                }
                args = [exeURL.path] + appArgs
            } else {
                try? deployGraphicsBackend(for: updatedBottle, runtime: status)
                var gameArgs = app.arguments
                // Auto-detect Unity 6 / Unity games (UnityPlayer.dll next to .exe) and force DirectX 11
                let unityPlayer = exeURL.deletingLastPathComponent().appendingPathComponent("UnityPlayer.dll")
                if FileManager.default.fileExists(atPath: unityPlayer.path) && updatedBottle.settings.graphicsBackend != .d3dMetalUserSupplied {
                    if !gameArgs.contains(where: { $0.caseInsensitiveCompare("-force-d3d11") == .orderedSame }) {
                        gameArgs.append("-force-d3d11")
                    }
                }
                args = [exeURL.path] + gameArgs

                if let appID = app.steamAppID {
                    env["SteamAppId"] = "\(appID)"
                    env["SteamGameId"] = "\(appID)"
                }

                switch updatedBottle.settings.graphicsBackend {
                case .dxmt:
                    // Keep d3d12=b (builtin) so Unity 6000.3.6f1's d3d12.dll delay-load fails gracefully to DX11 instead of throwing 0xc06d007e
                    env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,dxgi=n,b;d3d12,d3d9=b;gameoverlayrenderer64,gameoverlayrenderer,nvapi64,nvngx,winemenubuilder.exe=d"
                case .dxvk:
                    env["WINEDLLOVERRIDES"] = "d3d11,d3d10core=n,b;d3d12,d3d9,dxgi=b;gameoverlayrenderer64,gameoverlayrenderer,nvapi64,nvngx,winemenubuilder.exe=d"
                case .d3dMetalUserSupplied:
                    env["WINEDLLOVERRIDES"] = "d3d11,d3d12,dxgi=n,b;d3d9,d3d10core=b;gameoverlayrenderer64,gameoverlayrenderer,winemenubuilder.exe=d"
                case .wineD3D:
                    env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,d3d12,d3d9,dxgi=b;gameoverlayrenderer64,gameoverlayrenderer,winemenubuilder.exe=d"
                }
            }
        }

        let safeLogName = app.name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let logFileURL = StrataPaths.logsDirectory.appendingPathComponent("\(safeLogName.isEmpty ? "app" : safeLogName)-last.log")

        // Launch wineBinary directly (pure x86_64 Mach-O; Rosetta 2 translates automatically while preserving DYLD_FALLBACK_LIBRARY_PATH)
        let pid = try await runner.launchDetached(
            executableURL: wineBinary,
            arguments: args,
            environment: env,
            workingDirectory: exeURL.deletingLastPathComponent(),
            logFileURL: logFileURL,
            onExit: onExit
        )

        updatedBottle.lastUsedAt = Date()
        if let idx = updatedBottle.pinnedApps.firstIndex(where: { $0.id == app.id }) {
            updatedBottle.pinnedApps[idx].lastLaunchedAt = Date()
            if isSteam {
                // Persist cleaned flags so legacy -cef-disable-gpu args never linger
                updatedBottle.pinnedApps[idx].arguments = updatedBottle.pinnedApps[idx].arguments.filter {
                    !Self.harmfulSteamFlags.contains($0.lowercased())
                }
            }
        }
        try save(updatedBottle)

        return LaunchResult(pid: pid, logFileURL: logFileURL, resolvedBottle: updatedBottle)
    }

    private func windowsPath(for fileURL: URL, in bottle: Bottle) -> String {
        let driveCPath = bottle.driveCURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        if filePath.hasPrefix(driveCPath) {
            let rel = String(filePath.dropFirst(driveCPath.count)).replacingOccurrences(of: "/", with: "\\")
            return "C:\(rel)"
        }
        return fileURL.path
    }

    /// Cleanly quits a running Windows app (graceful shutdown for Steam, then terminates the bottle's Wine processes).
    public func quitApp(_ app: WindowsApp, in bottle: Bottle, pid: Int32? = nil) async {
        let lowerExe = app.relativeExecutablePath.lowercased()
        let status = await runtimeManager.inspectRuntime()
        let env = buildEnvironment(for: bottle, hardware: HardwareProfiler.detectCurrentMac(), runtime: status)

        if lowerExe.hasSuffix("steam.exe"), let wineBinary = status.wineBinaryURL {
            if let resolved = resolveExecutableURL(for: app, in: bottle) {
                _ = try? await runner.run(
                    executableURL: wineBinary,
                    arguments: [resolved.url.path, "-shutdown"],
                    environment: env
                )
                try? await Task.sleep(for: .milliseconds(900))
            }
        }

        if let pid, pid > 0 {
            _ = try? await runner.run(
                executableURL: URL(fileURLWithPath: "/bin/kill"),
                arguments: ["-TERM", "\(pid)"]
            )
        }

        if let server = status.wineServerURL {
            _ = try? await runner.run(
                executableURL: server,
                arguments: ["-k"],
                environment: env
            )
        }
    }

    /// Gracefully shuts down Steam (so it saves login & library state) before stopping `wineserver`,
    /// freeing 1–2 GB of unified RAM without losing Steam sessions.
    public func reclaimMemory(for bottle: Bottle) async throws {
        let status = await runtimeManager.inspectRuntime()
        guard let server = status.wineServerURL else { return }
        let env = buildEnvironment(for: bottle, hardware: HardwareProfiler.detectCurrentMac(), runtime: status)

        let steamCandidates = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steam.exe"),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/steam.exe")
        ]
        if let wineBinary = status.wineBinaryURL,
           let steamExe = steamCandidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            _ = try? await runner.run(
                executableURL: wineBinary,
                arguments: [steamExe.path, "-shutdown"],
                environment: env
            )
            try? await Task.sleep(for: .seconds(2))
        }

        _ = try await runner.run(
            executableURL: server,
            arguments: ["-k"],
            environment: env
        )
    }

    /// 1-click repair for black windows, stuck UI, or stalled Steam downloads:
    /// restores original steamwebhelper.exe, clears GPU/HTTP caches, deploys app-local DXVK-macOS,
    /// refreshes `steam_dev.cfg` + macOS certs/fonts, and re-applies registry settings.
    public func repairDisplayAndSteamCache(
        for bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac()
    ) async throws {
        try? await reclaimMemory(for: bottle)
        clearLauncherWebCaches(in: bottle)
        installMacOSCertificates(in: bottle)
        installMacOSFonts(in: bottle)

        let steamDirs = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam", isDirectory: true)
        ].filter { FileManager.default.fileExists(atPath: $0.path) }

        for steamDir in steamDirs {
            restoreOriginalSteamWebHelper(in: steamDir)
            ensureSteamDownloadConfig(in: steamDir, forceRewrite: true)
            deployAppLocalDXVK(into: [
                steamDir.appendingPathComponent("bin/cef/cef.win64", isDirectory: true),
                steamDir.appendingPathComponent("bin/cef/cef.win7x64", isDirectory: true),
                steamDir
            ])
        }

        applyStagedEpicSelfUpdate(in: bottle)
        ensureEpicWritablePermissions(in: bottle)

        let epicDirs = [
            bottle.driveCURL.appendingPathComponent("Program Files/Epic Games/Launcher/Portal/Binaries/Win64", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Epic Games/Launcher/Portal/Binaries/Win64", isDirectory: true)
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
        if !epicDirs.isEmpty {
            deployAppLocalDXVK(into: epicDirs)
        }

        let status = await runtimeManager.inspectRuntime()
        if status.wineBinaryURL != nil {
            try await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status)
            try deployGraphicsBackend(for: bottle, runtime: status)
        }
    }

    // MARK: - Steam Game Auto-Discovery (Direct DXMT Launch)

    /// Scans `steamapps/appmanifest_*.acf` inside a bottle and returns newly discovered installed Steam games
    /// with their real `.exe` icons extracted so users can launch games in 1 click directly with DXMT Metal.
    public func syncInstalledSteamGames(in bottle: Bottle) throws -> (bottle: Bottle, addedCount: Int) {
        let fm = FileManager.default
        let steamAppsCandidates = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steamapps", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam/steamapps", isDirectory: true)
        ]
        guard let steamAppsDir = steamAppsCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            return (bottle, 0)
        }

        let items = (try? fm.contentsOfDirectory(at: steamAppsDir, includingPropertiesForKeys: nil)) ?? []
        let manifests = items.filter {
            let name = $0.lastPathComponent.lowercased()
            return name.hasPrefix("appmanifest_") && name.hasSuffix(".acf")
        }

        var updated = bottle
        var added = 0
        let driveCPath = bottle.driveCURL.standardizedFileURL.path + "/"

        for acfURL in manifests {
            guard let text = try? String(contentsOf: acfURL, encoding: .utf8) else { continue }
            guard let appIDStr = parseACFValue(key: "appid", in: text),
                  let appID = Int(appIDStr),
                  let name = parseACFValue(key: "name", in: text),
                  let installDir = parseACFValue(key: "installdir", in: text),
                  !name.isEmpty, !installDir.isEmpty else {
                continue
            }

            // Skip Steamworks Common Redistributables (228980) and Proton/runtime tools
            if appID == 228980 || name.lowercased().contains("redistributable") || name.lowercased().contains("steam linux runtime") {
                continue
            }

            // Already pinned?
            if updated.pinnedApps.contains(where: { $0.steamAppID == appID }) {
                continue
            }

            let gameFolder = steamAppsDir.appendingPathComponent("common/\(installDir)", isDirectory: true)
            guard fm.fileExists(atPath: gameFolder.path),
                  let mainExe = findPrimaryGameExecutable(in: gameFolder) else {
                continue
            }

            let stdPath = mainExe.standardizedFileURL.path
            guard stdPath.hasPrefix(driveCPath) else { continue }
            let relPath = String(stdPath.dropFirst(driveCPath.count))

            if updated.pinnedApps.contains(where: { $0.relativeExecutablePath.caseInsensitiveCompare(relPath) == .orderedSame }) {
                continue
            }

            var gameApp = WindowsApp(
                name: name,
                relativeExecutablePath: relPath,
                category: .gaming,
                iconSymbol: "gamecontroller.fill",
                accentHex: "#2563EB",
                steamAppID: appID
            )
            if let iconURL = AppIconExtractor.extractAndCacheIcon(for: gameApp, in: updated) {
                gameApp.cachedIconPath = iconURL.path
            }
            updated.pinnedApps.append(gameApp)
            added += 1
        }

        if added > 0 {
            try save(updated)
        }
        return (updated, added)
    }

    private func parseACFValue(key: String, in content: String) -> String? {
        let pattern = "\"\(key)\"\\s+\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        guard let match = regex.firstMatch(in: content, options: [], range: range),
              let valueRange = Range(match.range(at: 1), in: content) else {
            return nil
        }
        return String(content[valueRange])
    }

    /// Finds the largest non-utility Windows `.exe` at the shallowest directory depth inside a Steam game folder.
    private func findPrimaryGameExecutable(in gameFolder: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: gameFolder,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let skipTokens = ["unins", "setup", "redist", "vcredist", "dxsetup", "crash", "report", "updater", "helper", "unitycrashhandler", "easyanticheat", "battleye"]
        let baseDepth = gameFolder.standardizedFileURL.pathComponents.count
        var candidates: [(url: URL, depth: Int, size: Int64)] = []

        for case let fileURL as URL in enumerator {
            let depth = fileURL.standardizedFileURL.pathComponents.count - baseDepth
            if depth > 4 { continue }
            guard fileURL.pathExtension.lowercased() == "exe" else { continue }
            let lowerName = fileURL.lastPathComponent.lowercased()
            if skipTokens.contains(where: { lowerName.contains($0) }) { continue }
            let size = (try? fm.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
            candidates.append((fileURL, depth, size))
        }

        // Prefer shallowest executables, breaking ties by largest binary size
        return candidates.sorted { lhs, rhs in
            if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
            return lhs.size > rhs.size
        }.first?.url
    }

    // MARK: - Caches, Certificates, Fonts & Steam Download Optimization

    private func clearLauncherWebCaches(in bottle: Bottle) {
        let fm = FileManager.default
        let steamRoots = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files/Steam", isDirectory: true)
        ]
        let userLocal = bottle.driveCURL.appendingPathComponent("users/\(NSUserName())/AppData/Local", isDirectory: true)
        let crossoverLocal = bottle.driveCURL.appendingPathComponent("users/crossover/AppData/Local", isDirectory: true)

        var cacheDirs: [URL] = [
            crossoverLocal.appendingPathComponent("Steam/htmlcache"),
            userLocal.appendingPathComponent("Steam/htmlcache"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4430"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4147"),
            crossoverLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache"),
            crossoverLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4430")
        ]
        for root in steamRoots {
            cacheDirs.append(root.appendingPathComponent("appcache/httpcache"))
            cacheDirs.append(root.appendingPathComponent("config/htmlcache"))
            cacheDirs.append(root.appendingPathComponent("cefdata"))
            cacheDirs.append(root.appendingPathComponent("steamapps/temp"))
        }

        for dir in cacheDirs where fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
    }

    /// Copies macOS system TLS root certificates into the Wine prefix so Steam Store/Downloads/Login HTTPS succeeds cleanly.
    private func installMacOSCertificates(in bottle: Bottle) {
        let fm = FileManager.default
        let src = URL(fileURLWithPath: "/etc/ssl/cert.pem")
        let dst = bottle.driveCURL.appendingPathComponent("windows/cacert.pem")
        guard fm.isReadableFile(atPath: src.path) else { return }
        if fm.fileExists(atPath: dst.path) {
            try? fm.removeItem(at: dst)
        }
        try? fm.copyItem(at: src, to: dst)
    }

    /// Copies core macOS fonts into `drive_c/windows/Fonts` so Steam, Epic, and Windows apps render crisp text immediately.
    private func installMacOSFonts(in bottle: Bottle) {
        let fm = FileManager.default
        let fontsDir = bottle.driveCURL.appendingPathComponent("windows/Fonts", isDirectory: true)
        if !fm.fileExists(atPath: fontsDir.path) {
            try? fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        }
        let macFonts = [
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
            "/System/Library/Fonts/Supplemental/Tahoma.ttf",
            "/System/Library/Fonts/Supplemental/Verdana.ttf",
            "/System/Library/Fonts/Hiragino Sans GB.ttc"
        ]
        for path in macFonts {
            let src = URL(fileURLWithPath: path)
            let dst = fontsDir.appendingPathComponent(src.lastPathComponent)
            if fm.isReadableFile(atPath: src.path), !fm.fileExists(atPath: dst.path) {
                try? fm.copyItem(at: src, to: dst)
            }
        }
    }

    /// Prevents Steam game downloads from stalling at 0 bytes/s under Wine by disabling flaky HTTP/2 download streams
    /// and allowing Steam to open multiple fast HTTP/1.1 CDN connections cleanly.
    private func ensureSteamDownloadConfig(in steamDir: URL, forceRewrite: Bool = false) {
        let fm = FileManager.default
        let cfgURL = steamDir.appendingPathComponent("steam_dev.cfg")
        guard fm.fileExists(atPath: steamDir.path) else { return }
        if !forceRewrite && fm.fileExists(atPath: cfgURL.path) { return }
        let content = """
        @nClientDownloadEnableHTTP2PlatformLinux 0
        @nClientDownloadEnableHTTP2PlatformWindows 0
        @fDownloadRateImprovementToAddAnotherConnection 1.0
        @cMaxContentServersToRequest 12
        @nClientDownloadEnableChunkedDownloads 1
        """
        try? content.write(to: cfgURL, atomically: true, encoding: .utf8)
    }

    /// Reclaims memory across every Strata bottle at once.
    public func reclaimAllMemory() async {
        guard let bottles = try? loadAllBottles() else { return }
        for bottle in bottles {
            try? await reclaimMemory(for: bottle)
        }
    }

    /// Applies any staged Epic Games Launcher self-update (`SelfUpdateStaging/Install`) directly into `Launcher/`
    /// so Epic doesn't get stuck in an infinite "Restart to Update" loop under Wine.
    private func applyStagedEpicSelfUpdate(in bottle: Bottle) {
        let fm = FileManager.default
        let epicRoots = [
            bottle.driveCURL.appendingPathComponent("Program Files/Epic Games", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Epic Games", isDirectory: true)
        ]

        for epicRoot in epicRoots where fm.fileExists(atPath: epicRoot.path) {
            let stagingRoot = epicRoot.appendingPathComponent("SelfUpdateStaging", isDirectory: true)
            let installDir = stagingRoot.appendingPathComponent("Install", isDirectory: true)
            let launcherDir = epicRoot.appendingPathComponent("Launcher", isDirectory: true)

            guard fm.fileExists(atPath: installDir.path) else { continue }
            mergeDirectoryContents(from: installDir, into: launcherDir)
            try? fm.removeItem(at: stagingRoot)
        }
    }

    private func mergeDirectoryContents(from srcDir: URL, into dstDir: URL) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dstDir.path) {
            try? fm.createDirectory(at: dstDir, withIntermediateDirectories: true)
        }
        guard let items = try? fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: [.isDirectoryKey]) else {
            return
        }
        for item in items {
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let target = dstDir.appendingPathComponent(item.lastPathComponent, isDirectory: isDir)
            if isDir {
                mergeDirectoryContents(from: item, into: target)
            } else {
                if fm.fileExists(atPath: target.path) {
                    try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
                    try? fm.removeItem(at: target)
                }
                try? fm.copyItem(at: item, to: target)
            }
        }
    }

    /// Ensures Epic Games installation and AppData folders are writable so self-updates, manifests, and online auth succeed.
    private func ensureEpicWritablePermissions(in bottle: Bottle) {
        let fm = FileManager.default
        let targets = [
            bottle.driveCURL.appendingPathComponent("Program Files/Epic Games", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Epic Games", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("users/\(NSUserName())/AppData/Local/EpicGamesLauncher", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("users/crossover/AppData/Local/EpicGamesLauncher", isDirectory: true)
        ]

        for root in targets where fm.fileExists(atPath: root.path) {
            if !fm.isWritableFile(atPath: root.path) {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            }
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: []
            ) else { continue }
            for case let url as URL in enumerator {
                if !fm.isWritableFile(atPath: url.path) {
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    try? fm.setAttributes([.posixPermissions: isDir ? 0o755 : 0o644], ofItemAtPath: url.path)
                }
            }
        }
    }

    /// Captures relative paths of `.exe` files inside `Program Files`, `Program Files (x86)`, and `AppData/Local/Programs`
    /// so Strata can detect newly installed Windows apps after a user runs an `.exe`/`.msi` setup.
    public func snapshotProgramExecutables(in bottle: Bottle) -> Set<String> {
        let fm = FileManager.default
        let roots = [
            bottle.driveCURL.appendingPathComponent("Program Files", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("users/\(NSUserName())/AppData/Local/Programs", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("users/crossover/AppData/Local/Programs", isDirectory: true)
        ]
        let skipTokens = [
            "unins", "setup", "crash", "updater", "maintenanceservice",
            "default-browser-agent", "pingsender", "plugin-container",
            "notification_helper", "elevation_service", "chrmstp", "minidump",
            "redist", "vcredist", "dxsetup", "helper", "reporter", "broker"
        ]
        var found: Set<String> = []
        let driveCPath = bottle.driveCURL.standardizedFileURL.path + "/"

        for root in roots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "exe" else { continue }
                let name = fileURL.lastPathComponent.lowercased()
                if skipTokens.contains(where: { name.contains($0) }) {
                    continue
                }
                let full = fileURL.standardizedFileURL.path
                if full.hasPrefix(driveCPath) {
                    found.insert(String(full.dropFirst(driveCPath.count)))
                }
            }
        }
        return found
    }

    /// Collects the tail of the most recent Unity `Player.log` inside this bottle and the newest Strata launch log
    /// so users can diagnose or share exact crash details in 1 click.
    public func collectLatestCrashReport(for bottle: Bottle) -> String {
        let fm = FileManager.default
        var sections: [String] = []
        sections.append("=== Strata Diagnostics (\(bottle.name) · \(bottle.settings.graphicsBackend.displayName) · \(bottle.settings.performanceProfile.displayName)) ===")

        // 1. Find newest Unity Player.log under drive_c/users/*/AppData/LocalLow/*/*/Player.log
        let usersDir = bottle.driveCURL.appendingPathComponent("users", isDirectory: true)
        var newestPlayerLog: (url: URL, date: Date)?
        if let enumerator = fm.enumerator(
            at: usersDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                if url.lastPathComponent.caseInsensitiveCompare("Player.log") == .orderedSame {
                    let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if newestPlayerLog == nil || mod > newestPlayerLog!.date {
                        newestPlayerLog = (url, mod)
                    }
                }
            }
        }

        if let playerLog = newestPlayerLog?.url,
           let content = try? String(contentsOf: playerLog, encoding: .utf8) {
            let lines = content.components(separatedBy: .newlines).suffix(55).joined(separator: "\n")
            sections.append("--- Unity Player.log (\(playerLog.deletingLastPathComponent().lastPathComponent)) ---\n\(lines)")
        }

        // 2. Append newest Strata launch log
        if let logs = try? fm.contentsOfDirectory(
            at: StrataPaths.logsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            let sorted = logs.filter { $0.pathExtension == "log" }.sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
            if let latestLog = sorted.first,
               let content = try? String(contentsOf: latestLog, encoding: .utf8) {
                let lines = content.components(separatedBy: .newlines).suffix(45).joined(separator: "\n")
                sections.append("--- Wine Log (\(latestLog.lastPathComponent)) ---\n\(lines)")
            }
        }

        return sections.joined(separator: "\n\n")
    }
}

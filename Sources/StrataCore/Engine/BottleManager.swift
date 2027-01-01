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

/// Manages isolated Windows bottles (Wine prefixes), graphics DLL deployment, registry tuning,
/// application launching, and M1 8GB memory reclamation.
public actor BottleManager {
    private let runtimeManager: RuntimeManager
    private let runner: ProcessRunner
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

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
        // Ensure no background wineserver locks files inside the bottle before removal.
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
            // Pre-warm persistent wineserver (45s) so wineboot + regedit + installer share one warm server
            await warmUpServer(for: bottle)

            var initEnv = buildEnvironment(for: bottle, hardware: hardware, runtime: status)
            initEnv["DISPLAY"] = ""
            initEnv["WINEDLLOVERRIDES"] = "mscoree,mshtml=;winemenubuilder.exe=d"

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

            try await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status, onLog: onLog)
            try deployGraphicsBackend(for: bottle, onLog: onLog)
        } else {
            // Still create drive_c scaffold so the bottle is valid even before runtime download completes.
            try FileManager.default.createDirectory(at: bottle.driveCURL, withIntermediateDirectories: true)
            onLog?("Created container scaffold. Set up the Strata Engine to finish initialization.\n")
        }

        return bottle
    }

    /// Pre-warms `wineserver -p=120` in the background so subsequent app launches start in ~1 second instead of cold-booting Wine.
    public func warmUpServer(for bottle: Bottle) async {
        let status = await runtimeManager.inspectRuntime()
        guard let server = status.wineServerURL else { return }
        _ = try? await runner.launchDetached(
            executableURL: server,
            arguments: ["-p=120"],
            environment: ["WINEPREFIX": bottle.directoryURL.path],
            workingDirectory: bottle.directoryURL
        )
    }

    // MARK: - Environment & Graphics DLL Deployment

    /// Constructs the full Wine + Metal + Rosetta environment dictionary for a given bottle.
    public nonisolated func buildEnvironment(
        for bottle: Bottle,
        hardware: MacHardwareProfile,
        runtime: RuntimeStatus? = nil
    ) -> [String: String] {
        var env = hardware.recommendedWineEnvironment(
            backend: bottle.settings.graphicsBackend,
            syncMode: bottle.settings.syncMode,
            metalHUD: bottle.settings.metalHUD,
            lowMemoryMode: bottle.settings.lowMemoryMode
        )

        env["WINEPREFIX"] = bottle.directoryURL.path

        if let wineBinDir = runtime?.wineBinaryURL?.deletingLastPathComponent() {
            let currentPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
            env["PATH"] = "\(wineBinDir.path):\(currentPath)"

            let wineRoot = wineBinDir.deletingLastPathComponent()
            var libPaths: [String] = [
                wineRoot.appendingPathComponent("lib").path,
                wineRoot.appendingPathComponent("lib/external").path,
                "/usr/lib"
            ]
            if bottle.settings.graphicsBackend == .d3dMetalUserSupplied {
                libPaths.insert(StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external").path, at: 0)
            }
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
    /// font smoothing (ClearType-like readability for business apps), and GPU identity.
    public func applyRegistryConfiguration(
        for bottle: Bottle,
        hardware: MacHardwareProfile,
        runtime: RuntimeStatus,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws {
        guard let wineBinary = runtime.wineBinaryURL else { return }

        let dpiHex = String(format: "%08x", bottle.settings.dpiScale)
        // Force RetinaMode off for gaming/Steam containers so Wine's Mac Driver doesn't render a black Metal/GL viewport
        let retinaValue = (bottle.preset == .gaming) ? "n" : (bottle.settings.retinaMode ? "y" : "n")
        let winVer = bottle.settings.windowsVersion

        let globalDllOverrides: String
        switch bottle.settings.graphicsBackend {
        case .dxmt:
            globalDllOverrides = """
            "d3d11"="native,builtin"
            "d3d10core"="native,builtin"
            "dxgi"="native,builtin"
            """
        case .dxvk:
            globalDllOverrides = """
            "d3d9"="native,builtin"
            "d3d10core"="native,builtin"
            "d3d11"="native,builtin"
            "dxgi"="native,builtin"
            """
        case .d3dMetalUserSupplied:
            globalDllOverrides = """
            "d3d11"="native,builtin"
            "dxgi"="native,builtin"
            """
        case .wineD3D:
            globalDllOverrides = """
            "d3d11"="builtin"
            "d3d10core"="builtin"
            "dxgi"="builtin"
            """
        }

        let regContent = """
        Windows Registry Editor Version 5.00

        [HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion]
        "ProductName"="\(winVer.registryProductName)"
        "CurrentBuild"="\(winVer.registryBuildNumber)"
        "CurrentBuildNumber"="\(winVer.registryBuildNumber)"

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

        [HKEY_CURRENT_USER\\Software\\Valve\\Steam]
        "GPUWebView"=dword:00000000
        "H264HWAccel"=dword:00000000
        "DWriteEnable"=dword:00000000

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steam.exe\\DllOverrides]
        "d3d11"="builtin"
        "dxgi"="builtin"
        "d3d10core"="builtin"
        "libglesv2"=-
        "vulkan-1"=-

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper.exe\\DllOverrides]
        "d3d11"="builtin"
        "dxgi"="builtin"
        "d3d10core"="builtin"
        "libglesv2"=-
        "vulkan-1"=-

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\steamwebhelper_real.exe\\DllOverrides]
        "d3d11"="builtin"
        "dxgi"="builtin"
        "d3d10core"="builtin"
        "libglesv2"=-
        "vulkan-1"=-

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicGamesLauncher.exe\\DllOverrides]
        "d3d11"="builtin"
        "dxgi"="builtin"
        "d3d10core"="builtin"
        "vulkan-1"=-

        [HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\EpicWebHelper.exe\\DllOverrides]
        "d3d11"="builtin"
        "dxgi"="builtin"
        "d3d10core"="builtin"
        "libglesv2"=-
        "vulkan-1"=-
        """

        let tempRegURL = bottle.directoryURL.appendingPathComponent("strata-tuning.reg")
        try regContent.write(to: tempRegURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempRegURL) }

        onLog?("Applying Windows \(winVer.displayName) & anti-black-screen registry tuning...\n")
        let env = buildEnvironment(for: bottle, hardware: hardware, runtime: runtime)
        _ = try await runner.run(
            executableURL: wineBinary,
            arguments: ["regedit", "/S", tempRegURL.path],
            environment: env,
            workingDirectory: bottle.directoryURL,
            onOutput: onLog
        )
    }

    /// Copies DXMT or DXVK translation DLLs into the bottle's `system32` and `syswow64` directories.
    public func deployGraphicsBackend(
        for bottle: Bottle,
        onLog: (@Sendable (String) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        let system32 = bottle.driveCURL.appendingPathComponent("windows/system32", isDirectory: true)
        let syswow64 = bottle.driveCURL.appendingPathComponent("windows/syswow64", isDirectory: true)

        let sourceRoot: URL?
        switch bottle.settings.graphicsBackend {
        case .dxmt:
            let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxmt")
            sourceRoot = RuntimeManager.containsDLL("d3d11.dll", in: StrataPaths.dxmtDirectory)
                ? StrataPaths.dxmtDirectory
                : bundled
        case .dxvk:
            let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxvk")
            sourceRoot = RuntimeManager.containsDLL("d3d11.dll", in: StrataPaths.dxvkDirectory)
                ? StrataPaths.dxvkDirectory
                : bundled
        case .d3dMetalUserSupplied:
            sourceRoot = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/wine")
        case .wineD3D:
            sourceRoot = nil
        }

        guard let sourceRoot, fm.fileExists(atPath: sourceRoot.path) else {
            return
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

        for (srcDir, dstDir) in mappings {
            guard fm.fileExists(atPath: srcDir.path), fm.fileExists(atPath: dstDir.path) else { continue }
            let dlls = try fm.contentsOfDirectory(at: srcDir, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension.lowercased() == "dll" }
            for dll in dlls {
                let target = dstDir.appendingPathComponent(dll.lastPathComponent)
                if fm.fileExists(atPath: target.path) {
                    let srcSize = (try? fm.attributesOfItem(atPath: dll.path)[.size] as? NSNumber)?.int64Value
                    let dstSize = (try? fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value
                    if let srcSize, let dstSize, srcSize == dstSize {
                        continue
                    }
                    try fm.removeItem(at: target)
                }
                try fm.copyItem(at: dll, to: target)
            }
        }

        onLog?("Deployed \(bottle.settings.graphicsBackend.displayName) translation libraries.\n")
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

        let env = buildEnvironment(for: bottle, hardware: hardware, runtime: status)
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

    /// Launches an installed Windows app (or Steam game) asynchronously and updates `lastUsedAt`.
    @discardableResult
    public func launchApp(
        _ app: WindowsApp,
        in bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        virtualDesktopSize: String? = nil
    ) async throws -> Int32 {
        let status = await runtimeManager.inspectRuntime()
        guard status.isRosettaReady else { throw RuntimeError.rosettaRequired }
        guard let wineBinary = status.wineBinaryURL else { throw RuntimeError.wineMissing }

        let exeURL = app.executableURL(in: bottle)
        guard FileManager.default.fileExists(atPath: exeURL.path) else {
            throw BottleError.executableMissing(exeURL.path)
        }

        var args = [exeURL.path] + app.arguments
        var env = buildEnvironment(for: bottle, hardware: hardware, runtime: status)

        let lowerExe = app.relativeExecutablePath.lowercased()
        let isSteam = lowerExe.hasSuffix("steam.exe")
        let isEpic = lowerExe.hasSuffix("epicgameslauncher.exe")

        if isSteam {
            let regMarker = bottle.directoryURL.appendingPathComponent(".strata-reg-v24")
            if !FileManager.default.fileExists(atPath: regMarker.path) {
                if let server = status.wineServerURL {
                    _ = try? await runner.run(
                        executableURL: server,
                        arguments: ["-k"],
                        environment: ["WINEPREFIX": bottle.directoryURL.path]
                    )
                }
                clearLauncherWebCaches(in: bottle)
                installMacOSCertificates(in: bottle)
                ensureSteamDownloadConfig(in: exeURL.deletingLastPathComponent())
                try? await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status)
                try? "ok".write(to: regMarker, atomically: true, encoding: .utf8)
            }

            // Install statically-linked CEF 126 steamwebhelper.exe wrapper before launch
            installSteamWebHelperWrapper(in: bottle, steamDirectory: exeURL.deletingLastPathComponent())

            // Proven macOS Apple Silicon Wine Steam launch:
            // - Virtual desktop (explorer.exe /desktop=...) gives CEF 126 a real GDI surface instead of a black rootless NSView
            // - Appended wrapper flags (--disable-gpu --disable-gpu-compositing --single-process --disable-features=...) override Steam's own flags
            // - -noverifyfiles prevents Steam from overwriting our steamwebhelper.exe wrapper
            // - bcrypt=b;ncrypt=b fixes Steam TLS/login; gameoverlayrenderer*=d avoids overlay deadlocks
            let desktopSize = virtualDesktopSize ?? "1440x900"
            let driveCPath = bottle.driveCURL.standardizedFileURL.path
            let exeStdPath = exeURL.standardizedFileURL.path
            let winSteamPath: String
            if exeStdPath.hasPrefix(driveCPath) {
                let rel = String(exeStdPath.dropFirst(driveCPath.count)).replacingOccurrences(of: "/", with: "\\")
                winSteamPath = "C:\(rel)"
            } else {
                winSteamPath = exeURL.path
            }

            var steamArgs: [String] = [
                "explorer.exe",
                "/desktop=Strata-Steam,\(desktopSize)",
                winSteamPath,
                "-no-cef-sandbox",
                "-cef-single-process",
                "-noverifyfiles"
            ]
            for extra in app.arguments where !steamArgs.contains(extra) {
                steamArgs.append(extra)
            }
            if bottle.settings.steamLeanMode {
                for flag in ["-nochatui", "-nofriendsui"] where !steamArgs.contains(flag) {
                    steamArgs.append(flag)
                }
            }
            args = steamArgs

            env["WINEDLLOVERRIDES"] = "dxgi,d3d9,d3d10core,d3d11=b;bcrypt=b;ncrypt=b;gameoverlayrenderer,gameoverlayrenderer64=d;winemenubuilder.exe=d"
            env["STEAM_DISABLE_GPU_COMPOSITING"] = "1"
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
        } else if isEpic {
            let regMarker = bottle.directoryURL.appendingPathComponent(".strata-reg-v24")
            if !FileManager.default.fileExists(atPath: regMarker.path) {
                clearLauncherWebCaches(in: bottle)
                installMacOSCertificates(in: bottle)
                try? await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status)
                try? "ok".write(to: regMarker, atomically: true, encoding: .utf8)
            }
            for flag in ["-opengl", "-SkipBuildPatchPrereq"] where !args.contains(flag) {
                args.append(flag)
            }
            env["WINEDLLOVERRIDES"] = "dxgi,d3d9,d3d10core,d3d11=b;bcrypt=b;ncrypt=b;winemenubuilder.exe=d"
            env["DXMT_METALFX_SPATIAL_SWAPCHAIN"] = "0"
        }

        let launchExecutable: URL
        let launchArguments: [String]
        if hardware.isAppleSilicon && FileManager.default.isExecutableFile(atPath: "/usr/bin/arch") {
            launchExecutable = URL(fileURLWithPath: "/usr/bin/arch")
            launchArguments = ["-x86_64", wineBinary.path] + args
        } else {
            launchExecutable = wineBinary
            launchArguments = args
        }

        let pid = try await runner.launchDetached(
            executableURL: launchExecutable,
            arguments: launchArguments,
            environment: env,
            workingDirectory: exeURL.deletingLastPathComponent()
        )

        var updated = bottle
        updated.lastUsedAt = Date()
        if let idx = updated.pinnedApps.firstIndex(where: { $0.id == app.id }) {
            updated.pinnedApps[idx].lastLaunchedAt = Date()
        }
        try save(updated)

        return pid
    }

    /// Cleanly quits a running Windows app (graceful shutdown for Steam, then terminates the bottle's Wine process).
    public func quitApp(_ app: WindowsApp, in bottle: Bottle, pid: Int32? = nil) async {
        let lowerExe = app.relativeExecutablePath.lowercased()
        let status = await runtimeManager.inspectRuntime()

        if lowerExe.hasSuffix("steam.exe"), let wineBinary = status.wineBinaryURL {
            let exeURL = app.executableURL(in: bottle)
            _ = try? await runner.run(
                executableURL: wineBinary,
                arguments: [exeURL.path, "-shutdown"],
                environment: ["WINEPREFIX": bottle.directoryURL.path, "WINEDEBUG": "-all"]
            )
            try? await Task.sleep(for: .milliseconds(900))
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
                environment: ["WINEPREFIX": bottle.directoryURL.path]
            )
        }
    }

    /// Gracefully shuts down Steam (so it saves login & library state) before stopping `wineserver`,
    /// freeing 1–2 GB of unified RAM without losing Steam sessions.
    public func reclaimMemory(for bottle: Bottle) async throws {
        let status = await runtimeManager.inspectRuntime()
        guard let server = status.wineServerURL else { return }

        // If Steam is installed in this bottle, ask it to exit cleanly first so loginusers.vdf / config.vdf flush to disk
        let steamExe = bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/steam.exe")
        if let wineBinary = status.wineBinaryURL, FileManager.default.fileExists(atPath: steamExe.path) {
            _ = try? await runner.run(
                executableURL: wineBinary,
                arguments: [steamExe.path, "-shutdown"],
                environment: ["WINEPREFIX": bottle.directoryURL.path, "WINEDEBUG": "-all"]
            )
            try? await Task.sleep(for: .seconds(2))
        }

        _ = try await runner.run(
            executableURL: server,
            arguments: ["-k"],
            environment: ["WINEPREFIX": bottle.directoryURL.path]
        )
    }

    /// 1-click repair for black windows or stuck Steam UI: clears Chromium/Steam GPU caches
    /// and re-applies macOS Mac Driver + Steam software WebView registry settings.
    public func repairDisplayAndSteamCache(
        for bottle: Bottle,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac()
    ) async throws {
        try? await reclaimMemory(for: bottle)
        clearLauncherWebCaches(in: bottle)

        let status = await runtimeManager.inspectRuntime()
        if status.wineBinaryURL != nil {
            try await applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status)
        }
        installSteamWebHelperWrapper(in: bottle)
    }

    private func clearLauncherWebCaches(in bottle: Bottle) {
        let fm = FileManager.default
        let steamRoot = bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam", isDirectory: true)
        let userLocal = bottle.driveCURL.appendingPathComponent("users/\(NSUserName())/AppData/Local", isDirectory: true)
        let crossoverLocal = bottle.driveCURL.appendingPathComponent("users/crossover/AppData/Local", isDirectory: true)
        let cacheDirs = [
            steamRoot.appendingPathComponent("appcache/httpcache"),
            steamRoot.appendingPathComponent("config/htmlcache"),
            steamRoot.appendingPathComponent("cefdata"),
            crossoverLocal.appendingPathComponent("Steam/htmlcache"),
            userLocal.appendingPathComponent("Steam/htmlcache"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4430"),
            userLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4147"),
            crossoverLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache"),
            crossoverLocal.appendingPathComponent("EpicGamesLauncher/Saved/webcache_4430")
        ]
        for dir in cacheDirs where fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
    }

    /// Copies macOS system TLS root certificates into the Wine prefix so Steam Store/Checkout/Login HTTPS succeeds cleanly.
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

    /// Prevents Steam downloads from stalling at 0 bytes under Wine by disabling flaky HTTP2 download paths.
    private func ensureSteamDownloadConfig(in steamDir: URL) {
        let fm = FileManager.default
        let cfgURL = steamDir.appendingPathComponent("steam_dev.cfg")
        guard fm.fileExists(atPath: steamDir.path), !fm.fileExists(atPath: cfgURL.path) else { return }
        let content = """
        @nClientDownloadEnableHTTP2PlatformLinux 0
        @fDownloadRateImprovementToAddAnotherConnection 1.0
        """
        try? content.write(to: cfgURL, atomically: true, encoding: .utf8)
    }

    /// Replaces Steam's `steamwebhelper.exe` with Strata's bundled CEF 126 wrapper (`steamwebhelper_wrapper.exe`),
    /// preserving the original binary as `steamwebhelper_real.exe`. Automatically re-applies if Steam self-updates.
    public func installSteamWebHelperWrapper(in bottle: Bottle, steamDirectory: URL? = nil) {
        let fm = FileManager.default
        let wrapperCandidates: [URL?] = [
            Bundle.main.url(forResource: "steamwebhelper_wrapper", withExtension: "exe", subdirectory: "Helpers"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Helpers/steamwebhelper_wrapper.exe")
        ]
        guard let wrapperSource = wrapperCandidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }) else {
            return
        }
        let wrapperSize = (try? fm.attributesOfItem(atPath: wrapperSource.path)[.size] as? NSNumber)?.int64Value ?? 0

        var cefRoots: [URL] = [
            bottle.driveCURL.appendingPathComponent("Program Files (x86)/Steam/bin/cef", isDirectory: true)
        ]
        if let steamDirectory {
            let customCef = steamDirectory.appendingPathComponent("bin/cef", isDirectory: true)
            if !cefRoots.contains(where: { $0.standardizedFileURL.path == customCef.standardizedFileURL.path }) {
                cefRoots.append(customCef)
            }
        }

        var targetExes: [URL] = []
        for cefRoot in cefRoots where fm.fileExists(atPath: cefRoot.path) {
            if let enumerator = fm.enumerator(at: cefRoot, includingPropertiesForKeys: nil) {
                for case let fileURL as URL in enumerator {
                    if fileURL.lastPathComponent.caseInsensitiveCompare("steamwebhelper.exe") == .orderedSame {
                        targetExes.append(fileURL)
                    }
                }
            }
        }

        for targetExe in targetExes {
            let realExe = targetExe.deletingLastPathComponent().appendingPathComponent("steamwebhelper_real.exe")
            guard fm.fileExists(atPath: targetExe.path) else { continue }

            let currentSize = (try? fm.attributesOfItem(atPath: targetExe.path)[.size] as? NSNumber)?.int64Value ?? 0
            let realSize = (try? fm.attributesOfItem(atPath: realExe.path)[.size] as? NSNumber)?.int64Value ?? 0

            // Already running the exact current wrapper and real binary is backed up
            if currentSize == wrapperSize && realSize > 500_000 {
                continue
            }

            do {
                if currentSize > 500_000 {
                    // Valve installed or updated the real steamwebhelper.exe — back it up cleanly
                    if fm.fileExists(atPath: realExe.path) {
                        try? fm.removeItem(at: realExe)
                    }
                    try fm.moveItem(at: targetExe, to: realExe)
                } else if realSize > 500_000 {
                    // Upgrading from an older Strata wrapper — keep realExe intact and replace targetExe
                    try fm.removeItem(at: targetExe)
                } else {
                    // Safety fallback: move targetExe aside if realExe isn't present
                    if fm.fileExists(atPath: realExe.path) {
                        try? fm.removeItem(at: realExe)
                    }
                    try fm.moveItem(at: targetExe, to: realExe)
                }
                try fm.copyItem(at: wrapperSource, to: targetExe)
            } catch {
                if !fm.fileExists(atPath: targetExe.path), fm.fileExists(atPath: realExe.path) {
                    try? fm.moveItem(at: realExe, to: targetExe)
                }
            }
        }
    }

    /// Reclaims memory across every Strata bottle at once.
    public func reclaimAllMemory() async {
        guard let bottles = try? loadAllBottles() else { return }
        for bottle in bottles {
            try? await reclaimMemory(for: bottle)
        }
    }

    /// Captures relative paths of `.exe` files inside `Program Files` and `Program Files (x86)`
    /// so Strata can detect newly installed Windows apps after a user runs an `.exe`/`.msi` setup.
    public func snapshotProgramExecutables(in bottle: Bottle) -> Set<String> {
        let fm = FileManager.default
        let roots = [
            bottle.driveCURL.appendingPathComponent("Program Files", isDirectory: true),
            bottle.driveCURL.appendingPathComponent("Program Files (x86)", isDirectory: true)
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
                if name.contains("unins") || name.contains("setup") || name.contains("crash") || name.contains("updater") {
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
}

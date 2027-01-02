import Foundation

/// Health report of the Strata translation stack (Rosetta 2, Wine, DXMT, DXVK-macOS, optional user D3DMetal).
public struct RuntimeStatus: Equatable, Sendable {
    public let isRosettaReady: Bool
    public let wineBinaryURL: URL?
    public let wineServerURL: URL?
    public let wineVersion: String?
    public let isDXMTInstalled: Bool
    public let isDXVKInstalled: Bool
    public let isUserD3DMetalInstalled: Bool
    public let isCrossOverEngine: Bool
    public let supportsMSync: Bool

    public init(
        isRosettaReady: Bool,
        wineBinaryURL: URL?,
        wineServerURL: URL?,
        wineVersion: String?,
        isDXMTInstalled: Bool,
        isDXVKInstalled: Bool,
        isUserD3DMetalInstalled: Bool,
        isCrossOverEngine: Bool = false,
        supportsMSync: Bool = false
    ) {
        self.isRosettaReady = isRosettaReady
        self.wineBinaryURL = wineBinaryURL
        self.wineServerURL = wineServerURL
        self.wineVersion = wineVersion
        self.isDXMTInstalled = isDXMTInstalled
        self.isDXVKInstalled = isDXVKInstalled
        self.isUserD3DMetalInstalled = isUserD3DMetalInstalled
        self.isCrossOverEngine = isCrossOverEngine
        self.supportsMSync = supportsMSync
    }

    public var isCoreReady: Bool {
        isRosettaReady && wineBinaryURL != nil && wineServerURL != nil
    }

    public var isFullyReady: Bool {
        isCoreReady && isCrossOverEngine && isDXMTInstalled && isDXVKInstalled
    }

    public var missingComponents: [String] {
        var list: [String] = []
        if !isRosettaReady { list.append("Rosetta 2") }
        if wineBinaryURL == nil || !isCrossOverEngine { list.append("Strata Self-Contained Wine 11 Engine") }
        if !isDXMTInstalled { list.append("DXMT 0.81 Metal Layer") }
        if !isDXVKInstalled { list.append("DXVK-macOS 1.10.3 (Steam/Epic UI)") }
        return list
    }
}

public enum RuntimeError: LocalizedError, Sendable {
    case wineMissing
    case rosettaRequired
    case invalidD3DMetalBundle
    case downloadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .wineMissing:
            return "Strata Engine is not set up yet. Click \"Install Automatically\" in Strata to download the Wine 11 engine, DXMT, and DXVK-macOS."
        case .rosettaRequired:
            return "Rosetta 2 is required on Apple Silicon Macs to translate x86-64 Windows apps."
        case .invalidD3DMetalBundle:
            return "The selected folder does not contain a valid D3DMetal library (libd3dshared.dylib)."
        case .downloadFailed(let component):
            return "Could not download or verify \(component). Check your internet connection and try again."
        }
    }
}

/// Discovers, verifies, and automatically installs the open-source self-contained Strata translation stack:
/// - Self-contained Wine 11.23 (with FreeType, GnuTLS, MoltenVK, GStreamer, Mono, Gecko — zero missing dylibs!)
///   * macOS 26+: winecx-gptk runtime-v4.9.1 (Wine 11.23 + CrossOver 26.3 macOS patches + MSync + DXMT 0.80 bridge)
///   * macOS 14/15 & universal fallback: Gcenx wine-devel-11.23-macos-x64 (macOS 10.15+ target, 100% self-contained)
/// - DXMT v0.80 (MIT, Direct3D 10/11 -> Metal)
/// - DXVK-macOS 1.10.3-async (Zlib, MoltenVK-compatible Direct3D 10/11 -> Vulkan -> Metal for Steam & Epic UI)
public actor RuntimeManager {
    /// Self-contained Wine 11.23 + CrossOver 26.3 macOS patches + MSync + MoltenVK 1.4.2 + FreeType + GnuTLS + GStreamer (macOS 26+).
    public static let wineCX26URL = URL(string: "https://github.com/dappermint/winecx-gptk/releases/download/runtime-v4.9.1/Libraries.tar.gz")!
    /// CrossOver 26.3-patched Wine 11.0 (LGPL, minMacOS 14.0) with winemac.so cross-process remote-layer patch + MSync (fixes M1 8GB macOS 14/15 black screen!).
    public static let wineCX14URL = URL(string: "https://github.com/gauthierpiarrette/highball-engine/releases/download/engine-wine-11.0-20260920T024505Z-0011b-lasterror-inline/engine-wine-11.0-20260920T024505Z-0011b-lasterror-inline.tar.gz")!
    /// Companion LGPL/Apache macOS frameworks (FreeType, GnuTLS, MoltenVK, GStreamer) for the macOS 14+ CrossOver 26.3 engine.
    public static let wineCX14FrameworksURL = URL(string: "https://github.com/gauthierpiarrette/highball-engine/releases/download/inputs-sikarugir-v1.0/Template-1.0.11.tar.xz")!
    /// Fallback universal Wine 11.23 (macOS 10.15+).
    public static let wineDevel11URL = URL(string: "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.23/wine-devel-11.23-macos-x64.tar.xz")!
    /// DXMT v0.81 (Direct3D 10/11 -> Metal, 400+ fixes including Unity 6 & memory optimizations).
    public static let dxmtURL = URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!
    /// MoltenVK-compatible DXVK-macOS 1.10.3-async (essential for Steam & Epic CEF UI rendering on macOS!).
    public static let dxvkMacOSURL = URL(string: "https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz")!

    private static let engineStampFile = ".strata-engine-v26"
    private static let msyncStampFile = ".strata-msync-capable"
    private static let dxvkStampFile = ".strata-dxvk-macos-v1"
    private static let dxmtStampFile = ".strata-dxmt-v081"

    private let runner: ProcessRunner
    private var cachedStatus: RuntimeStatus?

    public init(runner: ProcessRunner = ProcessRunner()) {
        self.runner = runner
    }

    /// Probes Strata's verified CrossOver-patched Wine 11 engine first, automatically upgrading plain upstream Wine engines.
    public func inspectRuntime(forceRefresh: Bool = false) async -> RuntimeStatus {
        if !forceRefresh, let cachedStatus, cachedStatus.isFullyReady {
            return cachedStatus
        }

        let fm = FileManager.default
        let hw = HardwareProfiler.detectCurrentMac()

        let candidateWineRoots: [(url: URL, requireStamp: Bool, defaultMSync: Bool)] = [
            // 1. Strata CrossOver 26.3-patched Wine 11 engine (must carry .strata-engine-v26 + .strata-msync-capable + bundled dylibs)
            (StrataPaths.wineCXDirectory, true, false),
            // 2. Bundled directly inside Strata.app/Contents/Resources/Runtime/wine
            (Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/wine"), false, true),
            // 3. Installed Wine Crossover.app (if present)
            (URL(fileURLWithPath: "/Applications/Wine Crossover.app/Contents/Resources/wine"), false, true),
            // 4. Legacy Strata Wine or system Wine (triggers automatic upgrade to CrossOver-patched Strata Wine 11)
            (StrataPaths.wineDirectory, false, false),
            (URL(fileURLWithPath: "/Applications/Wine Devel.app/Contents/Resources/wine"), false, false),
            (URL(fileURLWithPath: "/Applications/Wine Stable.app/Contents/Resources/wine"), false, false),
            (URL(fileURLWithPath: "/Applications/Wine Staging.app/Contents/Resources/wine"), false, false),
            (URL(fileURLWithPath: "/opt/homebrew"), false, false),
            (URL(fileURLWithPath: "/usr/local"), false, false)
        ]

        var foundWine: URL?
        var foundServer: URL?
        var foundVerifiedEngine = false
        var foundSupportsMSync = false
        var wineVersion: String? = nil

        for candidate in candidateWineRoots {
            let bin = candidate.url.appendingPathComponent("bin")
            let wine = bin.appendingPathComponent("wine")
            let wine64 = bin.appendingPathComponent("wine64")
            let server = bin.appendingPathComponent("wineserver")

            let pickedWine: URL?
            if fm.isExecutableFile(atPath: wine.path), fm.isExecutableFile(atPath: server.path) {
                pickedWine = wine
            } else if fm.isExecutableFile(atPath: wine64.path), fm.isExecutableFile(atPath: server.path) {
                pickedWine = wine64
            } else {
                pickedWine = nil
            }
            guard let pickedWine else { continue }

            // Require CrossOver-patched engine (.strata-msync-capable) so macOS 14/15 M1 Macs auto-upgrade off plain WineHQ
            let hasStamp = fm.fileExists(atPath: candidate.url.appendingPathComponent(Self.engineStampFile).path)
            let hasMSync = candidate.defaultMSync || fm.fileExists(atPath: candidate.url.appendingPathComponent(Self.msyncStampFile).path)
            let hasSelfContainedLibs = Self.hasBundledDylibs(in: candidate.url)

            if candidate.requireStamp {
                guard hasStamp && hasMSync && hasSelfContainedLibs else { continue }
            }

            // Execute `wine --version` to guarantee dyld & Rosetta can actually run this binary on this Mac
            if !forceRefresh, let cached = cachedStatus, cached.wineBinaryURL == pickedWine, let cachedVer = cached.wineVersion {
                foundWine = pickedWine
                foundServer = server
                wineVersion = cachedVer
                foundVerifiedEngine = candidate.requireStamp || candidate.url.path.contains("Strata.app") || candidate.url.path.contains("Wine Crossover.app")
                foundSupportsMSync = hasMSync
                break
            }

            let probeEnv = Self.probeEnvironment(forWineRoot: candidate.url)
            if let result = try? await runner.run(executableURL: pickedWine, arguments: ["--version"], environment: probeEnv),
               result.succeeded {
                let trimmed = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                foundWine = pickedWine
                foundServer = server
                wineVersion = trimmed.isEmpty ? "Wine 11" : trimmed
                foundVerifiedEngine = candidate.requireStamp || candidate.url.path.contains("Strata.app") || candidate.url.path.contains("Wine Crossover.app")
                foundSupportsMSync = hasMSync
                break
            }
        }

        let bundledDXMTDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxmt")
        let bundledDXVKDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxvk")
        let userD3DM = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external/libd3dshared.dylib")

        let dxmtReady = (Self.containsDLL("d3d11.dll", in: StrataPaths.dxmtDirectory)
                         && fm.fileExists(atPath: StrataPaths.dxmtDirectory.appendingPathComponent(Self.dxmtStampFile).path))
            || Self.containsDLL("d3d11.dll", in: bundledDXMTDir)

        // Require macOS-native DXVK (stamped .strata-dxvk-macos-v1 or bundled in Strata.app) so broken Linux DXVK 2.x is replaced
        let dxvkReady = (Self.containsDLL("d3d11.dll", in: StrataPaths.dxvkDirectory)
                         && fm.fileExists(atPath: StrataPaths.dxvkDirectory.appendingPathComponent(Self.dxvkStampFile).path))
            || Self.containsDLL("d3d11.dll", in: bundledDXVKDir)

        let status = RuntimeStatus(
            isRosettaReady: hw.isRosettaInstalled,
            wineBinaryURL: foundWine,
            wineServerURL: foundServer,
            wineVersion: wineVersion,
            isDXMTInstalled: dxmtReady,
            isDXVKInstalled: dxvkReady,
            isUserD3DMetalInstalled: fm.fileExists(atPath: userD3DM.path),
            isCrossOverEngine: foundVerifiedEngine,
            supportsMSync: foundSupportsMSync
        )
        self.cachedStatus = status
        return status
    }

    private nonisolated static func hasBundledDylibs(in wineRoot: URL) -> Bool {
        let fm = FileManager.default
        for subdir in ["lib", "frameworks"] {
            let dir = wineRoot.appendingPathComponent(subdir)
            if let items = try? fm.contentsOfDirectory(atPath: dir.path),
               items.contains(where: { $0.hasSuffix(".dylib") }) {
                return true
            }
        }
        return false
    }

    private nonisolated static func probeEnvironment(forWineRoot wineRoot: URL) -> [String: String] {
        let fm = FileManager.default
        var libPaths: [String] = []
        let frameworksDir = wineRoot.appendingPathComponent("frameworks")
        if fm.fileExists(atPath: frameworksDir.path) {
            libPaths.append(frameworksDir.path)
            libPaths.append(frameworksDir.appendingPathComponent("GStreamer.framework/Versions/1.0/lib").path)
        }
        libPaths.append(wineRoot.appendingPathComponent("lib").path)
        libPaths.append(wineRoot.appendingPathComponent("lib/external").path)
        libPaths.append("/usr/lib")

        var env: [String: String] = [
            "DYLD_FALLBACK_LIBRARY_PATH": libPaths.joined(separator: ":"),
            "WINEDEBUG": "-all"
        ]
        if fm.fileExists(atPath: frameworksDir.path) {
            env["DYLD_FALLBACK_FRAMEWORK_PATH"] = frameworksDir.path
        }
        return env
    }

    public nonisolated static func containsDLL(_ filename: String, in directory: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return false }
        let directPaths = [
            directory.appendingPathComponent("x86_64-windows/\(filename)"),
            directory.appendingPathComponent("x64/\(filename)"),
            directory.appendingPathComponent(filename)
        ]
        if directPaths.contains(where: { fm.fileExists(atPath: $0.path) }) {
            return true
        }
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil) else { return false }
        for case let url as URL in enumerator {
            if url.lastPathComponent.caseInsensitiveCompare(filename) == .orderedSame {
                return true
            }
        }
        return false
    }

    /// One-click in-app setup: installs Rosetta 2, self-contained Wine 11, DXMT 0.80, and DXVK-macOS 1.10.3.
    public func bootstrapFullRuntime(
        onProgress: (@Sendable (String, Double) -> Void)? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> RuntimeStatus {
        try StrataPaths.ensureBaseDirectoriesExist()
        var status = await inspectRuntime(forceRefresh: true)

        // 1. Rosetta 2 (required on Apple Silicon)
        if !status.isRosettaReady {
            onProgress?("Installing Rosetta 2 (Apple Silicon x64 layer)...", 0.12)
            onLog?("Installing Rosetta 2 via Apple softwareupdate...\n")
            try await installRosetta(onLog: onLog)
        } else {
            onLog?("[OK] Rosetta 2 is already installed.\n")
        }

        // 2. Download verified self-contained Wine 11 Engine, DXMT 0.80, and DXVK-macOS 1.10.3
        let needWine = status.wineBinaryURL == nil || !status.isCrossOverEngine
        let needDXMT = !status.isDXMTInstalled
        let needDXVK = !status.isDXVKInstalled

        if needWine || needDXMT || needDXVK {
            onProgress?("Downloading verified Wine 11 + Metal graphics layers...", 0.30)

            // Stop any lingering wineserver from an older/broken engine so we never hit a protocol mismatch
            await killAllWineServers()

            try await withThrowingTaskGroup(of: Void.self) { group in
                if needWine {
                    group.addTask {
                        try await self.installWineRuntime(onLog: onLog)
                    }
                }
                if needDXMT {
                    group.addTask {
                        try await self.installDXMT(onLog: onLog)
                    }
                }
                if needDXVK {
                    group.addTask {
                        try await self.installDXVKMacOS(onLog: onLog)
                    }
                }
                try await group.waitForAll()
            }

            await killAllWineServers()
        } else {
            onLog?("[OK] Self-contained Wine 11 Engine, DXMT 0.80, and DXVK-macOS 1.10.3 are ready.\n")
        }

        onProgress?("Verifying Strata Engine...", 0.92)
        status = await inspectRuntime(forceRefresh: true)
        guard status.isCoreReady else {
            throw RuntimeError.downloadFailed("Wine 11 runtime verification")
        }
        onProgress?("Strata Engine Ready (\(status.wineVersion ?? "Wine 11"))", 1.0)
        return status
    }

    /// Stops any stale `wineserver` processes across all engines to prevent protocol/MSync mismatches.
    public func killAllWineServers() async {
        _ = try? await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/pkill"),
            arguments: ["-9", "-x", "wineserver"]
        )
    }

    /// Triggers Apple's built-in non-interactive Rosetta 2 installer on Apple Silicon Macs.
    public func installRosetta(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let result = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/sbin/softwareupdate"),
            arguments: ["--install-rosetta", "--agree-to-license"],
            onOutput: onLog
        )
        guard result.succeeded else {
            throw ProcessRunnerError.nonZeroExit(
                command: "softwareupdate --install-rosetta",
                code: result.exitCode,
                stderr: result.stderr
            )
        }
    }

    /// Installs a 100% self-contained CrossOver 26.3-patched Wine 11 engine matching the user's macOS version,
    /// verifies `wine --version` executes cleanly, and falls back to universal Wine 11.23 if needed.
    private func installWineRuntime(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let macOSMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion

        // macOS 26+ (Tahoe / Golden Gate): CrossOver 26.3-patched winecx-gptk (MSync + DXMT 0.80 + MoltenVK 1.4.2)
        if macOSMajor >= 26 {
            onLog?("Detected macOS \(macOSMajor) — installing CrossOver 26.3-patched Wine 11.23 engine (MSync + Metal)...\n")
            do {
                try await downloadAndInstallWineArchive(
                    url: Self.wineCX26URL,
                    format: .gzipArchive,
                    archiveName: "Strata-WineCX-11.23.tar.gz",
                    tarFlags: ["-xzf"],
                    supportsMSync: true,
                    label: "Wine 11.23 (CrossOver 26.3 macOS)",
                    onLog: onLog
                )
                return
            } catch {
                onLog?("Primary macOS 26+ engine failed (\(error.localizedDescription)); switching to CrossOver 26.3 macOS 14+ engine...\n")
            }
        }

        // macOS 14/15 (Sonoma/Sequoia, including M1 8GB): CrossOver 26.3-patched Wine 11.0 + companion frameworks (has winemac.so cross-process fix + MSync!)
        onLog?("Installing CrossOver 26.3-patched Wine 11 engine for macOS 14+ (fixes Steam/Epic black screen on M1)...\n")
        do {
            try await installWineCX14WithFrameworks(onLog: onLog)
            return
        } catch {
            onLog?("CrossOver 26.3 macOS 14+ mirror failed (\(error.localizedDescription)); falling back to universal Wine 11.23...\n")
        }

        try await downloadAndInstallWineArchive(
            url: Self.wineDevel11URL,
            format: .xzArchive,
            archiveName: "Strata-WineDevel-11.23.tar.xz",
            tarFlags: ["-xJf"],
            supportsMSync: false,
            label: "Wine 11.23 (Universal macOS)",
            onLog: onLog
        )
    }

    private func installWineCX14WithFrameworks(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let wineArchive = StrataPaths.downloadsDirectory.appendingPathComponent("Strata-WineCX14-11.0.tar.gz")
        let fwArchive = StrataPaths.downloadsDirectory.appendingPathComponent("Strata-WineCX14-Frameworks.tar.xz")
        defer {
            try? fm.removeItem(at: wineArchive)
            try? fm.removeItem(at: fwArchive)
        }

        onLog?("Downloading CrossOver 26.3 Wine 11 + macOS Frameworks in parallel (6 streams)...\n")
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await FastDownloader.shared.download(
                    from: RuntimeManager.wineCX14URL,
                    to: wineArchive,
                    streams: 6,
                    expectedFormat: .gzipArchive
                )
            }
            group.addTask {
                try await FastDownloader.shared.download(
                    from: RuntimeManager.wineCX14FrameworksURL,
                    to: fwArchive,
                    streams: 6,
                    expectedFormat: .xzArchive
                )
            }
            try await group.waitForAll()
        }

        let stagingDir = StrataPaths.downloadsDirectory.appendingPathComponent("wine-cx14-extract-\(UUID().uuidString)", isDirectory: true)
        let fwStagingDir = StrataPaths.downloadsDirectory.appendingPathComponent("wine-cx14-fw-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fwStagingDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: stagingDir)
            try? fm.removeItem(at: fwStagingDir)
        }

        onLog?("Extracting CrossOver 26.3 Wine 11 engine & frameworks...\n")
        let wineTar = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xzf", wineArchive.path, "-C", stagingDir.path],
            onOutput: onLog
        )
        guard wineTar.succeeded, let wineRoot = findWineRoot(inside: stagingDir) else {
            throw RuntimeError.downloadFailed("CrossOver 26.3 Wine 11 extraction")
        }

        let fwTar = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xJf", fwArchive.path, "-C", fwStagingDir.path],
            onOutput: onLog
        )
        guard fwTar.succeeded else {
            throw RuntimeError.downloadFailed("CrossOver 26.3 Frameworks extraction")
        }

        // Locate Contents/Frameworks inside Template-1.0.11.app and move into <wineRoot>/frameworks
        var foundFrameworks: URL?
        let directFW = fwStagingDir.appendingPathComponent("Template-1.0.11.app/Contents/Frameworks")
        if fm.fileExists(atPath: directFW.path) {
            foundFrameworks = directFW
        } else if let enumerator = fm.enumerator(at: fwStagingDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "Frameworks" && url.deletingLastPathComponent().lastPathComponent == "Contents" {
                    foundFrameworks = url
                    break
                }
            }
        }
        guard let frameworksSource = foundFrameworks else {
            throw RuntimeError.downloadFailed("CrossOver 26.3 Frameworks layout")
        }

        let frameworksDest = wineRoot.appendingPathComponent("frameworks")
        if fm.fileExists(atPath: frameworksDest.path) {
            try fm.removeItem(at: frameworksDest)
        }
        try fm.moveItem(at: frameworksSource, to: frameworksDest)

        _ = try? await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", wineRoot.path]
        )

        let probeBin = fm.isExecutableFile(atPath: wineRoot.appendingPathComponent("bin/wine").path)
            ? wineRoot.appendingPathComponent("bin/wine")
            : wineRoot.appendingPathComponent("bin/wine64")
        let probe = try await runner.run(
            executableURL: probeBin,
            arguments: ["--version"],
            environment: Self.probeEnvironment(forWineRoot: wineRoot)
        )
        guard probe.succeeded else {
            onLog?("Engine verification failed: \(probe.stderr)\n")
            throw RuntimeError.downloadFailed("CrossOver 26.3 Wine 11 verification")
        }

        if fm.fileExists(atPath: StrataPaths.wineCXDirectory.path) {
            try fm.removeItem(at: StrataPaths.wineCXDirectory)
        }
        try fm.moveItem(at: wineRoot, to: StrataPaths.wineCXDirectory)

        try? "v29-cx14".write(
            to: StrataPaths.wineCXDirectory.appendingPathComponent(Self.engineStampFile),
            atomically: true,
            encoding: .utf8
        )
        try? "1".write(
            to: StrataPaths.wineCXDirectory.appendingPathComponent(Self.msyncStampFile),
            atomically: true,
            encoding: .utf8
        )

        onLog?("[OK] Verified CrossOver 26.3 Wine 11 (macOS 14+): \(probe.stdout.trimmingCharacters(in: .whitespacesAndNewlines))\n")
    }

    private func downloadAndInstallWineArchive(
        url: URL,
        format: ExpectedFileFormat,
        archiveName: String,
        tarFlags: [String],
        supportsMSync: Bool,
        label: String,
        onLog: (@Sendable (String) -> Void)?
    ) async throws {
        let fm = FileManager.default
        let archiveDest = StrataPaths.downloadsDirectory.appendingPathComponent(archiveName)
        defer { try? fm.removeItem(at: archiveDest) }

        onLog?("Downloading \(label) (6-stream verified)...\n")
        try await FastDownloader.shared.download(
            from: url,
            to: archiveDest,
            streams: 6,
            expectedFormat: format
        )

        let stagingDir = StrataPaths.downloadsDirectory.appendingPathComponent("wine-extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        onLog?("Extracting \(label)...\n")
        let tarResult = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: tarFlags + [archiveDest.path, "-C", stagingDir.path],
            onOutput: onLog
        )
        guard tarResult.succeeded else {
            throw RuntimeError.downloadFailed("\(label) extraction")
        }

        guard let wineRoot = findWineRoot(inside: stagingDir) else {
            throw RuntimeError.downloadFailed("\(label) binary layout")
        }

        // Remove quarantine on extracted staging tree BEFORE probing `wine --version`
        _ = try? await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", stagingDir.path]
        )

        // Verify the extracted Wine binary actually executes cleanly on this Mac!
        let probeBin = fm.isExecutableFile(atPath: wineRoot.appendingPathComponent("bin/wine").path)
            ? wineRoot.appendingPathComponent("bin/wine")
            : wineRoot.appendingPathComponent("bin/wine64")
        let probe = try await runner.run(
            executableURL: probeBin,
            arguments: ["--version"],
            environment: Self.probeEnvironment(forWineRoot: wineRoot)
        )
        guard probe.succeeded else {
            onLog?("Engine verification failed: \(probe.stderr)\n")
            throw RuntimeError.downloadFailed("\(label) binary verification")
        }

        if fm.fileExists(atPath: StrataPaths.wineCXDirectory.path) {
            try fm.removeItem(at: StrataPaths.wineCXDirectory)
        }
        try fm.moveItem(at: wineRoot, to: StrataPaths.wineCXDirectory)

        // If winecx-gptk archive also bundled Libraries/DXMT and Libraries/DXVK, copy them right into place
        let bundledDXMT = stagingDir.appendingPathComponent("Libraries/DXMT")
        if fm.fileExists(atPath: bundledDXMT.path), !fm.fileExists(atPath: StrataPaths.dxmtDirectory.appendingPathComponent(Self.dxmtStampFile).path) {
            if fm.fileExists(atPath: StrataPaths.dxmtDirectory.path) {
                try? fm.removeItem(at: StrataPaths.dxmtDirectory)
            }
            try? fm.moveItem(at: bundledDXMT, to: StrataPaths.dxmtDirectory)
            try? "ok".write(to: StrataPaths.dxmtDirectory.appendingPathComponent(Self.dxmtStampFile), atomically: true, encoding: .utf8)
        }
        let bundledDXVK = stagingDir.appendingPathComponent("Libraries/DXVK")
        if fm.fileExists(atPath: bundledDXVK.path), !fm.fileExists(atPath: StrataPaths.dxvkDirectory.appendingPathComponent(Self.dxvkStampFile).path) {
            if fm.fileExists(atPath: StrataPaths.dxvkDirectory.path) {
                try? fm.removeItem(at: StrataPaths.dxvkDirectory)
            }
            try? fm.moveItem(at: bundledDXVK, to: StrataPaths.dxvkDirectory)
            try? "ok".write(to: StrataPaths.dxvkDirectory.appendingPathComponent(Self.dxvkStampFile), atomically: true, encoding: .utf8)
        }

        try? "v26-\(label)".write(
            to: StrataPaths.wineCXDirectory.appendingPathComponent(Self.engineStampFile),
            atomically: true,
            encoding: .utf8
        )
        if supportsMSync {
            try? "1".write(
                to: StrataPaths.wineCXDirectory.appendingPathComponent(Self.msyncStampFile),
                atomically: true,
                encoding: .utf8
            )
        }

        onLog?("[OK] Verified \(label): \(probe.stdout.trimmingCharacters(in: .whitespacesAndNewlines))\n")
    }

    private func installDXMT(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let archiveDest = StrataPaths.downloadsDirectory.appendingPathComponent("dxmt-v0.81.tar.gz")
        defer { try? fm.removeItem(at: archiveDest) }

        onLog?("Downloading DXMT v0.80 (Direct3D 11 -> Metal)...\n")
        try await FastDownloader.shared.download(
            from: Self.dxmtURL,
            to: archiveDest,
            streams: 4,
            expectedFormat: .gzipArchive
        )

        if fm.fileExists(atPath: StrataPaths.dxmtDirectory.path) {
            try fm.removeItem(at: StrataPaths.dxmtDirectory)
        }
        try fm.createDirectory(at: StrataPaths.dxmtDirectory, withIntermediateDirectories: true)

        let tarResult = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xzf", archiveDest.path, "-C", StrataPaths.dxmtDirectory.path, "--strip-components=1"],
            onOutput: onLog
        )
        guard tarResult.succeeded else {
            throw RuntimeError.downloadFailed("DXMT v0.80")
        }
        try? "v0.80".write(
            to: StrataPaths.dxmtDirectory.appendingPathComponent(Self.dxmtStampFile),
            atomically: true,
            encoding: .utf8
        )
        onLog?("[OK] DXMT v0.80 installed.\n")
    }

    private func installDXVKMacOS(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let archiveDest = StrataPaths.downloadsDirectory.appendingPathComponent("dxvk-macos-1.10.3.tar.gz")
        defer { try? fm.removeItem(at: archiveDest) }

        onLog?("Downloading DXVK-macOS 1.10.3-async (MoltenVK Steam/Epic UI renderer)...\n")
        try await FastDownloader.shared.download(
            from: Self.dxvkMacOSURL,
            to: archiveDest,
            streams: 4,
            expectedFormat: .gzipArchive
        )

        if fm.fileExists(atPath: StrataPaths.dxvkDirectory.path) {
            try fm.removeItem(at: StrataPaths.dxvkDirectory)
        }
        try fm.createDirectory(at: StrataPaths.dxvkDirectory, withIntermediateDirectories: true)

        let tarResult = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xzf", archiveDest.path, "-C", StrataPaths.dxvkDirectory.path, "--strip-components=1"],
            onOutput: onLog
        )
        guard tarResult.succeeded else {
            throw RuntimeError.downloadFailed("DXVK-macOS 1.10.3")
        }
        try? "dxvk-macos-1.10.3".write(
            to: StrataPaths.dxvkDirectory.appendingPathComponent(Self.dxvkStampFile),
            atomically: true,
            encoding: .utf8
        )
        onLog?("[OK] DXVK-macOS 1.10.3-async installed.\n")
    }

    private func findWineRoot(inside directory: URL) -> URL? {
        let fm = FileManager.default
        // Direct known layout for winecx-gptk
        let directCX = directory.appendingPathComponent("Libraries/Wine")
        if fm.isExecutableFile(atPath: directCX.appendingPathComponent("bin/wine").path),
           fm.isExecutableFile(atPath: directCX.appendingPathComponent("bin/wineserver").path) {
            return directCX
        }

        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "bin" {
                let wine = url.appendingPathComponent("wine")
                let wine64 = url.appendingPathComponent("wine64")
                let server = url.appendingPathComponent("wineserver")
                if (fm.isExecutableFile(atPath: wine.path) || fm.isExecutableFile(atPath: wine64.path)),
                   fm.isExecutableFile(atPath: server.path) {
                    return url.deletingLastPathComponent()
                }
            }
        }
        return nil
    }

    /// Lets advanced users import their own locally downloaded Apple Game Porting Toolkit D3DMetal
    /// without Strata commercially redistributing Apple's binaries.
    public func importUserD3DMetal(from sourceDirectory: URL) throws {
        let fm = FileManager.default
        let expectedLib = sourceDirectory.appendingPathComponent("lib/external/libd3dshared.dylib")
        guard fm.fileExists(atPath: expectedLib.path) else {
            throw RuntimeError.invalidD3DMetalBundle
        }

        let target = StrataPaths.userD3DMetalDirectory
        if fm.fileExists(atPath: target.path) {
            try fm.removeItem(at: target)
        }
        try fm.copyItem(at: sourceDirectory, to: target)
    }
}

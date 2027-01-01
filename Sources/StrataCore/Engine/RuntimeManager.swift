import Foundation

/// Health report of the Strata translation stack (Rosetta 2, Wine, DXMT, DXVK, optional user D3DMetal).
public struct RuntimeStatus: Equatable, Sendable {
    public let isRosettaReady: Bool
    public let wineBinaryURL: URL?
    public let wineServerURL: URL?
    public let wineVersion: String?
    public let isDXMTInstalled: Bool
    public let isDXVKInstalled: Bool
    public let isUserD3DMetalInstalled: Bool
    public let isCrossOverEngine: Bool

    public init(
        isRosettaReady: Bool,
        wineBinaryURL: URL?,
        wineServerURL: URL?,
        wineVersion: String?,
        isDXMTInstalled: Bool,
        isDXVKInstalled: Bool,
        isUserD3DMetalInstalled: Bool,
        isCrossOverEngine: Bool = false
    ) {
        self.isRosettaReady = isRosettaReady
        self.wineBinaryURL = wineBinaryURL
        self.wineServerURL = wineServerURL
        self.wineVersion = wineVersion
        self.isDXMTInstalled = isDXMTInstalled
        self.isDXVKInstalled = isDXVKInstalled
        self.isUserD3DMetalInstalled = isUserD3DMetalInstalled
        self.isCrossOverEngine = isCrossOverEngine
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
        if wineBinaryURL == nil || !isCrossOverEngine { list.append("Strata CrossOver-Grade Wine Engine") }
        if !isDXMTInstalled { list.append("DXMT Metal Layer") }
        if !isDXVKInstalled { list.append("DXVK") }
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
            return "Strata Engine is not set up yet. Click \"Install Automatically\" in Strata to download the CrossOver-grade Wine engine and DXMT."
        case .rosettaRequired:
            return "Rosetta 2 is required on Apple Silicon Macs to translate x86-64 Windows apps."
        case .invalidD3DMetalBundle:
            return "The selected folder does not contain a valid D3DMetal library (libd3dshared.dylib)."
        case .downloadFailed(let component):
            return "Could not download \(component). Check your internet connection and try again."
        }
    }
}

private struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }
    let tag_name: String
    let assets: [Asset]
}

/// Discovers, verifies, and automatically installs the open-source CrossOver-grade Strata translation stack
/// (Rosetta 2, Patched CrossOver/Sikarugir Wine 11 with MSync + Metal macdrv, DXMT, and DXVK) directly inside the app.
public actor RuntimeManager {
    /// Open-source LGPL CrossOver-grade Wine 11 engine with MSync, Metal macdrv visibility, and Steam/Epic fixes built in.
    public static let crossOverEngineURL = URL(string: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir11.0_2.tar.xz")!
    public static let crossOverFallbackURL = URL(string: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineCX24.0.7_7.tar.xz")!

    private let runner: ProcessRunner
    private var cachedStatus: RuntimeStatus?

    public init(runner: ProcessRunner = ProcessRunner()) {
        self.runner = runner
    }

    /// Probes Strata's CrossOver-grade engine first, then bundled/system fallbacks.
    public func inspectRuntime(forceRefresh: Bool = false) async -> RuntimeStatus {
        if !forceRefresh, let cachedStatus, cachedStatus.isFullyReady {
            return cachedStatus
        }

        let fm = FileManager.default
        let hw = HardwareProfiler.detectCurrentMac()

        let candidateWineRoots: [(url: URL, isCX: Bool)] = [
            // 1. Strata CrossOver-grade Wine engine (MSync + winemac Metal + Steam/Epic fixes)
            (StrataPaths.wineCXDirectory, true),
            // 2. Bundled directly inside Strata.app/Contents/Resources/Runtime/wine
            (Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/wine"), true),
            // 3. Installed Wine Crossover.app (if present)
            (URL(fileURLWithPath: "/Applications/Wine Crossover.app/Contents/Resources/wine"), true),
            // 4. Legacy Strata Wine or plain Wine Stable (triggers 1-click upgrade banner to CrossOver-grade engine)
            (StrataPaths.wineDirectory, false),
            (URL(fileURLWithPath: "/Applications/Wine Stable.app/Contents/Resources/wine"), false),
            (URL(fileURLWithPath: "/Applications/Wine Devel.app/Contents/Resources/wine"), false),
            (URL(fileURLWithPath: "/Applications/Wine Staging.app/Contents/Resources/wine"), false),
            (URL(fileURLWithPath: "/opt/homebrew"), false),
            (URL(fileURLWithPath: "/usr/local"), false)
        ]

        var foundWine: URL?
        var foundServer: URL?
        var foundIsCX = false

        for candidate in candidateWineRoots {
            let bin = candidate.url.appendingPathComponent("bin")
            let wine64 = bin.appendingPathComponent("wine64")
            let wine = bin.appendingPathComponent("wine")
            let server = bin.appendingPathComponent("wineserver")

            if fm.isExecutableFile(atPath: wine64.path), fm.isExecutableFile(atPath: server.path) {
                foundWine = wine64
                foundServer = server
                foundIsCX = candidate.isCX
                break
            } else if fm.isExecutableFile(atPath: wine.path), fm.isExecutableFile(atPath: server.path) {
                foundWine = wine
                foundServer = server
                foundIsCX = candidate.isCX
                break
            }
        }

        var wineVersion: String? = (cachedStatus?.wineBinaryURL == foundWine) ? cachedStatus?.wineVersion : nil
        if let foundWine, wineVersion == nil {
            if let result = try? await runner.run(executableURL: foundWine, arguments: ["--version"]),
               result.succeeded {
                wineVersion = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        let bundledDXMTDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxmt")
        let bundledDXVKDir = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Runtime/dxvk")
        let userD3DM = StrataPaths.userD3DMetalDirectory.appendingPathComponent("lib/external/libd3dshared.dylib")

        let dxmtReady = Self.containsDLL("d3d11.dll", in: StrataPaths.dxmtDirectory)
            || Self.containsDLL("d3d11.dll", in: bundledDXMTDir)
        let dxvkReady = Self.containsDLL("d3d11.dll", in: StrataPaths.dxvkDirectory)
            || Self.containsDLL("d3d11.dll", in: bundledDXVKDir)

        let status = RuntimeStatus(
            isRosettaReady: hw.isRosettaInstalled,
            wineBinaryURL: foundWine,
            wineServerURL: foundServer,
            wineVersion: wineVersion,
            isDXMTInstalled: dxmtReady,
            isDXVKInstalled: dxvkReady,
            isUserD3DMetalInstalled: fm.fileExists(atPath: userD3DM.path),
            isCrossOverEngine: foundIsCX
        )
        self.cachedStatus = status
        return status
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

    /// One-click in-app setup: installs Rosetta 2, Wine, DXMT, and DXVK automatically using parallel multi-stream downloads.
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

        // 2. Download CrossOver-grade Wine Engine, DXMT, and DXVK concurrently using FastDownloader (6 parallel streams)
        let needWine = status.wineBinaryURL == nil || !status.isCrossOverEngine
        let needDXMT = !status.isDXMTInstalled
        let needDXVK = !status.isDXVKInstalled

        if needWine || needDXMT || needDXVK {
            onProgress?("Downloading CrossOver-Grade Strata Engine (6-stream)...", 0.35)
            try await withThrowingTaskGroup(of: Void.self) { group in
                if needWine {
                    group.addTask {
                        try await self.installWineRuntime(onLog: onLog)
                    }
                }
                if needDXMT {
                    group.addTask {
                        try await self.installGitHubTarball(
                            repo: "3Shain/dxmt",
                            assetMatcher: { $0.hasSuffix(".tar.gz") },
                            destination: StrataPaths.dxmtDirectory,
                            componentName: "DXMT",
                            onLog: onLog
                        )
                    }
                }
                if needDXVK {
                    group.addTask {
                        try await self.installGitHubTarball(
                            repo: "doitsujin/dxvk",
                            assetMatcher: { $0.contains("dxvk-") && $0.hasSuffix(".tar.gz") },
                            destination: StrataPaths.dxvkDirectory,
                            componentName: "DXVK",
                            onLog: onLog
                        )
                    }
                }
                try await group.waitForAll()
            }
        } else {
            onLog?("[OK] CrossOver-Grade Wine Engine, DXMT, and DXVK are ready.\n")
        }

        onProgress?("Strata Engine Ready", 1.0)
        status = await inspectRuntime(forceRefresh: true)
        return status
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

    /// Downloads the open-source CrossOver-grade Wine 11 macOS engine (with MSync, Metal macdrv visibility,
    /// and Steam/Epic UI fixes) using 6-stream FastDownloader.
    private func installWineRuntime(onLog: (@Sendable (String) -> Void)? = nil) async throws {
        let fm = FileManager.default
        let archiveDest = StrataPaths.downloadsDirectory.appendingPathComponent("Strata-WineCX-Engine.tar.xz")
        defer { try? fm.removeItem(at: archiveDest) }

        onLog?("Fast-downloading CrossOver-Grade Wine 11 engine (6 parallel streams)...\n")
        do {
            try await FastDownloader.shared.download(from: Self.crossOverEngineURL, to: archiveDest, streams: 6)
        } catch {
            onLog?("Primary mirror unavailable, switching to CrossOver 24.0.7 engine...\n")
            try await FastDownloader.shared.download(from: Self.crossOverFallbackURL, to: archiveDest, streams: 6)
        }

        let stagingDir = StrataPaths.downloadsDirectory.appendingPathComponent("wine-cx-extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        onLog?("Extracting CrossOver-Grade Wine engine...\n")
        let tarResult = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xf", archiveDest.path, "-C", stagingDir.path],
            onOutput: onLog
        )
        guard tarResult.succeeded else {
            throw RuntimeError.downloadFailed("CrossOver-Grade Wine extraction")
        }

        guard let wineRoot = findWineRoot(inside: stagingDir) else {
            throw RuntimeError.downloadFailed("CrossOver-Grade Wine binary layout")
        }

        if fm.fileExists(atPath: StrataPaths.wineCXDirectory.path) {
            try fm.removeItem(at: StrataPaths.wineCXDirectory)
        }
        try fm.moveItem(at: wineRoot, to: StrataPaths.wineCXDirectory)

        _ = try? await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", StrataPaths.wineCXDirectory.path]
        )
        onLog?("[OK] CrossOver-Grade Strata Wine Engine installed!\n")
    }

    private func installGitHubTarball(
        repo: String,
        assetMatcher: (String) -> Bool,
        destination: URL,
        componentName: String,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws {
        let fm = FileManager.default
        let release = try await fetchLatestGitHubRelease(repo: repo)
        guard let asset = release.assets.first(where: { assetMatcher($0.name) }),
              let downloadURL = URL(string: asset.browser_download_url) else {
            throw RuntimeError.downloadFailed(componentName)
        }

        let archiveDest = StrataPaths.downloadsDirectory.appendingPathComponent("\(componentName)-\(UUID().uuidString).tar.gz")
        defer { try? fm.removeItem(at: archiveDest) }

        onLog?("Fast-downloading \(asset.name)...\n")
        try await FastDownloader.shared.download(from: downloadURL, to: archiveDest, streams: 6)

        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        let tarResult = try await runner.run(
            executableURL: URL(fileURLWithPath: "/usr/bin/tar"),
            arguments: ["-xzf", archiveDest.path, "-C", destination.path, "--strip-components=1"],
            onOutput: onLog
        )
        guard tarResult.succeeded else {
            throw RuntimeError.downloadFailed(componentName)
        }
        onLog?("\(componentName) \(release.tag_name) installed.\n")
    }

    private func fetchLatestGitHubRelease(repo: String) async throws -> GitHubRelease {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            throw RuntimeError.downloadFailed(repo)
        }
        var request = URLRequest(url: url)
        request.setValue("Strata-macOS/1.6", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await FastDownloader.shared.data(for: request)
        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    private func findWineRoot(inside directory: URL) -> URL? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "bin" {
                let wine64 = url.appendingPathComponent("wine64")
                let wine = url.appendingPathComponent("wine")
                if fm.isExecutableFile(atPath: wine64.path) || fm.isExecutableFile(atPath: wine.path) {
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

import Foundation

public enum SteamInstallStage: String, Sendable {
    case preparingBottle = "Preparing Gaming Container"
    case downloadingInstaller = "Downloading SteamSetup.exe"
    case runningSetup = "Installing Steam"
    case finalizing = "Applying Apple Silicon Tuning"
    case completed = "Steam Installed"
}

/// Downloads the official Windows `SteamSetup.exe` (just like a user would on Windows)
/// and installs Steam into an Apple Silicon-tuned container. Requires no Steam API keys.
public actor SteamInstaller {
    public static let officialSteamSetupURL = URL(string: "https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe")!
    public static let fallbackSteamSetupURL = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
    public static let steamRelativeExePath = "Program Files (x86)/Steam/steam.exe"

    private let bottleManager: BottleManager

    public init(bottleManager: BottleManager) {
        self.bottleManager = bottleManager
    }

    /// Downloads official `SteamSetup.exe` and installs Steam inside a dedicated (or existing) Gaming container.
    public func installSteam(
        bottleName: String = "Steam",
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        onStage: (@Sendable (SteamInstallStage, Double) -> Void)? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> Bottle {
        try StrataPaths.ensureBaseDirectoriesExist()

        onStage?(.preparingBottle, 0.1)
        let cachedInstaller = StrataPaths.downloadsDirectory.appendingPathComponent("SteamSetup.exe")

        // Overlap verified downloading of SteamSetup.exe with creating/preparing the Wine container
        async let downloadTask: Void = {
            if !FastDownloader.isValidFile(at: cachedInstaller, format: .windowsPE, minBytes: 500_000) {
                try? FileManager.default.removeItem(at: cachedInstaller)
                onLog?("Fast-downloading official SteamSetup.exe...\n")
                do {
                    try await FastDownloader.shared.download(
                        from: Self.officialSteamSetupURL,
                        to: cachedInstaller,
                        streams: 4,
                        expectedFormat: .windowsPE
                    )
                } catch {
                    onLog?("Primary Steam CDN slow, switching to Fastly mirror...\n")
                    try await FastDownloader.shared.download(
                        from: Self.fallbackSteamSetupURL,
                        to: cachedInstaller,
                        streams: 4,
                        expectedFormat: .windowsPE
                    )
                }
                onLog?("Verified SteamSetup.exe.\n")
            } else {
                onLog?("Using verified cached SteamSetup.exe.\n")
            }
        }()

        let existing = try await bottleManager.loadAllBottles()
        let bottle: Bottle
        if let found = existing.first(where: { $0.name.caseInsensitiveCompare(bottleName) == .orderedSame }) {
            bottle = found
            onLog?("Using existing container \"\(bottle.name)\".\n")
        } else {
            bottle = try await bottleManager.createBottle(
                name: bottleName,
                preset: .gaming,
                hardware: hardware,
                onLog: onLog
            )
        }

        onStage?(.downloadingInstaller, 0.4)
        try await downloadTask

        // Run SteamSetup.exe silently inside the container
        onStage?(.runningSetup, 0.6)
        _ = try await bottleManager.runInstaller(
            at: cachedInstaller,
            arguments: ["/S"],
            in: bottle,
            hardware: hardware,
            onLog: onLog
        )

        // Stop any background steam.exe the NSIS installer may have spawned so the first real Launch runs with DXVK-macOS
        onStage?(.finalizing, 0.85)
        try? await bottleManager.reclaimMemory(for: bottle)

        // Detect actual installed path (Program Files (x86)/Steam vs Program Files/Steam)
        let candidatePaths = [
            "Program Files (x86)/Steam/steam.exe",
            "Program Files (x86)/Steam/Steam.exe",
            "Program Files/Steam/steam.exe",
            "Program Files/Steam/Steam.exe"
        ]
        let detectedRelPath = candidatePaths.first {
            FileManager.default.fileExists(atPath: bottle.driveCURL.appendingPathComponent($0).path)
        } ?? Self.steamRelativeExePath

        // Pin Steam cleanly (never pass -cef-disable-gpu-compositing, which leaves Steam black on macOS Wine 11!)
        var updatedBottle = bottle
        let steamLaunchArgs: [String] = hardware.tier == .compact8GB ? ["-nofriendsui"] : []

        var steamApp = WindowsApp(
            name: "Steam",
            relativeExecutablePath: detectedRelPath,
            arguments: steamLaunchArgs,
            category: .gaming,
            iconSymbol: "gamecontroller.fill",
            accentHex: "#2563EB"
        )
        if let iconURL = AppIconExtractor.extractAndCacheIcon(for: steamApp, in: updatedBottle) {
            steamApp.cachedIconPath = iconURL.path
        }

        if !updatedBottle.pinnedApps.contains(where: { $0.relativeExecutablePath.lowercased().hasSuffix("steam.exe") }) {
            updatedBottle.pinnedApps.insert(steamApp, at: 0)
        }
        try await bottleManager.save(updatedBottle)

        // Pre-apply display & download tuning right away
        try? await bottleManager.repairDisplayAndSteamCache(for: updatedBottle, hardware: hardware)

        onStage?(.completed, 1.0)
        onLog?("Steam installed and tuned for \(hardware.chipName) (\(hardware.totalMemoryGB)GB). Click Launch to sign in and download your games.\n")
        return updatedBottle
    }
}

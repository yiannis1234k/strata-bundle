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
    public static let officialSteamSetupURL = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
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

        // Overlap downloading SteamSetup.exe with creating/preparing the Wine container
        async let downloadTask: Void = {
            if !FileManager.default.fileExists(atPath: cachedInstaller.path) {
                onLog?("Fast-downloading SteamSetup.exe...\n")
                try await FastDownloader.shared.download(from: Self.officialSteamSetupURL, to: cachedInstaller, streams: 6)
                onLog?("Downloaded SteamSetup.exe.\n")
            } else {
                onLog?("Using cached SteamSetup.exe.\n")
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

        // Run SteamSetup.exe inside the container
        onStage?(.runningSetup, 0.6)
        _ = try await bottleManager.runInstaller(
            at: cachedInstaller,
            arguments: ["/S"],
            in: bottle,
            hardware: hardware,
            onLog: onLog
        )

        // Pin Steam to the container so the user can launch it directly and download games inside Steam
        onStage?(.finalizing, 0.85)
        var updatedBottle = bottle
        let steamLaunchArgs: [String] = hardware.tier == .compact8GB
            ? ["-nochatui", "-nofriendsui", "-cef-disable-gpu-compositing"]
            : []

        var steamApp = WindowsApp(
            name: "Steam",
            relativeExecutablePath: Self.steamRelativeExePath,
            arguments: steamLaunchArgs,
            category: .gaming,
            iconSymbol: "gamecontroller.fill",
            accentHex: "#2563EB"
        )
        if let iconURL = AppIconExtractor.extractAndCacheIcon(for: steamApp, in: updatedBottle) {
            steamApp.cachedIconPath = iconURL.path
        }

        if !updatedBottle.pinnedApps.contains(where: { $0.relativeExecutablePath.caseInsensitiveCompare(Self.steamRelativeExePath) == .orderedSame }) {
            updatedBottle.pinnedApps.insert(steamApp, at: 0)
        }
        try await bottleManager.save(updatedBottle)

        onStage?(.completed, 1.0)
        onLog?("Steam installed and tuned for \(hardware.chipName) (\(hardware.totalMemoryGB)GB). Launch Steam to sign in and download your games.\n")
        return updatedBottle
    }
}

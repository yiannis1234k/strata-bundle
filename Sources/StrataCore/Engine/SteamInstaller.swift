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

        // Download official SteamSetup.exe directly from Valve's public CDN
        onStage?(.downloadingInstaller, 0.3)
        let cachedInstaller = StrataPaths.downloadsDirectory.appendingPathComponent("SteamSetup.exe")
        if !FileManager.default.fileExists(atPath: cachedInstaller.path) {
            onLog?("Downloading SteamSetup.exe...\n")
            let (tempURL, response) = try await URLSession.shared.download(from: Self.officialSteamSetupURL)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            if FileManager.default.fileExists(atPath: cachedInstaller.path) {
                try FileManager.default.removeItem(at: cachedInstaller)
            }
            try FileManager.default.moveItem(at: tempURL, to: cachedInstaller)
            onLog?("Downloaded SteamSetup.exe.\n")
        } else {
            onLog?("Using cached SteamSetup.exe.\n")
        }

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

        let steamApp = WindowsApp(
            name: "Steam",
            relativeExecutablePath: Self.steamRelativeExePath,
            arguments: steamLaunchArgs,
            category: .gaming,
            iconSymbol: "gamecontroller.fill",
            accentHex: "#2563EB"
        )

        if !updatedBottle.pinnedApps.contains(where: { $0.relativeExecutablePath.caseInsensitiveCompare(Self.steamRelativeExePath) == .orderedSame }) {
            updatedBottle.pinnedApps.insert(steamApp, at: 0)
        }
        try await bottleManager.save(updatedBottle)

        onStage?(.completed, 1.0)
        onLog?("Steam installed and tuned for \(hardware.chipName) (\(hardware.totalMemoryGB)GB). Launch Steam to sign in and download your games.\n")
        return updatedBottle
    }
}

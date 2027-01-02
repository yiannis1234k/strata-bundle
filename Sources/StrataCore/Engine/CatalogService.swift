import Foundation

/// Built-in catalog of curated Windows apps spanning Gaming, Work/Business, Finance/ERP, Creative, and Utilities.
public actor CatalogService {
    private let bottleManager: BottleManager
    private let steamInstaller: SteamInstaller

    public init(bottleManager: BottleManager) {
        self.bottleManager = bottleManager
        self.steamInstaller = SteamInstaller(bottleManager: bottleManager)
    }

    public nonisolated static let builtInRecipes: [CatalogRecipe] = [
        // MARK: - Gaming
        CatalogRecipe(
            id: "steam",
            name: "Steam for Windows",
            tagline: "Download & play your Windows PC game library",
            description: "Installs the official Windows Steam client in an Apple Silicon-tuned bottle with DXMT Metal translation, MSync, and automatic Lean Mode on 8GB M-Series Macs.",
            category: .gaming,
            recommendedPreset: .gaming,
            recommendedBackend: .dxmt,
            recommendedWindowsVersion: .win10,
            minimumMemoryGB: 8,
            worksGreatOnM18GB: true,
            installerURL: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe",
            installerArguments: ["/S"],
            postInstallExecutable: "Program Files (x86)/Steam/steam.exe",
            dependencies: ["corefonts", "dxmt"],
            iconSymbol: "gamecontroller.fill",
            accentHex: "#2563EB",
            isFeatured: true,
            remoteIconURL: "https://upload.wikimedia.org/wikipedia/commons/thumb/8/83/Steam_icon_logo.svg/256px-Steam_icon_logo.svg.png"
        ),
        CatalogRecipe(
            id: "epic-games",
            name: "Epic Games Launcher",
            tagline: "Access Epic Store titles & Unreal projects",
            description: "Runs the Windows Epic Games client inside a DXMT + DXVK-macOS Windows 10 container tuned for Apple Silicon.",
            category: .gaming,
            recommendedPreset: .gaming,
            recommendedBackend: .dxmt,
            recommendedWindowsVersion: .win10,
            minimumMemoryGB: 8,
            worksGreatOnM18GB: true,
            installerURL: "https://launcher-public-service-prod06.ol.epicgames.com/launcher/api/installer/download/EpicGamesLauncherInstaller.msi",
            installerArguments: ["/qn"],
            postInstallExecutable: "Program Files/Epic Games/Launcher/Portal/Binaries/Win64/EpicGamesLauncher.exe",
            dependencies: ["dxmt", "dxvk"],
            iconSymbol: "sparkles.tv.fill",
            accentHex: "#7C3AED",
            isFeatured: false,
            remoteIconURL: "https://upload.wikimedia.org/wikipedia/commons/thumb/3/31/Epic_Games_logo.svg/256px-Epic_Games_logo.svg.png"
        ),

        // MARK: - Work & Business
        CatalogRecipe(
            id: "notepad-plus-plus",
            name: "Notepad++",
            tagline: "Fast Windows code, log, and CSV editor",
            description: "Beloved lightweight text & source editor for developers, ops teams, and analysts switching from Windows to Mac.",
            category: .productivity,
            recommendedPreset: .productivity,
            recommendedBackend: .wineD3D,
            recommendedWindowsVersion: .win11,
            minimumMemoryGB: 4,
            worksGreatOnM18GB: true,
            installerURL: "https://github.com/notepad-plus-plus/notepad-plus-plus/releases/download/v8.7.5/npp.8.7.5.Installer.x64.exe",
            installerArguments: ["/S"],
            postInstallExecutable: "Program Files/Notepad++/notepad++.exe",
            iconSymbol: "doc.plaintext.fill",
            accentHex: "#10B981",
            isFeatured: true,
            remoteIconURL: "https://upload.wikimedia.org/wikipedia/commons/thumb/6/69/Notepad%2B%2B_Logo.svg/256px-Notepad%2B%2B_Logo.svg.png"
        ),
        CatalogRecipe(
            id: "company-erp-template",
            name: "Company ERP / Legacy Desktop App",
            tagline: "Bring your own corporate .exe or .msi installer",
            description: "Creates an isolated Windows 11 Work Container with crisp 144 DPI Retina fonts, zero gaming bloat, and macOS clipboard integration—ideal for accounting, SAP GUI, Sage, and custom enterprise tools.",
            category: .finance,
            recommendedPreset: .productivity,
            recommendedBackend: .wineD3D,
            recommendedWindowsVersion: .win11,
            minimumMemoryGB: 4,
            worksGreatOnM18GB: true,
            installerURL: nil,
            installerArguments: [],
            postInstallExecutable: "",
            dependencies: ["corefonts"],
            iconSymbol: "building.2.fill",
            accentHex: "#0EA5E9",
            isFeatured: true
        ),
        CatalogRecipe(
            id: "heidisql",
            name: "HeidiSQL",
            tagline: "Windows SQL client for MariaDB, MySQL, Postgres & MSSQL",
            description: "A staple for database administrators and finance analysts who rely on HeidiSQL's fast grid editing and exports.",
            category: .finance,
            recommendedPreset: .productivity,
            recommendedBackend: .wineD3D,
            recommendedWindowsVersion: .win11,
            minimumMemoryGB: 4,
            worksGreatOnM18GB: true,
            installerURL: "https://www.heidisql.com/installers/HeidiSQL_12.8.0.6908_Setup.exe",
            installerArguments: ["/VERYSILENT"],
            postInstallExecutable: "Program Files/HeidiSQL/heidisql.exe",
            iconSymbol: "cylinder.split.1x2.fill",
            accentHex: "#F59E0B",
            isFeatured: false,
            remoteIconURL: "https://www.heidisql.com/images/heidisql-logo-256.png"
        ),

        // MARK: - Design & Utilities
        CatalogRecipe(
            id: "7zip",
            name: "7-Zip",
            tagline: "High-ratio archive manager for .7z, .rar & .zip",
            description: "Runs natively in a compact productivity container for encrypted company archives and Windows self-extracting bundles.",
            category: .utility,
            recommendedPreset: .productivity,
            recommendedBackend: .wineD3D,
            recommendedWindowsVersion: .win11,
            minimumMemoryGB: 4,
            worksGreatOnM18GB: true,
            installerURL: "https://www.7-zip.org/a/7z2409-x64.exe",
            installerArguments: ["/S"],
            postInstallExecutable: "Program Files/7-Zip/7zFM.exe",
            iconSymbol: "archivebox.fill",
            accentHex: "#64748B",
            isFeatured: false,
            remoteIconURL: "https://upload.wikimedia.org/wikipedia/commons/thumb/3/32/7-Zip_Icon.svg/256px-7-Zip_Icon.svg.png"
        ),
        CatalogRecipe(
            id: "foobar2000",
            name: "foobar2000 (Windows Plugins)",
            tagline: "Audiophile player with full Windows DSP & VST chain",
            description: "For users who need classic Windows-only foobar2000 components and tagging scripts on Apple Silicon.",
            category: .creative,
            recommendedPreset: .creative,
            recommendedBackend: .wineD3D,
            recommendedWindowsVersion: .win10,
            minimumMemoryGB: 4,
            worksGreatOnM18GB: true,
            installerURL: "https://www.foobar2000.org/files/foobar2000-x64_v2.24.1.exe",
            installerArguments: ["/S"],
            postInstallExecutable: "Program Files/foobar2000/foobar2000.exe",
            iconSymbol: "waveform.circle.fill",
            accentHex: "#EC4899",
            isFeatured: false,
            remoteIconURL: "https://upload.wikimedia.org/wikipedia/commons/thumb/3/39/Foobar2000_logo.svg/256px-Foobar2000_logo.svg.png"
        ),
        CatalogRecipe(
            id: "autodesk-cad-template",
            name: "Windows CAD / Engineering Suite",
            tagline: "Pre-tuned DXVK + MoltenVK container for 3D tools",
            description: "Bring your own installer for Windows-only architectural viewers, PCB layout tools, or CAM software with Vulkan/Metal acceleration.",
            category: .creative,
            recommendedPreset: .creative,
            recommendedBackend: .dxvk,
            recommendedWindowsVersion: .win10,
            minimumMemoryGB: 8,
            worksGreatOnM18GB: true,
            installerURL: nil,
            installerArguments: [],
            postInstallExecutable: "",
            dependencies: ["dxvk"],
            iconSymbol: "cube.transparent.fill",
            accentHex: "#14B8A6",
            isFeatured: false
        )
    ]

    /// Installs any catalog recipe in one click (delegating Steam to `SteamInstaller`).
    public func install(
        recipe: CatalogRecipe,
        customInstallerURL: URL? = nil,
        hardware: MacHardwareProfile = HardwareProfiler.detectCurrentMac(),
        onProgress: (@Sendable (String, Double) -> Void)? = nil,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> Bottle {
        if recipe.id == "steam" {
            return try await steamInstaller.installSteam(
                hardware: hardware,
                onStage: { stage, pct in onProgress?(stage.rawValue, pct) },
                onLog: onLog
            )
        }

        try StrataPaths.ensureBaseDirectoriesExist()
        onProgress?("Preparing \(recipe.name) container...", 0.15)

        var settings = BottleSettings.recommended(for: recipe.recommendedPreset, hardware: hardware)
        settings.graphicsBackend = recipe.recommendedBackend
        settings.windowsVersion = recipe.recommendedWindowsVersion
        if recipe.id == "epic-games" {
            // Epic Online Services & self-updater can deadlock under MSync on macOS Wine
            settings.syncMode = .none
        }

        // Start verified fast multi-stream download in parallel while Wine initializes the container
        async let installerDownloadTask: URL? = {
            if let customInstallerURL {
                return customInstallerURL
            } else if let urlString = recipe.installerURL, let remoteURL = URL(string: urlString) {
                let fileName = remoteURL.lastPathComponent.isEmpty ? "\(recipe.id)-setup.exe" : remoteURL.lastPathComponent
                let cached = StrataPaths.downloadsDirectory.appendingPathComponent(fileName)
                let expectedFormat: ExpectedFileFormat = fileName.lowercased().hasSuffix(".msi") ? .windowsMSI : .windowsPE
                if !FastDownloader.isValidFile(at: cached, format: expectedFormat, minBytes: 50_000) {
                    try? FileManager.default.removeItem(at: cached)
                    onLog?("Fast-downloading \(fileName) (verified multi-stream)...\n")
                    try await FastDownloader.shared.download(
                        from: remoteURL,
                        to: cached,
                        streams: 6,
                        expectedFormat: expectedFormat
                    )
                } else {
                    onLog?("Using verified cached \(fileName).\n")
                }
                return cached
            }
            return nil
        }()

        let existingBottles = try await bottleManager.loadAllBottles()
        let bottle: Bottle
        if let found = existingBottles.first(where: { $0.name.caseInsensitiveCompare(recipe.name) == .orderedSame }) {
            bottle = found
            onLog?("Using existing container \"\(bottle.name)\".\n")
        } else {
            bottle = try await bottleManager.createBottle(
                name: recipe.name,
                preset: recipe.recommendedPreset,
                hardware: hardware,
                settingsOverride: settings,
                onLog: onLog
            )
        }

        onProgress?("Downloading \(recipe.name)...", 0.45)
        let localInstaller = try await installerDownloadTask

        let beforeExes = await bottleManager.snapshotProgramExecutables(in: bottle)
        if let installer = localInstaller {
            onProgress?("Running \(recipe.name) installer...", 0.7)
            _ = try await bottleManager.runInstaller(
                at: installer,
                arguments: recipe.installerArguments,
                in: bottle,
                hardware: hardware,
                onLog: onLog
            )
        }

        var updated = bottle
        var resolvedExe = recipe.postInstallExecutable
        if !resolvedExe.isEmpty {
            let expectedURL = bottle.driveCURL.appendingPathComponent(resolvedExe)
            if !FileManager.default.fileExists(atPath: expectedURL.path) {
                // Auto-detect installed exe (e.g. EpicGamesLauncher.exe in Program Files vs Program Files (x86) or Win32 vs Win64)
                let afterExes = await bottleManager.snapshotProgramExecutables(in: bottle)
                let targetName = URL(fileURLWithPath: resolvedExe).lastPathComponent.lowercased()
                let newExes = afterExes.subtracting(beforeExes)
                if let exactMatch = afterExes.first(where: { URL(fileURLWithPath: $0).lastPathComponent.lowercased() == targetName }) {
                    resolvedExe = exactMatch
                } else if let detected = newExes.first {
                    resolvedExe = detected
                }
            }

            var app = WindowsApp(
                name: recipe.name,
                relativeExecutablePath: resolvedExe,
                arguments: recipe.launchArguments,
                category: recipe.category,
                iconSymbol: recipe.iconSymbol,
                accentHex: recipe.accentHex
            )
            if let extractedIcon = AppIconExtractor.extractAndCacheIcon(for: app, in: updated) {
                app.cachedIconPath = extractedIcon.path
            }
            if !updated.pinnedApps.contains(where: { $0.relativeExecutablePath.caseInsensitiveCompare(resolvedExe) == .orderedSame }) {
                updated.pinnedApps.insert(app, at: 0)
            }
            try await bottleManager.save(updated)
        }

        onProgress?("\(recipe.name) ready", 1.0)
        return updated
    }
}

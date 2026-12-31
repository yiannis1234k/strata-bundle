import Foundation
import Observation
import StrataCore
import AppKit

enum SidebarDestination: String, CaseIterable, Identifiable {
    case library = "Library"
    case catalog = "Discover"
    case bottles = "Containers"
    case performance = "Performance"
    case pass = "Strata Pass"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .library: return "square.grid.2x2.fill"
        case .catalog: return "sparkles"
        case .bottles: return "shippingbox.fill"
        case .performance: return "gauge.with.dots.needle.67percent"
        case .pass: return "checkmark.seal.fill"
        }
    }
}

struct InstalledAppEntry: Identifiable, Equatable {
    let app: WindowsApp
    let bottle: Bottle

    var id: String { "\(bottle.id.uuidString)-\(app.id.uuidString)" }
}

struct ActiveTaskState: Equatable {
    var title: String
    var stage: String
    var progress: Double
    var isRunning: Bool
}

@Observable
@MainActor
final class AppStore {
    // Navigation & Sheets
    var selectedDestination: SidebarDestination = .library
    var selectedBottleID: UUID?
    var searchText: String = ""
    var selectedCategory: AppCategory? = nil
    var showInstallerSheet: Bool = false
    var pendingInstallerURL: URL? = nil
    var showNewBottleSheet: Bool = false

    // Engine State
    var hardware: MacHardwareProfile
    var memory: MemoryTelemetry
    var runtimeStatus: RuntimeStatus?
    var bottles: [Bottle] = []
    var licenseStatus: LicenseStatus = .trial(daysRemaining: 14, expiresAt: Date().addingTimeInterval(14 * 86400))
    var pricing: LocalizedPricing = LocalizedPricing.forCurrentLocale()

    // Live Activity & Diagnostics
    var activeTask: ActiveTaskState?
    var consoleLog: String = ""
    var statusBanner: String?
    var errorMessage: String?

    let runtimeManager: RuntimeManager
    let bottleManager: BottleManager
    let steamInstaller: SteamInstaller
    let catalogService: CatalogService
    let licenseManager: LicenseManager

    private var telemetryTask: Task<Void, Never>?

    init() {
        let rt = RuntimeManager()
        let bm = BottleManager(runtimeManager: rt)
        self.runtimeManager = rt
        self.bottleManager = bm
        self.steamInstaller = SteamInstaller(bottleManager: bm)
        self.catalogService = CatalogService(bottleManager: bm)
        self.licenseManager = LicenseManager()
        self.hardware = HardwareProfiler.detectCurrentMac()
        self.memory = HardwareProfiler.currentMemoryTelemetry()
    }

    var allInstalledApps: [InstalledAppEntry] {
        bottles.flatMap { bottle in
            bottle.pinnedApps.map { InstalledAppEntry(app: $0, bottle: bottle) }
        }
        .sorted { ($0.app.lastLaunchedAt ?? .distantPast) > ($1.app.lastLaunchedAt ?? .distantPast) }
    }

    var filteredInstalledApps: [InstalledAppEntry] {
        allInstalledApps.filter { entry in
            let matchesCategory = selectedCategory == nil || entry.app.category == selectedCategory
            let matchesSearch = searchText.isEmpty || entry.app.name.localizedCaseInsensitiveContains(searchText)
            return matchesCategory && matchesSearch
        }
    }

    var selectedBottle: Bottle? {
        if let id = selectedBottleID, let match = bottles.first(where: { $0.id == id }) {
            return match
        }
        return bottles.first
    }

    func bootstrap() async {
        await refreshAll()
        startMemoryPolling()
    }

    func refreshAll() async {
        hardware = HardwareProfiler.detectCurrentMac()
        memory = HardwareProfiler.currentMemoryTelemetry()
        runtimeStatus = await runtimeManager.inspectRuntime()
        licenseStatus = await licenseManager.currentStatus()

        do {
            bottles = try await bottleManager.loadAllBottles()
            if selectedBottleID == nil {
                selectedBottleID = bottles.first?.id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startMemoryPolling() {
        telemetryTask?.cancel()
        telemetryTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self else { return }
                self.memory = HardwareProfiler.currentMemoryTelemetry()
            }
        }
    }

    // MARK: - Bottle Actions

    func createBottle(name: String, preset: BottlePreset) async {
        activeTask = ActiveTaskState(title: "Creating \(name)", stage: "Initializing container...", progress: 0.25, isRunning: true)
        consoleLog = ""
        do {
            let created = try await bottleManager.createBottle(
                name: name,
                preset: preset,
                hardware: hardware,
                onLog: { [weak self] line in
                    Task { @MainActor in self?.consoleLog.append(line) }
                }
            )
            await refreshAll()
            selectedBottleID = created.id
            activeTask = nil
            statusBanner = "Container \"\(created.name)\" is ready."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func updateBottle(_ bottle: Bottle) async {
        do {
            try await bottleManager.save(bottle)
            if let status = runtimeStatus, status.isCoreReady {
                try await bottleManager.applyRegistryConfiguration(for: bottle, hardware: hardware, runtime: status)
                try await bottleManager.deployGraphicsBackend(for: bottle)
            }
            await refreshAll()
            statusBanner = "Saved settings for \"\(bottle.name)\"."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteBottle(_ bottle: Bottle) async {
        do {
            try await bottleManager.delete(bottle)
            if selectedBottleID == bottle.id { selectedBottleID = nil }
            await refreshAll()
            statusBanner = "Removed container \"\(bottle.name)\"."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Catalog & Steam Installation

    func installRecipe(_ recipe: CatalogRecipe, customInstaller: URL? = nil) async {
        if recipe.installerURL == nil && customInstaller == nil {
            pendingInstallerURL = nil
            showInstallerSheet = true
            return
        }

        activeTask = ActiveTaskState(title: "Installing \(recipe.name)", stage: "Starting...", progress: 0.05, isRunning: true)
        consoleLog = ""
        do {
            let bottle = try await catalogService.install(
                recipe: recipe,
                customInstallerURL: customInstaller,
                hardware: hardware,
                onProgress: { [weak self] stage, pct in
                    Task { @MainActor in
                        self?.activeTask = ActiveTaskState(
                            title: "Installing \(recipe.name)",
                            stage: stage,
                            progress: pct,
                            isRunning: pct < 1.0
                        )
                    }
                },
                onLog: { [weak self] line in
                    Task { @MainActor in self?.consoleLog.append(line) }
                }
            )
            await refreshAll()
            selectedBottleID = bottle.id
            selectedDestination = .library
            activeTask = nil
            statusBanner = "\(recipe.name) is ready to launch."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func runCustomInstaller(fileURL: URL, bottle: Bottle, appDisplayName: String, category: AppCategory) async {
        activeTask = ActiveTaskState(title: "Installing \(appDisplayName)", stage: "Running Windows installer...", progress: 0.45, isRunning: true)
        consoleLog = ""
        do {
            let beforeExes = await bottleManager.snapshotProgramExecutables(in: bottle)
            _ = try await bottleManager.runInstaller(
                at: fileURL,
                in: bottle,
                hardware: hardware,
                onLog: { [weak self] line in
                    Task { @MainActor in self?.consoleLog.append(line) }
                }
            )

            let afterExes = await bottleManager.snapshotProgramExecutables(in: bottle)
            let newExes = afterExes.subtracting(beforeExes).sorted()

            if let primaryExe = newExes.first(where: { $0.localizedCaseInsensitiveContains(appDisplayName) }) ?? newExes.first {
                var updated = bottle
                let newApp = WindowsApp(
                    name: appDisplayName,
                    relativeExecutablePath: primaryExe,
                    category: category,
                    iconSymbol: category.iconSystemName,
                    accentHex: category == .gaming ? "#2563EB" : "#0EA5E9"
                )
                if !updated.pinnedApps.contains(where: { $0.relativeExecutablePath.caseInsensitiveCompare(primaryExe) == .orderedSame }) {
                    updated.pinnedApps.insert(newApp, at: 0)
                    try await bottleManager.save(updated)
                }
            }

            await refreshAll()
            selectedDestination = .library
            activeTask = nil
            statusBanner = "Installed \(appDisplayName) in \"\(bottle.name)\"."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - App Launch, Dock Shortcuts & RAM Reclaim

    func launch(_ entry: InstalledAppEntry) async {
        do {
            _ = try await bottleManager.launchApp(entry.app, in: entry.bottle, hardware: hardware)
            await refreshAll()
            statusBanner = "Launched \(entry.app.name)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleDockShortcut(for entry: InstalledAppEntry) async {
        do {
            var updatedBottle = entry.bottle
            guard let idx = updatedBottle.pinnedApps.firstIndex(where: { $0.id == entry.app.id }) else { return }
            if entry.app.hasDockShortcut {
                try AppLauncherGenerator.removeDockShortcut(for: entry.app)
                updatedBottle.pinnedApps[idx].hasDockShortcut = false
                statusBanner = "Removed macOS shortcut for \(entry.app.name)."
            } else {
                let url = try AppLauncherGenerator.createDockShortcut(for: entry.app, in: entry.bottle)
                updatedBottle.pinnedApps[idx].hasDockShortcut = true
                statusBanner = "Created shortcut in ~/Applications/Strata Apps/\(url.lastPathComponent)"
            }
            try await bottleManager.save(updatedBottle)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reclaimAllMemory() async {
        await bottleManager.reclaimAllMemory()
        memory = HardwareProfiler.currentMemoryTelemetry()
        statusBanner = "Stopped idle Windows background processes to free unified memory."
    }

    func setupRuntimeEngine() async {
        activeTask = ActiveTaskState(
            title: "Setting Up Strata Engine",
            stage: "Checking Rosetta 2, Wine & DXMT...",
            progress: 0.05,
            isRunning: true
        )
        consoleLog = ""
        do {
            _ = try await runtimeManager.bootstrapFullRuntime(
                onProgress: { [weak self] stage, pct in
                    Task { @MainActor in
                        self?.activeTask = ActiveTaskState(
                            title: "Setting Up Strata Engine",
                            stage: stage,
                            progress: pct,
                            isRunning: pct < 1.0
                        )
                    }
                },
                onLog: { [weak self] line in
                    Task { @MainActor in self?.consoleLog.append(line) }
                }
            )
            await refreshAll()
            activeTask = nil
            statusBanner = "Strata Engine ready (Rosetta 2 + Wine + DXMT + DXVK installed)."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func installRosetta() async {
        activeTask = ActiveTaskState(title: "Installing Rosetta 2", stage: "Downloading from Apple...", progress: 0.4, isRunning: true)
        do {
            try await runtimeManager.installRosetta { [weak self] line in
                Task { @MainActor in self?.consoleLog.append(line) }
            }
            await refreshAll()
            activeTask = nil
            statusBanner = "Rosetta 2 installed successfully."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func openDriveC(for bottle: Bottle) {
        NSWorkspace.shared.open(bottle.driveCURL)
    }

    /// Handles `strata://launch/<bottleID>/<appID>` links from generated macOS Dock shortcuts.
    func handleIncomingURL(_ url: URL) async {
        guard url.scheme == "strata", url.host == "launch" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2,
              let bottleID = UUID(uuidString: parts[0]),
              let appID = UUID(uuidString: parts[1]) else {
            return
        }
        await refreshAll()
        if let bottle = bottles.first(where: { $0.id == bottleID }),
           let app = bottle.pinnedApps.first(where: { $0.id == appID }) {
            await launch(InstalledAppEntry(app: app, bottle: bottle))
        }
    }
}

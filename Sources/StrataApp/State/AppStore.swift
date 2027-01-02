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
    case devStudio = "Dev Studio"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .library: return "square.grid.2x2.fill"
        case .catalog: return "sparkles"
        case .bottles: return "shippingbox.fill"
        case .performance: return "gauge.with.dots.needle.67percent"
        case .pass: return "checkmark.seal.fill"
        case .devStudio: return "key.viewfinder"
        case .settings: return "gearshape.fill"
        }
    }
}

enum LibraryLayoutMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case list = "List"
    var id: String { rawValue }
}

enum AppearancePreference: String, CaseIterable, Identifiable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"
    var id: String { rawValue }
}

struct UserAccountSession: Codable, Equatable {
    var displayName: String
    var email: String
    var isTrialGuest: Bool
    var signedInAt: Date

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(2)).uppercased()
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
    // Authentication & Onboarding
    var currentUser: UserAccountSession? = nil
    var isAuthenticated: Bool { currentUser != nil }

    // Navigation & Sheets
    var selectedDestination: SidebarDestination = .library
    var selectedBottleID: UUID?
    var searchText: String = ""
    var selectedCategory: AppCategory? = nil
    var libraryLayout: LibraryLayoutMode = .grid
    var favoritesOnly: Bool = false
    var showInstallerSheet: Bool = false
    var pendingInstallerURL: URL? = nil
    var showNewBottleSheet: Bool = false

    // Global App Settings (persisted to UserDefaults)
    var appearance: AppearancePreference = .system {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: "com.strata.appearance") }
    }
    var autoReclaimOnQuit: Bool = true {
        didSet { UserDefaults.standard.set(autoReclaimOnQuit, forKey: "com.strata.autoReclaimOnQuit") }
    }
    var defaultMetalHUD: Bool = false {
        didSet { UserDefaults.standard.set(defaultMetalHUD, forKey: "com.strata.defaultMetalHUD") }
    }
    var launchAtLogin: Bool = false {
        didSet { UserDefaults.standard.set(launchAtLogin, forKey: "com.strata.launchAtLogin") }
    }
    var performanceModeEnabled: Bool = false {
        didSet { UserDefaults.standard.set(performanceModeEnabled, forKey: "com.strata.performanceModeEnabled") }
    }
    var runningAppIDs: Set<UUID> = []
    var runningAppPIDs: [UUID: Int32] = [:]

    // Engine & Licensing State
    var hardware: MacHardwareProfile
    var memory: MemoryTelemetry
    var runtimeStatus: RuntimeStatus?
    var bottles: [Bottle] = []
    var licenseStatus: LicenseStatus = .trial(daysRemaining: 14, expiresAt: Date().addingTimeInterval(14 * 86400))
    var pricing: LocalizedPricing = LocalizedPricing.forCurrentLocale()
    var coupons: [StrataCoupon] = []
    var issuedDevPasses: [IssuedDevPass] = []

    // Live Activity & Diagnostics
    var activeTask: ActiveTaskState?
    var consoleLog: String = ""
    var statusBanner: String?
    var errorMessage: String?
    var lastLaunchLogURL: URL?

    let runtimeManager: RuntimeManager
    let bottleManager: BottleManager
    let steamInstaller: SteamInstaller
    let catalogService: CatalogService
    let licenseManager: LicenseManager

    private var telemetryTask: Task<Void, Never>?
    private static let sessionDefaultsKey = "com.strata.userSession"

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

        if let rawAppearance = UserDefaults.standard.string(forKey: "com.strata.appearance"),
           let savedAppearance = AppearancePreference(rawValue: rawAppearance) {
            self.appearance = savedAppearance
        }
        if UserDefaults.standard.object(forKey: "com.strata.autoReclaimOnQuit") != nil {
            self.autoReclaimOnQuit = UserDefaults.standard.bool(forKey: "com.strata.autoReclaimOnQuit")
        }
        if UserDefaults.standard.object(forKey: "com.strata.defaultMetalHUD") != nil {
            self.defaultMetalHUD = UserDefaults.standard.bool(forKey: "com.strata.defaultMetalHUD")
        }
        if UserDefaults.standard.object(forKey: "com.strata.launchAtLogin") != nil {
            self.launchAtLogin = UserDefaults.standard.bool(forKey: "com.strata.launchAtLogin")
        }
        if UserDefaults.standard.object(forKey: "com.strata.performanceModeEnabled") != nil {
            self.performanceModeEnabled = UserDefaults.standard.bool(forKey: "com.strata.performanceModeEnabled")
        } else {
            self.performanceModeEnabled = self.hardware.tier == .compact8GB
        }

        if let data = UserDefaults.standard.data(forKey: Self.sessionDefaultsKey),
           let saved = try? JSONDecoder().decode(UserAccountSession.self, from: data) {
            self.currentUser = saved
        }
    }

    // MARK: - Authentication

    func signIn(email: String, displayName: String? = nil, isTrialGuest: Bool = false) {
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let derivedName: String
        if let displayName, !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            derivedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let prefix = cleanEmail.split(separator: "@").first, !prefix.isEmpty {
            derivedName = String(prefix).capitalized
        } else {
            derivedName = "Mac User"
        }

        let session = UserAccountSession(
            displayName: derivedName,
            email: cleanEmail.isEmpty ? "trial@strata.local" : cleanEmail,
            isTrialGuest: isTrialGuest,
            signedInAt: Date()
        )
        currentUser = session
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: Self.sessionDefaultsKey)
        }
        statusBanner = isTrialGuest
            ? "Welcome to Strata — 14-day full free trial active."
            : "Signed in as \(session.displayName)."
    }

    func signOut() {
        currentUser = nil
        UserDefaults.standard.removeObject(forKey: Self.sessionDefaultsKey)
        selectedDestination = .library
    }

    // MARK: - Derived Library State

    var allInstalledApps: [InstalledAppEntry] {
        bottles.flatMap { bottle in
            bottle.pinnedApps.map { InstalledAppEntry(app: $0, bottle: bottle) }
        }
        .sorted { lhs, rhs in
            if lhs.app.isFavorite != rhs.app.isFavorite {
                return lhs.app.isFavorite
            }
            return (lhs.app.lastLaunchedAt ?? .distantPast) > (rhs.app.lastLaunchedAt ?? .distantPast)
        }
    }

    var hasSteamInstalled: Bool {
        allInstalledApps.contains { $0.app.relativeExecutablePath.lowercased().hasSuffix("steam.exe") }
    }

    var filteredInstalledApps: [InstalledAppEntry] {
        allInstalledApps.filter { entry in
            let matchesFav = !favoritesOnly || entry.app.isFavorite
            let matchesCategory = selectedCategory == nil || entry.app.category == selectedCategory
            let matchesSearch = searchText.isEmpty || entry.app.name.localizedCaseInsensitiveContains(searchText)
            return matchesFav && matchesCategory && matchesSearch
        }
    }

    var selectedBottle: Bottle? {
        if let id = selectedBottleID, let match = bottles.first(where: { $0.id == id }) {
            return match
        }
        return bottles.first
    }

    func installedEntry(for recipe: CatalogRecipe) -> InstalledAppEntry? {
        allInstalledApps.first { entry in
            if !recipe.postInstallExecutable.isEmpty,
               entry.app.relativeExecutablePath.caseInsensitiveCompare(recipe.postInstallExecutable) == .orderedSame {
                return true
            }
            let lowerExe = entry.app.relativeExecutablePath.lowercased()
            if recipe.id == "steam" && lowerExe.hasSuffix("steam.exe") {
                return true
            }
            if recipe.id == "epic-games" && lowerExe.hasSuffix("epicgameslauncher.exe") {
                return true
            }
            let cleanRecipeName = recipe.name.replacingOccurrences(of: " for Windows", with: "")
            return entry.app.name.caseInsensitiveCompare(recipe.name) == .orderedSame
                || entry.app.name.caseInsensitiveCompare(cleanRecipeName) == .orderedSame
        }
    }

    func bootstrap() async {
        await refreshAll(forceRuntimeCheck: true)
        startMemoryPolling()
        // Only pre-warm wineserver when the verified engine is fully installed, using the exact matching bottle env
        if let primary = bottles.first, runtimeStatus?.isFullyReady == true {
            let hw = hardware
            Task.detached(priority: .utility) { [bottleManager] in
                await bottleManager.warmUpServer(for: primary, hardware: hw)
            }
        }
    }

    func refreshAll(forceRuntimeCheck: Bool = false) async {
        hardware = HardwareProfiler.detectCurrentMac()
        memory = HardwareProfiler.currentMemoryTelemetry()
        runtimeStatus = await runtimeManager.inspectRuntime(forceRefresh: forceRuntimeCheck)
        licenseStatus = await licenseManager.currentStatus()
        coupons = await licenseManager.loadCoupons()
        issuedDevPasses = await licenseManager.loadIssuedDevPasses()

        do {
            bottles = try await bottleManager.loadAllBottles()
            if selectedBottleID == nil {
                selectedBottleID = bottles.first?.id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Licensing, Dev Passes & Coupons

    /// Redeems a Strata Pass key, Dev Pass (`STRATA-DEVP-...`), or coupon code. Returns an error string on failure, or `nil` on success.
    func redeemCode(_ code: String, email: String? = nil) async -> String? {
        do {
            let resolvedEmail = email ?? currentUser?.email ?? "user@strata.app"
            let result = try await licenseManager.activateKeyOrCoupon(code: code, email: resolvedEmail)
            licenseStatus = result.status
            coupons = await licenseManager.loadCoupons()
            issuedDevPasses = await licenseManager.loadIssuedDevPasses()
            statusBanner = result.message
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func issueDevPass(
        toEmail: String,
        recipientName: String,
        canIssueDevPasses: Bool,
        seats: Int,
        note: String
    ) async -> IssuedDevPass? {
        do {
            let pass = try await licenseManager.issueDevPass(
                toEmail: toEmail,
                recipientName: recipientName,
                canIssueDevPasses: canIssueDevPasses,
                seatsAllowed: seats,
                note: note,
                issuedByEmail: currentUser?.email ?? "dev@strata.app"
            )
            issuedDevPasses = await licenseManager.loadIssuedDevPasses()
            statusBanner = "Issued Dev Pass \(pass.passKey) for \(pass.recipientName) (copied to clipboard)."
            return pass
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func revokeDevPass(_ id: UUID) async {
        do {
            try await licenseManager.revokeDevPass(id: id)
            issuedDevPasses = await licenseManager.loadIssuedDevPasses()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createCoupon(_ coupon: StrataCoupon) async {
        do {
            let saved = try await licenseManager.createCoupon(coupon)
            coupons = await licenseManager.loadCoupons()
            statusBanner = "Created coupon \(saved.code) (copied to clipboard)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleCoupon(_ id: UUID) async {
        do {
            try await licenseManager.toggleCoupon(id: id)
            coupons = await licenseManager.loadCoupons()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteCoupon(_ id: UUID) async {
        do {
            try await licenseManager.deleteCoupon(id: id)
            coupons = await licenseManager.loadCoupons()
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
        if runtimeStatus?.isFullyReady != true {
            await setupRuntimeEngine()
        }
        activeTask = ActiveTaskState(title: "Creating \(name)", stage: "Initializing container...", progress: 0.25, isRunning: true)
        consoleLog = ""
        do {
            var settings = BottleSettings.recommended(for: preset, hardware: hardware)
            if performanceModeEnabled {
                settings.lowMemoryMode = true
                settings.performanceProfile = .cool8GB
                settings.steamLeanMode = preset == .gaming
                if preset != .productivity {
                    settings.retinaMode = false
                }
            }
            if defaultMetalHUD {
                settings.metalHUD = true
            }
            let created = try await bottleManager.createBottle(
                name: name,
                preset: preset,
                hardware: hardware,
                settingsOverride: settings,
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
                try await bottleManager.deployGraphicsBackend(for: bottle, runtime: status)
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

    // MARK: - Catalog & Custom .exe/.msi Installation

    func installRecipe(_ recipe: CatalogRecipe, customInstaller: URL? = nil) async {
        if recipe.installerURL == nil && customInstaller == nil {
            pendingInstallerURL = nil
            showInstallerSheet = true
            return
        }

        // Guarantee verified self-contained Wine 11 + DXMT + DXVK-macOS are ready before installing
        if runtimeStatus?.isFullyReady != true {
            await setupRuntimeEngine()
            guard runtimeStatus?.isCoreReady == true else { return }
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
            statusBanner = "\(recipe.name) is installed and ready to launch."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func runCustomInstaller(fileURL: URL, bottle: Bottle, appDisplayName: String, category: AppCategory) async {
        if runtimeStatus?.isFullyReady != true {
            await setupRuntimeEngine()
            guard runtimeStatus?.isCoreReady == true else { return }
        }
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
            let newExes = Array(afterExes.subtracting(beforeExes))

            var resolvedPrimaryExe: String? = selectPrimaryExecutable(from: newExes, appDisplayName: appDisplayName, in: bottle)

            // If no files were installed into Program Files, treat standalone .exe files as portable apps
            if resolvedPrimaryExe == nil && fileURL.pathExtension.lowercased() == "exe" {
                let safeFolder = appDisplayName
                    .replacingOccurrences(of: "[^A-Za-z0-9 ._\\-]", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let folderName = safeFolder.isEmpty ? "PortableApp" : safeFolder
                let destDir = bottle.driveCURL.appendingPathComponent("Program Files/\(folderName)", isDirectory: true)
                let destExe = destDir.appendingPathComponent(fileURL.lastPathComponent)
                try? FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: destExe.path) {
                    try? FileManager.default.removeItem(at: destExe)
                }
                if (try? FileManager.default.copyItem(at: fileURL, to: destExe)) != nil {
                    resolvedPrimaryExe = "Program Files/\(folderName)/\(fileURL.lastPathComponent)"
                }
            }

            if let primaryExe = resolvedPrimaryExe {
                var updated = bottle
                var newApp = WindowsApp(
                    name: appDisplayName,
                    relativeExecutablePath: primaryExe,
                    category: category,
                    iconSymbol: category.iconSystemName,
                    accentHex: category == .gaming ? "#2563EB" : "#0EA5E9"
                )
                if let iconURL = AppIconExtractor.extractAndCacheIcon(for: newApp, in: updated) {
                    newApp.cachedIconPath = iconURL.path
                }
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

    private func selectPrimaryExecutable(from candidates: [String], appDisplayName: String, in bottle: Bottle) -> String? {
        guard !candidates.isEmpty else { return nil }
        let noiseWords: Set<String> = [
            "installer", "install", "setup", "x64", "x86", "win64", "win32",
            "portable", "online", "offline", "stub", "exe", "msi", "latest"
        ]
        let tokens = appDisplayName
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !noiseWords.contains($0) }

        let fm = FileManager.default
        let scored = candidates.map { relPath -> (path: String, matchScore: Int, depth: Int, size: Int64) in
            let url = bottle.driveCURL.appendingPathComponent(relPath)
            let filename = url.lastPathComponent.lowercased()
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            let lowerRel = relPath.lowercased()

            var score = 0
            if tokens.contains(stem) {
                score = 3
            } else if tokens.contains(where: { filename.contains($0) }) {
                score = 2
            } else if tokens.contains(where: { lowerRel.contains($0) }) {
                score = 1
            }

            let depth = relPath.components(separatedBy: "/").count
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return (relPath, score, depth, size)
        }

        return scored.sorted { lhs, rhs in
            if lhs.matchScore != rhs.matchScore { return lhs.matchScore > rhs.matchScore }
            if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
            return lhs.size > rhs.size
        }.first?.path
    }

    // MARK: - 8GB Performance Mode, RAM Guard & Crash Diagnostics

    struct RunningHeavyApp: Identifiable, Equatable {
        let pid: Int32
        let name: String
        let bundleID: String
        let memoryMB: Int
        var id: Int32 { pid }
    }

    var heavyMacApps: [RunningHeavyApp] = []
    var activePerformanceProfile: PerformanceProfile {
        bottles.first(where: { $0.preset == .gaming })?.settings.performanceProfile
            ?? (performanceModeEnabled ? .ultra8GB : .balanced)
    }

    /// Scans running GUI Mac apps (browsers, Discord, Minecraft, etc.) and ranks the heaviest RAM users
    /// so 8GB Mac users can free 2–4 GB in 1 click before launching a game (just like Silvex's Room for the Game, but faster).
    func refreshHeavyMacApps() {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let excludedBundlePrefixes = ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver", "com.strata"]
        let guiApps = NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, app.processIdentifier != selfPID else { return false }
            let bid = (app.bundleIdentifier ?? "").lowercased()
            if excludedBundlePrefixes.contains(where: { bid.hasPrefix($0) }) { return false }
            return true
        }
        guard !guiApps.isEmpty else {
            heavyMacApps = []
            return
        }

        // Read RSS in KB for all processes in one fast /bin/ps call
        var rssByPID: [Int32: Int] = [:]
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,rss="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        if (try? proc.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if let text = String(data: data, encoding: .utf8) {
                for line in text.components(separatedBy: .newlines) {
                    let parts = line.split(whereSeparator: { $0.isWhitespace })
                    if parts.count >= 2, let pid = Int32(parts[0]), let kb = Int(parts[1]) {
                        rssByPID[pid] = kb / 1024
                    }
                }
            }
        }

        var found: [RunningHeavyApp] = []
        for app in guiApps {
            let pid = app.processIdentifier
            let mb = rssByPID[pid] ?? 0
            if mb >= 120 {
                found.append(RunningHeavyApp(
                    pid: pid,
                    name: app.localizedName ?? "App",
                    bundleID: app.bundleIdentifier ?? "",
                    memoryMB: mb
                ))
            }
        }
        heavyMacApps = found.sorted { $0.memoryMB > $1.memoryMB }
    }

    func quitHeavyMacApp(_ app: RunningHeavyApp) {
        if let running = NSRunningApplication(processIdentifier: app.pid) {
            running.terminate()
        }
        heavyMacApps.removeAll { $0.pid == app.pid }
        memory = HardwareProfiler.currentMemoryTelemetry()
        statusBanner = "Closed \(app.name) (freed ~\(app.memoryMB) MB RAM)."
    }

    func quitAllHeavyMacApps() {
        let totalMB = heavyMacApps.reduce(0) { $0 + $1.memoryMB }
        let count = heavyMacApps.count
        for app in heavyMacApps {
            NSRunningApplication(processIdentifier: app.pid)?.terminate()
        }
        heavyMacApps = []
        memory = HardwareProfiler.currentMemoryTelemetry()
        if count > 0 {
            statusBanner = "RAM Boost: closed \(count) heavy Mac app\(count == 1 ? "" : "s") (freed ~\(totalMB) MB)."
        }
    }

    /// Applies a global Performance Profile (`ultra8GB`, `cool8GB`, `balanced`, `maxFPS`) across all containers.
    func setGlobalPerformanceProfile(_ profile: PerformanceProfile) async {
        let isLowMem = (profile == .ultra8GB || profile == .cool8GB)
        performanceModeEnabled = isLowMem
        for var bottle in bottles {
            bottle.settings.performanceProfile = profile
            bottle.settings.lowMemoryMode = isLowMem
            if bottle.preset == .gaming || bottle.preset == .custom {
                bottle.settings.steamLeanMode = isLowMem
                if isLowMem {
                    bottle.settings.retinaMode = false
                }
            }
            try? await bottleManager.save(bottle)
        }
        await refreshAll()
        statusBanner = "Switched all containers to \(profile.displayName)."
    }

    /// Toggles global 8GB Performance Mode across all containers.
    func setPerformanceMode(_ enabled: Bool) async {
        await setGlobalPerformanceProfile(enabled ? .ultra8GB : .balanced)
    }

    /// Toggles Apple's native Metal Performance HUD (live FPS / GPU ms / RAM overlay) across all containers.
    func toggleGlobalMetalHUD() async {
        defaultMetalHUD.toggle()
        for var bottle in bottles {
            bottle.settings.metalHUD = defaultMetalHUD
            try? await bottleManager.save(bottle)
        }
        await refreshAll()
        statusBanner = defaultMetalHUD
            ? "Metal FPS HUD ON — relaunch your game to see live FPS, GPU ms & RAM."
            : "Metal FPS HUD OFF."
    }

    /// Switches a container's graphics backend (e.g., DXMT <-> DXVK) in 1 click and redeploys its DLLs.
    func switchGraphicsBackend(for bottle: Bottle, to backend: GraphicsBackend) async {
        var updated = bottle
        updated.settings.graphicsBackend = backend
        await updateBottle(updated)
        statusBanner = "Switched \"\(bottle.name)\" to \(backend.displayName). Quit & relaunch to apply."
    }

    /// Copies the latest Unity Player.log + Wine launch log to the clipboard for instant troubleshooting.
    func copyLatestCrashReport() async {
        guard let target = bottles.first(where: { $0.preset == .gaming }) ?? bottles.first else {
            statusBanner = "No container logs found yet."
            return
        }
        let report = await bottleManager.collectLatestCrashReport(for: target)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        statusBanner = "Copied latest Unity Player.log + Wine crash log to clipboard."
    }

    // MARK: - App Launch, Steam Sync, Favorites, Dock Shortcuts & RAM Reclaim

    func launch(_ entry: InstalledAppEntry) async {
        // Always ensure verified self-contained Wine 11 + DXMT + DXVK-macOS before launching ANY app
        if runtimeStatus?.isFullyReady != true {
            await setupRuntimeEngine()
            guard runtimeStatus?.isCoreReady == true else { return }
        }

        // In 8GB Performance Mode, stop OTHER idle containers first so macOS Unified Memory stays free for the game
        if performanceModeEnabled {
            for other in bottles where other.id != entry.bottle.id {
                let hasRunning = other.pinnedApps.contains { runningAppIDs.contains($0.id) }
                if !hasRunning {
                    try? await bottleManager.reclaimMemory(for: other)
                }
            }
            memory = HardwareProfiler.currentMemoryTelemetry()
        }

        let desktopSize: String
        if let frame = NSScreen.main?.visibleFrame {
            let w = max(1280, Int((frame.width * 0.92).rounded()))
            let h = max(760, Int((frame.height * 0.88).rounded()))
            desktopSize = "\(w)x\(h)"
        } else {
            desktopSize = "1440x900"
        }

        let launchStartedAt = Date()
        let appID = entry.app.id
        let appName = entry.app.name
        let bottle = entry.bottle
        let lowerExe = entry.app.relativeExecutablePath.lowercased()

        do {
            let result = try await bottleManager.launchApp(
                entry.app,
                in: bottle,
                hardware: hardware,
                virtualDesktopSize: desktopSize,
                onExit: { [weak self] exitCode in
                    Task { @MainActor in
                        guard let self else { return }
                        self.runningAppIDs.remove(appID)
                        self.runningAppPIDs.removeValue(forKey: appID)

                        let elapsed = Date().timeIntervalSince(launchStartedAt)
                        if exitCode != 0 && elapsed < 3.0 {
                            self.errorMessage = "\(appName) exited immediately (code \(exitCode)). Open Performance → Launch Logs to see why, or click Fix Black Screen on its container."
                        }
                        // Never run `wineserver -k` automatically in onExit: many Windows games spawn a child game
                        // process and exit their initial bootstrapper after 5–10s. Wine's wineserver exits on its own
                        // once all child Windows processes finish, or when the user clicks Quit / Reclaim Idle RAM.
                        self.memory = HardwareProfiler.currentMemoryTelemetry()
                    }
                }
            )
            lastLaunchLogURL = result.logFileURL
            runningAppIDs.insert(appID)
            runningAppPIDs[appID] = result.pid
            if result.resolvedBottle != bottle {
                await refreshAll()
            }
            let perfTag = performanceModeEnabled ? " · Performance Mode" : ""
            if lowerExe.hasSuffix("steam.exe") {
                statusBanner = "Launched Steam (DXVK-macOS UI + Fast Downloads\(perfTag))."
            } else if lowerExe.hasSuffix("epicgameslauncher.exe") {
                statusBanner = "Launched Epic Games Launcher (DXVK-macOS UI\(perfTag))."
            } else if entry.app.steamAppID != nil {
                statusBanner = "Launched \(appName) directly with \(bottle.settings.graphicsBackend.displayName)\(perfTag)."
            } else {
                statusBanner = "Launched \(appName)\(perfTag)."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func syncSteamGames() async {
        var totalAdded = 0
        for bottle in bottles {
            if let result = try? await bottleManager.syncInstalledSteamGames(in: bottle) {
                totalAdded += result.addedCount
            }
        }
        await refreshAll()
        if totalAdded > 0 {
            statusBanner = "Added \(totalAdded) installed Steam game\(totalAdded == 1 ? "" : "s") to your Library for 1-click DXMT launch."
        } else {
            statusBanner = "Steam Library is up to date. Download games inside Steam, then click Sync Steam Games to launch them directly."
        }
    }

    func quit(_ entry: InstalledAppEntry) async {
        let pid = runningAppPIDs[entry.app.id]
        runningAppIDs.remove(entry.app.id)
        runningAppPIDs.removeValue(forKey: entry.app.id)
        await bottleManager.quitApp(entry.app, in: entry.bottle, pid: pid)
        memory = HardwareProfiler.currentMemoryTelemetry()
        statusBanner = "Quit \(entry.app.name) and freed its container memory."
    }

    func toggleFavorite(for entry: InstalledAppEntry) async {
        do {
            var updatedBottle = entry.bottle
            guard let idx = updatedBottle.pinnedApps.firstIndex(where: { $0.id == entry.app.id }) else { return }
            updatedBottle.pinnedApps[idx].isFavorite.toggle()
            try await bottleManager.save(updatedBottle)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeApp(_ entry: InstalledAppEntry) async {
        do {
            var updatedBottle = entry.bottle
            updatedBottle.pinnedApps.removeAll { $0.id == entry.app.id }
            if entry.app.hasDockShortcut {
                try? AppLauncherGenerator.removeDockShortcut(for: entry.app)
            }
            try await bottleManager.save(updatedBottle)
            runningAppIDs.remove(entry.app.id)
            await refreshAll()
            statusBanner = "Removed \(entry.app.name) from Library."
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
                statusBanner = "Added \(url.lastPathComponent) to ~/Applications/Strata Apps."
            }
            try await bottleManager.save(updatedBottle)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reclaimAllMemory() async {
        await bottleManager.reclaimAllMemory()
        runningAppIDs.removeAll()
        memory = HardwareProfiler.currentMemoryTelemetry()
        statusBanner = "Stopped idle Windows background processes and freed unified memory."
    }

    func repairDisplay(for bottle: Bottle) async {
        activeTask = ActiveTaskState(title: "Repairing \(bottle.name)", stage: "Clearing GPU/Steam cache & fixing display settings...", progress: 0.5, isRunning: true)
        do {
            try await bottleManager.repairDisplayAndSteamCache(for: bottle, hardware: hardware)
            await refreshAll()
            activeTask = nil
            statusBanner = "Repaired display & Steam WebView cache for \"\(bottle.name)\"."
        } catch {
            activeTask = nil
            errorMessage = error.localizedDescription
        }
    }

    func updateApp(_ updatedApp: WindowsApp, in bottle: Bottle) async {
        do {
            var updatedBottle = bottle
            guard let idx = updatedBottle.pinnedApps.firstIndex(where: { $0.id == updatedApp.id }) else { return }
            updatedBottle.pinnedApps[idx] = updatedApp
            try await bottleManager.save(updatedBottle)
            await refreshAll()
            statusBanner = "Updated settings for \(updatedApp.name)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearDownloadCache() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: StrataPaths.downloadsDirectory, includingPropertiesForKeys: nil) {
            for item in items {
                try? fm.removeItem(at: item)
            }
        }
        statusBanner = "Cleared installer download cache."
    }

    func clearShaderCache() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: StrataPaths.shaderCacheDirectory, includingPropertiesForKeys: nil) {
            for item in items {
                try? fm.removeItem(at: item)
            }
        }
        statusBanner = "Cleared Metal/DXMT shader cache. Shaders will rebuild cleanly on next launch."
    }

    func openLaunchLogs() {
        try? StrataPaths.ensureBaseDirectoriesExist()
        if let log = lastLaunchLogURL, FileManager.default.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(StrataPaths.logsDirectory)
        }
    }

    func setupRuntimeEngine() async {
        activeTask = ActiveTaskState(
            title: "Setting Up Strata Engine",
            stage: "Checking Rosetta 2, Wine 11, DXMT & DXVK-macOS...",
            progress: 0.05,
            isRunning: true
        )
        consoleLog = ""
        do {
            let status = try await runtimeManager.bootstrapFullRuntime(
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
            await refreshAll(forceRuntimeCheck: true)
            activeTask = nil
            statusBanner = "Strata Engine ready (\(status.wineVersion ?? "Wine 11") + DXMT 0.80 + DXVK-macOS)."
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
            await refreshAll(forceRuntimeCheck: true)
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

    func openFolder(_ url: URL) {
        try? StrataPaths.ensureBaseDirectoriesExist()
        NSWorkspace.shared.open(url)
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

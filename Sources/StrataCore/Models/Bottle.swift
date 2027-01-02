import Foundation

/// Windows version advertised by a Strata bottle.
public enum WindowsVersion: String, Codable, CaseIterable, Identifiable, Sendable {
    case win11 = "win11"
    case win10 = "win10"
    case win81 = "win81"
    case win7 = "win7"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .win11: return "Windows 11 (64-bit)"
        case .win10: return "Windows 10 (64-bit)"
        case .win81: return "Windows 8.1 (64-bit)"
        case .win7: return "Windows 7 (64-bit)"
        }
    }

    public var registryProductName: String {
        switch self {
        case .win11: return "Microsoft Windows 11"
        case .win10: return "Microsoft Windows 10"
        case .win81: return "Microsoft Windows 8.1"
        case .win7: return "Microsoft Windows 7"
        }
    }

    public var registryBuildNumber: String {
        switch self {
        case .win11: return "22631"
        case .win10: return "19045"
        case .win81: return "9600"
        case .win7: return "7601"
        }
    }
}

/// Graphics translation pipeline used by a bottle.
public enum GraphicsBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Open-source Direct3D 11 → Metal translator. Best memory efficiency on 8GB M1 Macs and commercially redistributable.
    case dxmt
    /// Direct3D 9/10/11 → Vulkan → Metal via MoltenVK. Ideal for older DX9/DX10 games & productivity apps.
    case dxvk
    /// Optional user-imported Apple D3DMetal (DirectX 11/12). Never bundled commercially; user provides their own local binary.
    case d3dMetalUserSupplied
    /// Wine built-in OpenGL/Metal fallback. Ideal for lightweight business, ERP, and office utilities.
    case wineD3D

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dxmt: return "DXMT (Metal Native)"
        case .dxvk: return "DXVK + MoltenVK"
        case .d3dMetalUserSupplied: return "D3DMetal (User Runtime)"
        case .wineD3D: return "WineD3D (Productivity)"
        }
    }

    public var subtitle: String {
        switch self {
        case .dxmt: return "DirectX 11 → Metal with minimal RAM overhead (optimized for M-Series Macs, even 8GB RAM)"
        case .dxvk: return "DirectX 9/10/11 via Vulkan; great for classic games & CAD tools"
        case .d3dMetalUserSupplied: return "DirectX 12 support using your own locally imported Apple GPTK library"
        case .wineD3D: return "Ultra-lightweight compatibility for office, finance, and enterprise software"
        }
    }
}

/// Synchronization primitive between Windows threads and macOS Mach/POSIX primitives.
public enum SyncMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case msync
    case esync
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .msync: return "MSync (Fastest on macOS)"
        case .esync: return "ESync (Classic)"
        case .none: return "Standard"
        }
    }
}

/// High-level purpose of a bottle, used to pre-select optimal defaults.
public enum BottlePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case gaming
    case productivity
    case creative
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gaming: return "Gaming & Steam"
        case .productivity: return "Work & Business"
        case .creative: return "Creative & CAD"
        case .custom: return "Custom Container"
        }
    }

    public var iconSystemName: String {
        switch self {
        case .gaming: return "gamecontroller.fill"
        case .productivity: return "briefcase.fill"
        case .creative: return "paintbrush.pointed.fill"
        case .custom: return "shippingbox.fill"
        }
    }

    public var defaultBackend: GraphicsBackend {
        switch self {
        case .gaming: return .dxmt
        case .productivity: return .wineD3D
        case .creative: return .dxvk
        case .custom: return .dxmt
        }
    }

    public var defaultWindowsVersion: WindowsVersion {
        switch self {
        case .gaming: return .win10
        case .productivity: return .win11
        case .creative: return .win10
        case .custom: return .win10
        }
    }
}

/// Thermal & memory tuning profile for M-Series Macs (especially fanless / 8GB models).
public enum PerformanceProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Maximum optimization for 8GB MacBook Air / older M1 Macs: 45 FPS cap, 1x scaling, minimal GPU buffer spikes, RAM Guard.
    case ultra8GB
    /// Tuned for 8GB M-Series & MacBook Air: 60 FPS cap, 1x scaling, shader caching, aggressive RAM reclaim.
    case cool8GB
    /// Balanced smoothness & visuals for 16GB+ M-Series Macs (full shader caching).
    case balanced
    /// Uncapped FPS & native resolution for plugged-in Pro/Max/Ultra Macs.
    case maxFPS

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ultra8GB: return "Ultra-Light 8GB Boost (45 FPS / Max RAM)"
        case .cool8GB: return "8GB Smooth & Cool (60 FPS)"
        case .balanced: return "Balanced (16GB+)"
        case .maxFPS: return "Max FPS (Uncapped)"
        }
    }

    public var summary: String {
        switch self {
        case .ultra8GB: return "Maximum headroom for 8GB & fanless Macs: 1x scaling (4x fewer pixels), 45 FPS cap to eliminate heat/stutter, lean Steam, and minimal VRAM buffers."
        case .cool8GB: return "Caps games at 60 FPS with 1x scaling and persistent Metal shader cache to keep 8GB Macs smooth."
        case .balanced: return "Full native resolution with persistent Metal shader cache and balanced memory usage."
        case .maxFPS: return "Uncapped frame rate and maximum GPU throughput for plugged-in M-Series Pro/Max Macs."
        }
    }
}

/// Per-bottle tuning settings.
public struct BottleSettings: Codable, Equatable, Sendable {
    public var windowsVersion: WindowsVersion
    public var graphicsBackend: GraphicsBackend
    public var syncMode: SyncMode
    public var retinaMode: Bool
    public var dpiScale: Int
    public var metalHUD: Bool
    /// Automatically enabled on 8GB Macs: trims Steam helpers, enables MetalFX spatial scaling, and frees idle Wine processes.
    public var lowMemoryMode: Bool
    /// Auto-terminate wineserver when the last app in this bottle exits.
    public var autoReclaimRAM: Bool
    /// Launches Steam with reduced Chromium helper overhead (-nofriendsui).
    public var steamLeanMode: Bool
    /// Thermal / frame-pacing profile for less strong & 8GB Macs.
    public var performanceProfile: PerformanceProfile
    /// Optional Wine virtual desktop mode (off by default for native macOS windows like CrossOver).
    public var useVirtualDesktop: Bool
    public var customEnvironment: [String: String]

    public init(
        windowsVersion: WindowsVersion = .win10,
        graphicsBackend: GraphicsBackend = .dxmt,
        syncMode: SyncMode = .msync,
        retinaMode: Bool = false,
        dpiScale: Int = 96,
        metalHUD: Bool = false,
        lowMemoryMode: Bool = false,
        autoReclaimRAM: Bool = true,
        steamLeanMode: Bool = false,
        performanceProfile: PerformanceProfile = .balanced,
        useVirtualDesktop: Bool = false,
        customEnvironment: [String: String] = [:]
    ) {
        self.windowsVersion = windowsVersion
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.retinaMode = retinaMode
        self.dpiScale = dpiScale
        self.metalHUD = metalHUD
        self.lowMemoryMode = lowMemoryMode
        self.autoReclaimRAM = autoReclaimRAM
        self.steamLeanMode = steamLeanMode
        self.performanceProfile = performanceProfile
        self.useVirtualDesktop = useVirtualDesktop
        self.customEnvironment = customEnvironment
    }

    enum CodingKeys: String, CodingKey {
        case windowsVersion, graphicsBackend, syncMode, retinaMode, dpiScale, metalHUD
        case lowMemoryMode, autoReclaimRAM, steamLeanMode, performanceProfile, useVirtualDesktop, customEnvironment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.windowsVersion = try c.decodeIfPresent(WindowsVersion.self, forKey: .windowsVersion) ?? .win10
        self.graphicsBackend = try c.decodeIfPresent(GraphicsBackend.self, forKey: .graphicsBackend) ?? .dxmt
        self.syncMode = try c.decodeIfPresent(SyncMode.self, forKey: .syncMode) ?? .msync
        self.retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? false
        self.dpiScale = try c.decodeIfPresent(Int.self, forKey: .dpiScale) ?? 96
        self.metalHUD = try c.decodeIfPresent(Bool.self, forKey: .metalHUD) ?? false
        let lowMem = try c.decodeIfPresent(Bool.self, forKey: .lowMemoryMode) ?? false
        self.lowMemoryMode = lowMem
        self.autoReclaimRAM = try c.decodeIfPresent(Bool.self, forKey: .autoReclaimRAM) ?? true
        self.steamLeanMode = try c.decodeIfPresent(Bool.self, forKey: .steamLeanMode) ?? lowMem
        self.performanceProfile = try c.decodeIfPresent(PerformanceProfile.self, forKey: .performanceProfile) ?? (lowMem ? .cool8GB : .balanced)
        self.useVirtualDesktop = try c.decodeIfPresent(Bool.self, forKey: .useVirtualDesktop) ?? false
        self.customEnvironment = try c.decodeIfPresent([String: String].self, forKey: .customEnvironment) ?? [:]
    }

    public static func recommended(for preset: BottlePreset, hardware: MacHardwareProfile) -> BottleSettings {
        let isCompact8GB = hardware.tier == .compact8GB
        let backend: GraphicsBackend = (!hardware.isAppleSilicon && preset.defaultBackend == .dxmt)
            ? .dxvk
            : preset.defaultBackend
        return BottleSettings(
            windowsVersion: preset.defaultWindowsVersion,
            graphicsBackend: backend,
            syncMode: .msync,
            retinaMode: preset == .productivity,
            dpiScale: preset == .productivity ? 144 : 96,
            metalHUD: false,
            lowMemoryMode: isCompact8GB,
            autoReclaimRAM: true,
            steamLeanMode: isCompact8GB && preset == .gaming,
            performanceProfile: isCompact8GB ? .cool8GB : .balanced,
            useVirtualDesktop: false
        )
    }
}

/// An isolated Windows container (Wine prefix) managed by Strata.
public struct Bottle: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var preset: BottlePreset
    public var createdAt: Date
    public var lastUsedAt: Date?
    public var settings: BottleSettings
    public var pinnedApps: [WindowsApp]

    public init(
        id: UUID = UUID(),
        name: String,
        preset: BottlePreset = .custom,
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil,
        settings: BottleSettings = BottleSettings(),
        pinnedApps: [WindowsApp] = []
    ) {
        self.id = id
        self.name = name
        self.preset = preset
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.settings = settings
        self.pinnedApps = pinnedApps
    }

    /// Directory on disk holding `drive_c`, registry files, and `strata-bottle.json`.
    public var directoryURL: URL {
        StrataPaths.bottlesDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    public var driveCURL: URL {
        directoryURL.appendingPathComponent("drive_c", isDirectory: true)
    }

    public var metadataURL: URL {
        directoryURL.appendingPathComponent("strata-bottle.json")
    }
}

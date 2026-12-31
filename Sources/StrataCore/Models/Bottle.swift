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
    /// Auto-terminate wineserver 15 seconds after the last app in this bottle exits.
    public var autoReclaimRAM: Bool
    /// Launches Steam with reduced Chromium helper overhead (-nochatui -nofriendsui -cef-disable-gpu-compositing).
    public var steamLeanMode: Bool
    public var customEnvironment: [String: String]

    public init(
        windowsVersion: WindowsVersion = .win10,
        graphicsBackend: GraphicsBackend = .dxmt,
        syncMode: SyncMode = .msync,
        retinaMode: Bool = true,
        dpiScale: Int = 96,
        metalHUD: Bool = false,
        lowMemoryMode: Bool = false,
        autoReclaimRAM: Bool = true,
        steamLeanMode: Bool = false,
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
        self.customEnvironment = customEnvironment
    }

    public static func recommended(for preset: BottlePreset, hardware: MacHardwareProfile) -> BottleSettings {
        let isCompact8GB = hardware.tier == .compact8GB
        return BottleSettings(
            windowsVersion: preset.defaultWindowsVersion,
            graphicsBackend: preset.defaultBackend,
            syncMode: .msync,
            retinaMode: preset == .productivity || !isCompact8GB,
            dpiScale: preset == .productivity ? 144 : 96,
            metalHUD: false,
            lowMemoryMode: isCompact8GB,
            autoReclaimRAM: isCompact8GB,
            steamLeanMode: isCompact8GB && preset == .gaming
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

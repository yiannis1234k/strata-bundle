import Foundation

/// High-level audience category so gamers and everyday work users feel equally at home.
public enum AppCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case gaming = "Gaming"
    case productivity = "Work & Office"
    case finance = "Finance & ERP"
    case creative = "Design & CAD"
    case utility = "Utilities"

    public var id: String { rawValue }

    public var iconSystemName: String {
        switch self {
        case .gaming: return "gamecontroller.fill"
        case .productivity: return "doc.text.fill"
        case .finance: return "chart.bar.doc.horizontal.fill"
        case .creative: return "cube.transparent.fill"
        case .utility: return "wrench.and.screwdriver.fill"
        }
    }
}

/// Represents an installed Windows executable or Steam title inside a Bottle.
public struct WindowsApp: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Path inside the bottle's `drive_c`, e.g. `Program Files (x86)/Steam/steam.exe`.
    public var relativeExecutablePath: String
    public var arguments: [String]
    public var category: AppCategory
    public var iconSymbol: String
    public var accentHex: String
    /// Approximate disk footprint in megabytes (if known).
    public var sizeOnDiskMB: Int?
    public var lastLaunchedAt: Date?
    public var hasDockShortcut: Bool
    public var isFavorite: Bool
    /// Local path to the real extracted `.png`/`.ico` icon cached from the Windows `.exe`.
    public var cachedIconPath: String?
    /// Optional Steam AppID for games auto-imported from `steamapps/appmanifest_*.acf` (enables 1-click Direct DXMT Launch).
    public var steamAppID: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        relativeExecutablePath: String,
        arguments: [String] = [],
        category: AppCategory = .utility,
        iconSymbol: String = "macwindow",
        accentHex: String = "#3B82F6",
        sizeOnDiskMB: Int? = nil,
        lastLaunchedAt: Date? = nil,
        hasDockShortcut: Bool = false,
        isFavorite: Bool = false,
        cachedIconPath: String? = nil,
        steamAppID: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.relativeExecutablePath = relativeExecutablePath
        self.arguments = arguments
        self.category = category
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.sizeOnDiskMB = sizeOnDiskMB
        self.lastLaunchedAt = lastLaunchedAt
        self.hasDockShortcut = hasDockShortcut
        self.isFavorite = isFavorite
        self.cachedIconPath = cachedIconPath
        self.steamAppID = steamAppID
    }

    public func executableURL(in bottle: Bottle) -> URL {
        bottle.driveCURL.appendingPathComponent(relativeExecutablePath)
    }
}

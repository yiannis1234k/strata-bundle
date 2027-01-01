import Foundation

/// Curated 1-click recipe for installing popular Windows applications cleanly into a Strata bottle.
public struct CatalogRecipe: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let tagline: String
    public let description: String
    public let category: AppCategory
    public let recommendedPreset: BottlePreset
    public let recommendedBackend: GraphicsBackend
    public let recommendedWindowsVersion: WindowsVersion
    public let minimumMemoryGB: Int
    public let worksGreatOnM18GB: Bool
    /// Direct official vendor download URL (nil when user brings their own corporate/paid installer).
    public let installerURL: String?
    /// Silent or semi-automated arguments passed to the installer.
    public let installerArguments: [String]
    /// Expected relative path inside `drive_c` after installation.
    public let postInstallExecutable: String
    /// Default launch arguments after installation.
    public let launchArguments: [String]
    /// Optional dependencies / fonts / overrides required by the recipe.
    public let dependencies: [String]
    public let iconSymbol: String
    public let accentHex: String
    public let isFeatured: Bool
    /// Official high-resolution app icon URL displayed immediately in Discover before installation.
    public let remoteIconURL: String?

    public init(
        id: String,
        name: String,
        tagline: String,
        description: String,
        category: AppCategory,
        recommendedPreset: BottlePreset,
        recommendedBackend: GraphicsBackend,
        recommendedWindowsVersion: WindowsVersion,
        minimumMemoryGB: Int,
        worksGreatOnM18GB: Bool,
        installerURL: String?,
        installerArguments: [String],
        postInstallExecutable: String,
        launchArguments: [String] = [],
        dependencies: [String] = [],
        iconSymbol: String,
        accentHex: String,
        isFeatured: Bool = false,
        remoteIconURL: String? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.description = description
        self.category = category
        self.recommendedPreset = recommendedPreset
        self.recommendedBackend = recommendedBackend
        self.recommendedWindowsVersion = recommendedWindowsVersion
        self.minimumMemoryGB = minimumMemoryGB
        self.worksGreatOnM18GB = worksGreatOnM18GB
        self.installerURL = installerURL
        self.installerArguments = installerArguments
        self.postInstallExecutable = postInstallExecutable
        self.launchArguments = launchArguments
        self.dependencies = dependencies
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.isFeatured = isFeatured
        self.remoteIconURL = remoteIconURL
    }
}

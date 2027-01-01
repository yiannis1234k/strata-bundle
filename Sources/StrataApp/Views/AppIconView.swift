import SwiftUI
import AppKit
import StrataCore

/// Fast in-memory image cache so real Windows app icons render instantaneously at 120Hz with zero flicker.
@MainActor
final class AppIconMemoryCache {
    static let shared = AppIconMemoryCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 300
    }

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ image: NSImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }

    /// Loads a bundled real app icon from `Strata.app/Contents/Resources/CatalogIcons/<id>.png` in 0ms.
    func bundledCatalogIcon(id: String) -> NSImage? {
        let key = "catalog-\(id)"
        if let cached = image(forKey: key) { return cached }
        let candidates: [URL?] = [
            Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "CatalogIcons"),
            Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/CatalogIcons/\(id).png")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let img = NSImage(contentsOf: url) {
                set(img, forKey: key)
                return img
            }
        }
        return nil
    }

    /// Maps known installed apps (e.g. steam.exe, EpicGamesLauncher.exe) to their instant bundled icon ID.
    func matchingBundledID(for app: WindowsApp) -> String? {
        let lower = (app.name + " " + app.relativeExecutablePath).lowercased()
        if lower.contains("steam") { return "steam" }
        if lower.contains("epic") { return "epic-games" }
        if lower.contains("notepad++") { return "notepad-plus-plus" }
        if lower.contains("heidi") { return "heidisql" }
        if lower.contains("7-zip") || lower.contains("7zfm") { return "7zip" }
        if lower.contains("foobar") { return "foobar2000" }
        return nil
    }
}

/// Renders the real icon extracted directly from an installed Windows `.exe` (with instant 0ms memory,
/// disk, and bundled icon lookup), falling back cleanly to the SF Symbol badge only if no icon exists.
struct InstalledAppIconView: View {
    let app: WindowsApp
    let bottle: Bottle
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 12

    @State private var loadedImage: NSImage?

    private var cacheKey: String { "app-\(app.id.uuidString)" }

    private var immediateImage: NSImage? {
        if let loadedImage { return loadedImage }
        if let mem = AppIconMemoryCache.shared.image(forKey: cacheKey) { return mem }
        if let savedPath = app.cachedIconPath, let img = NSImage(contentsOfFile: savedPath) {
            AppIconMemoryCache.shared.set(img, forKey: cacheKey)
            return img
        }
        if let bundledID = AppIconMemoryCache.shared.matchingBundledID(for: app),
           let bundled = AppIconMemoryCache.shared.bundledCatalogIcon(id: bundledID) {
            return bundled
        }
        return nil
    }

    var body: some View {
        Group {
            if let img = immediateImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(hex: app.accentHex).gradient)
                        .frame(width: size, height: size)
                    Image(systemName: app.iconSymbol)
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .task(id: app.id) {
            if AppIconMemoryCache.shared.image(forKey: cacheKey) != nil { return }

            let appCopy = app
            let bottleCopy = bottle
            let extractedURL: URL? = await Task.detached(priority: .userInitiated) {
                AppIconExtractor.extractAndCacheIcon(for: appCopy, in: bottleCopy)
            }.value

            if let extractedURL, let img = NSImage(contentsOf: extractedURL) {
                AppIconMemoryCache.shared.set(img, forKey: cacheKey)
                loadedImage = img
            }
        }
    }
}

/// Renders the real app logo for a Discover / Marketplace recipe — loads in 0ms from bundled `CatalogIcons`
/// or local cache, with automatic remote download fallback.
struct CatalogAppIconView: View {
    let recipe: CatalogRecipe
    var size: CGFloat = 42
    var cornerRadius: CGFloat = 12

    @State private var loadedImage: NSImage?

    private var cacheKey: String { "catalog-\(recipe.id)" }

    private var immediateImage: NSImage? {
        if let loadedImage { return loadedImage }
        if let bundled = AppIconMemoryCache.shared.bundledCatalogIcon(id: recipe.id) {
            return bundled
        }
        let diskCache = StrataPaths.appIconsDirectory.appendingPathComponent("catalog-\(recipe.id).png")
        if let img = NSImage(contentsOf: diskCache) {
            AppIconMemoryCache.shared.set(img, forKey: cacheKey)
            return img
        }
        return nil
    }

    var body: some View {
        Group {
            if let img = immediateImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(hex: recipe.accentHex).gradient)
                        .frame(width: size, height: size)
                    Image(systemName: recipe.iconSymbol)
                        .font(.system(size: size * 0.45, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .task(id: recipe.id) {
            if immediateImage != nil { return }
            guard let urlStr = recipe.remoteIconURL else { return }
            if let localURL = await AppIconExtractor.fetchAndCacheRemoteIcon(id: recipe.id, urlString: urlStr),
               let img = NSImage(contentsOf: localURL) {
                AppIconMemoryCache.shared.set(img, forKey: cacheKey)
                loadedImage = img
            }
        }
    }
}

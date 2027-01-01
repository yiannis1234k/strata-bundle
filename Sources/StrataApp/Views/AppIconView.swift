import SwiftUI
import AppKit
import StrataCore

/// Fast in-memory image cache so real Windows app icons render instantaneously at 120Hz.
@MainActor
final class AppIconMemoryCache {
    static let shared = AppIconMemoryCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 250
    }

    func image(forKey key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func set(_ image: NSImage, forKey key: String) {
        cache.setObject(image, forKey: key as NSString)
    }
}

/// Renders the real icon extracted directly from an installed Windows `.exe` (with instant disk + memory caching),
/// falling back cleanly to the SF Symbol badge only if the executable contains no icon resource.
struct InstalledAppIconView: View {
    let app: WindowsApp
    let bottle: Bottle
    var size: CGFloat = 44
    var cornerRadius: CGFloat = 12

    @State private var loadedImage: NSImage?

    private var cacheKey: String { "app-\(app.id.uuidString)" }

    var body: some View {
        Group {
            if let img = loadedImage ?? AppIconMemoryCache.shared.image(forKey: cacheKey) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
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
            if let mem = AppIconMemoryCache.shared.image(forKey: cacheKey) {
                loadedImage = mem
                return
            }

            // 1. Check already-cached path on disk
            if let savedPath = app.cachedIconPath,
               let img = NSImage(contentsOfFile: savedPath) {
                AppIconMemoryCache.shared.set(img, forKey: cacheKey)
                loadedImage = img
                return
            }

            // 2. Fast background PE .exe extraction (<5ms)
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

/// Renders the real app logo for a Discover/Catalog recipe (cached locally on first load).
struct CatalogAppIconView: View {
    let recipe: CatalogRecipe
    var size: CGFloat = 42
    var cornerRadius: CGFloat = 12

    @State private var loadedImage: NSImage?

    private var cacheKey: String { "catalog-\(recipe.id)" }

    var body: some View {
        Group {
            if let img = loadedImage ?? AppIconMemoryCache.shared.image(forKey: cacheKey) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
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
            if let mem = AppIconMemoryCache.shared.image(forKey: cacheKey) {
                loadedImage = mem
                return
            }
            guard let urlStr = recipe.remoteIconURL else { return }
            if let localURL = await AppIconExtractor.fetchAndCacheRemoteIcon(id: recipe.id, urlString: urlStr),
               let img = NSImage(contentsOf: localURL) {
                AppIconMemoryCache.shared.set(img, forKey: cacheKey)
                loadedImage = img
            }
        }
    }
}

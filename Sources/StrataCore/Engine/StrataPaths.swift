import Foundation

/// Canonical filesystem layout for Strata bottles, runtimes, caches, and generated macOS Dock shortcuts.
public enum StrataPaths {
    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Strata", isDirectory: true)
    }

    public static var bottlesDirectory: URL {
        appSupportDirectory.appendingPathComponent("Bottles", isDirectory: true)
    }

    public static var runtimeDirectory: URL {
        appSupportDirectory.appendingPathComponent("Runtime", isDirectory: true)
    }

    public static var wineDirectory: URL {
        runtimeDirectory.appendingPathComponent("wine", isDirectory: true)
    }

    /// CrossOver-grade patched Wine engine (MSync + winemac Metal visibility + Steam/Epic UI fixes).
    public static var wineCXDirectory: URL {
        runtimeDirectory.appendingPathComponent("wine-cx", isDirectory: true)
    }

    public static var dxmtDirectory: URL {
        runtimeDirectory.appendingPathComponent("dxmt", isDirectory: true)
    }

    public static var dxvkDirectory: URL {
        runtimeDirectory.appendingPathComponent("dxvk", isDirectory: true)
    }

    /// Optional user-imported Apple D3DMetal directory (never redistributed by Strata).
    public static var userD3DMetalDirectory: URL {
        runtimeDirectory.appendingPathComponent("user-d3dmetal", isDirectory: true)
    }

    public static var downloadsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Downloads", isDirectory: true)
    }

    public static var logsDirectory: URL {
        appSupportDirectory.appendingPathComponent("Logs", isDirectory: true)
    }

    public static var shaderCacheDirectory: URL {
        appSupportDirectory.appendingPathComponent("ShaderCache", isDirectory: true)
    }

    public static var appIconsDirectory: URL {
        appSupportDirectory.appendingPathComponent("AppIcons", isDirectory: true)
    }

    public static var licenseFileURL: URL {
        appSupportDirectory.appendingPathComponent("license.json")
    }

    public static var trialMetadataURL: URL {
        appSupportDirectory.appendingPathComponent("trial.json")
    }

    public static var couponsFileURL: URL {
        appSupportDirectory.appendingPathComponent("coupons.json")
    }

    public static var devPassesFileURL: URL {
        appSupportDirectory.appendingPathComponent("dev-passes.json")
    }

    /// Folder where Strata creates native macOS `.app` launcher wrappers so Windows apps show up in Spotlight and the Dock.
    public static var shortcutsDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("Strata Apps", isDirectory: true)
    }

    public static func ensureBaseDirectoriesExist() throws {
        let fm = FileManager.default
        for dir in [
            appSupportDirectory,
            bottlesDirectory,
            runtimeDirectory,
            downloadsDirectory,
            logsDirectory,
            shaderCacheDirectory,
            appIconsDirectory,
            shortcutsDirectory
        ] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
    }
}

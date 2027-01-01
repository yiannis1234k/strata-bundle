import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Generates native macOS `.app` launcher bundles in `~/Applications/Strata Apps/` so any Windows app
/// or Steam game can be launched straight from Spotlight, Launchpad, or pinned to the Dock with its real icon.
public enum AppLauncherGenerator {
    public static func createDockShortcut(for app: WindowsApp, in bottle: Bottle) throws -> URL {
        try StrataPaths.ensureBaseDirectoriesExist()

        let safeName = sanitizeFilename(app.name)
        let bundleURL = StrataPaths.shortcutsDirectory.appendingPathComponent("\(safeName).app", isDirectory: true)
        let contentsURL = bundleURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSDirURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)

        let fm = FileManager.default
        if fm.fileExists(atPath: bundleURL.path) {
            try fm.removeItem(at: bundleURL)
        }
        try fm.createDirectory(at: macOSDirURL, withIntermediateDirectories: true)

        let bundleID = "com.strata.shortcut.\(app.id.uuidString.lowercased())"
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleExecutable</key>
            <string>launch</string>
            <key>CFBundleIdentifier</key>
            <string>\(bundleID)</string>
            <key>CFBundleName</key>
            <string>\(escapeXML(app.name))</string>
            <key>CFBundlePackageType</key>
            <string>APPL</string>
            <key>CFBundleShortVersionString</key>
            <string>1.0</string>
            <key>LSUIElement</key>
            <true/>
        </dict>
        </plist>
        """
        try infoPlist.write(
            to: contentsURL.appendingPathComponent("Info.plist"),
            atomically: true,
            encoding: .utf8
        )

        // Delegates back to Strata via custom URL scheme (`strata://launch/<bottleID>/<appID>`)
        let launchURL = "strata://launch/\(bottle.id.uuidString)/\(app.id.uuidString)"
        let script = """
        #!/bin/bash
        open "\(launchURL)"
        """
        let scriptURL = macOSDirURL.appendingPathComponent("launch")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        #if canImport(AppKit)
        // Stamp the real extracted Windows .exe icon onto the macOS .app shortcut for Dock & Spotlight
        let iconURL = app.cachedIconPath.map { URL(fileURLWithPath: $0) }
            ?? AppIconExtractor.extractAndCacheIcon(for: app, in: bottle)
        if let iconURL, let iconImage = NSImage(contentsOf: iconURL) {
            NSWorkspace.shared.setIcon(iconImage, forFile: bundleURL.path, options: [])
        }
        #endif

        return bundleURL
    }

    public static func removeDockShortcut(for app: WindowsApp) throws {
        let safeName = sanitizeFilename(app.name)
        let bundleURL = StrataPaths.shortcutsDirectory.appendingPathComponent("\(safeName).app", isDirectory: true)
        if FileManager.default.fileExists(atPath: bundleURL.path) {
            try FileManager.default.removeItem(at: bundleURL)
        }
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Strata App" : cleaned
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

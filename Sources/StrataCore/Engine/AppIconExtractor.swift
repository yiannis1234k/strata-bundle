import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Pure-Swift, zero-dependency Windows PE (`.exe`) icon extractor & fast disk cache.
/// Extracts the highest-resolution real icon (256x256 PNG or ICO/DIB) directly from any
/// installed Windows `.exe` in under 5ms — no Wine launch or external CLI tools required.
public enum AppIconExtractor {
    private static let rtIcon: UInt32 = 3
    private static let rtGroupIcon: UInt32 = 14

    /// Extracts and caches the real icon for an installed `WindowsApp` into `StrataPaths.appIconsDirectory`.
    /// Returns the cached file URL (`.png` or `.ico`) if found, or `nil` if no icon could be extracted.
    public static func extractAndCacheIcon(for app: WindowsApp, in bottle: Bottle) -> URL? {
        try? StrataPaths.ensureBaseDirectoriesExist()
        let cachePNG = StrataPaths.appIconsDirectory.appendingPathComponent("\(app.id.uuidString).png")
        let cacheICO = StrataPaths.appIconsDirectory.appendingPathComponent("\(app.id.uuidString).ico")

        let fm = FileManager.default
        if fm.fileExists(atPath: cachePNG.path) { return cachePNG }
        if fm.fileExists(atPath: cacheICO.path) { return cacheICO }

        let exeURL = app.executableURL(in: bottle)

        // 1. Fast pure-Swift PE .rsrc icon extraction directly from the .exe
        if fm.fileExists(atPath: exeURL.path),
           let extracted = extractIconData(fromPEFile: exeURL) {
            return saveExtractedIcon(extracted.data, isPNG: extracted.isPNG, pngURL: cachePNG, icoURL: cacheICO)
        }

        // 2. Fallback: look for a local .ico or icon .png sitting next to the .exe
        let appDir = exeURL.deletingLastPathComponent()
        if let localIconURL = findNearbyIconFile(in: appDir),
           let data = try? Data(contentsOf: localIconURL) {
            let isPNG = data.starts(with: [0x89, 0x50, 0x4E, 0x47])
            return saveExtractedIcon(data, isPNG: isPNG, pngURL: cachePNG, icoURL: cacheICO)
        }

        return nil
    }

    /// Downloads and caches a remote app icon (for Discover/Catalog recipes) using `FastDownloader`.
    public static func fetchAndCacheRemoteIcon(id: String, urlString: String) async -> URL? {
        try? StrataPaths.ensureBaseDirectoriesExist()
        let safeID = id.replacingOccurrences(of: "/", with: "-")
        let cacheFile = StrataPaths.appIconsDirectory.appendingPathComponent("catalog-\(safeID).png")
        if FileManager.default.fileExists(atPath: cacheFile.path) {
            return cacheFile
        }
        guard let url = URL(string: urlString) else { return nil }
        do {
            try await FastDownloader.shared.download(from: url, to: cacheFile, streams: 1)
            return cacheFile
        } catch {
            return nil
        }
    }

    private static func saveExtractedIcon(_ rawData: Data, isPNG: Bool, pngURL: URL, icoURL: URL) -> URL? {
        if isPNG {
            try? rawData.write(to: pngURL, options: .atomic)
            return pngURL
        }

        #if canImport(AppKit)
        // Convert ICO/DIB to clean Retina PNG via native macOS AppKit for fastest SwiftUI rendering
        if let image = NSImage(data: rawData),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: pngURL, options: .atomic)
            return pngURL
        }
        #endif

        try? rawData.write(to: icoURL, options: .atomic)
        return icoURL
    }

    private static func findNearbyIconFile(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let icoFiles = items.filter { $0.pathExtension.lowercased() == "ico" }
        if let bestICO = icoFiles.max(by: { fileSize($0) < fileSize($1) }) {
            return bestICO
        }

        let iconPNGs = items.filter {
            let name = $0.lastPathComponent.lowercased()
            return $0.pathExtension.lowercased() == "png" && (name.contains("icon") || name.contains("logo"))
        }
        return iconPNGs.max(by: { fileSize($0) < fileSize($1) })
    }

    private static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    // MARK: - Pure-Swift PE (.exe) Resource Icon Parser

    private struct SectionHeader {
        let name: String
        let virtualSize: UInt32
        let virtualAddress: UInt32
        let rawSize: UInt32
        let rawOffset: UInt32
    }

    private struct ResourceLeaf {
        let dataRVA: UInt32
        let size: UInt32
    }

    /// Reads the highest-resolution icon directly from a Windows PE32 / PE32+ executable.
    public static func extractIconData(fromPEFile url: URL) -> (data: Data, isPNG: Bool)? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]), data.count > 128 else {
            return nil
        }
        // Verify DOS MZ header
        guard readUInt16(data, at: 0) == 0x5A4D else { return nil }
        let peOffset = Int(readUInt32(data, at: 0x3C))
        guard peOffset > 0, peOffset + 24 < data.count else { return nil }
        // Verify PE\0\0 signature
        guard readUInt32(data, at: peOffset) == 0x00004550 else { return nil }

        let numberOfSections = Int(readUInt16(data, at: peOffset + 6))
        let optionalHeaderSize = Int(readUInt16(data, at: peOffset + 20))
        let sectionTableOffset = peOffset + 24 + optionalHeaderSize
        guard numberOfSections > 0, sectionTableOffset + numberOfSections * 40 <= data.count else {
            return nil
        }

        // Read DataDirectory[2] (Resource Table RVA) from Optional Header (PE32 vs PE32+)
        let optMagic = readUInt16(data, at: peOffset + 24)
        let dataDirOffset: Int
        if optMagic == 0x010B {
            dataDirOffset = peOffset + 24 + 96
        } else if optMagic == 0x020B {
            dataDirOffset = peOffset + 24 + 112
        } else {
            return nil
        }
        let resourceDirRVA = readUInt32(data, at: dataDirOffset + 2 * 8)

        var sections: [SectionHeader] = []
        for i in 0..<numberOfSections {
            let off = sectionTableOffset + i * 40
            let nameBytes = data[off..<(off + 8)]
            let name = String(bytes: nameBytes.prefix(while: { $0 != 0 }), encoding: .ascii) ?? ""
            sections.append(SectionHeader(
                name: name,
                virtualSize: readUInt32(data, at: off + 8),
                virtualAddress: readUInt32(data, at: off + 12),
                rawSize: readUInt32(data, at: off + 16),
                rawOffset: readUInt32(data, at: off + 20)
            ))
        }

        // Locate resource section via RVA or `.rsrc` name
        guard let rsrcSection = sections.first(where: {
            resourceDirRVA != 0 && resourceDirRVA >= $0.virtualAddress && resourceDirRVA < $0.virtualAddress + max($0.virtualSize, $0.rawSize)
        }) ?? sections.first(where: { $0.name == ".rsrc" }) else {
            return nil
        }

        let rsrcBaseOffset = Int(rsrcSection.rawOffset)
        guard rsrcBaseOffset < data.count else { return nil }

        // Collect all RT_ICON (type 3) entries keyed by icon ID
        var iconBlobsByID: [UInt32: Data] = [:]
        if let iconTypeDirOffset = findSubdirectory(in: data, rsrcBase: rsrcBaseOffset, dirOffset: rsrcBaseOffset, targetID: rtIcon) {
            let idEntries = listDirectoryEntries(in: data, dirOffset: iconTypeDirOffset)
            for (iconID, isSubdir, offset) in idEntries where isSubdir {
                let langEntries = listDirectoryEntries(in: data, dirOffset: rsrcBaseOffset + offset)
                if let (_, isLangSub, leafOff) = langEntries.first, !isLangSub,
                   let leaf = readResourceLeaf(in: data, at: rsrcBaseOffset + leafOff),
                   let fileOff = rvaToFileOffset(leaf.dataRVA, sections: sections),
                   fileOff + Int(leaf.size) <= data.count {
                    iconBlobsByID[iconID] = data[fileOff..<(fileOff + Int(leaf.size))]
                }
            }
        }

        guard !iconBlobsByID.isEmpty else { return nil }

        // Inspect RT_GROUP_ICON (type 14) to pick the best icon dimensions & bit depth
        var bestEntryData: Data?
        var bestScore = -1
        var bestWidth: UInt8 = 0
        var bestHeight: UInt8 = 0
        var bestColorCount: UInt8 = 0
        var bestPlanes: UInt16 = 1
        var bestBitCount: UInt16 = 32

        if let groupTypeDirOffset = findSubdirectory(in: data, rsrcBase: rsrcBaseOffset, dirOffset: rsrcBaseOffset, targetID: rtGroupIcon) {
            let groupIDs = listDirectoryEntries(in: data, dirOffset: groupTypeDirOffset)
            if let (_, isSub, groupOff) = groupIDs.first, isSub {
                let langEntries = listDirectoryEntries(in: data, dirOffset: rsrcBaseOffset + groupOff)
                if let (_, isLangSub, leafOff) = langEntries.first, !isLangSub,
                   let leaf = readResourceLeaf(in: data, at: rsrcBaseOffset + leafOff),
                   let fileOff = rvaToFileOffset(leaf.dataRVA, sections: sections),
                   fileOff + 6 <= data.count {
                    let count = Int(readUInt16(data, at: fileOff + 4))
                    for idx in 0..<count {
                        let eOff = fileOff + 6 + idx * 14
                        guard eOff + 14 <= data.count else { break }
                        let w = data[eOff]
                        let h = data[eOff + 1]
                        let colors = data[eOff + 2]
                        let planes = readUInt16(data, at: eOff + 4)
                        let bpp = readUInt16(data, at: eOff + 6)
                        let resID = UInt32(readUInt16(data, at: eOff + 12))

                        guard let blob = iconBlobsByID[resID] else { continue }
                        let dim = (w == 0 ? 256 : Int(w))
                        let isPNG = blob.starts(with: [0x89, 0x50, 0x4E, 0x47])
                        let score = dim * 1000 + Int(bpp) * 10 + (isPNG ? 50000 : 0)
                        if score > bestScore {
                            bestScore = score
                            bestEntryData = blob
                            bestWidth = w
                            bestHeight = h
                            bestColorCount = colors
                            bestPlanes = planes
                            bestBitCount = bpp
                        }
                    }
                }
            }
        }

        // Fallback if no RT_GROUP_ICON was present: pick the largest icon blob
        if bestEntryData == nil {
            bestEntryData = iconBlobsByID.values.max(by: { $0.count < $1.count })
        }

        guard let iconPayload = bestEntryData, !iconPayload.isEmpty else { return nil }

        // If the icon resource is already a PNG (standard for all modern 256x256 Windows icons), return directly!
        if iconPayload.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            return (Data(iconPayload), true)
        }

        // Otherwise wrap the DIB payload in a valid single-image `.ico` container that macOS decodes natively
        var ico = Data(capacity: 22 + iconPayload.count)
        appendUInt16(&ico, 0)      // Reserved
        appendUInt16(&ico, 1)      // Type 1 = ICO
        appendUInt16(&ico, 1)      // Count = 1 image
        ico.append(bestWidth)
        ico.append(bestHeight)
        ico.append(bestColorCount)
        ico.append(0)              // Reserved
        appendUInt16(&ico, bestPlanes)
        appendUInt16(&ico, bestBitCount)
        appendUInt32(&ico, UInt32(iconPayload.count))
        appendUInt32(&ico, 22)     // Data offset immediately after 6 + 16 header bytes
        ico.append(iconPayload)
        return (ico, false)
    }

    private static func findSubdirectory(in data: Data, rsrcBase: Int, dirOffset: Int, targetID: UInt32) -> Int? {
        for (id, isSubdir, offset) in listDirectoryEntries(in: data, dirOffset: dirOffset) {
            if isSubdir && id == targetID {
                return rsrcBase + offset
            }
        }
        return nil
    }

    private static func listDirectoryEntries(in data: Data, dirOffset: Int) -> [(id: UInt32, isSubdir: Bool, offset: Int)] {
        guard dirOffset >= 0, dirOffset + 16 <= data.count else { return [] }
        let namedCount = Int(readUInt16(data, at: dirOffset + 12))
        let idCount = Int(readUInt16(data, at: dirOffset + 14))
        let total = namedCount + idCount
        var result: [(UInt32, Bool, Int)] = []
        for i in 0..<total {
            let entryOff = dirOffset + 16 + i * 8
            guard entryOff + 8 <= data.count else { break }
            let nameOrID = readUInt32(data, at: entryOff)
            let offsetToData = readUInt32(data, at: entryOff + 4)
            let isSubdir = (offsetToData & 0x80000000) != 0
            let cleanOffset = Int(offsetToData & 0x7FFFFFFF)
            result.append((nameOrID, isSubdir, cleanOffset))
        }
        return result
    }

    private static func readResourceLeaf(in data: Data, at offset: Int) -> ResourceLeaf? {
        guard offset >= 0, offset + 16 <= data.count else { return nil }
        let rva = readUInt32(data, at: offset)
        let size = readUInt32(data, at: offset + 4)
        guard size > 0 else { return nil }
        return ResourceLeaf(dataRVA: rva, size: size)
    }

    private static func rvaToFileOffset(_ rva: UInt32, sections: [SectionHeader]) -> Int? {
        for sec in sections {
            let span = max(sec.virtualSize, sec.rawSize)
            if rva >= sec.virtualAddress && rva < sec.virtualAddress + span {
                return Int(sec.rawOffset + (rva - sec.virtualAddress))
            }
        }
        return nil
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func appendUInt16(_ data: inout Data, _ val: UInt16) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
    }

    private static func appendUInt32(_ data: inout Data, _ val: UInt32) {
        data.append(UInt8(val & 0xFF))
        data.append(UInt8((val >> 8) & 0xFF))
        data.append(UInt8((val >> 16) & 0xFF))
        data.append(UInt8((val >> 24) & 0xFF))
    }
}

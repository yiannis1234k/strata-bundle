import Foundation

public enum ExpectedFileFormat: Sendable {
    case windowsPE      // MZ (0x4D 0x5A)
    case windowsMSI     // OLE Compound File (D0 CF 11 E0)
    case gzipArchive    // 1F 8B
    case xzArchive      // FD 37 7A 58 5A 00
    case anyNonEmpty
}

/// High-throughput downloader using HTTP/2+3 multiplexing and verified parallel multi-range
/// chunked transfers (up to 6 concurrent streams) with strict HTTP 206 + size + magic-byte checks.
public actor FastDownloader {
    public static let shared = FastDownloader()

    private let session: URLSession

    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 12
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 1800
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.urlCache = nil
        config.httpAdditionalHeaders = [
            "User-Agent": "Strata-macOS/2.6",
            "Accept-Encoding": "identity"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Validates that a local file exists, is non-empty, and starts with the expected magic bytes.
    public nonisolated static func isValidFile(at url: URL, format: ExpectedFileFormat, minBytes: Int64 = 64) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value,
              size >= minBytes else {
            return false
        }
        guard format != .anyNonEmpty else { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = handle.readData(ofLength: 8)
        let bytes = [UInt8](header)
        switch format {
        case .windowsPE:
            return bytes.count >= 2 && bytes[0] == 0x4D && bytes[1] == 0x5A
        case .windowsMSI:
            return bytes.count >= 4 && bytes[0] == 0xD0 && bytes[1] == 0xCF && bytes[2] == 0x11 && bytes[3] == 0xE0
        case .gzipArchive:
            return bytes.count >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B
        case .xzArchive:
            return bytes.count >= 6 && bytes[0] == 0xFD && bytes[1] == 0x37 && bytes[2] == 0x7A && bytes[3] == 0x58 && bytes[4] == 0x5A && bytes[5] == 0x00
        case .anyNonEmpty:
            return true
        }
    }

    /// Fetches JSON/data using the tuned high-speed session.
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    /// Downloads a remote file to `destination` using verified parallel range chunks when supported,
    /// falling back seamlessly to a verified single HTTP/2 stream.
    public func download(
        from url: URL,
        to destination: URL,
        streams: Int = 6,
        expectedFormat: ExpectedFileFormat = .anyNonEmpty,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let fm = FileManager.default
        let parentDir = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        // Probe server with HEAD to resolve final CDN redirect URL, Content-Length, and Accept-Ranges
        var headReq = URLRequest(url: url)
        headReq.httpMethod = "HEAD"
        headReq.timeoutInterval = 15

        var resolvedURL = url
        var totalBytes: Int64 = -1
        var supportsRanges = false

        if let (_, resp) = try? await session.data(for: headReq),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            if let finalURL = http.url {
                resolvedURL = finalURL
            }
            totalBytes = http.expectedContentLength
            let acceptRanges = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() ?? ""
            supportsRanges = acceptRanges.contains("bytes")
        }

        // Use parallel multi-range download for files >= 4 MB when server explicitly supports byte ranges
        let minParallelBytes: Int64 = 4 * 1024 * 1024
        if supportsRanges && totalBytes >= minParallelBytes && streams > 1 {
            do {
                try await downloadParallel(
                    from: resolvedURL,
                    to: destination,
                    totalBytes: totalBytes,
                    streams: min(streams, 6),
                    expectedFormat: expectedFormat,
                    onProgress: onProgress
                )
                return
            } catch {
                // Clean fallback to standard high-speed single stream
            }
        }

        try await downloadSingleStream(
            from: url,
            to: destination,
            expectedFormat: expectedFormat,
            onProgress: onProgress
        )
    }

    private func downloadSingleStream(
        from url: URL,
        to destination: URL,
        expectedFormat: ExpectedFileFormat,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        let (tempURL, response) = try await session.download(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw URLError(.badServerResponse)
        }
        guard Self.isValidFile(at: tempURL, format: expectedFormat) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw URLError(.cannotDecodeContentData)
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
        onProgress?(1.0)
    }

    private func downloadParallel(
        from url: URL,
        to destination: URL,
        totalBytes: Int64,
        streams: Int,
        expectedFormat: ExpectedFileFormat,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        let fm = FileManager.default
        let tempFinal = destination.appendingPathExtension("part-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempFinal) }

        let chunkSize = totalBytes / Int64(streams)
        var ranges: [(Int, Int64, Int64)] = []
        for idx in 0..<streams {
            let start = Int64(idx) * chunkSize
            let end = (idx == streams - 1) ? (totalBytes - 1) : (start + chunkSize - 1)
            ranges.append((idx, start, end))
        }

        let sessionRef = self.session
        let completedTracker = ProgressCounter(total: Double(streams))

        let chunkFiles: [(Int, URL)] = try await withThrowingTaskGroup(of: (Int, URL).self) { group in
            for (idx, start, end) in ranges {
                let expectedChunkLen = end - start + 1
                group.addTask {
                    var req = URLRequest(url: url)
                    req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                    let (chunkTempURL, response) = try await sessionRef.download(for: req)
                    // Strictly require HTTP 206 Partial Content so a 200 full-file reply never corrupts assembly!
                    guard let http = response as? HTTPURLResponse, http.statusCode == 206 else {
                        try? FileManager.default.removeItem(at: chunkTempURL)
                        throw URLError(.badServerResponse)
                    }
                    let actualSize = (try? FileManager.default.attributesOfItem(atPath: chunkTempURL.path)[.size] as? NSNumber)?.int64Value ?? -1
                    guard actualSize == expectedChunkLen else {
                        try? FileManager.default.removeItem(at: chunkTempURL)
                        throw URLError(.dataLengthExceedsMaximum)
                    }
                    let safeChunk = FileManager.default.temporaryDirectory
                        .appendingPathComponent("strata-chunk-\(UUID().uuidString)-\(idx).bin")
                    try FileManager.default.moveItem(at: chunkTempURL, to: safeChunk)
                    let pct = await completedTracker.increment()
                    onProgress?(min(0.95, pct))
                    return (idx, safeChunk)
                }
            }

            var results: [(Int, URL)] = []
            do {
                for try await item in group {
                    results.append(item)
                }
            } catch {
                for (_, chunkURL) in results {
                    try? FileManager.default.removeItem(at: chunkURL)
                }
                throw error
            }
            return results.sorted { $0.0 < $1.0 }
        }

        defer {
            for (_, chunkURL) in chunkFiles {
                try? fm.removeItem(at: chunkURL)
            }
        }

        // Assemble chunks sequentially into tempFinal
        fm.createFile(atPath: tempFinal.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: tempFinal)
        defer { try? outHandle.close() }

        for (_, chunkURL) in chunkFiles {
            let inHandle = try FileHandle(forReadingFrom: chunkURL)
            defer { try? inHandle.close() }
            while true {
                let block = inHandle.readData(ofLength: 1024 * 1024)
                if block.isEmpty { break }
                outHandle.write(block)
            }
        }
        try? outHandle.synchronize()

        let finalSize = (try? fm.attributesOfItem(atPath: tempFinal.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard finalSize == totalBytes, Self.isValidFile(at: tempFinal, format: expectedFormat) else {
            throw URLError(.cannotDecodeContentData)
        }

        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempFinal, to: destination)
        onProgress?(1.0)
    }
}

private actor ProgressCounter {
    private var completed: Double = 0
    private let total: Double

    init(total: Double) {
        self.total = max(1, total)
    }

    func increment() -> Double {
        completed += 1
        return completed / total
    }
}

import Foundation

/// High-throughput downloader using HTTP/2+3 multiplexing and parallel multi-range
/// chunked transfers (up to 6 concurrent streams) for faster Wine, DXMT, DXVK, Steam, and app downloads.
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
            "User-Agent": "Strata-macOS/1.6",
            "Accept-Encoding": "gzip, deflate, br"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Fetches JSON/data using the tuned high-speed session.
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    /// Downloads a remote file to `destination` using parallel range chunks when supported by the server,
    /// falling back seamlessly to a fast single HTTP/2 stream.
    public func download(
        from url: URL,
        to destination: URL,
        streams: Int = 6,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws {
        let fm = FileManager.default
        let parentDir = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        // Probe server with HEAD to check Content-Length and Accept-Ranges support
        var headReq = URLRequest(url: url)
        headReq.httpMethod = "HEAD"
        headReq.timeoutInterval = 15

        var totalBytes: Int64 = -1
        var supportsRanges = false

        if let (_, resp) = try? await session.data(for: headReq),
           let http = resp as? HTTPURLResponse,
           (200...299).contains(http.statusCode) {
            totalBytes = http.expectedContentLength
            let acceptRanges = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() ?? ""
            supportsRanges = acceptRanges.contains("bytes")
        }

        // Use parallel multi-range download for files >= 2 MB when server supports byte ranges
        let minParallelBytes: Int64 = 2 * 1024 * 1024
        if supportsRanges && totalBytes >= minParallelBytes && streams > 1 {
            do {
                try await downloadParallel(
                    from: url,
                    to: destination,
                    totalBytes: totalBytes,
                    streams: min(streams, 8),
                    onProgress: onProgress
                )
                return
            } catch {
                // Clean fallback to standard high-speed single stream
            }
        }

        try await downloadSingleStream(from: url, to: destination, onProgress: onProgress)
    }

    private func downloadSingleStream(
        from url: URL,
        to destination: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws {
        let (tempURL, response) = try await session.download(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: tempURL)
            throw URLError(.badServerResponse)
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
                group.addTask {
                    var req = URLRequest(url: url)
                    req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                    let (chunkTempURL, response) = try await sessionRef.download(for: req)
                    guard let http = response as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
                        try? FileManager.default.removeItem(at: chunkTempURL)
                        throw URLError(.badServerResponse)
                    }
                    // Move out of ephemeral URLSession temp path immediately so it isn't purged
                    let safeChunk = FileManager.default.temporaryDirectory
                        .appendingPathComponent("strata-chunk-\(UUID().uuidString)-\(idx).bin")
                    try FileManager.default.moveItem(at: chunkTempURL, to: safeChunk)
                    let pct = await completedTracker.increment()
                    onProgress?(min(0.95, pct))
                    return (idx, safeChunk)
                }
            }

            var results: [(Int, URL)] = []
            for try await item in group {
                results.append(item)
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

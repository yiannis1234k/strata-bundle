import Foundation

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var succeeded: Bool { exitCode == 0 }
}

public enum ProcessRunnerError: LocalizedError, Sendable {
    case binaryNotFound(String)
    case nonZeroExit(command: String, code: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound(let path):
            return "Executable not found at \(path)."
        case .nonZeroExit(let command, let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(command) exited with status \(code)\(trimmed.isEmpty ? "" : ": \(trimmed)")"
        }
    }
}

/// Executes Wine, Rosetta, and macOS tooling asynchronously with optional live log callbacks.
public actor ProcessRunner {
    public init() {}

    public func run(
        executableURL: URL,
        arguments: [String] = [],
        environment: [String: String] = [:],
        workingDirectory: URL? = nil,
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ProcessRunnerError.binaryNotFound(executableURL.path)
        }

        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executableURL
            process.arguments = arguments

            var mergedEnv = ProcessInfo.processInfo.environment
            for (k, v) in environment {
                mergedEnv[k] = v
            }
            process.environment = mergedEnv
            process.currentDirectoryURL = workingDirectory

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let lock = NSLock()
            var stdoutChunks: [Data] = []
            var stderrChunks: [Data] = []

            stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                lock.lock()
                stdoutChunks.append(data)
                lock.unlock()
                if let line = String(data: data, encoding: .utf8), !line.isEmpty {
                    onOutput?(line)
                }
            }

            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { return }
                lock.lock()
                stderrChunks.append(data)
                lock.unlock()
                if let line = String(data: data, encoding: .utf8), !line.isEmpty {
                    onOutput?(line)
                }
            }

            process.terminationHandler = { proc in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil

                let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                lock.lock()
                if !remainingOut.isEmpty { stdoutChunks.append(remainingOut) }
                if !remainingErr.isEmpty { stderrChunks.append(remainingErr) }
                let outStr = String(data: stdoutChunks.reduce(Data(), +), encoding: .utf8) ?? ""
                let errStr = String(data: stderrChunks.reduce(Data(), +), encoding: .utf8) ?? ""
                lock.unlock()

                continuation.resume(returning: ProcessResult(
                    exitCode: proc.terminationStatus,
                    stdout: outStr,
                    stderr: errStr
                ))
            }

            do {
                try process.run()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    /// Launches a detached Windows GUI process (e.g., Steam or an installed game/work app)
    /// without blocking the caller, returning the launched PID. Optionally captures stdout/stderr to `logFileURL`.
    public func launchDetached(
        executableURL: URL,
        arguments: [String] = [],
        environment: [String: String] = [:],
        workingDirectory: URL? = nil,
        logFileURL: URL? = nil,
        onExit: (@Sendable (Int32) -> Void)? = nil
    ) throws -> Int32 {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw ProcessRunnerError.binaryNotFound(executableURL.path)
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        var mergedEnv = ProcessInfo.processInfo.environment
        for (k, v) in environment {
            mergedEnv[k] = v
        }
        process.environment = mergedEnv
        process.currentDirectoryURL = workingDirectory

        var logHandle: FileHandle?
        if let logFileURL {
            let fm = FileManager.default
            let dir = logFileURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let header = """
            === Strata Launch Log (\(ISO8601DateFormatter().string(from: Date()))) ===
            Executable: \(executableURL.path)
            Arguments: \(arguments.joined(separator: " "))
            WINEPREFIX: \(environment["WINEPREFIX"] ?? "")
            WINEDLLOVERRIDES: \(environment["WINEDLLOVERRIDES"] ?? "")
            WINEMSYNC: \(environment["WINEMSYNC"] ?? "0")
            DYLD_FALLBACK_LIBRARY_PATH: \(environment["DYLD_FALLBACK_LIBRARY_PATH"] ?? "")
            ------------------------------------------------------------

            """
            try? header.write(to: logFileURL, atomically: true, encoding: .utf8)
            if let handle = try? FileHandle(forWritingTo: logFileURL) {
                handle.seekToEndOfFile()
                process.standardOutput = handle
                process.standardError = handle
                logHandle = handle
            }
        }

        let capturedHandle = logHandle
        process.terminationHandler = { proc in
            try? capturedHandle?.close()
            onExit?(proc.terminationStatus)
        }

        try process.run()
        return process.processIdentifier
    }
}

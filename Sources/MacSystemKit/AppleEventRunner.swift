import Foundation

/// Structured error returned by `AppleEventRunner`.
public enum AppleEventError: Error, LocalizedError, Sendable {
    case scriptCompilationFailed(String)
    case executionFailed(code: Int, message: String)
    case timedOut(seconds: TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .scriptCompilationFailed(let msg):
            return "AppleScript compilation failed: \(msg)"
        case .executionFailed(let code, let msg):
            return "AppleScript execution failed (\(code)): \(msg)"
        case .timedOut(let seconds):
            return "Script execution timed out after \(seconds)s"
        }
    }
}

/// Executes AppleScript or JXA off the main actor with structured error reporting and timeout safety.
public enum AppleEventRunner: Sendable {
    public enum Language: Sendable {
        case appleScript
        case jxa
    }

    /// Runs `source` in the specified `language` with a timeout (default 10 seconds).
    public static func run(
        _ source: String,
        language: Language = .appleScript,
        timeoutSeconds: TimeInterval = 10.0
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await executeOsaScript(source: source, language: language)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.1, timeoutSeconds) * 1_000_000_000))
                throw AppleEventError.timedOut(seconds: timeoutSeconds)
            }

            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private static func executeOsaScript(source: String, language: Language) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            switch language {
            case .appleScript:
                process.arguments = ["-e", source]
            case .jxa:
                process.arguments = ["-l", "JavaScript", "-e", source]
            }

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()
            process.waitUntilExit()

            let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let outStr = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if process.terminationStatus != 0 {
                throw AppleEventError.executionFailed(
                    code: Int(process.terminationStatus),
                    message: errStr.isEmpty ? "Unknown osascript error" : errStr
                )
            }
            return outStr
        }.value
    }
}

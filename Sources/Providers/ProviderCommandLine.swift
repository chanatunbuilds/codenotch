import Foundation

/// Runs a provider's own command-line tool and returns what it wrote to stdout.
enum ProviderCommandLine {
    /// The first candidate that exists and is executable. Candidates may begin with `~`.
    static func locate(_ candidates: [String], fileManager: FileManager = .default) -> String? {
        candidates
            .map { ($0 as NSString).expandingTildeInPath }
            .first { fileManager.isExecutableFile(atPath: $0) }
    }

    /// Stdout of a successful run. A non-zero exit, or one that outlasts `timeout`,
    /// is a failure, so a caller can fall back to its next source.
    static func output(binary: String, arguments: [String], timeout: TimeInterval = 30) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Swift.Result {
                    try run(binary: binary, arguments: arguments, timeout: timeout)
                })
            }
        }
    }

    private static func run(binary: String, arguments: [String], timeout: TimeInterval) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()

        // Stopping a silent child closes its stdout, which ends the read below.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer { watchdog.cancel() }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UsageProviderError.badResponse(status: Int(process.terminationStatus))
        }
        return data
    }
}

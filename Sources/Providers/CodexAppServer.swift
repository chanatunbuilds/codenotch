import Foundation

/// Reads the account's limits from `codex app-server`, the process Codex runs
/// for its own usage display, over its newline-delimited JSON-RPC stdio protocol.
///
/// The answer comes from the same place Codex reports it, so it cannot drift
/// from what `/usage` shows the way a web endpoint can when its shape changes.
enum CodexAppServer {
    struct Window: Decodable, Equatable {
        let usedPercent: Double
        let windowDurationMins: Double?
        let resetsAt: Double?
    }

    struct Snapshot: Decodable, Equatable {
        let limitId: String?
        let limitName: String?
        let planType: String?
        let primary: Window?
        let secondary: Window?
    }

    struct AccountLimits: Decodable, Equatable {
        let rateLimits: Snapshot
        let rateLimitsByLimitId: [String: Snapshot]?
    }

    /// The usual install locations, in the order a shell would find them.
    static let candidates = [
        "~/.local/bin/codex",         // the standalone installer's default
        "/opt/homebrew/bin/codex",    // Homebrew on Apple silicon
        "/usr/local/bin/codex",       // Homebrew on Intel
        "~/.volta/bin/codex"          // Volta's shim directory
    ]

    static func locateBinary(candidates: [String] = candidates,
                             fileManager: FileManager = .default) -> String? {
        candidates
            .map { ($0 as NSString).expandingTildeInPath }
            .first { fileManager.isExecutableFile(atPath: $0) }
    }

    /// Starts one app-server, asks for the limits, and stops it again. Runs off
    /// the caller's executor because it blocks on the child's pipes.
    static func readLimits(binary: String,
                           codexHome: String?,
                           timeout: TimeInterval = 15) async throws -> AccountLimits {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Swift.Result {
                    try exchange(binary: binary, codexHome: codexHome, timeout: timeout)
                })
            }
        }
    }

    /// Converts the answer into the windows the card draws: the account's own
    /// session and weekly limits, then any other metered limits when extras are on.
    static func windows(from limits: AccountLimits, includeExtras: Bool) -> [LimitWindow] {
        var windows: [LimitWindow] = []
        if let primary = limits.rateLimits.primary {
            windows.append(window(id: "primary", group: nil, primary, fallback: "primary"))
        }
        if let secondary = limits.rateLimits.secondary {
            windows.append(window(id: "secondary", group: nil, secondary, fallback: "secondary"))
        }
        if includeExtras {
            let ownID = limits.rateLimits.limitId ?? "codex"
            for key in (limits.rateLimitsByLimitId ?? [:]).keys.sorted() where key != ownID {
                guard let snapshot = limits.rateLimitsByLimitId?[key] else { continue }
                let group = snapshot.limitName ?? key
                if let primary = snapshot.primary {
                    windows.append(window(id: "\(key)-primary", group: group, primary, fallback: "primary"))
                }
                if let secondary = snapshot.secondary {
                    windows.append(window(id: "\(key)-secondary", group: group, secondary, fallback: "secondary"))
                }
            }
        }
        return windows
    }

    private static func window(id: String, group: String?, _ window: Window, fallback: String) -> LimitWindow {
        let seconds = (window.windowDurationMins ?? 0) * 60
        return LimitWindow(
            id: id,
            group: group,
            label: CodexUsage.label(windowSeconds: seconds, fallback: fallback),
            usedFraction: min(max(window.usedPercent / 100, 0), 1),
            resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) },
            duration: seconds > 0 ? seconds : nil
        )
    }

    private static func exchange(binary: String, codexHome: String?, timeout: TimeInterval) throws -> AccountLimits {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server"]
        var environment = ProcessInfo.processInfo.environment
        if let codexHome { environment["CODEX_HOME"] = codexHome }
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        // A child that never answers is stopped; closing its stdout ends the reads below.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        let reader = output.fileHandleForReading
        var buffer = Data()
        func nextMessage() throws -> [String: Any] {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[buffer.startIndex..<newline])
                    buffer.removeSubrange(buffer.startIndex...newline)
                    if line.isEmpty { continue }
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                        return object
                    }
                    continue
                }
                let chunk = reader.availableData
                if chunk.isEmpty { throw UsageProviderError.badResponse(status: 0) }
                buffer.append(chunk)
            }
        }
        func send(_ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object) + Data("\n".utf8)
            try input.fileHandleForWriting.write(contentsOf: data)
        }
        // Notifications carry no id; anything else answering another id is skipped.
        func response(to id: Int) throws -> Any {
            while true {
                let message = try nextMessage()
                guard (message["id"] as? Int) == id else { continue }
                if message["error"] != nil { throw UsageProviderError.badResponse(status: 0) }
                guard let result = message["result"] else { throw UsageProviderError.badResponse(status: 0) }
                return result
            }
        }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        try send([
            "id": 1,
            "method": "initialize",
            "params": [
                "clientInfo": ["name": "codenotch", "title": "Codenotch", "version": version],
                "capabilities": ["experimentalApi": true]
            ]
        ])
        _ = try response(to: 1)
        try send(["method": "initialized"])
        try send(["id": 2, "method": "account/rateLimits/read", "params": NSNull()])
        let result = try response(to: 2)

        let data = try JSONSerialization.data(withJSONObject: result)
        do {
            return try JSONDecoder().decode(AccountLimits.self, from: data)
        } catch {
            throw UsageProviderError.badResponse(status: 0)
        }
    }
}

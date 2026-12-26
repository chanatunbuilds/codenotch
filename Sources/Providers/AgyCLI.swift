import Foundation

/// Antigravity's own `agy usage --json`, which reports the signed-in account's
/// 5-hour and weekly quota for each model group.
enum AgyCLI {
    static let candidates = [
        "/opt/homebrew/bin/agy",    // Homebrew on Apple silicon
        "/usr/local/bin/agy",       // Homebrew on Intel
        "~/.local/bin/agy"          // the standalone installer's default
    ]

    /// Tests drive the providers from fixtures and must never run the installed tool.
    static var disabledForTests = false

    static func locateBinary() -> String? {
        disabledForTests ? nil : ProviderCommandLine.locate(candidates)
    }

    static func windows(binary: String, now: Date = Date()) async throws -> [LimitWindow] {
        let data = try await ProviderCommandLine.output(binary: binary, arguments: ["usage", "--json"])
        let windows = AntigravityQuotaParser.parse(data, now: now)
        guard !windows.isEmpty else { throw UsageProviderError.badResponse(status: 0) }
        return windows
    }
}

import Foundation

/// Grok's own `grok usage --json`. It reports the plan's usage limit for the
/// signed-in session, so the token this app would otherwise renew is never needed.
enum GrokCLI {
    static let candidates = [
        "/opt/homebrew/bin/grok",   // Homebrew on Apple silicon
        "/usr/local/bin/grok",      // Homebrew on Intel
        "~/.local/bin/grok"         // the standalone installer's default
    ]

    private struct Usage: Decodable {
        let status: String?
        let period: String?
        let usedPercent: Double?
        let resetsAt: String?
    }

    /// Tests drive the providers from fixtures and must never run the installed tool.
    static var disabledForTests = false

    static func locateBinary() -> String? {
        disabledForTests ? nil : ProviderCommandLine.locate(candidates)
    }

    static func windows(binary: String) async throws -> [LimitWindow] {
        let data = try await ProviderCommandLine.output(binary: binary, arguments: ["usage", "--json"])
        return try windows(from: data)
    }

    static func windows(from data: Data) throws -> [LimitWindow] {
        guard let usage = try? JSONDecoder().decode(Usage.self, from: data),
              usage.status == "ok", let used = usage.usedPercent
        else { throw UsageProviderError.badResponse(status: 0) }

        let weekly = usage.period == "weekly"
        return [LimitWindow(
            id: "credits",
            label: weekly ? L10n.t("Weekly limit") : L10n.t("Grok Build"),
            usedFraction: min(max(used / 100, 0), 1),
            resetsAt: usage.resetsAt.flatMap { ISO8601DateFormatter().date(from: $0) },
            duration: weekly ? 7 * 24 * 60 * 60 : nil
        )]
    }
}

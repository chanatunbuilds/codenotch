import XCTest
@testable import Codenotch

final class CodexAppServerTests: XCTestCase {
    /// A real `account/rateLimits/read` answer from `codex app-server` 0.180.0.
    private let answer = Data("""
    {"ordinaryUsageAllowed":true,
     "rateLimits":{"limitId":"codex","limitName":null,"normalModelSlug":null,
       "primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1798318824},
       "secondary":{"usedPercent":19,"windowDurationMins":10080,"resetsAt":1798847883},
       "credits":{"hasCredits":false,"unlimited":false,"balance":"0"},
       "individualLimit":null,"spendControlReached":false,"planType":"plus","rateLimitReachedType":null},
     "rateLimitsByLimitId":{"codex":{"limitId":"codex","limitName":null,"normalModelSlug":null,
       "primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1798318824},
       "secondary":{"usedPercent":19,"windowDurationMins":10080,"resetsAt":1798847883},
       "credits":null,"individualLimit":null,"spendControlReached":false,"planType":"plus","rateLimitReachedType":null}},
     "rateLimitResetCredits":{"availableCount":0,"credits":[]},
     "accountId":"1b266598-063f-45ae-96e6-4002c8538425","rateLimitUpsell":null}
    """.utf8)

    private func limits() throws -> CodexAppServer.AccountLimits {
        try JSONDecoder().decode(CodexAppServer.AccountLimits.self, from: answer)
    }

    func testTheAnswerDecodesToTheSessionAndWeeklyWindows() throws {
        let windows = CodexAppServer.windows(from: try limits(), includeExtras: false)

        XCTAssertEqual(windows.map(\.id), ["primary", "secondary"])
        XCTAssertEqual(windows[0].usedFraction ?? -1, 0, accuracy: 0.0001)
        XCTAssertEqual(windows[0].duration, 18_000)
        XCTAssertEqual(windows[0].label, "5h limit")
        XCTAssertEqual(windows[1].usedFraction ?? -1, 0.19, accuracy: 0.0001)
        XCTAssertEqual(windows[1].duration, 604_800)
        XCTAssertEqual(windows[1].label, "Weekly limit")
    }

    func testResetTimesAreTheEpochSecondsCodexSent() throws {
        let windows = CodexAppServer.windows(from: try limits(), includeExtras: false)

        XCTAssertEqual(windows[0].resetsAt, Date(timeIntervalSince1970: 1_798_318_824))
        XCTAssertEqual(windows[1].resetsAt, Date(timeIntervalSince1970: 1_798_847_883))
    }

    func testOtherMeteredLimitsAppearOnlyWhenExtrasAreOn() throws {
        var decoded = try limits()
        let spark = CodexAppServer.Snapshot(
            limitId: "codex_spark", limitName: "GPT-5.3-Codex-Spark", planType: "plus",
            primary: CodexAppServer.Window(usedPercent: 40, windowDurationMins: 300, resetsAt: nil),
            secondary: nil)
        decoded = CodexAppServer.AccountLimits(
            rateLimits: decoded.rateLimits,
            rateLimitsByLimitId: (decoded.rateLimitsByLimitId ?? [:]).merging(["codex_spark": spark]) { $1 })

        XCTAssertEqual(CodexAppServer.windows(from: decoded, includeExtras: false).map(\.id),
                       ["primary", "secondary"])
        let extras = CodexAppServer.windows(from: decoded, includeExtras: true)
        XCTAssertEqual(extras.map(\.id), ["primary", "secondary", "codex_spark-primary"])
        XCTAssertEqual(extras.last?.group, "GPT-5.3-Codex-Spark")
        XCTAssertEqual(extras.last?.usedFraction ?? -1, 0.4, accuracy: 0.0001)
    }

    func testAMissingBinaryIsNotLocated() {
        XCTAssertNil(CodexAppServer.locateBinary(candidates: ["/nonexistent/codex-binary"]))
    }
}

import XCTest
@testable import Codenotch

final class AgyGrokCLITests: XCTestCase {
    /// `agy usage --json` as Antigravity 2026-12-26 printed it.
    private let agyAnswer = Data("""
    {"conversation_id":"","status":"SUCCESS","response":"","duration_seconds":0,"num_turns":0,
     "usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},
     "command":{"name":"usage","data":{"description":"","groups":[{"name":"Gemini Models",
       "description":"Models within this group: Gemini Helium, Gemini Hydrogen",
       "buckets":[
         {"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"",
          "window":"weekly","remaining_fraction":0.5499317049980164,"reset_time":"2026-12-27T03:00:44Z"},
         {"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"",
          "window":"5h","remaining_fraction":0.9646793603897095,"reset_time":"2026-12-26T22:31:27Z"}]}]}}}
    """.utf8)

    /// `grok usage --json` as the Grok CLI printed it on a Plus plan.
    private let grokAnswer = Data("""
    {"status":"ok","plan":"Plus","period":"weekly","usedPercent":88.07692307692308,
     "resetsAt":"2026-12-29T20:01:46Z","payAsYouGo":{"mode":"unlimited","usedCents":0},"partialFailure":null}
    """.utf8)

    func testAgyTheTwoGroupBucketsBecomeWindows() {
        let windows = AntigravityQuotaParser.parse(agyAnswer, now: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertEqual(windows.count, 2)
        // The ids are what the headline and the card look up: they must start with the family.
        XCTAssertEqual(Set(windows.map(\.id)), ["gemini-weekly", "gemini-5h"])
        XCTAssertEqual(Set(windows.map(\.group)), ["Gemini Models"])
        let used = windows.compactMap(\.usedFraction).sorted()
        guard used.count == 2 else { return XCTFail("expected two used fractions, got \(used)") }
        XCTAssertEqual(used[0], 0.0353, accuracy: 0.001, "the five-hour bucket is 96% remaining")
        XCTAssertEqual(used[1], 0.4501, accuracy: 0.001, "the weekly bucket is 55% remaining")
    }

    func testTheTwoRingsAreTheWeekAndTheSessionWhicheverLeads() {
        let windows = AntigravityQuotaParser.parse(agyAnswer, now: Date())
        let provider = AntigravityProvider(session: URLSession.shared)
        let headline = provider.resolveHeadlineID(for: windows)
        let second = provider.resolveWeeklyID(for: windows)

        // Two different windows, so the notch draws both rings: the week and the session.
        XCTAssertEqual(Set([headline, second ?? ""]), ["gemini-weekly", "gemini-5h"])
    }

    func testGrokThePlanWindowIsTheWeeklyLimit() throws {
        let windows = try GrokCLI.windows(from: grokAnswer)

        XCTAssertEqual(windows.map(\.id), ["credits"])
        XCTAssertEqual(windows[0].label, "Weekly limit")
        XCTAssertEqual(windows[0].usedFraction ?? -1, 0.8808, accuracy: 0.0001)
        XCTAssertEqual(windows[0].duration, 604_800)
        XCTAssertEqual(windows[0].resetsAt, ISO8601DateFormatter().date(from: "2026-12-29T20:01:46Z"))
    }

    func testGrokAnswerThatIsNotOKIsRefused() {
        let refused = Data(#"{"status":"error","usedPercent":null}"#.utf8)

        XCTAssertThrowsError(try GrokCLI.windows(from: refused))
    }

    func testAgyAnswerWithNoGroupsIsRefused() {
        let empty = Data(#"{"status":"SUCCESS","response":"Use the web instructions."}"#.utf8)

        XCTAssertTrue(AntigravityQuotaParser.parse(empty, now: Date()).isEmpty)
    }
}

import BerthCore
import Foundation
import Testing

struct AntigravityUsageTests {
    @Test func parsesWindowsInOrderAndRollsOverEpochReset() throws {
        let now = Date(timeIntervalSince1970: 1_893_456_000)
        let sessionReset = now.addingTimeInterval(3 * 3600)
        let weekReset = now.addingTimeInterval(4 * 86_400)
        let output = [
            "Claude and GPT models\tWeekly Limit Remaining\t83%\t\(weekReset.ISO8601Format())",
            "Gemini Models\tWeekly Limit Remaining\t63\t\(weekReset.ISO8601Format())",
            "",
            "Gemini Models\tFive Hour Limit Remaining\t72%\t\(sessionReset.ISO8601Format())",
            "Claude and GPT models\tFive Hour Limit Remaining\t91%\t1970-01-01T00:00:00Z",
        ].joined(separator: "\r\n")

        let usage = try #require(AntigravityUsage.parse(output, at: now))
        #expect(usage.recordedAt == now)
        #expect(usage.groups.map(\.name) == ["Gemini Models", "Claude and GPT models"])
        let gemini = try #require(usage.groups.first?.usage.windows)
        #expect(gemini.map(\.title) == ["Session", "Week"])
        #expect(gemini.map(\.length) == [5 * 3600, 7 * 86_400])
        #expect(gemini.map(\.usedPercent) == [28, 37])
        #expect(gemini.map(\.resetsAt) == [sessionReset, weekReset])

        let partnerSession = try #require(usage.groups.last?.usage.windows.first)
        #expect(partnerSession.usedPercent == 9)
        #expect(partnerSession.resetsAt == nil)
        let groups = UsageGroup.groups(claude: nil, codex: nil, antigravity: usage, at: now)
        let rolledOver = try #require(groups.first?.alsoTracked.first?.windows.first)
        #expect(rolledOver.used == 0)
        #expect(rolledOver.summary(at: now, harness: "Antigravity") == "Resets when you next use Antigravity · 0% used")
    }

    @Test func rejectsGarbageAndAcceptsValidRowsAmongIt() throws {
        let now = Date(timeIntervalSince1970: 1_893_456_000)
        let reset = now.addingTimeInterval(7200).ISO8601Format()
        let invalid = """

        login shell startup text
        Unlisted Models\tFive Hour Limit Remaining\t33%\t\(reset)
        Gemini Models\tMonthly Limit Remaining\t33%\t\(reset)
        Gemini Models\tFive Hour Limit Remaining\tNaN%\t\(reset)
        Gemini Models\tFive Hour Limit Remaining\t101%\t\(reset)
        Gemini Models\tFive Hour Limit Remaining\t33%%\t\(reset)
        Gemini Models\tFive Hour Limit Remaining\t33%\tnot a date
        Gemini Models\tFive Hour Limit Remaining\t\t\(reset)
        Gemini Models\tFive Hour Limit Remaining\t33%
        """

        #expect(AntigravityUsage.parse(invalid, at: now) == nil)
        #expect(AntigravityUsage.parse("\n\r\n", at: now) == nil)
        let usage = try #require(AntigravityUsage.parse(invalid + "\nGemini Models\tWeekly Limit Remaining\t85%\t\(reset)\n", at: now))
        #expect(usage.groups.map(\.name) == ["Gemini Models"])
        #expect(usage.groups.first?.usage.windows.map(\.usedPercent) == [15])
    }

    @Test func hidesUnusedPartnerGroupAndKeepsReportedGeminiGroup() throws {
        let now = Date(timeIntervalSince1970: 1_893_456_000)
        let reset = now.addingTimeInterval(3600).ISO8601Format()
        let output = """
        Gemini Models\tFive Hour Limit Remaining\t100%\t\(reset)
        Claude and GPT models\tWeekly Limit Remaining\t100%\t1970-01-01T00:00:00Z
        """

        let usage = try #require(AntigravityUsage.parse(output, at: now))
        #expect(usage.groups.count == 2)
        let hidden = UsageGroup.groups(claude: nil, codex: nil, antigravity: usage, at: now)
        #expect(hidden.map(\.subtitle) == ["Gemini Models"])
        #expect(hidden.first?.alsoTracked.isEmpty == true)
        let used = try #require(AntigravityUsage.parse(output + "\nClaude and GPT models\tFive Hour Limit Remaining\t76%\t\(reset)", at: now))
        let visible = UsageGroup.groups(claude: nil, codex: nil, antigravity: used, at: now)
        #expect(visible.map(\.subtitle) == ["Claude and GPT models"])
        #expect(visible.first?.alsoTracked.map(\.name) == ["Gemini Models"])
        #expect(visible.map(\.id) == hidden.map(\.id))
    }
}

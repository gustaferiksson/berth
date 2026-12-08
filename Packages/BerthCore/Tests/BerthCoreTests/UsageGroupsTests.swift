import BerthCore
import Foundation
import Testing

struct UsageGroupsTests {
    @Test func ordersAllHarnessesAndAgesAntigravityGroupsIndependently() throws {
        let recordedAt = Date(timeIntervalSince1970: 1_893_456_000)
        let atThreshold = recordedAt.addingTimeInterval(3600)
        let now = atThreshold.addingTimeInterval(1)
        let reset = recordedAt.addingTimeInterval(5 * 3600)
        let output = """
        Claude and GPT models\tFive Hour Limit Remaining\t69%\t\(reset.ISO8601Format())
        Gemini Models\tFive Hour Limit Remaining\t48%\t\(reset.ISO8601Format())
        """

        let antigravity = try #require(AntigravityUsage.parse(output, at: recordedAt))
        #expect(!antigravity.isStale(at: atThreshold))
        #expect(antigravity.isStale(at: now))
        let usage = PlanUsage(windows: [UsageWindow(id: "session", title: "Session", length: 5 * 3600, used: 0.12, resetsAt: reset)])
        let codex = CodexUsage(usage: usage, recordedAt: now)

        let groups = UsageGroup.groups(claude: usage, codex: codex, antigravity: antigravity, at: now)
        #expect(groups.map(\.kind) == [.claude, .codex, .antigravity, .antigravity])
        #expect(groups.map(\.subtitle) == [nil, nil, "Gemini Models", "Claude and GPT models"])
        #expect(groups.map(\.staleSince) == [nil, nil, recordedAt, recordedAt])
        #expect(groups.flatMap(\.windows).map(\.usedPercent) == [12, 12, 52, 31])
    }

    @Test func decodedCodexUsageKeepsExpiredWindowsAndMarksStaleData() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expired = now.addingTimeInterval(-60)
        let windows = [
            UsageWindow(id: "session", title: "Session", length: 5 * 3600, used: 0.42, resetsAt: expired),
            UsageWindow(id: "week", title: "Week", length: 7 * 86_400, used: 0.31, resetsAt: expired),
            UsageWindow(id: "month", title: "30d", length: 30 * 86_400, used: 0.84, resetsAt: expired),
        ]
        let usage = PlanUsage(windows: windows)
        let original = CodexUsage(usage: usage, recordedAt: now.addingTimeInterval(-2 * 3600))
        let data = try JSONEncoder().encode(RemoteServerMessage.codexUsage(original))
        let message = try JSONDecoder().decode(RemoteServerMessage.self, from: data)
        guard case let .codexUsage(payload) = message else {
            Issue.record("Expected a Codex usage message")
            return
        }

        let decoded = try #require(payload)
        let groups = UsageGroup.groups(claude: nil, codex: decoded, at: now)
        #expect(groups == UsageGroup.groups(claude: nil, codex: original, at: now))
        #expect(groups.map(\.kind) == [.codex])
        let group = try #require(groups.first)
        #expect(group.staleSince == original.recordedAt)
        #expect(group.windows.map(\.id) == windows.map(\.id))
        #expect(group.windows.allSatisfy { $0.used == 0 && $0.resetsAt == nil })

        let fresh = CodexUsage(usage: usage, recordedAt: now.addingTimeInterval(-60))
        let freshGroups = UsageGroup.groups(claude: usage, codex: fresh, at: now)
        #expect(freshGroups.map(\.kind) == [.claude, .codex])
        #expect(freshGroups.allSatisfy { $0.staleSince == nil })
        #expect(UsageGroup.groups(claude: PlanUsage(windows: []), codex: CodexUsage(usage: PlanUsage(windows: []), recordedAt: now), at: now).isEmpty)
    }
}

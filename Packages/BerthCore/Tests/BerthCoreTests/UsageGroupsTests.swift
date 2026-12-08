import BerthCore
import Foundation
import Testing

struct UsageGroupsTests {
    @Test func roundTripsAntigravityUsageOverRemote() throws {
        let now = Date(timeIntervalSinceReferenceDate: 0)
        let reset = now.addingTimeInterval(3600).ISO8601Format()
        let usage = try #require(AntigravityUsage.parse("""
        Gemini Models\tFive Hour Limit Remaining\t40%\t\(reset)
        Claude and GPT models\tWeekly Limit Remaining\t80%\t\(reset)
        """, at: now))
        let reply = try JSONEncoder().encode(RemoteServerMessage.antigravityUsage(usage))
        let request = try JSONEncoder().encode(RemoteClientMessage.antigravityUsage)

        guard case let .antigravityUsage(decoded) = try JSONDecoder().decode(RemoteServerMessage.self, from: reply),
              case .antigravityUsage = try JSONDecoder().decode(RemoteClientMessage.self, from: request)
        else { throw CancellationError() }

        #expect(decoded == usage)
        #expect(RemoteAntigravityUsageFeature.name == "antigravityUsage")
        #expect(Set([RemoteUsageFeature.name, RemoteCodexUsageFeature.name, RemoteAntigravityUsageFeature.name]).count == 3)
    }

    @Test func decodesExistingRemoteUsagePayloads() throws {
        let usage = #"{"windows":[{"id":"five_hour","title":"Session","length":18000,"used":0.5,"resetsAt":3600}]}"#
        let claude = Data(#"{"usage":{"_0":\#(usage)}}"#.utf8)
        let codex = Data(#"{"codexUsage":{"_0":{"usage":\#(usage),"recordedAt":0}}}"#.utf8)

        guard case let .usage(claudeUsage) = try JSONDecoder().decode(RemoteServerMessage.self, from: claude),
              case let .codexUsage(codexUsage) = try JSONDecoder().decode(RemoteServerMessage.self, from: codex)
        else { throw CancellationError() }

        let window = UsageWindow(id: "five_hour", title: "Session", length: 18_000, used: 0.5, resetsAt: Date(timeIntervalSinceReferenceDate: 3600))
        #expect(claudeUsage == PlanUsage(windows: [window]))
        #expect(codexUsage == CodexUsage(usage: PlanUsage(windows: [window]), recordedAt: Date(timeIntervalSinceReferenceDate: 0)))
    }

    @Test func ordersAllHarnessesAndTracksStalenessIndependently() throws {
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
        #expect(groups.map(\.kind) == [.claude, .codex, .antigravity])
        #expect(groups.map(\.id) == ["Claude", "Codex", "Antigravity"])
        #expect(groups.map(\.subtitle) == [nil, nil, "Gemini Models"])
        #expect(groups.map(\.staleSince) == [nil, nil, recordedAt])
        #expect(groups.flatMap(\.windows).map(\.usedPercent) == [12, 12, 52])
    }

    @Test func mergesAntigravityByHighestUsedWindowAndKeepsOtherModels() throws {
        let recordedAt = Date(timeIntervalSince1970: 1_893_456_000)
        let now = recordedAt.addingTimeInterval(2 * 3600)
        let sessionReset = recordedAt.addingTimeInterval(5 * 3600).ISO8601Format()
        let weekReset = recordedAt.addingTimeInterval(7 * 86_400).ISO8601Format()
        let output = """
        Gemini Models\tFive Hour Limit Remaining\t10%\t\(sessionReset)
        Gemini Models\tWeekly Limit Remaining\t45%\t\(weekReset)
        Claude and GPT models\tFive Hour Limit Remaining\t85%\t\(sessionReset)
        Claude and GPT models\tWeekly Limit Remaining\t5%\t\(weekReset)
        """

        let usage = try #require(AntigravityUsage.parse(output, at: recordedAt))
        let groups = UsageGroup.groups(claude: nil, codex: nil, antigravity: usage, at: now)
        let group = try #require(groups.first)
        #expect(groups.count == 1)
        #expect(group.name == "Antigravity")
        #expect(group.subtitle == "Claude and GPT models")
        #expect(group.windows.map(\.usedPercent) == [15, 95])
        #expect(group.staleSince == recordedAt)
        #expect(group.alsoTracked.map(\.name) == ["Gemini Models"])
        #expect(group.alsoTracked.flatMap(\.windows).map(\.usedPercent) == [90, 55])
    }

    @Test func picksSessionAndWeekByWindowLength() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reset = now.addingTimeInterval(3600)
        let week = UsageWindow(id: "week", title: "Week", length: 7 * 86_400, used: 0.3, resetsAt: reset)
        let session = UsageWindow(id: "session", title: "Session", length: 5 * 3600, used: 0.1, resetsAt: reset)

        let weeklyOnly = UsageGroup.groups(claude: PlanUsage(windows: [week]), codex: nil, at: now)
        #expect(weeklyOnly.first?.session == nil)
        #expect(weeklyOnly.first?.week?.id == "week")

        let both = UsageGroup.groups(claude: PlanUsage(windows: [week, session]), codex: nil, at: now)
        #expect(both.first?.session?.id == "session")
        #expect(both.first?.week?.id == "week")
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

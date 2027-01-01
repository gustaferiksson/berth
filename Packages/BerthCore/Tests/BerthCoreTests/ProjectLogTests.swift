@testable import BerthCore
import Foundation
import Testing

struct ProjectLogTests {
    @Test func tasksFollowAssistantUpdatesAcrossTranscriptReads() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"text","text":"TASK api doing Update API\nTASK app blocked Update app"}]}}"# + "\n"
        try first.write(to: url, atomically: true, encoding: .utf8)
        let log = try #require(ProjectLog().updating(from: url, agent: .claude))
        #expect(log.tasks.map(\.state) == [.doing, .blocked])
        let second = #"{"type":"assistant","uuid":"b","message":{"content":[{"type":"text","text":"TASK api done API shipped\nTASK app invalid Lost\nALL CLEAR"}]}}"# + "\n"
        try (first + second).write(to: url, atomically: true, encoding: .utf8)
        let updated = try #require(log.updating(from: url, agent: .claude))
        #expect(updated.tasks.map(\.title) == ["API shipped", "Update app"])
        #expect(updated.tasks.map(\.state) == [.done, .blocked])
        #expect(ProjectLog().updating(from: url, agent: .claude)?.tasks == updated.tasks)
    }

    @Test func decisionsSurviveUnrelatedWorkUntilTheOrchestratorClearsThem() {
        var log = ProjectLog()
        log.append([
            RemoteEntry(id: "1", kind: .prompt, text: ProjectLog.message("Upgrade billing and web")),
            RemoteEntry(id: "2", kind: .toolResult, text: "NEEDS YOU ignore this"),
            RemoteEntry(id: "3", kind: .reply, text: "Billing passed\nNEEDS YOU Deploy today?\nNEEDS YOU Who reviews?"),
            RemoteEntry(id: "4", kind: .prompt, text: "Also fix search"),
            RemoteEntry(id: "5", kind: .reply, text: "Checking search"),
        ])
        #expect(log.decisions == ["Deploy today?", "Who reviews?"])
        #expect(log.entries.first?.text == "Upgrade billing and web")
        log.append([RemoteEntry(id: "6", kind: .reply, text: "Web shipped\nALL CLEAR")])
        #expect(log.decisions.isEmpty)
        #expect(log.entries.last?.text == "Web shipped")
        #expect(log.entries.count == 5)
    }
}

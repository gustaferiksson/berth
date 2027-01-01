@testable import BerthCore
import Foundation
import Testing

struct ProjectLogTests {
    @Test func entriesFollowTheTranscriptAcrossReads() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"text","text":"Started the API"}]}}"# + "\n"
        try first.write(to: url, atomically: true, encoding: .utf8)
        let log = try #require(ProjectLog().updating(from: url, agent: .claude))
        #expect(log.entries.map(\.text) == ["Started the API"])

        let second = #"{"type":"assistant","uuid":"b","message":{"content":[{"type":"text","text":"API shipped\nALL CLEAR"}]}}"# + "\n"
        try (first + second).write(to: url, atomically: true, encoding: .utf8)
        let updated = try #require(log.updating(from: url, agent: .claude))
        #expect(updated.entries.map(\.text) == ["Started the API", "API shipped\nALL CLEAR"])
        #expect(ProjectLog().updating(from: url, agent: .claude)?.entries == updated.entries)
    }

    @Test func messagesShowWithoutTheInstructionsBerthAdds() {
        var log = ProjectLog()
        log.append([
            RemoteEntry(id: "1", kind: .prompt, text: ProjectLog.message("Upgrade billing and web")),
            RemoteEntry(id: "2", kind: .prompt, text: "Fix search\n\nToday\n\n[Berth Projects]\nYou are this folder’s persistent orchestrator. TASK <stable-key> <state>"),
            RemoteEntry(id: "3", kind: .prompt, text: "Typed in the terminal"),
        ])

        #expect(log.entries.map(\.text) == ["Upgrade billing and web", "Fix search\n\nToday", "Typed in the terminal"])
    }

    @Test func messagesTellTheOrchestratorWhichToolsToUse() {
        let message = ProjectLog.message("Upgrade billing")

        #expect(message.hasPrefix("Upgrade billing\n"))
        #expect(message.contains("project_update_task"))
        #expect(message.contains("project_set_questions"))
        #expect(!message.contains("NEEDS YOU"))
    }
}

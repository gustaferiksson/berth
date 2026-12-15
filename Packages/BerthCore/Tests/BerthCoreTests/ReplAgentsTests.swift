import BerthCore
import Foundation
import Testing

struct ReplAgentsTests {
    private static let records = [
        #"{"type":"user","uuid":"r0","timestamp":"2026-11-01T10:00:00.000Z","message":{"content":"Run the reviews"}}"#,
        #"{"type":"assistant","uuid":"r1","timestamp":"2026-11-01T10:00:02.000Z","message":{"content":[{"type":"tool_use","id":"tool-script","name":"REPL","input":{"code":"await tools.Agent({})"}}]}}"#,
        #"{"type":"user","uuid":"r2","timestamp":"2026-11-01T10:00:03.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"tool-script","content":"(dispatched #1)"}]}}"#,
        #"{"type":"assistant","uuid":"r3","timestamp":"2026-11-01T10:00:05.000Z","message":{"content":[{"type":"tool_use","id":"tool-wait","name":"Poll","input":{}}]}}"#,
    ]

    private static let agents: [(id: String, meta: String, age: TimeInterval)] = [
        ("run1", #"{"agentType":"general-purpose","description":"Review the exports","toolUseId":"repl_one","enclosingToolUseId":"tool-script"}"#, 5),
        ("run2", #"{"agentType":"general-purpose","description":"Review the imports","toolUseId":"repl_two","enclosingToolUseId":"tool-script"}"#, 90),
        ("done", #"{"description":"Review the docs","toolUseId":"repl_three","enclosingToolUseId":"tool-script","finished":true}"#, 5),
        ("stopped", #"{"description":"Review the tests","toolUseId":"repl_four","enclosingToolUseId":"tool-script","stoppedByUser":true}"#, 5),
        ("stale", #"{"description":"Review the CLI","toolUseId":"repl_five","enclosingToolUseId":"tool-script"}"#, 3600),
        ("plain", #"{"description":"Review the cache","toolUseId":"toolu_six"}"#, 5),
    ]

    private func fixture() throws -> (folder: URL, transcript: URL, live: LiveSession) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "repl-agents-\(UUID())")
        let subagents = folder.appending(path: "session/subagents")
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        let transcript = folder.appending(path: "session.jsonl")
        try Self.records.joined(separator: "\n").appending("\n").write(to: transcript, atomically: true, encoding: .utf8)
        for agent in Self.agents {
            let log = subagents.appending(path: "agent-\(agent.id).jsonl")
            try #"{"type":"assistant","isSidechain":true,"timestamp":"2026-11-01T10:00:06.000Z","message":{"content":[{"type":"tool_use","id":"inner","name":"Read","input":{"file_path":"/example"}}]}}"#.appending("\n").write(to: log, atomically: true, encoding: .utf8)
            try agent.meta.write(to: subagents.appending(path: "agent-\(agent.id).meta.json"), atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-agent.age)], ofItemAtPath: log.path)
        }
        return (folder, transcript, LiveSession(pid: 1, sessionId: "session", cwd: folder.path, status: "busy", startedAt: 0))
    }

    @Test func runningScriptAgentsAreCountedWithoutTranscriptRecords() throws {
        let (folder, transcript, live) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let report = TranscriptActivity.report(transcript, previous: TranscriptActivity(), logs: [:], live: live, catalogDirectory: folder).report

        let agents = report.tasks.filter { $0.kind == RemoteTask.agent }
        #expect(agents.map(\.title) == ["Review the imports", "Review the exports"] || agents.map(\.title) == ["Review the exports", "Review the imports"])
        #expect(agents.allSatisfy { $0.toolCount == 1 && $0.agentType == "general-purpose" })
    }

    @Test func theWaitNamesEveryRunningScriptAgent() throws {
        let (folder, transcript, live) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let entries = try #require(TranscriptTail.read(transcript, after: nil)).entries
        let wait = BackgroundWait(entries: entries) {
            var activity = TranscriptActivity(keepsTaskHistory: true)
            activity.read(transcript)
            return activity.backgroundTasks(of: live, in: transcript)
        }

        #expect(wait?.title == "Waiting on 2 agents")
        #expect(wait?.waitsOnAgent == true)
    }

    @Test func aNotifiedAgentIsDropped() throws {
        let (folder, transcript, live) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        let notice = #"{"type":"user","uuid":"r4","timestamp":"2026-11-01T10:05:00.000Z","origin":{"kind":"task-notification"},"message":{"content":"<task-notification><task-id>run1</task-id><status>completed</status><summary>done</summary></task-notification>"}}"#
        let handle = try FileHandle(forWritingTo: transcript)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((notice + "\n").utf8))
        try handle.close()
        let report = TranscriptActivity.report(transcript, previous: TranscriptActivity(), logs: [:], live: live, catalogDirectory: folder).report

        #expect(report.tasks.filter { $0.kind == RemoteTask.agent }.map(\.title) == ["Review the imports"])
    }
}

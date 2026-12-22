import BerthCore
import Foundation
import Testing

struct BackgroundWaitTests {
    private static let launches = [
        #"{"type":"user","timestamp":"2026-11-01T10:00:00.000Z","message":{"content":"Check the release"}}"#,
        #"{"type":"assistant","timestamp":"2026-11-01T10:00:02.000Z","message":{"content":[{"type":"tool_use","id":"tool-build","name":"Bash","input":{"command":"make build","description":"Build the worker","run_in_background":true}}]}}"#,
        #"{"type":"user","timestamp":"2026-11-01T10:00:03.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"tool-build","content":"Command running in background with ID: build. Output is being written to: /tmp/none/build.output."}]},"toolUseResult":{"backgroundTaskId":"build"}}"#,
        #"{"type":"assistant","timestamp":"2026-11-01T10:01:00.000Z","message":{"content":[{"type":"tool_use","id":"tool-agent","name":"Task","input":{"description":"Check exports","prompt":"Read the export tests.","run_in_background":true}}]}}"#,
        #"{"type":"user","timestamp":"2026-11-01T10:01:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"tool-agent","content":"Async agent launched successfully."}]},"toolUseResult":{"isAsync":true,"agentId":"review"}}"#,
        #"{"type":"assistant","timestamp":"2026-11-01T10:01:05.000Z","message":{"content":[{"type":"text","text":"I'll report when the checks are done."}]}}"#,
    ]

    private func wait(after records: [String], tasks: Bool = true, onlyShells: Bool = false) throws -> BackgroundWait? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "background-wait-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let transcript = folder.appending(path: "session.jsonl")
        let lines = (Self.launches + records).enumerated().map { index, record in record.replacing(/^\{/, with: #"{"uuid":"record-\#(index)","#) }
        try lines.joined(separator: "\n").appending("\n").write(to: transcript, atomically: true, encoding: .utf8)
        let live = LiveSession(pid: 1, sessionId: "session", cwd: folder.path, status: "busy", startedAt: Date(timeIntervalSince1970: 0).timeIntervalSince1970 * 1000)
        let entries = try #require(TranscriptTail.read(transcript, after: nil)).entries
        return BackgroundWait(entries: entries) {
            var activity = TranscriptActivity(keepsTaskHistory: true)
            activity.read(transcript)
            return tasks ? activity.backgroundTasks(of: live, in: transcript).filter { !onlyShells || $0.kind == .shell } : []
        }
    }

    private static func call(_ name: String, _ input: String, id: String = "tool-wait") -> String {
        #"{"type":"assistant","timestamp":"2026-11-01T10:02:00.000Z","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
    }

    @Test func pollingWhileTasksRunIsWaiting() throws {
        let waiting = try #require(try wait(after: [Self.call("Poll", "{}")]))
        #expect(waiting.title == "Waiting on \(["1 agent", "1 shell"].formatted(.list(type: .and)))")
        #expect(try waiting.since == Date("2026-11-01T10:02:00Z", strategy: .iso8601))
        #expect(waiting.waitsOnAgent)
        #expect(try wait(after: [Self.call("Poll", "{}")], onlyShells: true)?.waitsOnAgent == false)
    }

    @Test func everyWaitCallCounts() throws {
        for (name, input) in [("Monitor", "{}"), ("TaskOutput", #"{"task_id":"build","block":true}"#), ("Bash", #"{"command":"sleep 30; wait"}"#), ("Bash", #"{"command":"until test -f done; do sleep 2; done"}"#), ("REPL", #"{"code":"await $`sleep 60`"}"#)] {
            #expect(try wait(after: [Self.call(name, input)]) != nil, "\(name) \(input)")
        }
    }

    @Test func realWorkIsNotWaiting() throws {
        for (name, input) in [("Read", #"{"file_path":"/example"}"#), ("Bash", #"{"command":"sleep 5; make test"}"#), ("Bash", #"{"command":"sleep 5","run_in_background":true}"#), ("TaskOutput", #"{"task_id":"build","block":false}"#), ("REPL", #"{"code":"await $`ls`"}"#)] {
            #expect(try wait(after: [Self.call(name, input)]) == nil, "\(name) \(input)")
        }
    }

    @Test func streamingTextOrAnAnsweredWaitFlipsBackToWorking() throws {
        let answered = #"{"type":"user","timestamp":"2026-11-01T10:02:30.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"tool-wait","content":"Done"}]}}"#
        let text = #"{"type":"assistant","timestamp":"2026-11-01T10:02:31.000Z","message":{"content":[{"type":"text","text":"The shell finished."}]}}"#
        #expect(try wait(after: [Self.call("Poll", "{}"), answered]) == nil)
        #expect(try wait(after: [Self.call("Poll", "{}"), answered, text]) == nil)
        #expect(try wait(after: [Self.call("Poll", "{}"), answered, Self.call("Poll", "{}", id: "tool-wait-2")]) != nil)
    }

    @Test func waitingForNothingIsWorking() throws {
        #expect(try wait(after: [Self.call("Poll", "{}")], tasks: false) == nil)
    }
}

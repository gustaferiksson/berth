import BerthCore
import Foundation
import Testing

struct LiveLineTests {
    private let working = LiveSession(pid: 0, sessionId: "fixture", cwd: "/atlas", status: "busy")
    private let permission = LiveSession(pid: 0, sessionId: "fixture", cwd: "/atlas", status: "waiting", waitingFor: WaitingReason.permissionPrompt)
    private let action = LiveSession(pid: 0, sessionId: "fixture", cwd: "/atlas", status: "waiting", waitingFor: "action required")

    @Test func claudeShowsTheOpenEditAndItsPermission() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let edit = #"{"type":"assistant","uuid":"a","message":{"content":[{"type":"tool_use","id":"e","name":"Edit","input":{"file_path":"/atlas/Ledger.swift"}}]}}"#
        try Data((edit + "\n").utf8).write(to: url)

        var recent = RecentEntries(url: url)
        #expect(recent.liveLine(for: working, using: .claude) == .doing("Editing Ledger.swift"))
        #expect(recent.liveLine(for: permission, using: .claude) == .waitsFor("Wants to edit Ledger.swift"))
    }

    @Test func codexFollowsAnOpenCommandEvenWhenTheRolloutUsesCompletedItems() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let prompt = #"{"timestamp":"2026-03-01T10:00:00Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"text","text":"Build"}]}}}"#
        let call = #"{"timestamp":"2026-03-01T10:00:01Z","type":"response_item","payload":{"type":"custom_tool_call","call_id":"c","name":"exec","input":"await tools.exec_command({cmd:\"swift build\"})"}}"#
        let output = #"{"timestamp":"2026-03-01T10:00:02Z","type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"c","output":"ok"}}"#
        try Data("\(prompt)\n\(call)\n".utf8).write(to: url)

        var recent = RecentEntries(url: url)
        #expect(recent.liveLine(for: working, using: .codex) == .doing("Running swift"))
        #expect(recent.liveLine(for: action, using: .codex) == .waitsFor("Wants to run swift build"))

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((output + "\n").utf8))
        #expect(recent.liveLine(for: working, using: .codex) == nil)
        #expect(recent.liveLine(for: action, using: .codex) == .waitsFor("Action required"))
    }

    @Test func codexShowsThePatchFileAndPendingQuestion() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let patch = #"{"timestamp":"2026-03-01T10:00:01Z","type":"response_item","payload":{"type":"custom_tool_call","call_id":"p","name":"apply_patch","input":"*** Begin Patch\n*** Update File: Sources/Ledger.swift\n@@\n-old\n+new\n*** End Patch"}}"#
        try Data((patch + "\n").utf8).write(to: url)

        var recent = RecentEntries(url: url)
        #expect(recent.liveLine(for: working, using: .codex) == .doing("Editing Ledger.swift"))
        #expect(recent.liveLine(for: action, using: .codex) == .waitsFor("Wants to edit Ledger.swift"))

        let question = #"{"timestamp":"2026-03-01T10:00:02Z","type":"response_item","payload":{"type":"function_call","call_id":"q","name":"request_user_input","arguments":"{\"questions\":[{\"question\":\"Which format?\",\"options\":[{\"label\":\"CSV\"}]}]}"}}"#
        try Data((question + "\n").utf8).write(to: url)
        #expect(recent.liveLine(for: action, using: .codex) == .waitsFor("Which format?"))
    }

    @Test func codexOmitsScriptSourceAndStopsAtTheTurnBoundary() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let script = #"{"timestamp":"2026-03-01T10:00:01Z","type":"response_item","payload":{"type":"custom_tool_call","call_id":"s","name":"exec","input":"const sample = 1; text(sample)"}}"#
        let aborted = #"{"timestamp":"2026-03-01T10:00:02Z","type":"event_msg","payload":{"type":"turn_aborted"}}"#
        try Data((script + "\n").utf8).write(to: url)

        var recent = RecentEntries(url: url)
        #expect(recent.liveLine(for: working, using: .codex) == .doing("Running script"))

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((aborted + "\n").utf8))
        #expect(recent.liveLine(for: working, using: .codex) == nil)
    }

    @Test func antigravityShowsTheLatestParallelToolButWaitsForTheFirstUnansweredCall() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let planner = #"{"step_index":4,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"run_command","args":{"CommandLine":"swift test"}},{"name":"edit_file","args":{"Path":"/atlas/Report.swift","Target":"old","Replacement":"new"}}]}"#
        try Data((planner + "\n").utf8).write(to: url)

        var recent = RecentEntries(url: url)
        #expect(recent.liveLine(for: working, using: .antigravity) == .doing("Editing Report.swift"))
        #expect(recent.liveLine(for: permission, using: .antigravity) == .waitsFor("Wants to run swift test"))

        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let result = #"{"step_index":6,"type":"GENERIC","status":"DONE","content":"Saved"}"#
        try handle.write(contentsOf: Data((result + "\n").utf8))
        #expect(recent.liveLine(for: working, using: .antigravity) == .doing("Running swift"))
    }
}

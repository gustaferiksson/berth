@testable import BerthCore
import Foundation
import Testing

struct HandoffTests {
    private func claudeTurns() -> [Turn] {
        let lines = [
            #"{"type":"user","uuid":"u1","message":{"content":"Rename the widget"}}"#,
            #"{"type":"assistant","uuid":"a1","message":{"content":[{"type":"text","text":"Renaming it."},{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/work/Widget.swift","old_string":"old","new_string":"new"}}]}}"#,
            #"{"type":"user","uuid":"r1","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#,
            #"{"type":"assistant","uuid":"a2","message":{"content":[{"type":"tool_use","id":"t2","name":"Bash","input":{"command":"swift test"}}]}}"#,
            #"{"type":"user","uuid":"r2","message":{"content":[{"type":"tool_result","tool_use_id":"t2","is_error":true,"content":"Widget tests failed"}]}}"#,
            #"{"type":"assistant","uuid":"a3","message":{"content":[{"type":"text","text":"The tests fail on the new name."}]}}"#,
        ]
        return Turn.turns(from: TranscriptTail.entries(in: Data((lines.joined(separator: "\n") + "\n").utf8), dropFirst: false, queue: []).entries)
    }

    private func codexTurns() throws -> [Turn] {
        let stamp = "2026-01-02T10:00:00.100Z"
        let line = { (payload: String) in #"{"timestamp":"\#(stamp)","type":"event_msg","payload":\#(payload)}"# }
        let url = FileManager.default.temporaryDirectory.appending(path: "handoff-\(UUID().uuidString).jsonl")
        try ([
            line(#"{"type":"user_message","id":"u","message":"Add a lantern icon"}"#),
            line(#"{"type":"agent_message","id":"a","message":"Added the icon."}"#),
        ].joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        return try Turn.turns(from: #require(CodexTranscript.read(url, after: nil, queue: [])).entries)
    }

    @Test func claudeHistoryReachesCodexWithPointers() {
        let transcript = URL(filePath: "/home/user/.claude/projects/work/s1.jsonl")
        let history = Handoff.history(of: claudeTurns(), source: .claude, sessionID: "s1", transcript: transcript)

        #expect(history.contains("Source harness: Claude"))
        #expect(history.contains("Source session: s1"))
        #expect(history.contains("Source transcript: /home/user/.claude/projects/work/s1.jsonl"))
        #expect(history.contains("Images and attachments were not carried over."))
        #expect(history.contains("Rename the widget"))
        #expect(history.contains("The tests fail on the new name."))
        #expect(history.contains("Widget tests failed"))
        #expect(history.contains("/work/Widget.swift"))
    }

    @Test func thePromptIsTheMessageThenTheAttachedHistory() {
        let prompt = Handoff.prompt(for: "Now fix the tests", source: .claude, history: "/caches/claude-conversation.md")

        #expect(prompt == "Now fix the tests\n\nThis continues the Claude conversation in @/caches/claude-conversation.md")
        #expect(Handoff.message(in: prompt) == prompt)
    }

    @Test func historyInsideAnOlderPromptStaysHidden() {
        #expect(Handoff.message(in: "<berth_handoff>\nEarlier turns\n</berth_handoff>\n\nNow fix the tests") == "Now fix the tests")
    }

    @Test func codexHistoryReachesClaude() throws {
        let context = try Handoff.history(of: codexTurns(), source: .codex, sessionID: "c1", transcript: nil)

        #expect(context.contains("Source harness: Codex"))
        #expect(!context.contains("Source transcript"))
        #expect(context.contains("Add a lantern icon"))
        #expect(context.contains("Added the icon."))
    }

    @Test func budgetKeepsFirstAndLatestMessagesThenNewestAndListsTheOmitted() throws {
        var entries = [RemoteEntry(id: "first", kind: .prompt, text: "FIRST ask")]
        for number in 1...30 {
            entries.append(RemoteEntry(id: "r\(number)", kind: .reply, text: "reply \(number) " + String(repeating: "x", count: 4000)))
            entries.append(RemoteEntry(id: "p\(number)", kind: .prompt, text: "prompt \(number)"))
        }
        entries.append(RemoteEntry(id: "last", kind: .reply, text: "LAST answer"))
        let budget = 20 * 1024
        let context = Handoff.history(of: Turn.turns(from: entries), source: .claude, sessionID: "s", transcript: nil, budget: budget)

        #expect(context.utf8.count <= budget)
        #expect(context.contains("FIRST ask"))
        #expect(context.contains("prompt 30"))
        #expect(context.contains("LAST answer"))
        #expect(context.contains("reply 30 "))
        #expect(!context.contains("reply 1 "))
        #expect(context.contains("Omitted, read the source transcript"))
        #expect(context.contains("- turn 2 assistant"))
        let first = context.range(of: "FIRST ask")
        let last = context.range(of: "LAST answer")
        #expect(try first != nil && last != nil && #require(first?.lowerBound) < #require(last?.lowerBound))
    }

    @Test func aHugeOmittedListIsCut() {
        let entries = (1...120).flatMap { number in
            [RemoteEntry(id: "p\(number)", kind: .prompt, text: "p\(number) " + String(repeating: "y", count: 3000)), RemoteEntry(id: "r\(number)", kind: .reply, text: "r")]
        }
        let context = Handoff.history(of: Turn.turns(from: entries), source: .codex, sessionID: "s", transcript: nil, budget: 8 * 1024)

        #expect(context.contains("- and "))
        #expect(context.utf8.count <= 8 * 1024 + 2048)
    }

    @Test func aPlainPromptHasNoHistoryToStrip() {
        #expect(Handoff.message(in: "just a prompt") == "just a prompt")
    }
}

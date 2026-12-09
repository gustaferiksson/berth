@testable import BerthCore
import Foundation
import Testing

struct ToolFidelityTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "berth-fidelity-\(UUID().uuidString)")

    private func write(_ records: [[String: Any]]) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(UUID().uuidString).jsonl")
        let lines = try records.map { String(decoding: try JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]), as: UTF8.self) }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    private func assistant(_ id: String, _ blocks: [[String: Any]]) -> [String: Any] {
        ["type": "assistant", "uuid": id, "timestamp": "2026-01-02T10:00:00.000Z", "message": ["role": "assistant", "content": blocks]]
    }

    private func user(_ id: String, toolID: String, content: String, isError: Bool = false, result: Any? = nil) -> [String: Any] {
        var record: [String: Any] = ["type": "user", "uuid": id, "timestamp": "2026-01-02T10:00:01.000Z", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": toolID, "content": content, "is_error": isError]]]]
        record["toolUseResult"] = result
        return record
    }

    private func use(_ id: String, _ name: String, _ input: [String: Any]) -> [String: Any] {
        ["type": "tool_use", "id": id, "name": name, "input": input]
    }

    private func entries(_ records: [[String: Any]]) throws -> [RemoteEntry] {
        try #require(TranscriptTail.read(write(records), after: nil)).entries
    }

    @Test func aLongWriteCountsItsRealLinesAndOffersTheRest() throws {
        let content = (1...2000).map { "line \($0)" }.joined(separator: "\n") + "\n"
        let records = [assistant("a1", [use("w1", "Write", ["file_path": "/work/big.txt", "content": content])]), user("u1", toolID: "w1", content: "File created")]
        let url = try write(records)
        let parsed = try #require(TranscriptTail.read(url, after: nil)).entries
        let call = try #require(Turn.turns(from: [RemoteEntry(id: "p", kind: .prompt, text: "go")] + parsed).first?.parts.compactMap { part -> ToolCall? in
            if case let .work(calls) = part { calls.first } else { nil }
        }.first)

        #expect(call.use.newText?.count == TranscriptTail.maxText)
        #expect(call.use.fullLength == content.count)
        #expect(call.use.lineCount == 2000)
        #expect(call.resultSummary?.text == "Wrote 2000 lines")
        #expect(TranscriptTail.toolOutput(of: "w1", in: url)?.newText == content)
    }

    @Test func aShortWriteAddsNoTruncationFields() throws {
        let parsed = try entries([assistant("a1", [use("w1", "Write", ["file_path": "/work/small.txt", "content": "a\nb\n"])]), user("u1", toolID: "w1", content: "ok")])
        let writeUse = try #require(parsed.first { $0.kind == .toolUse })

        #expect(writeUse.fullLength == nil)
        #expect(writeUse.lineCount == nil)
        #expect(ToolCall(use: writeUse, result: parsed.last).resultSummary?.text == "Wrote 2 lines")
    }

    @Test func aLongToolResultKeepsItsCapCountsAllLinesAndIsReadableInFull() throws {
        let output = (1...3000).map { "  \($0)→row \($0)" }.joined(separator: "\n")
        let url = try write([assistant("a1", [use("r1", "Read", ["file_path": "/work/log.txt"])]), user("u1", toolID: "r1", content: output)])
        let result = try #require(TranscriptTail.read(url, after: nil)).entries.last

        #expect(result?.text.count == TranscriptTail.maxText)
        #expect(result?.fullLength == output.count)
        #expect(result?.lineCount == 3000)
        #expect(result?.hiddenCharacters == output.count - TranscriptTail.maxText)
        #expect(TranscriptTail.toolOutput(of: "r1", in: url)?.text == output)
        #expect(TranscriptTail.toolOutput(of: "missing", in: url) == nil)
        #expect(TranscriptTail.toolOutput(of: "r1\"", in: url) == nil)
    }

    @Test func anEditShowsItsStructuredPatchWithLineNumbers() throws {
        let patch: [[String: Any]] = [["oldStart": 10, "oldLines": 3, "newStart": 10, "newLines": 3, "lines": [" keep", "-old line", "+new line", " tail"]]]
        let parsed = try entries([
            assistant("a1", [use("e1", "Edit", ["file_path": "/work/a.swift", "old_string": "old line", "new_string": "new line"])]),
            user("u1", toolID: "e1", content: "updated", result: ["structuredPatch": patch]),
        ])
        let call = ToolCall(use: try #require(parsed.first), result: parsed.last)
        let rows = call.details.diff

        #expect(parsed.last?.hunks == [RemoteHunk(oldStart: 10, newStart: 10, lines: [" keep", "-old line", "+new line", " tail"])])
        #expect(rows.map(\.number) == [10, 11, 11, 12])
        #expect(rows.map(\.kind) == [.context, .removed, .added, .context])
        #expect(call.details.summary?.text == "Added 1 line, removed 1 line")
    }

    @Test func aLargeEditWithoutAPatchIsNotSummarisedFromCutText() {
        let big = String(repeating: "x\n", count: 5000)
        var editUse = RemoteEntry(id: "e", kind: .toolUse, text: "{}", toolID: "t", name: "Edit", oldText: "a", newText: String(big.prefix(TranscriptTail.maxText)))
        editUse.markCut(full: big, limit: TranscriptTail.maxText)

        #expect(ToolCall(use: editUse, result: RemoteEntry(id: "r", kind: .toolResult, text: "ok", toolID: "t")).resultSummary?.text == "Large edit")
    }

    @Test func diagnosticsAttachToTheLatestEditOfTheirFile() throws {
        let diagnostics: [String: Any] = ["type": "attachment", "uuid": "d1", "timestamp": "2026-01-02T10:00:02.000Z", "attachment": ["type": "diagnostics", "isNew": true, "files": [["uri": "file:///work/a.swift", "diagnostics": [["message": "x", "severity": "Error"], ["message": "y", "severity": "Warning"]]], ["uri": "file:///work/other.swift", "diagnostics": []]]]]
        let parsed = try entries([
            ["type": "user", "uuid": "p1", "timestamp": "2026-01-02T09:59:00.000Z", "message": ["role": "user", "content": "edit it"]],
            assistant("a1", [use("e1", "Edit", ["file_path": "/work/a.swift", "old_string": "a", "new_string": "b"])]),
            user("u1", toolID: "e1", content: "updated"),
            diagnostics,
        ])
        let note = try #require(parsed.first { $0.name == "diagnostics" })
        let calls = Turn.turns(from: parsed).flatMap(\.parts).compactMap { part -> [ToolCall]? in
            if case let .work(calls) = part { calls } else { nil }
        }.flatMap(\.self)

        #expect(parsed.count { $0.name == "diagnostics" } == 1)
        #expect(note.filePath == "/work/a.swift")
        #expect(note.issueCount == 2)
        #expect(calls.map(\.issueCount) == [2])
    }

    @Test func rarerToolsGetNamedRowsAndToolSearchIsHidden() throws {
        let parsed = try entries([
            ["type": "user", "uuid": "p1", "timestamp": "2026-01-02T09:59:00.000Z", "message": ["role": "user", "content": "go"]],
            assistant("a1", [
                use("t1", "ToolSearch", ["query": "select:Foo"]),
                use("t2", "EnterWorktree", ["name": "fix-login"]),
                use("t3", "CronCreate", ["cron": "*/5 * * * *", "prompt": "check the build"]),
                use("t4", "mcp__github__list_issues", [:]),
                use("t5", "mcp__github__get_issue", [:]),
            ]),
        ])
        let calls = Turn.turns(from: parsed).flatMap(\.parts).compactMap { part -> [ToolCall]? in
            if case let .work(calls) = part { calls } else { nil }
        }.flatMap(\.self)

        #expect(calls.map(\.use.name) == ["EnterWorktree", "CronCreate", "mcp__github__list_issues", "mcp__github__get_issue"])
        #expect(calls.map(\.kind) == [.worktree, .schedule, .mcp, .mcp])
        #expect(calls[0].use.detail == "fix-login")
        #expect(calls[0].verb.past == "Entered worktree")
        #expect(calls[1].use.detail == "*/5 * * * * check the build")
        #expect(calls[2].mcpServer == "github")
        #expect(ToolKind.mcp.phrase(for: Array(calls[2...])) == "called 2 tools on github")
    }

    @Test func costStateFeedsTheContext() throws {
        let url = try write([
            ["type": "assistant", "uuid": "a1", "timestamp": "2026-01-02T10:00:00.000Z", "message": ["model": "claude-opus-5-5", "role": "assistant", "content": [["type": "text", "text": "hi"]], "usage": ["input_tokens": 10, "output_tokens": 5]]],
        ])
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"cost-state","sessionId":"s","totalCostUSD":1.25,"totalLinesAdded":40,"totalLinesRemoved":7,"hasUnknownModelCost":true}"#.utf8 + [10]))
        try handle.close()
        var activity = TranscriptActivity()
        activity.read(url)
        let context = try #require(activity.context(window: 200_000))

        #expect(context.costUSD == 1.25)
        #expect(context.linesAdded == 40)
        #expect(context.linesRemoved == 7)
        #expect(context.isCostPartial == true)
    }

    @Test func codexShowsWebSearchAndImageGenerationItemsAndCutsLongOutput() throws {
        let long = (1...2000).map { "out \($0)" }.joined(separator: "\n")
        let url = try write([
            ["timestamp": "2026-01-02T10:00:00.000Z", "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "UserMessage", "id": "m1", "content": [["type": "text", "text": "go"]]]]],
            ["timestamp": "2026-01-02T10:00:01.000Z", "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "Extension", "kind": "web.search", "id": "ws1", "query": "walrus facts", "results": [["type": "text_result", "title": "Walrus", "url": "https://example.com/w"]]]]],
            ["timestamp": "2026-01-02T10:00:02.000Z", "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "Extension", "kind": "image_gen.generation", "id": "ig1", "status": "failed", "revisedPrompt": "a walrus"]]],
            ["timestamp": "2026-01-02T10:00:03.000Z", "type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "CommandExecution", "id": "c1", "command": ["bash", "-lc", "seq 2000"], "aggregated_output": long, "exit_code": 0, "status": "completed"]]],
            ["timestamp": "2026-01-02T10:00:04.000Z", "type": "event_msg", "payload": ["type": "patch_apply_end", "call_id": "p1", "success": true, "changes": ["/work/a.swift": ["type": "update", "unified_diff": "@@ -3,2 +3,2 @@\n keep\n-old\n+new\n"]]]],
        ])
        let entries = try #require(CodexTranscript.read(url, after: nil, queue: [])).entries
        let search = try #require(entries.first { $0.name == "WebSearch" })
        let generation = try #require(entries.first { $0.name == "ImageGen" })
        let command = try #require(entries.first { $0.kind == .toolResult && $0.toolID == "c1" })
        let patch = try #require(entries.first { $0.kind == .toolResult && $0.toolID == "p1-0" })

        #expect(search.detail == "walrus facts")
        #expect(entries.first { $0.kind == .toolResult && $0.toolID == "ws1" }?.text == "Walrus https://example.com/w")
        #expect(generation.detail == "a walrus")
        #expect(entries.first { $0.kind == .toolResult && $0.toolID == "ig1" }?.isError == true)
        #expect(command.text.count == TranscriptTail.maxText)
        #expect(command.lineCount == 2000)
        #expect(CodexTranscript.toolOutput(of: "c1", in: url)?.text == long)
        #expect(patch.hunks == [RemoteHunk(oldStart: 3, newStart: 3, lines: [" keep", "-old", "+new"])])
        #expect(CodexTranscript.toolOutput(of: "p1-0", in: url)?.newText == "keep\nnew")
    }

    @Test func antigravityCutsLongCommandOutputAndReadsItInFull() throws {
        let long = (1...2000).map { "out \($0)" }.joined(separator: "\n")
        let url = try write([
            ["step_index": 0, "type": "USER_INPUT", "created_at": "2026-01-02T10:00:00Z", "content": "<USER_REQUEST>go</USER_REQUEST>"],
            ["step_index": 1, "type": "PLANNER_RESPONSE", "created_at": "2026-01-02T10:00:05Z", "content": "running", "tool_calls": [["name": "run_command", "args": ["CommandLine": "seq 2000"]]]],
            ["step_index": 2, "type": "GENERIC", "status": "DONE", "created_at": "2026-01-02T10:00:06Z", "content": "Command exited with code 0.\n\nCommand output:\n" + long],
        ])
        let entries = try #require(AntigravityTranscript.read(url, after: nil, queue: [])).entries
        let result = try #require(entries.first { $0.kind == .toolResult })

        #expect(result.text.count == TranscriptTail.maxText)
        #expect(result.lineCount == 2000)
        #expect(AntigravityTranscript.toolOutput(of: "step-2", in: url)?.text?.hasSuffix("out 2000") == true)
    }

    private struct LegacyEntry: Decodable {
        let id: String
        let kind: RemoteEntry.Kind
        let text: String
        let newText: String?
    }

    @Test func oldPhonesDecodeNewEntriesAndNewPhonesDecodeOldOnes() throws {
        var entry = RemoteEntry(id: "e", kind: .toolResult, text: "cut", toolID: "t")
        entry.fullLength = 9000
        entry.lineCount = 300
        entry.hunks = [RemoteHunk(oldStart: 1, newStart: 1, lines: ["+x"])]
        entry.issueCount = 2
        let encoded = try JSONEncoder().encode(entry)

        #expect(try JSONDecoder().decode(LegacyEntry.self, from: encoded).text == "cut")
        let old = Data(#"{"id":"e","kind":"toolResult","text":"cut","isError":false}"#.utf8)
        let decoded = try JSONDecoder().decode(RemoteEntry.self, from: old)
        #expect(decoded.fullLength == nil)
        #expect(decoded.hunks == nil)
        #expect(try JSONDecoder().decode(RemoteEntry.self, from: encoded) == entry)

        let message = RemoteServerMessage.toolOutput(sessionID: "s", toolID: "t", output: RemoteToolOutput(text: "full"))
        guard case let .toolOutput(_, _, output) = try JSONDecoder().decode(RemoteServerMessage.self, from: JSONEncoder().encode(message)) else {
            Issue.record("Expected a toolOutput reply")
            return
        }

        #expect(output?.text == "full")
    }
}

@testable import BerthCore
import Foundation
import Testing

struct TurnErrorTests {
    private static let prompt = #"{"type":"user","cwd":"/Users/example/Repos/harbor","timestamp":"2026-11-02T08:00:00.000Z","message":{"content":"Chart the tide tables"}}"#
    private static let failure = #"{"type":"assistant","cwd":"/Users/example/Repos/harbor","timestamp":"2026-11-02T08:00:09.000Z","isApiErrorMessage":true,"error":"unknown","message":{"model":"<synthetic>","content":[{"type":"text","text":"API Error: The lighthouse server is unreachable (ENOTFOUND)"}]}}"#
    private static let turnDuration = #"{"type":"system","subtype":"turn_duration","cwd":"/Users/example/Repos/harbor","timestamp":"2026-11-02T08:00:10.000Z"}"#
    private static let retry = #"{"type":"user","cwd":"/Users/example/Repos/harbor","timestamp":"2026-11-02T08:05:00.000Z","message":{"content":"Try again"}}"#

    private func transcript(_ lines: [String]) throws -> (root: URL, url: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "turn-error-\(UUID().uuidString)")
        let url = root.appending(path: "-Users-example-Repos-harbor/session.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return (root, url)
    }

    private func append(_ line: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
        try handle.close()
    }

    @Test func aTurnEndingInAnApiErrorKeepsTheErrorUntilTheNextPrompt() throws {
        let (root, url) = try transcript([Self.prompt, Self.failure, Self.turnDuration])
        defer { try? FileManager.default.removeItem(at: root) }
        var index = TranscriptIndex(root: root)

        #expect(index.refresh().first?.turnError == "API error. The lighthouse server is unreachable (ENOTFOUND)")

        try append(Self.turnDuration, to: url)
        #expect(index.refresh().first?.turnError == "API error. The lighthouse server is unreachable (ENOTFOUND)")

        try append(Self.retry, to: url)
        #expect(index.refresh().first?.turnError == nil)

        var cold = TranscriptIndex(root: root)
        #expect(cold.refresh().first?.turnError == nil)
    }

    @Test func aReplyClearsTheErrorAndAnEmptyErrorStillReads() throws {
        let empty = #"{"type":"assistant","timestamp":"2026-11-02T08:00:09.000Z","isApiErrorMessage":true,"message":{"model":"<synthetic>","content":[]}}"#
        let limit = #"{"type":"assistant","timestamp":"2026-11-02T08:00:09.000Z","isApiErrorMessage":true,"error":"rate_limit","message":{"model":"<synthetic>","content":[{"type":"text","text":"You've hit your session limit · resets 3pm"}]}}"#
        let overloaded = #"{"type":"assistant","timestamp":"2026-11-02T08:00:09.000Z","isApiErrorMessage":true,"message":{"model":"<synthetic>","content":[{"type":"text","text":"API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\",\"message\":\"Overloaded\"}}"}]}}"#
        let reply = #"{"type":"assistant","timestamp":"2026-11-02T08:06:00.000Z","message":{"model":"claude-test-1","content":[{"type":"text","text":"The tables are charted."}]}}"#
        for (lines, expected) in [([Self.prompt, empty], "API error"), ([Self.prompt, limit], "You've hit your session limit, resets 3pm"), ([Self.prompt, overloaded], "API error. 529 Overloaded"), ([Self.prompt, Self.failure, Self.retry, reply], nil)] as [([String], String?)] {
            let (root, _) = try transcript(lines)
            defer { try? FileManager.default.removeItem(at: root) }
            var index = TranscriptIndex(root: root)
            #expect(index.refresh().first?.turnError == expected)
        }
    }

    @Test func codexTurnsThatEndWithAnErrorCarryIt() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let started = #"{"timestamp":"2026-11-02T08:00:00.000Z","type":"event_msg","payload":{"type":"task_started"}}"#
        let failed = #"{"timestamp":"2026-11-02T08:00:05.000Z","type":"event_msg","payload":{"type":"task_complete","error":{"message":"You've hit your usage limit","codex_error_info":"usage_limit_exceeded"}}}"#
        let interrupted = #"{"timestamp":"2026-11-02T08:00:05.000Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}"#
        for (lines, expected) in [([started, failed], "You've hit your usage limit"), ([started, failed, started], nil), ([started, interrupted], nil)] as [([String], String?)] {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
            #expect(CodexRollout.turnState(of: url)?.error == expected)
        }
    }

    @Test func anErroredSessionNeedsYouWithoutAlsoFinishing() {
        let busy = LiveSession(pid: 1, sessionId: "s1", cwd: "/tmp", status: "busy")
        let failed = LiveSession(pid: 1, sessionId: "s1", cwd: "/tmp", status: "idle", turnError: "API error")
        let entered = NeedsYou.update(previous: [], live: [failed], inBerth: ["s1"])
        #expect(entered.entered.map(\.sessionId) == ["s1"])
        #expect(NeedsYou.finished(previousBusy: Set([busy.sessionId]), live: [failed], inBerth: ["s1"]).finished.isEmpty)
    }
}

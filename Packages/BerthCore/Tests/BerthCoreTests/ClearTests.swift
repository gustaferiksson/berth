@testable import BerthCore
import Foundation
import Testing

struct ClearTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "berth-clear-\(UUID().uuidString)")

    private func write(_ lines: [String], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
    }

    private let claudeClear = [
        #"{"type":"attachment","uuid":"h1","timestamp":"2026-03-04T09:00:00.100Z","attachment":{"type":"hook_success","hookName":"SessionStart:clear","hookEvent":"SessionStart","content":"fixture hook"}}"#,
        #"{"type":"user","uuid":"c0","parentUuid":"h1","isMeta":true,"timestamp":"2026-03-04T09:00:00.050Z","message":{"role":"user","content":"<local-command-caveat>Caveat: fixture</local-command-caveat>"}}"#,
        #"{"type":"user","uuid":"c1","parentUuid":"c0","cwd":"/fixture","timestamp":"2026-03-04T09:00:00.000Z","message":{"role":"user","content":"<command-name>/clear</command-name>\n<command-message>clear</command-message>\n<command-args></command-args>"}}"#,
        #"{"type":"system","subtype":"local_command","uuid":"c2","parentUuid":"c1","timestamp":"2026-03-04T09:00:00.090Z","content":"<local-command-stdout></local-command-stdout>"}"#,
    ]

    private let claudeAfter = [
        #"{"type":"user","uuid":"p1","parentUuid":"c2","cwd":"/fixture","timestamp":"2026-03-04T09:01:00.000Z","message":{"role":"user","content":"Sketch the lighthouse"}}"#,
        #"{"type":"assistant","uuid":"r1","parentUuid":"p1","timestamp":"2026-03-04T09:01:05.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Drawing a lighthouse."}]}}"#,
    ]

    @Test func claudeClearStartsANewTranscriptThatShowsNoTurnsUntilTheNextPrompt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "-fixture/b0000000-0000-4000-8000-000000000002.jsonl")
        try write(claudeClear, to: url)

        let cleared = try #require(TranscriptTail.read(url, after: nil, includesCompaction: true))
        #expect(cleared.entries.contains { $0.command == "/clear" })
        #expect(Turn.turns(from: cleared.entries).isEmpty)

        try write(claudeClear + claudeAfter, to: url)
        let next = try #require(TranscriptTail.read(url, after: nil, includesCompaction: true))
        #expect(Turn.turns(from: next.entries).map(\.prompt?.text) == ["Sketch the lighthouse"])
        #expect(Transcript.summary(of: url)?.title == "Sketch the lighthouse")
    }

    @Test func aClearMarkerInTheSameTranscriptHidesEverythingBeforeIt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "-fixture/b0000000-0000-4000-8000-000000000001.jsonl")
        let before = [
            #"{"type":"user","uuid":"e1","timestamp":"2026-03-04T08:00:00.000Z","message":{"role":"user","content":"Paint the harbour"}}"#,
            #"{"type":"assistant","uuid":"e2","parentUuid":"e1","timestamp":"2026-03-04T08:00:05.000Z","message":{"role":"assistant","content":[{"type":"text","text":"Painted."}]}}"#,
        ]
        try write(before, to: url)
        let earlier = try #require(TranscriptTail.read(url, after: nil, includesCompaction: true))
        let earlierTurns = Turn.turns(from: earlier.entries)
        #expect(earlierTurns.count == 1)

        try write(before + claudeClear.dropFirst(2) + claudeAfter, to: url)
        let all = try #require(TranscriptTail.read(url, after: nil, includesCompaction: true))
        #expect(Turn.turns(from: all.entries).map(\.prompt?.text) == ["Sketch the lighthouse"])

        let appended = try #require(TranscriptTail.read(url, after: earlier.end, queue: earlier.queue, includesCompaction: true))
        #expect(Turn.continuing(earlierTurns, with: appended.entries) == nil)
    }

    @Test func codexClearLeavesTheOldRolloutAndClaimsTheNextOneOnceItsFirstPromptIsWritten() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let day = folder.appending(path: "sessions/2026/03/04")
        func meta(_ id: String, at time: String) -> String {
            #"{"timestamp":"\#(time)","type":"session_meta","payload":{"id":"\#(id)","timestamp":"\#(time)","cwd":"/work/harbour","originator":"codex-tui","thread_source":"user","source":"cli"}}"#
        }
        func prompt(_ text: String, at time: String) -> String {
            #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"user_message","message":"\#(text)","images":[]}}"#
        }
        let old = "01900000-0000-7000-8000-00000000c001"
        let next = "01900000-0000-7000-8000-00000000c002"
        try write([meta(old, at: "2026-03-04T08:00:00.000Z"), prompt("Paint the harbour", at: "2026-03-04T08:00:01.000Z")], to: day.appending(path: "rollout-2026-03-04T08-00-00-\(old).jsonl"))
        let clearedAt = try #require(CodexRollout.date("2026-03-04T09:00:00.000Z"))
        var index = CodexIndex(root: folder)

        let beforePrompt = index.refresh()
        #expect(beforePrompt.map(\.id) == [old])
        #expect(CodexLaunch.claim(for: clearedAt, cwd: "/work/harbour", in: beforePrompt, excluding: []) == nil)

        try write([meta(next, at: "2026-03-04T09:00:00.200Z"), prompt("Sketch the lighthouse", at: "2026-03-04T09:01:00.000Z")], to: day.appending(path: "rollout-2026-03-04T09-00-00-\(next).jsonl"))
        let afterPrompt = index.refresh()
        let claimed = try #require(CodexLaunch.claim(for: clearedAt, cwd: "/work/harbour", in: afterPrompt, excluding: []))
        #expect(claimed.id == next)
        #expect(claimed.title == "Sketch the lighthouse")
        #expect(afterPrompt.first { $0.id == old }?.title == "Paint the harbour")
    }

    @Test func antigravityRecordsClearInHistoryUnderTheOldConversationAndListsTheNewOneAfterItsFirstPrompt() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = "a1920000-0000-4000-8000-00000000c001"
        let next = "a1920000-0000-4000-8000-00000000c002"
        let conversations = folder.appending(path: "conversations")
        let history = folder.appending(path: "history.jsonl")
        try FileManager.default.createDirectory(at: conversations, withIntermediateDirectories: true)
        try write([#"{"step_index":0,"type":"USER_INPUT","content":"<USER_REQUEST>\nPaint the harbour\n</USER_REQUEST>"}"#], to: folder.appending(path: "brain/\(old)/.system_generated/logs/transcript_full.jsonl"))
        try Data().write(to: conversations.appending(path: "\(old).db"))
        try Data().write(to: conversations.appending(path: "\(next).db"))
        let historyBefore = [
            #"{"display":"Paint the harbour","timestamp":1000000,"workspace":"/work/harbour","conversationId":"\#(old)"}"#,
            #"{"display":"/clear","timestamp":2000000,"workspace":"/work/harbour","conversationId":"\#(old)","type":"slash_command"}"#,
        ]
        try write(historyBefore, to: history)
        var index = AntigravityIndex(root: folder)

        let beforePrompt = index.refresh()
        let cleared = try #require(beforePrompt.first)
        #expect(beforePrompt.map(\.id) == [old])
        #expect(cleared.clearedAt == Date(timeIntervalSince1970: 2000))
        #expect(cleared.title == "Paint the harbour")
        #expect(AntigravityLaunch.claim(for: Date(timeIntervalSince1970: 1998), cwd: "/work/harbour", in: beforePrompt, excluding: []) == nil)

        try write(historyBefore + [#"{"display":"Sketch the lighthouse","timestamp":2060000,"workspace":"/work/harbour","conversationId":"\#(next)"}"#], to: history)
        let afterPrompt = index.refresh()
        let claimed = try #require(AntigravityLaunch.claim(for: Date(timeIntervalSince1970: 1998), cwd: "/work/harbour", in: afterPrompt, excluding: []))
        #expect(claimed.id == next)
        #expect(claimed.title == "Sketch the lighthouse")
        #expect(claimed.clearedAt == nil)
    }
}

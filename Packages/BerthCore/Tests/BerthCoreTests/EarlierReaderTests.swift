@testable import BerthCore
import Foundation
import Testing

struct EarlierReaderTests {
    private func write(_ records: [String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "earlier-\(UUID().uuidString).jsonl")
        try Data((records.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    private func walkBack(_ tail: TranscriptTail.Chunk, url: URL, maxBytes: Int, read: (URL, Int, Int) -> TranscriptTail.Chunk?) throws -> (ids: [String], chunks: Int) {
        var ids = tail.entries.map(\.id)
        var before = tail.start
        var chunks = 0
        while before > 0 {
            let chunk = try #require(read(url, before, maxBytes))
            #expect(chunk.start < before)
            ids = chunk.entries.map(\.id) + ids
            before = chunk.start
            chunks += 1
        }
        return (ids, chunks)
    }

    @Test func codexReadsEarlierChunksBackToTheStartWithoutGapsOrDuplicates() throws {
        let padding = String(repeating: "x", count: 150)
        let records = (0..<2400).map { number -> String in
            let stamp = String(format: "2026-01-01T10:%02d:%02d.%03dZ", number / 60 % 60, number % 60, number % 1000)
            if number % 800 == 799 { return #"{"timestamp":"\#(stamp)","type":"compacted","payload":{}}"# }
            let kind = number.isMultiple(of: 2) ? "user_message" : "agent_message"
            return #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"\#(kind)","message":"Message \#(number) \#(padding)"}}"#
        }
        let url = try write(records)
        defer { try? FileManager.default.removeItem(at: url) }

        let whole = CodexTranscript.entries(in: records.map { Data($0.utf8) }, itemsEra: false).entries.map(\.id)
        let tail = try #require(CodexTranscript.read(url, after: nil, queue: []))
        let (ids, chunks) = try walkBack(tail, url: url, maxBytes: 100_000) { CodexTranscript.readEarlier($0, before: $1, maxBytes: $2) }

        #expect(tail.start > 0)
        #expect(ids == whole)
        #expect(chunks >= 2)
    }

    @Test func antigravityReadsEarlierChunksBackToTheStartWithoutGapsOrDuplicates() throws {
        let padding = String(repeating: "x", count: 150)
        let records = (0..<2400).map { number -> String in
            let stamp = String(format: "2026-01-01T10:%02d:%02dZ", number / 60 % 60, number % 60)
            if number.isMultiple(of: 2) { return #"{"step_index":\#(number),"type":"USER_INPUT","created_at":"\#(stamp)","content":"<USER_REQUEST>Question \#(number) \#(padding)</USER_REQUEST>"}"# }
            return #"{"step_index":\#(number),"type":"PLANNER_RESPONSE","created_at":"\#(stamp)","content":"Answer \#(number) \#(padding)"}"#
        }
        let url = try write(records)
        defer { try? FileManager.default.removeItem(at: url) }

        let whole = try #require(AntigravityTranscript.read(url, after: 0, queue: [])).entries.map(\.id)
        let tail = try #require(AntigravityTranscript.read(url, after: nil, queue: []))
        let (ids, chunks) = try walkBack(tail, url: url, maxBytes: 100_000) { AntigravityTranscript.readEarlier($0, before: $1, maxBytes: $2) }

        #expect(tail.start > 0)
        #expect(ids == whole)
        #expect(chunks >= 2)
    }

    @Test func everyHarnessThatShowsAConversationCanReadEarlier() {
        for harness in Harness.all where harness.supports(.conversation) {
            #expect(harness.readEarlier != nil)
        }
    }
}

@testable import BerthCore
import Foundation
import Testing

struct RecentEntriesTests {
    private static func prompt(_ index: Int) -> String {
        #"{"type":"user","uuid":"prompt-\#(index)","timestamp":"2026-11-01T10:\#(String(format: "%02d", index % 60)):00.000Z","message":{"content":"Check the export batch \#(index)"}}"#
    }

    private static func poll(_ index: Int) -> [String] {
        [
            #"{"type":"assistant","uuid":"poll-\#(index)","timestamp":"2026-11-01T11:\#(String(format: "%02d:%02d", index / 60, index % 60)).000Z","message":{"content":[{"type":"tool_use","id":"wait-\#(index)","name":"Poll","input":{}}]}}"#,
            #"{"type":"user","uuid":"polled-\#(index)","timestamp":"2026-11-01T11:\#(String(format: "%02d:%02d", index / 60, index % 60)).500Z","message":{"content":[{"type":"tool_result","tool_use_id":"wait-\#(index)","content":"no events"}]}}"#,
        ]
    }

    private static let launch = [
        #"{"type":"assistant","uuid":"launch","timestamp":"2026-11-01T10:59:00.000Z","message":{"content":[{"type":"tool_use","id":"tool-build","name":"Bash","input":{"command":"make build","run_in_background":true}}]}}"#,
        #"{"type":"user","uuid":"launched","timestamp":"2026-11-01T10:59:01.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"tool-build","content":"Command running in background with ID: build."}]},"toolUseResult":{"backgroundTaskId":"build"}}"#,
    ]

    private static let running = [SessionBackgroundTask(id: "build", kind: .shell, title: "make build", started: .distantPast)]

    private func scratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "recent-entries-\(UUID().uuidString)/session.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private func expectMatchesAFreshRead(_ recent: RecentEntries) throws {
        let fresh = try #require(TranscriptTail.read(recent.url, after: nil))
        #expect(fresh.entries.suffix(recent.entries.count).map(\.id) == recent.entries.map(\.id))
        #expect(BackgroundWait(entries: recent.entries) { Self.running } == BackgroundWait(entries: fresh.entries) { Self.running })
    }

    @Test func appendedLinesArriveInOddChunksAndALongWaitStreakStaysWhole() throws {
        let url = try scratch()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let lines = (0..<8).map(Self.prompt) + Self.launch + (0..<40).flatMap(Self.poll) + [Self.prompt(9)] + Self.launch + (40..<100).flatMap(Self.poll) + [Self.poll(100)[0]]
        let text = Data((lines.joined(separator: "\n") + "\n").utf8)
        var recent = RecentEntries(url: url)
        let sizes = [1, 37, 400, 3, 1200, 777, 90, 5000, 64, 2048]
        var offset = 0
        var step = 0
        while offset < text.count {
            let next = min(offset + sizes[step % sizes.count], text.count)
            try append(String(decoding: text[offset..<next], as: UTF8.self), to: url)
            offset = next
            step += 1
            recent.read()
            try expectMatchesAFreshRead(recent)
        }

        let wait = try #require(BackgroundWait(entries: recent.entries) { Self.running })
        #expect(try wait.since == Date("2026-11-01T11:00:40.000Z", strategy: .iso8601))
        #expect(recent.entries.first?.id == "prompt-4")
    }

    @Test func aTruncatedTranscriptIsReadAfresh() throws {
        let url = try scratch()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try append(((0..<8).map(Self.prompt) + Self.launch + (0..<30).flatMap(Self.poll) + [Self.poll(30)[0]]).joined(separator: "\n") + "\n", to: url)
        var recent = RecentEntries(url: url)
        recent.read()
        #expect(BackgroundWait(entries: recent.entries) { Self.running } != nil)

        try Data(((0..<6).map(Self.prompt).joined(separator: "\n") + "\n").utf8).write(to: url)
        recent.read()
        try expectMatchesAFreshRead(recent)
        #expect(BackgroundWait(entries: recent.entries) { Self.running } == nil)
    }

    @Test func aMissingTranscriptForgetsWhatWasRead() throws {
        let url = try scratch()
        try append(((0..<8).map(Self.prompt) + Self.launch + Self.poll(0)).joined(separator: "\n") + "\n", to: url)
        var recent = RecentEntries(url: url)
        recent.read()
        #expect(!recent.entries.isEmpty)

        try FileManager.default.removeItem(at: url.deletingLastPathComponent())
        recent.read()
        #expect(recent.entries.isEmpty)
    }
}

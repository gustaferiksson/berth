@testable import BerthCore
import Foundation
import Testing

struct ScanCacheTests {
    private static let folder = "-Users-example-Repos-delta"

    private func scratch() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "scan-cache-\(UUID().uuidString)")
    }

    private func transcript(title: String) -> Data {
        let lines = [
            #"{"type":"user","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"first"}}"#,
            #"{"type":"assistant","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-29T09:01:00.000Z","message":{"content":[{"type":"text","text":"ok"}]}}"#,
            #"{"type":"ai-title","aiTitle":"\#(title)"}"#,
        ]
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private func makeTranscript(title: String, in home: URL) throws -> URL {
        let url = home.appending(path: "projects/\(Self.folder)/session.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try transcript(title: title).write(to: url)
        return url
    }

    private let pinned = Date(timeIntervalSinceReferenceDate: 800_000_000.25)

    private func titles(_ home: URL, cache: URL) -> [String] {
        var index = TranscriptIndex(root: home.appending(path: "projects"), cache: cache)
        return index.refresh().map(\.title)
    }

    @Test func unchangedFilesAreNotParsedAgain() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        let url = try makeTranscript(title: "AAAA", in: home)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["AAAA"])

        try transcript(title: "BBBB").write(to: url)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["AAAA"])
    }

    @Test func theCachedModificationDateIsExactlyTheFilesOwn() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        let url = try makeTranscript(title: "AAAA", in: home)
        #expect(titles(home, cache: cache) == ["AAAA"])

        let entries: [String: TranscriptIndex.Entry] = ScanCache.load(from: cache)
        let modified = try #require(url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        #expect(entries.values.map(\.modified) == [modified])
    }

    @Test func aChangedSizeParsesAgain() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        let url = try makeTranscript(title: "AAAA", in: home)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["AAAA"])

        try transcript(title: "A longer title").write(to: url)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["A longer title"])
    }

    @Test func aChangedModificationDateParsesAgain() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        let url = try makeTranscript(title: "AAAA", in: home)
        try FileManager.default.setAttributes([.modificationDate: pinned], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["AAAA"])

        try transcript(title: "BBBB").write(to: url)
        try FileManager.default.setAttributes([.modificationDate: pinned.addingTimeInterval(1)], ofItemAtPath: url.path)
        #expect(titles(home, cache: cache) == ["BBBB"])
    }

    @Test func aDeletedTranscriptLeavesTheCache() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        let url = try makeTranscript(title: "AAAA", in: home)
        #expect(titles(home, cache: cache) == ["AAAA"])

        try FileManager.default.removeItem(at: url)
        #expect(titles(home, cache: cache).isEmpty)
    }

    @Test func aDifferentSchemaIsDiscarded() {
        let cache = scratch().appending(path: "cache.json")
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        ScanCache.save(["a": 1], to: cache, schema: 1)
        #expect(ScanCache.load(from: cache, schema: 1) == ["a": 1])
        #expect((ScanCache.load(from: cache, schema: 2) as [String: Int]).isEmpty)
    }

    @Test func aCorruptCacheIsIgnored() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "cache.json")
        _ = try makeTranscript(title: "AAAA", in: home)
        try Data("not json".utf8).write(to: cache)
        #expect(titles(home, cache: cache) == ["AAAA"])
    }

    @Test func codexKeepsPullRequestLinksAcrossLaunches() throws {
        let home = scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let cache = home.appending(path: "codex.json")
        let id = "01900000-0000-7000-8000-000000000001"
        let url = home.appending(path: "sessions/2026/01/02/rollout-2026-01-02T10-00-00-\(id).jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = [
            #"{"timestamp":"2026-01-02T10:00:00.100Z","type":"session_meta","payload":{"id":"\#(id)","timestamp":"2026-01-02T10:00:00.000Z","cwd":"/work/app","originator":"codex-tui","thread_source":"user","source":"cli"}}"#,
            #"{"timestamp":"2026-01-02T10:00:02.000Z","type":"event_msg","payload":{"type":"user_message","message":"Fix it","images":[]}}"#,
            #"{"timestamp":"2026-01-02T10:01:00.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"pr","output":"https://github.com/example/fixture/pull/12"}}"#,
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        let link = PullRequestLink(repository: "example/fixture", number: 12)
        var first = CodexIndex(root: home, cache: cache)
        #expect(first.refresh().first?.pullRequests == [link])

        var second = CodexIndex(root: home, cache: cache)
        #expect(second.refresh().first?.pullRequests == [link])
        #expect(FileManager.default.fileExists(atPath: cache.path))
    }
}

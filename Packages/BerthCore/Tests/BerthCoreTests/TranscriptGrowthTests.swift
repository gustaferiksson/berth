@testable import BerthCore
import Foundation
import Testing

struct TranscriptGrowthTests {
    private static let folder = "-Users-example-Repos-delta"
    private static let cwd = "/Users/example/Repos/delta"

    private static let lines = [
        #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"main","entrypoint":"cli","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"Export the ledger for acme/web#3"}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"main","timestamp":"2026-10-29T09:00:05.000Z","message":{"model":"claude-test-1","content":[{"type":"text","text":"Starting the export. The batch is queued."}],"usage":{"input_tokens":5,"cache_read_input_tokens":900,"cache_creation_input_tokens":100}}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"main","timestamp":"2026-10-29T09:00:10.000Z","message":{"content":[{"type":"tool_use","id":"create-1","name":"Bash","input":{"command":"gh issue create --title Ledger"}}]}}"#,
        #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"main","timestamp":"2026-10-29T09:00:12.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"create-1","content":"https://github.com/acme/web/issues/62"}]}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"main","timestamp":"2026-10-29T09:00:20.000Z","message":{"content":[{"type":"tool_use","id":"view-1","name":"Bash","input":{"command":"gh pr view https://github.com/acme/web/pull/41"}}]}}"#,
        #"{"type":"pr-link","prRepository":"acme/web","prNumber":41,"timestamp":"2026-10-29T09:00:21.000Z"}"#,
        #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:01:00.000Z","message":{"content":"Now check #12 too"}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:01:05.000Z","message":{"model":"claude-test-1","content":[{"type":"text","text":"Checked. The totals match the settlement file."}],"usage":{"input_tokens":7,"cache_read_input_tokens":2000,"cache_creation_input_tokens":300}}}"#,
        #"{"type":"system","subtype":"compact_boundary","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-29T09:02:00.000Z"}"#,
        #"{"type":"user","cwd":"/Users/example/Repos/delta","isCompactSummary":true,"timestamp":"2026-10-29T09:02:01.000Z","message":{"content":"Summary of the export"}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:02:10.000Z","message":{"content":[{"type":"tool_use","id":"read-1","name":"Read","input":{"file_path":"/Users/example/Repos/delta/ledger.csv"}}]}}"#,
        #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:02:11.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"read-1","content":"date,amount\n2026-10-01,12.50"}]}}"#,
        #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:02:20.000Z","message":{"model":"claude-test-1","content":[{"type":"text","text":"The ledger rows are in order."}],"usage":{"input_tokens":3,"cache_read_input_tokens":500,"cache_creation_input_tokens":50}}}"#,
        #"{"type":"system","subtype":"away_summary","content":"Exported the ledger and checked the totals.","timestamp":"2026-10-29T09:03:00.000Z"}"#,
        #"{"type":"user","cwd":"/Users/example/Repos/delta","gitBranch":"work/export","timestamp":"2026-10-29T09:04:00.000Z","message":{"content":"Ship it"}}"#,
    ]

    private func scratch() throws -> (root: URL, url: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "transcript-growth-\(UUID().uuidString)")
        let url = root.appending(path: "\(Self.folder)/session.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: url)
        return (root, url)
    }

    private func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private func size(of url: URL) throws -> Int {
        try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    private func fullRead(_ url: URL, after previous: SessionSummary?, size: Int) -> SessionSummary? {
        let known = previous.map { (size: size, lastPrompt: $0.lastPrompt, branches: $0.branches, pullRequests: $0.pullRequests, issueRefs: $0.issueRefs, context: $0.context) }
        return Transcript.summary(of: url, after: known, lastOutput: previous?.lastOutput, createdIssues: previous?.createdIssues ?? [], issueNumbers: previous?.issueNumbers ?? [], referencedPullRequests: previous?.referencedPullRequests ?? []) ?? previous
    }

    private func cold(_ root: URL) -> [SessionSummary] {
        var index = TranscriptIndex(root: root)
        return index.refresh()
    }

    @Test func grownTranscriptsMatchAFullReadAfterEveryChunk() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = Data((Self.lines.joined(separator: "\n") + "\n").utf8)
        let sizes = [1, 37, 400, 3, 120, 777, 90, 260, 64, 2048]
        var index = TranscriptIndex(root: root)
        var previous: SessionSummary?
        var previousSize = 0
        var offset = 0
        var step = 0
        while offset < text.count {
            let next = min(offset + sizes[step % sizes.count], text.count)
            try append(text[offset..<next], to: url)
            offset = next
            step += 1
            let expected = fullRead(url, after: previous, size: previousSize)
            let summaries = index.refresh()
            #expect(summaries == [expected].compactMap(\.self))
            previous = summaries.first
            previousSize = try size(of: url)
        }

        let summary = try #require(previous)
        #expect(summary.createdIssues == [IssueRef(repository: "acme/web", number: 62)])
        #expect(summary.referencedPullRequests == [PullRequestLink(repository: "acme/web", number: 41)])
        #expect(try summary.lastPrompt == Date("2026-10-29T09:04:00.000Z", strategy: .iso8601))
        #expect(cold(root) == [summary])
    }

    @Test func aGrownFileReadsOnlyItsAppendedLines() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let reply = String(repeating: "The ledger rows are in order. ", count: 20)
        let filler = (0..<300).map { index in
            #"{"type":"assistant","cwd":"/Users/example/Repos/delta","gitBranch":"main","timestamp":"2026-10-29T09:10:\#(String(format: "%02d", index % 60)).000Z","message":{"content":[{"type":"text","text":"\#(reply)"}]}}"#
        }
        try append(Data(((Self.lines.prefix(2) + filler).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        let before = try #require(index.refresh().first)
        #expect(before.title == "Export the ledger for acme/web#3")

        let head = try FileHandle(forWritingTo: url)
        try head.seek(toOffset: UInt64(#require(Data(Self.lines[0].utf8).range(of: Data("Export".utf8))?.lowerBound)))
        try head.write(contentsOf: Data("Xxport".utf8))
        try head.close()
        try append(Data((Self.lines[12] + "\n" + Self.lines[13] + "\n").utf8), to: url)
        let after = try #require(index.refresh().first)
        #expect(after.title == before.title)
        #expect(after.lastPrompt == before.lastPrompt)
        #expect(try after.lastActivity == Date("2026-10-29T09:02:20.000Z", strategy: .iso8601))
        #expect(after.recap == "Exported the ledger and checked the totals.")
        #expect(cold(root).first?.title == "Xxport the ledger for acme/web#3")
    }

    @Test func aPartialLineWaitsForItsEnd() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(Data((Self.lines.prefix(2).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        let started = try #require(index.refresh().first)

        let prompt = Data((Self.lines[6] + "\n").utf8)
        try append(prompt.prefix(40), to: url)
        #expect(index.refresh().first?.lastPrompt == started.lastPrompt)

        try append(prompt.dropFirst(40), to: url)
        let prompted = try #require(index.refresh().first)
        #expect(try prompted.lastPrompt == Date("2026-10-29T09:01:00.000Z", strategy: .iso8601))
        #expect(prompted.branch == "work/export")
        #expect(prompted.issueNumbers == [12])
    }

    @Test func aRewrittenFileIsReadInFull() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(Data((Self.lines.prefix(8).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        var previous = index.refresh().first
        var previousSize = try size(of: url)
        let shorter = [#"{"type":"user","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-30T08:00:00.000Z","message":{"content":"Start over"}}"#]
        let longer = [#"{"type":"user","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-31T08:00:00.000Z","message":{"content":"Rewritten from scratch"}}"#] + (0..<20).map { index in
            #"{"type":"assistant","cwd":"/Users/example/Repos/delta","timestamp":"2026-10-31T08:00:\#(String(format: "%02d", index)).500Z","message":{"content":[{"type":"text","text":"Rewritten reply \#(index)"}]}}"#
        }
        for (lines, title) in [(shorter, "Start over"), (longer, "Rewritten from scratch")] {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
            let expected = fullRead(url, after: previous, size: previousSize)
            let summaries = index.refresh()
            #expect(summaries == [expected].compactMap(\.self))
            #expect(summaries.map(\.title) == [title])
            previous = summaries.first
            previousSize = try size(of: url)
        }
    }

    @Test func aRenamedTranscriptIsReadAtItsNewPath() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(path: "-Users-example-Repos-echo/session.jsonl")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"type":"user","cwd":"/Users/example/Repos/echo","timestamp":"2026-10-28T08:00:00.000Z","message":{"content":"An older copy"}}"#.utf8 + Data("\n".utf8)).write(to: target)
        try append(Data((Self.lines.prefix(8).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        #expect(Set(index.refresh().map(\.title)) == ["Export the ledger for acme/web#3", "An older copy"])

        try FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: url, to: target)
        try append(Data(([
            #"{"type":"relocated","sessionId":"session","relocatedCwd":"/Users/example/Repos/echo"}"#,
            #"{"type":"user","cwd":"/Users/example/Repos/echo","timestamp":"2026-10-29T10:00:00.000Z","message":{"content":"Carry on here"}}"#,
        ].joined(separator: "\n") + "\n").utf8), to: target)
        let moved = index.refresh()
        #expect(moved.map(\.cwd) == ["/Users/example/Repos/echo"])
        #expect(moved.map(\.title) == ["Export the ledger for acme/web#3"])
        #expect(moved == cold(root))
    }

    @Test func aNewTitleOrFolderFallsBackToTheWindowedRead() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(Data(((Self.lines.prefix(2) + [#"{"type":"custom-title","customTitle":"Ledger export"}"#]).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        var previous = index.refresh().first
        var previousSize = try size(of: url)
        let appends = [
            #"{"type":"ai-title","aiTitle":"Export the ledger"}"#,
            #"{"type":"user","cwd":"/Users/example/Repos/delta/tools","gitBranch":"main","timestamp":"2026-10-29T09:05:00.000Z","message":{"content":"Run the tool"}}"#,
            #"{"type":"worktree-state","worktreeSession":{"originalCwd":"/Users/example/Repos/delta","worktreePath":"/Users/example/Repos/delta-export"}}"#,
            #"{"type":"worktree-state","worktreeSession":null}"# + "\n" + #"{"type":"user","cwd":"/Users/example/Repos/delta-export","gitBranch":"main","timestamp":"2026-10-29T09:06:00.000Z","message":{"content":"Back out"}}"#,
        ]
        for line in appends {
            try append(Data((line + "\n").utf8), to: url)
            let expected = fullRead(url, after: previous, size: previousSize)
            let summaries = index.refresh()
            #expect(summaries == [expected].compactMap(\.self))
            previous = summaries.first
            previousSize = try size(of: url)
        }
        #expect(previous?.title == "Ledger export")
        #expect(previous?.cwd == "/Users/example/Repos/delta-export")
        #expect(previous?.originalCwd == "/Users/example/Repos/delta")
        #expect([previous].compactMap(\.self) == cold(root))
    }

    private func corruptFirstPrompt(of url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: UInt64(#require(Data(Self.lines[0].utf8).range(of: Data("Export".utf8))).lowerBound))
        try handle.write(contentsOf: Data("Xxport".utf8))
        try handle.close()
    }

    private static func reply(_ index: Int, cwd: String = cwd) -> String {
        #"{"type":"assistant","cwd":"\#(cwd)","gitBranch":"main","timestamp":"2026-10-29T10:\#(String(format: "%02d:%02d", index / 60 % 60, index % 60)).000Z","message":{"content":[{"type":"text","text":"\#(String(repeating: "Checked the next ledger batch. ", count: 16))"}]}}"#
    }

    @Test func aTailWindowOfFoldedLinesTakesTheWindowedReadAgain() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(Data((Self.lines.prefix(2).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        var previous = index.refresh().first
        let windowed = try size(of: url)
        var previousSize = windowed
        try corruptFirstPrompt(of: url)

        var step = 0
        while try size(of: url) + Self.reply(step).utf8.count + 1 - windowed <= Transcript.tailBytes {
            try append(Data((Self.reply(step) + "\n").utf8), to: url)
            step += 1
            previous = index.refresh().first
            previousSize = try size(of: url)
            #expect(previous?.title == "Export the ledger for acme/web#3")
        }

        try append(Data((Self.reply(step) + "\n").utf8), to: url)
        let expected = fullRead(url, after: previous, size: previousSize)
        let summaries = index.refresh()
        #expect(summaries == [expected].compactMap(\.self))
        #expect(summaries.map(\.title) == ["Xxport the ledger for acme/web#3"])
    }

    @Test func aCwdThatNeverWinsTheFolderRuleKeepsFolding() throws {
        let (root, url) = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        try append(Data((Self.lines.prefix(2).joined(separator: "\n") + "\n").utf8), to: url)
        var index = TranscriptIndex(root: root)
        _ = index.refresh()
        try corruptFirstPrompt(of: url)

        for step in 0..<3 {
            try append(Data((Self.reply(step, cwd: "/private/var/empty/elsewhere") + "\n").utf8), to: url)
            let summary = try #require(index.refresh().first)
            #expect(summary.title == "Export the ledger for acme/web#3")
            #expect(summary.cwd == Self.cwd)
        }
    }
}

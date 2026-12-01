import BerthCore
import Foundation
import Testing

struct RemotePullRequestDiffTests {
    private func roundTrip<Message: Codable>(_ message: Message) throws -> Message {
        try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(message))
    }

    @Test func requestsCarryTheirPullRequestNumber() throws {
        guard case let .pullRequestFiles(sessionID, number, offset) = try roundTrip(RemoteClientMessage.pullRequestFiles(sessionID: "s", number: 83, offset: 100)) else { throw CancellationError() }

        #expect(sessionID == "s" && number == 83 && offset == 100)

        guard case let .pullRequestDiff(_, nilNumber, path) = try roundTrip(RemoteClientMessage.pullRequestDiff(sessionID: "s", number: nil, path: "a/b.swift")) else { throw CancellationError() }

        #expect(nilNumber == nil && path == "a/b.swift")

        guard case let .editedFile(_, edited) = try roundTrip(RemoteClientMessage.editedFile(sessionID: "s", path: "/tmp/x")) else { throw CancellationError() }

        #expect(edited == "/tmp/x")
    }

    @Test func repliesRoundTrip() throws {
        let file = RemoteChangedFile(path: "a.swift", oldPath: nil, status: "A", additions: 3, deletions: 0)
        let page = RemotePullRequestFiles(files: [file], offset: 100, total: 101)
        guard case let .pullRequestFiles(_, number, decoded) = try roundTrip(RemoteServerMessage.pullRequestFiles(sessionID: "s", number: 7, page: page)) else { throw CancellationError() }

        #expect(number == 7 && decoded == page)

        let commits = [RemotePullRequestCommit(sha: "abc1234", subject: "Fix it", date: Date(timeIntervalSince1970: 100))]
        guard case let .pullRequestCommits(_, _, decodedCommits) = try roundTrip(RemoteServerMessage.pullRequestCommits(sessionID: "s", number: nil, commits: commits)) else { throw CancellationError() }

        #expect(decodedCommits == commits)

        let diff = RemoteFileDiff(lines: [RemoteDiffLine(kind: .added, old: nil, new: 1, text: "x")], isBinary: false, isTruncated: false)
        guard case let .pullRequestDiff(_, _, _, decodedDiff) = try roundTrip(RemoteServerMessage.pullRequestDiff(sessionID: "s", number: 7, path: "a", diff: diff)) else { throw CancellationError() }

        #expect(decodedDiff == diff)
    }

    @Test func detailFromAnOlderMacDecodesWithoutTheNewFields() throws {
        let json = #"{"number":7,"title":"T","state":"Open","url":"https://example.invalid/7","checks":"passed","commits":3}"#
        let detail = try JSONDecoder().decode(RemotePullRequestDetail.self, from: Data(json.utf8))

        #expect(detail.commits == 3 && detail.body == nil && detail.reviewers == nil && detail.checkItems == nil)
    }

    @Test func changesFromAnOlderMacDecodeWithoutScopes() throws {
        let json = #"{"branch":"main","uncommitted":[],"committed":[],"isTruncated":false}"#
        let changes = try JSONDecoder().decode(RemoteChanges.self, from: Data(json.utf8))

        #expect(changes.edited == nil && changes.pullRequests == nil)
    }

    @Test func fileContentsBecomeNumberedContextLines() {
        let diff = RemoteFileDiff(fileContents: .text("one\ntwo\n"))

        #expect(diff.lines == [RemoteDiffLine(kind: .context, old: 1, new: 1, text: "one"), RemoteDiffLine(kind: .context, old: 2, new: 2, text: "two")])
        #expect(RemoteFileDiff(fileContents: .text("")).lines.isEmpty)
        #expect(RemoteFileDiff(fileContents: .binary).isBinary)
        #expect(RemoteFileDiff(fileContents: .tooLarge(bytes: 9)).isTruncated)
        #expect(RemoteFileDiff(fileContents: .text("a\nb\nc"), maxBytes: 1).isTruncated)
    }
}

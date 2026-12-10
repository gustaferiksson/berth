@testable import BerthCore
import Foundation
import Testing

struct IssueLinkedPullRequestsTests {
    private let issue = IssueRef(repository: "acme/billing", number: 57)

    private func timeline(_ nodes: [String]) -> Data {
        Data(#"{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue"},"issue":{"timelineItems":{"nodes":[\#(nodes.joined(separator: ","))]}}}}}"#.utf8)
    }

    private func node(_ repository: String, _ number: Int, _ state: String) -> String {
        #"{"__typename":"CrossReferencedEvent","source":{"__typename":"PullRequest","number":\#(number),"title":"T\#(number)","url":"https://github.com/\#(repository)/pull/\#(number)","state":"\#(state)","isDraft":false,"headRefName":"h\#(number)","repository":{"nameWithOwner":"\#(repository)"}}}"#
    }

    @Test func issueTimelineGivesOpenPullRequestsFirstThenMergedThenClosedAcrossRepositories() throws {
        let nodes = [node("acme/core", 3, "MERGED"), node("acme/web", 4, "CLOSED"), node("acme/hub", 5, "OPEN"), node("acme/web", 6, "OPEN")]
        let linked = try IssuePullRequests.parse(timeline(nodes)).get()
        #expect(linked.map(\.link) == [PullRequestLink(repository: "acme/hub", number: 5), PullRequestLink(repository: "acme/web", number: 6), PullRequestLink(repository: "acme/core", number: 3), PullRequestLink(repository: "acme/web", number: 4)])
        #expect(linked.map(\.isOpen) == [true, true, false, false])
    }

    @Test func berthLinkedPullRequestsJoinGitHubOnesWithoutDuplicates() {
        let native = [ItemPreview.Related(repository: "acme/web", number: 4, title: "Native", isPullRequest: true, state: "OPEN"), ItemPreview.Related(repository: "acme/web", number: 9, title: "Issue", isPullRequest: false, state: "OPEN")]
        let known = [ItemPreview.Related(repository: "Acme/Web", number: 4, title: "Known", isPullRequest: true, state: "Open"), ItemPreview.Related(repository: "acme/core", number: 9, title: "Other", isPullRequest: true, state: "Open")]
        let merged = ItemPreview.merging(native, pullRequests: known)
        #expect(merged.map(\.title) == ["Native", "Issue", "Other"])
    }

    @Test func memoryKeepsLinksAndVerdictsAndIgnoresFailures() throws {
        var memory = IssueLinkMemory()
        let linked = try IssuePullRequests.parse(timeline([node("acme/core", 3, "OPEN")])).get()
        memory.record(.success(linked), for: issue)
        memory.record(.failure(.requestFailed), for: issue)
        #expect(memory.links(of: issue) == [PullRequestLink(repository: "acme/core", number: 3)])

        let pullRequest = IssueRef(repository: "acme/billing", number: 58)
        memory.record(.failure(.numberIsPullRequest), for: pullRequest)
        #expect(memory.isNotIssue(pullRequest))
        #expect(memory.links(of: pullRequest) == nil)
        #expect(IssueLinkMemory(storage: memory.storage) == memory)
    }

    @Test func shortIssueReferencesAreReadFromProse() {
        #expect(IssueRef.shortNumbers(in: "Look at #1484 and issue 20, then Issue #21.") == [20, 21, 1484])
        #expect(IssueRef.shortNumbers(in: "see acme/web#9, [Image #1], [Pasted text #2 +8 lines], page#3, &#38; and #12abc").isEmpty)
        #expect(IssueRef.shortNumbers(in: "(#7)\n#8") == [7, 8])
    }

    @Test func ghCommandsAndURLsNameTheirPullRequests() {
        let text = """
        gh pr view 652 --repo acme/core --json title && gh pr diff #7 -R acme/web
        gh pr checkout 3
        gh pr create --repo acme/core --title x
        gh pr review 9 --repo="acme/hub" --approve
        curl https://github.com/acme/web/pull/12/files
        """
        #expect(PullRequestCommand.links(in: text) == [
            PullRequestLink(repository: "acme/web", number: 12),
            PullRequestLink(repository: "acme/core", number: 652),
            PullRequestLink(repository: "acme/web", number: 7),
            PullRequestLink(repository: "acme/hub", number: 9),
        ])
    }

    @Test func claudeToolCallsNameTheirPullRequestsAndPromptsTheirIssueNumbers() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/refs.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }

        let lines = [
            #"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"Review the work on issue 57"}}"#,
            #"{"type":"assistant","timestamp":"2026-10-29T09:01:00.000Z","message":{"content":[{"type":"text","text":"https://github.com/acme/skip/pull/1"},{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"gh pr view 3 --repo acme/core && gh pr diff 4 --repo acme/web"}},{"type":"tool_use","id":"t2","name":"Edit","input":{"file_path":"/x/a","new_string":"gh pr view 5 --repo acme/skip"}}]}}"#,
        ]
        try Data(lines.joined(separator: "\n").appending("\n").utf8).write(to: url)
        let summary = try #require(Transcript.summary(of: url))
        #expect(summary.issueNumbers == [57])
        #expect(summary.referencedPullRequests == [PullRequestLink(repository: "acme/core", number: 3), PullRequestLink(repository: "acme/web", number: 4)])
    }

    @Test func codexFunctionCallsNameTheirPullRequests() throws {
        let call = #"{"timestamp":"2026-01-02T10:01:00.000Z","type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"gh pr view 3 --repo acme/core\"}","call_id":"c"}}"#
        let output = #"{"timestamp":"2026-01-02T10:01:01.000Z","type":"response_item","payload":{"type":"function_call_output","call_id":"c","output":"gh pr view 9 --repo acme/skip"}}"#
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }

        try Data((call + "\n" + output + "\n").utf8).write(to: url)
        #expect(CodexRollout.pullRequests(in: url, from: 0).referenced == [PullRequestLink(repository: "acme/core", number: 3)])
    }
}

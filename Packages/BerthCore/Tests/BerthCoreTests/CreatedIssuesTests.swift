@testable import BerthCore
import Foundation
import Testing

struct CreatedIssuesTests {
    private func call(_ id: String, _ name: String, _ input: String) -> String {
        #"{"type":"assistant","timestamp":"2026-10-29T09:01:00.000Z","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
    }

    private func result(_ id: String, _ content: String, isError: Bool = false) -> String {
        #"{"type":"user","timestamp":"2026-10-29T09:02:00.000Z","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","is_error":\#(isError),"content":"\#(content)"}]}}"#
    }

    private func load(_ lines: [String], after known: (size: Int, lastPrompt: Date, branches: [String], pullRequests: [PullRequestLink], issueRefs: [IssueRef], context: SessionContext?)? = nil, createdIssues: [IssueRef] = []) throws -> SessionSummary? {
        let url = FileManager.default.temporaryDirectory.appending(path: "berth-\(UUID().uuidString)/-x/created.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent()) }

        let start = #"{"type":"user","cwd":"/x","timestamp":"2026-10-29T09:00:00.000Z","message":{"content":"File the follow-ups for https://github.com/acme/web/issues/5"}}"#
        try Data(([start] + lines).joined(separator: "\n").appending("\n").utf8).write(to: url)
        return Transcript.summary(of: url, after: known, createdIssues: createdIssues)
    }

    @Test func issuesFiledWithGhAndTheGitHubToolAreCreatedNotTyped() throws {
        let summary = try #require(try load([
            call("t1", "Bash", #"{"command":"gh issue create --title A --body B"}"#),
            result("t1", "\\nCreating issue in Acme/Web\\n\\nhttps://github.com/Acme/Web/issues/88"),
            call("t2", "mcp__github__create_issue", #"{"owner":"acme","repo":"api","title":"C"}"#),
            result("t2", #"{\"number\":14,\"html_url\":\"https://github.com/acme/api/issues/14\",\"url\":\"https://api.github.com/repos/acme/api/issues/14\"}"#),
            call("t3", "Bash", #"{"command":"gh issue create --title D"}"#),
            result("t3", "https://github.com/acme/web/issues/99", isError: true),
            call("t4", "Bash", #"{"command":"gh issue list"}"#),
            result("t4", "https://github.com/acme/web/issues/7"),
            call("t5", "Bash", #"{"command":"gh issue create --title A --body B"}"#),
            result("t5", "https://github.com/acme/web/issues/88"),
        ]))
        #expect(summary.createdIssues == [IssueRef(repository: "acme/web", number: 88), IssueRef(repository: "acme/api", number: 14)])
        #expect(summary.issueRefs == [IssueRef(repository: "acme/web", number: 5)])
    }

    @Test func replCallsCountAndOnlyBareUrlLinesInShellOutputAreTaken() throws {
        let summary = try #require(try load([
            call("r1", "REPL", #"{"code":"await $`gh issue create --title A --body B`.text()"}"#),
            result("r1", "https://github.com/acme/web/issues/70"),
            call("r2", "Bash", #"{"command":"gh issue create --title B && gh issue view 9"}"#),
            result("r2", "see https://github.com/acme/web/issues/9 for context\\nhttps://github.com/acme/api/issues/71\\nlinked to https://github.com/acme/web/issues/8"),
            call("r3", "REPL", #"{"code":"await $`gh issue list`.text()"}"#),
            result("r3", "https://github.com/acme/web/issues/72"),
        ]))
        #expect(summary.createdIssues == [IssueRef(repository: "acme/web", number: 70), IssueRef(repository: "acme/api", number: 71)])
    }

    @Test func aSessionThatFilesManyIssuesIsNotASweepAndFormsNoTaskKeys() throws {
        let lines = (1...6).flatMap { [call("t\($0)", "Bash", #"{"command":"gh issue create --title N"}"#), result("t\($0)", "https://github.com/acme/web/issues/\(100 + $0)")] }
        let summary = try #require(try load(lines))
        #expect(summary.createdIssues.count == 6)

        let task = TaskSession(id: "a", lastPrompt: .now, repository: "acme/web", repositories: ["acme/web"], typedIssues: summary.issueRefs, closingIssues: [], pullRequests: [], branches: [])
        #expect(task.keys == [IssueRef(repository: "acme/web", number: 5).key])
    }

    @Test func issuesFromEarlierScansAreKeptAndNewOnesAreAppended() throws {
        let earlier = IssueRef(repository: "acme/web", number: 61)
        let known = (size: 1, lastPrompt: Date.distantPast, branches: [String](), pullRequests: [PullRequestLink](), issueRefs: [IssueRef](), context: SessionContext?.none)
        let summary = try #require(try load([call("t1", "Bash", #"{"command":"gh issue create --title A"}"#), result("t1", "https://github.com/acme/web/issues/62")], after: known, createdIssues: [earlier]))
        #expect(summary.createdIssues == [earlier, IssueRef(repository: "acme/web", number: 62)])
    }
}

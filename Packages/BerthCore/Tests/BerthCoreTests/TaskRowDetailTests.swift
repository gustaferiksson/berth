@testable import BerthCore
import Foundation
import Testing

struct TaskRowDetailTests {
    private let roots = ["/work/api-copy": "/code/api"]

    private func session(_ path: String, branch: String? = "main", agent: Agent = .claude) -> SessionSummary {
        SessionSummary(id: path, cwd: path, title: path, lastActivity: .now, branch: branch, agent: agent)
    }

    @Test func taskRowsShowOnlyDifferingRepositoriesAndBranches() {
        let api = session("/work/api-copy", branch: "feature", agent: .codex)
        let same = session("/code/api", branch: "feature")
        let web = session("/code/web")
        let shared = TaskRowDetail(session: api, peers: [api, same], repositoryRoots: roots, hasPullRequest: false, taskTitle: "Export", isInNeedsAttention: false)
        #expect(shared.repository == nil)
        #expect(shared.branch == nil)
        #expect(shared.taskTitle == nil)
        #expect(shared.harness == "Codex")

        let differing = TaskRowDetail(session: web, peers: [api, web, same], repositoryRoots: roots, hasPullRequest: false, taskTitle: "Export", isInNeedsAttention: false)
        #expect(differing.repository == "web")
        #expect(differing.branch == "main")
        #expect(differing.harness == nil)
        #expect(TaskRowDetail.repositoryNames(of: [api, web, same], repositoryRoots: roots) == ["api", "web"])
    }

    @Test func attentionShowsTaskAndRepositoryWhilePullRequestsHideBranches() {
        let api = session("/work/api-copy", branch: "feature")
        let peers = [api, session("/code/api")]
        let waiting = TaskRowDetail(session: api, peers: peers, repositoryRoots: roots, hasPullRequest: false, taskTitle: "Export", isInNeedsAttention: true)
        #expect(waiting.taskTitle == "Export")
        #expect(waiting.repository == "api")
        #expect(waiting.branch == "feature")
        let withPR = TaskRowDetail(session: api, peers: peers, repositoryRoots: roots, hasPullRequest: true, taskTitle: "Export", isInNeedsAttention: true)
        #expect(withPR.branch == nil)
    }

    @Test(arguments: [nil, "main", "fix"] as [String?])
    func looseRowsShowRepositoryAndOnlyNonMainBranches(branch: String?) {
        let loose = TaskRowDetail(session: session("/code/api", branch: branch), peers: [], repositoryRoots: roots, hasPullRequest: false, taskTitle: "Export", isInNeedsAttention: true)
        #expect(loose.repository == "api")
        #expect(loose.taskTitle == nil)
        #expect(loose.branch == (branch == "fix" ? "fix" : nil))
    }
}

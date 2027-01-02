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
        let shared = TaskRowDetail(session: api, peers: [api, same], repositoryRoots: roots, hasPullRequest: false)
        #expect(shared.repository == nil)
        #expect(shared.branch == nil)
        #expect(shared.agent == .codex)

        let differing = TaskRowDetail(session: web, peers: [api, web, same], repositoryRoots: roots, hasPullRequest: false)
        #expect(differing.repository == "web")
        #expect(differing.branch == "main")
        #expect(differing.agent == nil)
        #expect(TaskRowDetail.repositoryNames(of: [api, web, same], repositoryRoots: roots) == ["api", "web"])
    }

    @Test func pullRequestsHideBranches() {
        let api = session("/work/api-copy", branch: "feature")
        let peers = [api, session("/code/api")]
        #expect(TaskRowDetail(session: api, peers: peers, repositoryRoots: roots, hasPullRequest: false).branch == "feature")
        #expect(TaskRowDetail(session: api, peers: peers, repositoryRoots: roots, hasPullRequest: true).branch == nil)
    }

    @Test(arguments: [nil, "main", "fix"] as [String?]) func looseRowsShowRepositoryAndOnlyNonMainBranches(branch: String?) {
        let loose = TaskRowDetail(session: session("/code/api", branch: branch), peers: [], repositoryRoots: roots, hasPullRequest: false)
        #expect(loose.repository == "api")
        #expect(loose.branch == (branch == "fix" ? "fix" : nil))
    }
}

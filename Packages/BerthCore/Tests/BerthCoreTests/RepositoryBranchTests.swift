@testable import BerthCore
import Foundation
import Testing

struct RepositoryBranchTests {
    @Test func readsTheCheckedOutBranchFromAMainCheckoutAndALinkedWorktree() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "branch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appending(path: "repository")
        let worktree = root.appending(path: "repository.worktrees/fixture")
        let linked = main.appending(path: ".git/worktrees/fixture")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: worktree.appending(path: "src"), withIntermediateDirectories: true)
        try "ref: refs/heads/feature/main-work\n".write(to: main.appending(path: ".git/HEAD"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/fixture\n".write(to: linked.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        try "gitdir: \(linked.path)\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)
        #expect(RepositoryRoot.currentBranch(main.path) == "feature/main-work")
        #expect(RepositoryRoot.currentBranch(worktree.appending(path: "src").path) == "fixture")

        try "0123456789abcdef\n".write(to: main.appending(path: ".git/HEAD"), atomically: true, encoding: .utf8)
        #expect(RepositoryRoot.currentBranch(main.path) == nil)
        #expect(RepositoryRoot.currentBranch(root.path) == nil)
    }
}

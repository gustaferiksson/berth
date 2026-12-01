@testable import BerthCore
import Foundation
import Testing

final class PullRequestCopyTests {
    private let base = FileManager.default.temporaryDirectory.appending(path: "berth-copy-\(UUID().uuidString)").resolvingSymlinksInPath()
    private let link = PullRequestLink(repository: "Acme/Billing", number: 7)

    init() throws {
        ReviewGitTests.isolatedGitConfig
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: base)
    }

    @discardableResult
    private func git(_ repo: URL, _ arguments: String...) async throws -> String {
        try await String(decoding: ReviewGit.git(arguments, in: repo.path), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func repository() async throws -> (repo: URL, head: String) {
        let repo = base.appending(path: "repo")
        try FileManager.default.createDirectory(at: repo.appending(path: "node_modules/dep"), withIntermediateDirectories: true)
        try await git(repo, "init", "--quiet", "-b", "main")
        try "kept".write(to: repo.appending(path: "a.txt"), atomically: true, encoding: .utf8)
        try "node_modules/\n".write(to: repo.appending(path: ".gitignore"), atomically: true, encoding: .utf8)
        try "ignored dependency".write(to: repo.appending(path: "node_modules/dep/index.js"), atomically: true, encoding: .utf8)
        try await git(repo, "add", "a.txt", ".gitignore")
        try await git(repo, "commit", "--quiet", "-m", "first")
        try "pull request".write(to: repo.appending(path: "b.txt"), atomically: true, encoding: .utf8)
        try await git(repo, "add", ".")
        try await git(repo, "commit", "--quiet", "-m", "second")
        return try await (repo, git(repo, "rev-parse", "HEAD"))
    }

    @Test func copiesTheHeadTreeAndCloneDependenciesWithoutTouchingTheRepository() async throws {
        let (repo, head) = try await repository()
        let before = try await git(repo, "for-each-ref") + git(repo, "status", "--porcelain", "--ignored")
        let cache = base.appending(path: "cache")

        let copy = try await PullRequestCopy.build(link: link, head: head, repositoryRoot: repo.path, in: cache)

        #expect(try String(contentsOf: copy.appending(path: "b.txt"), encoding: .utf8) == "pull request")
        #expect(FileManager.default.fileExists(atPath: copy.appending(path: "node_modules/dep/index.js").path))
        #expect(!FileManager.default.fileExists(atPath: copy.appending(path: ".git").path))
        #expect(copy.path.hasSuffix("/acme-billing/7-\(head.prefix(12))"))
        #expect(try await git(repo, "for-each-ref") + git(repo, "status", "--porcelain", "--ignored") == before)
        #expect(!FileManager.default.fileExists(atPath: repo.appending(path: ".git/FETCH_HEAD").path))
    }

    @Test func linksDependenciesWhenCloningTakesTooLong() async throws {
        let (repo, head) = try await repository()

        let copy = try PullRequestCopy.buildBlocking(link: link, head: head, repositoryRoot: repo.path, cache: base.appending(path: "slow"), cloneBudget: 0)

        let target = try FileManager.default.destinationOfSymbolicLink(atPath: copy.appending(path: "node_modules").path)
        #expect(target == repo.appending(path: "node_modules").path)
    }

    @Test func refusesACommitThatIsNotLocal() async throws {
        let (repo, _) = try await repository()

        await #expect(throws: PullRequestCopyError.missingCommit) {
            try await PullRequestCopy.build(link: link, head: String(repeating: "a", count: 40), repositoryRoot: repo.path, in: base.appending(path: "cache"))
        }
        await #expect(throws: PullRequestCopyError.invalidHead) {
            try await PullRequestCopy.build(link: link, head: "../x", repositoryRoot: repo.path, in: base.appending(path: "cache"))
        }
    }

    @Test func prunesFinishedSupersededOldAndSurplusCopiesButKeepsOpenOnes() throws {
        let cache = base.appending(path: "prune")
        let now = Date.now
        func copy(_ number: Int, _ sha: String, age: TimeInterval, repository: String = "acme-billing") throws -> URL {
            let folder = cache.appending(path: "\(repository)/\(number)-\(sha)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let marker = folder.appending(path: PullRequestCopy.marker)
            try "x".write(to: marker, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: marker.path)
            return folder
        }
        let finished = try copy(1, "aaaaaaaaaaaa", age: 10)
        let superseded = try copy(2, "bbbbbbbbbbbb", age: 500)
        let newest = try copy(2, "cccccccccccc", age: 20)
        let stale = try copy(3, "dddddddddddd", age: 8 * 24 * 3600)
        let open = try copy(4, "eeeeeeeeeeee", age: 8 * 24 * 3600)
        let surplus = try (10..<16).map { try copy($0, "ffffffffffff", age: TimeInterval(100 + $0)) }

        PullRequestCopy.prune(in: cache, keeping: [open], finished: [PullRequestLink(repository: "acme/billing", number: 1)], now: now)

        let exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        #expect(!exists(finished), "finished")
        #expect(!exists(superseded), "superseded")
        #expect(!exists(stale), "stale")
        #expect(exists(newest) && exists(open))
        #expect(surplus.filter(exists).count == PullRequestCopy.maxCopies - 1)
        #expect(exists(surplus[0]) && !exists(surplus[5]))
    }

    @Test func trustsOnlyOwnPullRequestsFromTheSameRepository() {
        let own = Data(#"{"author":{"login":"Mara"},"isCrossRepository":false}"#.utf8)
        let fork = Data(#"{"author":{"login":"mara"},"isCrossRepository":true}"#.utf8)

        #expect(PullRequestTrust(pullRequest: own, viewer: Data("mara\n".utf8))?.isOwn == true)
        #expect(PullRequestTrust(pullRequest: own, viewer: Data("jon".utf8))?.isOwn == false)
        #expect(PullRequestTrust(pullRequest: fork, viewer: Data("mara".utf8))?.isOwn == false)
        #expect(PullRequestTrust(pullRequest: Data("{}".utf8), viewer: Data("mara".utf8)) == nil)
    }
}

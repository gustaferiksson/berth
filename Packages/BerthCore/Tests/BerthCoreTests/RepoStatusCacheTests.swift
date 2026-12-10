import BerthCore
import Foundation
import Testing

struct RepoStatusCacheTests {
    private typealias Cache = RepoStatusCache<String>

    private func repository() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "repo-status-\(UUID().uuidString)")
        let git = folder.appending(path: ".git")
        try FileManager.default.createDirectory(at: git.appending(path: "refs/heads"), withIntermediateDirectories: true)
        try "ref: refs/heads/feature\n".write(to: git.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        try "index v1".write(to: git.appending(path: "index"), atomically: true, encoding: .utf8)
        try "abc".write(to: git.appending(path: "refs/heads/feature"), atomically: true, encoding: .utf8)
        return folder
    }

    @Test func fingerprintChangesWhenHeadIndexOrBranchRefChange() throws {
        let folder = try repository()
        defer { try? FileManager.default.removeItem(at: folder) }

        let git = folder.appending(path: ".git")
        let before = try #require(Cache.fingerprint(ofRepositoryAt: folder.path))
        #expect(Cache.fingerprint(ofRepositoryAt: folder.path) == before)

        try "unrelated".write(to: git.appending(path: "FETCH_HEAD"), atomically: true, encoding: .utf8)
        #expect(Cache.fingerprint(ofRepositoryAt: folder.path) == before)

        try "ref: refs/heads/other\n".write(to: git.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        let moved = try #require(Cache.fingerprint(ofRepositoryAt: folder.path))
        #expect(moved != before)

        try "index version two".write(to: git.appending(path: "index"), atomically: true, encoding: .utf8)
        let staged = try #require(Cache.fingerprint(ofRepositoryAt: folder.path))
        #expect(staged != moved)

        try "ref: refs/heads/feature\n".write(to: git.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        try "abcdef".write(to: git.appending(path: "refs/heads/feature"), atomically: true, encoding: .utf8)
        #expect(Cache.fingerprint(ofRepositoryAt: folder.path) != staged)
    }

    @Test func fingerprintOfAFolderWithoutGitIsNil() {
        #expect(Cache.fingerprint(ofRepositoryAt: FileManager.default.temporaryDirectory.path + "/none-\(UUID().uuidString)") == nil)
    }

    @Test func openPullRequestsGoStaleBeforeMergedOnes() {
        let fetched = Date(timeIntervalSince1970: 1_000_000)
        let open = Cache.Lookup(repository: "Acme/Billing", pullRequest: "open", state: .open, fetchedAt: fetched)
        let merged = Cache.Lookup(repository: "Acme/Billing", pullRequest: "merged", state: .merged, fetchedAt: fetched)
        let closed = Cache.Lookup(repository: "Acme/Billing", pullRequest: "closed", state: .closed, fetchedAt: fetched)
        let none = Cache.Lookup(repository: "Acme/Billing", pullRequest: nil, state: nil, fetchedAt: fetched)
        let soon = fetched.addingTimeInterval(60)
        let later = fetched.addingTimeInterval(10 * 60)
        let tomorrow = fetched.addingTimeInterval(24 * 3600)

        #expect([open, merged, closed, none].allSatisfy { Cache.isFresh($0, now: soon) })
        #expect(!Cache.isFresh(open, now: later))
        #expect(!Cache.isFresh(none, now: later))
        #expect(Cache.isFresh(merged, now: later))
        #expect(Cache.isFresh(closed, now: later))
        #expect(!Cache.isFresh(merged, now: tomorrow))
        #expect(!Cache.isFresh(closed, now: tomorrow))
    }

    @Test func pruningDropsOldLookupsAndMissingFolders() throws {
        let folder = try repository()
        defer { try? FileManager.default.removeItem(at: folder) }

        let now = Date(timeIntervalSince1970: 100_000_000)
        var cache = Cache()
        cache.summaries[folder.path] = Cache.Summary(branch: "feature", base: nil, ahead: 0, behind: 0, changedFiles: 0, fingerprint: nil)
        cache.summaries["/missing/\(UUID().uuidString)"] = Cache.Summary(branch: "gone", base: nil, ahead: 0, behind: 0, changedFiles: 0, fingerprint: nil)
        cache.branches["recent"] = Cache.Lookup(repository: "Acme/Billing", pullRequest: nil, state: nil, fetchedAt: now.addingTimeInterval(-3600))
        cache.numbers["old"] = Cache.Lookup(repository: "Acme/Billing", pullRequest: "#1", state: .merged, fetchedAt: now.addingTimeInterval(-31 * 24 * 3600))
        cache.prune(now: now)

        #expect(Set(cache.summaries.keys) == [folder.path])
        #expect(Set(cache.branches.keys) == ["recent"])
        #expect(cache.numbers.isEmpty)
    }

    @Test func savedCacheRoundTripsAndAnotherSchemaIsDropped() {
        let url = FileManager.default.temporaryDirectory.appending(path: "repo-status-\(UUID().uuidString)/cache.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        var cache = Cache()
        cache.summaries["/work/billing"] = Cache.Summary(branch: "usage", base: "origin/main", ahead: 2, behind: 1, changedFiles: 3, fingerprint: "head|-")
        cache.branches[Cache.branchKey(repository: "Acme/Billing", branch: "usage")] = Cache.Lookup(repository: "Acme/Billing", pullRequest: "#72", state: .open, fetchedAt: Date(timeIntervalSince1970: 5))
        cache.save(to: url)

        #expect(Cache.load(from: url) == cache)
        #expect(Cache.branchKey(repository: "Acme/Billing", branch: "usage") == Cache.branchKey(repository: "acme/billing", branch: "usage"))

        var other = cache
        other.schemaVersion = Cache.schema + 1
        other.save(to: url)
        #expect(Cache.load(from: url) == Cache())
    }
}

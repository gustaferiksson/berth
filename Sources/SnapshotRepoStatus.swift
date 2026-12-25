import Foundation

extension Snapshot {
    #if DEBUG
    static let probesRepoStatus: String? = UserDefaults.standard.string(forKey: "snapshotRepoStatus")
    #else
    static let probesRepoStatus: String? = nil
    #endif

    static var fixturesPullRequests: Bool { output != nil && probesRepoStatus == nil }

    #if DEBUG
    static var cachesRepoStatus: Bool { probesRepoStatus != nil && usesTemporaryHome }
    #else
    static var cachesRepoStatus: Bool { false }
    #endif
}

#if DEBUG
import BerthCore

extension Snapshot {
    static func captureRepoStatus(store: Store, fixture: String) async -> Never {
        func fail(_ reason: String) -> Never {
            print("repo status FAIL \(reason)")
            exit(1)
        }

        let repositories = ((try? FileManager.default.contentsOfDirectory(atPath: fixture + "/repos")) ?? []).sorted().map { fixture + "/repos/" + $0 }
        guard repositories.count > 1 else { fail("no repositories in \(fixture)/repos") }

        let session = "probe"
        var counted = ProcessLaunches.all
        var began = ContinuousClock.now
        func report(_ phase: String) {
            let now = ProcessLaunches.all
            let delta = now.compactMap { key, value in value > counted[key, default: 0] ? (key, value - counted[key, default: 0]) : nil }.sorted { $0.0 < $1.0 }
            let elapsed = (ContinuousClock.now - began).components
            let milliseconds = Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
            let sum = { (tool: String) in delta.filter { $0.0.hasPrefix(tool + " ") }.reduce(0) { $0 + $1.1 } }
            print("repo status \(phase): \(String(format: "%.0f", milliseconds)) ms, git \(sum("git")), gh \(sum("gh")) (\(delta.map { "\($0.0) \($0.1)" }.joined(separator: ", ")))")
            counted = now
            began = .now
        }

        store.openShell(cwd: repositories[0], command: nil)
        store.tabs.replaceAll(store.tabs.map { $0.id == store.selectedTabID ? Tab(id: $0.id, kind: .claude, cwd: repositories[0], sessionID: session, terminal: $0.terminal) : $0 })
        store.addedReviewFolders[session] = Array(repositories.dropFirst())
        if AppAction.showChanges.isAvailable(in: store) { AppAction.showChanges.perform(on: store) }
        store.prepareReviewModel()
        guard let ownModel = store.reviewModels[session] else { fail("no review model, pass -reviewEnabled YES") }

        let own = ReviewRepository(root: RepositoryRoot.resolve(repositories[0]), folder: repositories[0], isEdited: false)
        let extras = (store.reviewRepositories[session] ?? []).compactMap { repository in store.reviewModels[Store.reviewKey(session, root: repository.root)].map { (repository, $0) } }
        let expanded = Set(([own] + extras.map(\.0)).prefix(1 + UserDefaults.standard.integer(forKey: "snapshotRepoStatusExpanded")).map(\.root))
        let openReview = { await store.prepareReviewRepositories([(own, ownModel)] + extras, loading: expanded, of: session) }
        let deadline = ContinuousClock.now + .seconds(30)
        while store.reviewRepositories[session]?.count != repositories.count - 1 || store.reviewRepositories[session]?.contains(where: { store.repositories[$0.root] == nil }) != false, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        report("setup")
        await openReview()
        report("open review, \(repositories.count) repositories")
        let branches = Set(([(own, ownModel)] + extras).compactMap { item in item.1.branch.flatMap { store.pullRequestBranch(inRoot: item.0.root, branch: $0) } })
        await store.fetchPullRequests(branches.filter { !store.isFresh($0) })
        report("poll tick inside the lifetime, \(branches.count) branches")
        await store.fetchPullRequests(branches)
        report("poll tick after the lifetime, \(branches.count) branches")
        await openReview()
        report("open review settles, second pass")
        await openReview()
        report("switch away and back")
        await store.refreshReview()
        report("refresh button")
        let roots = store.sessionReviewModels.compactMap { $0.changes?.root ?? $0.folder }
        await store.watchReview(roots)
        try? await Task.sleep(for: .seconds(1))
        began = .now
        try? "edit".write(toFile: repositories[3] + "/probe-edit.txt", atomically: true, encoding: .utf8)
        try? await Task.sleep(for: .seconds(5))
        report("one file edited in one repository (5 s)")
        let idle = UserDefaults.standard.integer(forKey: "snapshotRepoStatusIdle")
        if idle > 0 {
            began = .now
            try? await Task.sleep(for: .seconds(idle))
            report("idle \(idle) s")
        }
        store.flushRepoStatus()
        print("repo status cache file \(Store.repoStatusFile.path) \(FileManager.default.fileExists(atPath: Store.repoStatusFile.path) ? "exists" : "missing")")
        print("repo status shown: \(roots.count) roots, \(store.pullRequests.values.compactMap(\.self).count) branch pull requests")
        exit(0)
    }
}
#endif

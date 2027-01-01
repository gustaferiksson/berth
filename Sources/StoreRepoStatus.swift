import BerthCore
import Foundation

extension Store {
    func refreshPullRequests() {
        guard Snapshot.output == nil, !isFetchingPullRequests else { return }

        #if DEBUG
        guard !Snapshot.usesBusySidebar else { return }

        #endif

        let sessions = pinnedSessions + groups.flatMap(\.sessions) + archivedSessions
        refreshIssueLinks()
        let watched = transcriptWatches.compactMap { id, watch -> PullRequestLink? in
            guard let number = watch.number,
                  let repo = watch.repository ?? sessionsByID[id].flatMap({ repositoryRoots[$0.checkout] }).flatMap({ repositories[$0] ?? nil })
            else { return nil }

            return PullRequestLink(repository: repo.lowercased(), number: number)
        }
        let now = Date.now
        let branches = Set(sessions.flatMap(pullRequestBranches)).filter { !isFresh($0, now: now) }
        let linked = Set((sessions.flatMap(\.pullRequests) + sessions.flatMap(relatedPullRequests(of:)) + watched + projectPullRequests).filter { [nil, .open, .draft].contains(linkedPullRequests[$0]?.state) })
            .filter { link in !(statusCache.numbers[StatusCache.numberKey(repository: link.repository, number: link.number)].map { StatusCache.isFresh($0, now: now) } ?? false) }
        guard !branches.isEmpty || !linked.isEmpty else { return tellOrchestratorsAboutPullRequests() }

        isFetchingPullRequests = true
        Task {
            await fetchPullRequests(branches, linked: linked)
            isFetchingPullRequests = false
            tellOrchestratorsAboutPullRequests()
        }
    }

    func isFresh(_ branch: PullRequestBranch, now: Date = .now) -> Bool {
        statusCache.branches[StatusCache.branchKey(repository: branch.repository, branch: branch.branch)].map { StatusCache.isFresh($0, now: now) } ?? false
    }

    func fetchPullRequests(_ branches: Set<PullRequestBranch>, linked: Set<PullRequestLink> = []) async {
        let fetched = await Task.detached { await PullRequestStatus.fetch(branches, linked: linked) }.value
        let now = Date.now
        for (branch, pullRequest) in fetched.branches {
            statusCache.branches[StatusCache.branchKey(repository: branch.repository, branch: branch.branch)] = StatusCache.Lookup(repository: branch.repository, pullRequest: pullRequest, state: pullRequest?.state, fetchedAt: now)
        }
        for (link, pullRequest) in fetched.linked {
            statusCache.numbers[StatusCache.numberKey(repository: link.repository, number: link.number)] = StatusCache.Lookup(repository: link.repository, pullRequest: pullRequest, state: pullRequest.state, fetchedAt: now)
        }
        saveRepoStatus()
        let merged = pullRequests.merging(fetched.branches) { $1 }
        if merged != pullRequests { pullRequests = merged }
        let mergedLinked = linkedPullRequests.merging(fetched.linked) { $1 }
        if mergedLinked != linkedPullRequests { linkedPullRequests = mergedLinked }
        formTasks()
    }

    func loadRepoStatus() async {
        guard persistsTabs else { return }

        let stored = await Task.detached { StatusCache.load(from: Self.repoStatusFile) }.value
        statusCache.summaries.merge(stored.summaries) { current, _ in current }
        statusCache.branches.merge(stored.branches) { current, _ in current }
        statusCache.numbers.merge(stored.numbers) { current, _ in current }
        let branches = Dictionary(stored.branches.compactMap { key, lookup in key.split(separator: "\u{1F}", maxSplits: 1).last.map { (PullRequestBranch(repository: lookup.repository, branch: String($0)), lookup.pullRequest) } }) { first, _ in first }
        let linked = Dictionary(stored.numbers.compactMap { key, lookup in Int(key.split(separator: "#").last ?? "").flatMap { number in lookup.pullRequest.map { (PullRequestLink(repository: lookup.repository, number: number), $0) } } }) { first, _ in first }
        pullRequests = branches.merging(pullRequests) { _, current in current }
        linkedPullRequests = linked.merging(linkedPullRequests) { _, current in current }
        formTasks()
    }

    func recordRepoStatus(_ changes: ReviewChanges, _ status: ReviewBranchStatus?, in folder: String) {
        let summary = StatusCache.Summary(branch: changes.branch, base: changes.base, ahead: status?.ahead ?? 0, behind: status?.behind ?? 0, changedFiles: changes.uncommitted.count + changes.committed.count, fingerprint: StatusCache.fingerprint(ofRepositoryAt: changes.root, base: changes.base))
        guard statusCache.summaries[folder] != summary else { return }

        statusCache.summaries[folder] = summary
        saveRepoStatus()
    }

    private func saveRepoStatus() {
        guard persistsTabs, repoStatusSave == nil else { return }

        repoStatusSave = Task {
            guard await (try? Task.sleep(for: .seconds(60))) != nil else { return }

            repoStatusSave = nil
            let cache = statusCache
            await Task.detached { Self.write(cache) }.value
        }
    }

    func flushRepoStatus() {
        guard let pending = repoStatusSave else { return }

        pending.cancel()
        repoStatusSave = nil
        Self.write(statusCache)
    }

    private nonisolated static func write(_ cache: StatusCache) {
        var pruned = cache
        pruned.prune(now: .now)
        pruned.save(to: repoStatusFile)
    }
}

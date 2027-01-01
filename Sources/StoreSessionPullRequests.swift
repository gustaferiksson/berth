import BerthCore
import Foundation

extension Store {
    func pullRequests(of session: SessionSummary) -> [SessionPullRequest] {
        let repository = repositoryRoots[session.checkout].flatMap { repositories[$0] ?? nil }
        let related = relatedPullRequests(of: session).compactMap { link in linkedPullRequests[link].map { SessionPullRequest(repository: link.repository, pullRequest: $0, head: $0.headRefName) } }
        return PullRequestSelection.order(ownPullRequests(of: session) + related, currentRepository: repository, branches: session.branches)
    }

    func ownPullRequests(of session: SessionSummary) -> [SessionPullRequest] {
        let repository = repositoryRoots[session.checkout].flatMap { repositories[$0] ?? nil }
        let linked = session.pullRequests.compactMap { link in linkedPullRequests[link].map { SessionPullRequest(repository: link.repository, pullRequest: $0, head: $0.headRefName) } }
        let looked = repository.map { repository in session.branches.compactMap { branch in (pullRequest(on: PullRequestBranch(repository: repository, branch: branch), of: session.id) ?? nil).map { SessionPullRequest(repository: repository, pullRequest: $0, head: branch) } } } ?? []
        return PullRequestSelection.order(linked + looked, currentRepository: repository, branches: session.branches)
    }

    func pullRequestCount(of members: [SessionSummary], in task: StoredTask) -> Int {
        Set(members.flatMap { currentPullRequests(of: $0, in: task) }.map { "\($0.repository.lowercased())#\($0.number)" }).count
    }

    func currentPullRequests(of session: SessionSummary, in task: StoredTask?, pullRequests: [SessionPullRequest]? = nil) -> [SessionPullRequest] {
        PullRequestSelection.current(pullRequests ?? self.pullRequests(of: session), branch: session.branches.first) { candidate in
            task?.issue.map { issue in candidate.pullRequest.closingIssues.contains { $0.ref == issue } } ?? false
        }
    }

    func pullRequestWatch(for sessionID: String, pullRequests: [SessionPullRequest]? = nil) -> PullRequestWatch? {
        #if DEBUG
        if let fixture = fakeWatches[sessionID] { return fixture }
        #endif
        guard let watch = transcriptWatches[sessionID], let live = rowState(of: .session(sessionID)).live,
              watch.since >= (live.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) } ?? .distantPast),
              Date.now < watch.expiresAt
        else { return nil }

        let session = rowState(of: .session(sessionID)).session
        let repo = watch.repository ?? session.flatMap { repositoryRoots[$0.checkout] }.flatMap { repositories[$0] ?? nil }
        let target = if let number = watch.number {
            repo.flatMap { linkedPullRequests[PullRequestLink(repository: $0.lowercased(), number: number)] }
                ?? (pullRequests ?? session.map(ownPullRequests(of:)) ?? []).first { $0.number == number && (repo == nil || $0.repository.lowercased() == repo?.lowercased()) }?.pullRequest
        } else {
            (pullRequests ?? session.map(ownPullRequests(of:)))?.first?.pullRequest
        }
        if let target, [.merged, .closed].contains(target.state) {
            if watch.number != nil || target.closedAt.map({ $0 >= watch.since }) == true { return nil }

            return watch
        }
        return PullRequestWatch(number: watch.number ?? target?.number, repository: repo, since: watch.since)
    }

    func pullRequest(for session: SessionSummary) -> PullRequest? {
        pullRequests(of: session).first?.pullRequest
    }

    func pullRequestTarget(forSession sessionID: String) -> (repository: String, pullRequest: PullRequest)? {
        guard let first = sessionsByID[sessionID].flatMap({ pullRequests(of: $0).first }) else { return nil }

        return (first.repository, first.pullRequest)
    }

    func pullRequest(in folder: String, branch: String, of sessionID: String) -> (repository: String, pullRequest: PullRequest?)? {
        guard let repository = repositoryRoots[folder].flatMap({ repositories[$0] ?? nil }), let pullRequest = pullRequest(on: PullRequestBranch(repository: repository, branch: branch), of: sessionID) else { return nil }

        return (repository, pullRequest)
    }

    func pullRequest(on branch: PullRequestBranch, of sessionID: String) -> PullRequest?? {
        pullRequests[branch].map { found in
            found.flatMap { pullRequestMemory.isUnlinked(PullRequestLink(repository: branch.repository, number: $0.number), of: sessionID) ? nil : $0 }
        }
    }

    func unlinkPullRequest(_ link: PullRequestLink, inReviewOf model: ReviewModel) {
        guard let sessionID = reviewModels.first(where: { $0.value === model })?.key.split(separator: "\n").first.map(String.init) else { return }

        let others = (task(containing: sessionID)?.sessionIDs ?? []).filter { id in
            id != sessionID && sessionsByID[id].map(pullRequests(of:))?.contains { PullRequestLink(repository: $0.repository, number: $0.number) == link } == true
        }
        setUnlinked(true, link, of: [sessionID] + others, undoManager: windowUndoManager)
    }

    func setUnlinked(_ isUnlinked: Bool, _ link: PullRequestLink, of sessionIDs: [String], undoManager: UndoManager?) {
        var memory = pullRequestMemory
        for id in sessionIDs { memory.setUnlinked(isUnlinked, link, of: id) }
        for index in summaries.indices where sessionIDs.contains(summaries[index].id) {
            summaries[index].pullRequests = memory.merged([], of: summaries[index].id)
        }
        pullRequestMemory = memory
        if isUnlinked, let url = URL(string: "https://github.com/\(link.repository)/pull/\(link.number)") {
            for id in sessionIDs {
                shownReviewPullRequests[id]?[link] = nil
                sessionsByID[id].flatMap { machines.connection(for: $0.cwd) }?.send(RemoteClientMessage.unlinkPullRequest(sessionID: id, url: url))
            }
        }
        taskSessionInputs += 1
        formTasks()
        refreshSharedSidebarPullRequests()
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.setUnlinked(!isUnlinked, link, of: sessionIDs, undoManager: undoManager) }
        }
        undoManager?.setActionName("Unlink Pull Request")
    }

    func sessions(for pullRequest: PullRequestLink) -> [SessionSummary] {
        let repository = pullRequest.repository.lowercased()
        return (activeSessions + archivedSessions)
            .filter { session in
                session.pullRequests.contains { $0.number == pullRequest.number && $0.repository.lowercased() == repository }
                    || self.pullRequests(of: session).contains { $0.number == pullRequest.number && $0.repository.lowercased() == repository }
            }
            .sorted { $0.lastActivity > $1.lastActivity }
    }

    func rememberingPullRequests(in sessions: [SessionSummary], continued: [String: String], listed: Set<String>) -> [SessionSummary] {
        var memory = pullRequestMemory
        for (old, new) in continued { memory.move(old, to: new) }
        let merged = sessions.map { session in
            var session = session
            session.pullRequests = memory.merged(session.pullRequests, of: session.id)
            return session
        }
        if !merged.isEmpty, machines.haveListed { memory.prune(keeping: listed.union(tabs.compactMap(\.sessionID)).union(Agent.allCases.filter { !Self.isEnabled($0) }.flatMap { listedIDs[$0] ?? [] })) }
        if memory != pullRequestMemory { pullRequestMemory = memory }
        return merged
    }

    func linkedReviewRepositories(of sessionID: String, members: [SessionSummary], excluding ownRepository: String?) -> [ReviewRepository] {
        let otherMembers = members.filter { $0.id != sessionID }
        let links = (sessionsByID[sessionID]?.pullRequests ?? []) + otherMembers.flatMap(\.pullRequests)
        let remembered = ([sessionID] + otherMembers.map(\.id)).flatMap { pullRequestMemory.rooted(of: $0) }
        let rememberedRoots = Dictionary(remembered.compactMap { entry -> (String, String)? in
            guard let root = entry.root, !missingPaths.contains(root) else { return nil }

            return (entry.repository.lowercased(), root)
        }) { first, _ in first }
        let ownRepository = ownRepository?.lowercased()
        return Set(links.map { $0.repository.lowercased() }).union(rememberedRoots.keys).compactMap { repository -> ReviewRepository? in
            guard repository != ownRepository, let root = rememberedRoots[repository] ?? localCheckout(of: repository, near: sessionsByID[sessionID]?.cwd) else { return nil }

            return ReviewRepository(root: root, folder: root, isEdited: false)
        }.sorted { $0.root < $1.root }
    }

    func reviewPullRequests(_ links: [PullRequestLink], of sessionID: String, excluding branchNumber: Int?) -> [ReviewPullRequest] {
        guard let session = sessionsByID[sessionID], let ownRoot = repositoryRoot(ofSession: sessionID) ?? Optional(session.checkout) else { return [] }

        let ownRepository = (repositories[ownRoot] ?? nil)?.lowercased()
        return links.compactMap { link in
            let repository = link.repository.lowercased()
            guard let pullRequest = linkedPullRequests[link], !(link.number == branchNumber && repository == ownRepository) else { return nil }

            return ReviewPullRequest(location: ReviewPullRequestLocation(link: PullRequestLink(repository: repository, number: link.number), root: localCheckout(of: repository, near: ownRoot) ?? ownRoot), pullRequest: pullRequest)
        }
    }

    func issueReviewPullRequests(of sessionID: String, excluding branchNumber: Int?) -> [ReviewPullRequest] {
        guard let session = sessionsByID[sessionID] else { return [] }

        return reviewPullRequests(issuePullRequestLinks(of: session), of: sessionID, excluding: branchNumber)
    }

    func sessionReviewPullRequests(of sessionID: String, changes: ReviewChanges?, excluding branchNumber: Int?) -> [ReviewPullRequest] {
        var entries = shownReviewPullRequests[sessionID] ?? [:]
        for referenced in reviewPullRequests(sessionsByID[sessionID].map(referencedPullRequestLinks(of:)) ?? [], of: sessionID, excluding: branchNumber) where entries[referenced.id] == nil {
            entries[referenced.id] = referenced
        }
        for remembered in pullRequestMemory.rooted(of: sessionID) where entries[remembered.link] == nil {
            guard let root = remembered.root, let pullRequest = linkedPullRequests[remembered.link] else { continue }

            entries[remembered.link] = ReviewPullRequest(location: ReviewPullRequestLocation(link: remembered.link, root: root), pullRequest: pullRequest)
        }
        if let changes, let root = repositoryRoot(ofSession: sessionID),
           let repository = pullRequestBranch(inRoot: root, branch: changes.branch)?.repository.lowercased() {
            for pullRequest in pullRequests(inRoot: nil, of: sessionID, branch: changes.branch) where pullRequest.number != branchNumber {
                let link = PullRequestLink(repository: repository, number: pullRequest.number)
                if entries[link] == nil { entries[link] = ReviewPullRequest(location: ReviewPullRequestLocation(link: link, root: changes.root), pullRequest: pullRequest) }
            }
        }
        return entries.values.sorted { ($0.id.number, $0.id.repository) < ($1.id.number, $1.id.repository) }
    }

    func resolveReviewPullRequest(number: Int, repository: String?, path: String?, caller: String, session: String) async throws(ReviewPullRequestFailure) -> ReviewPullRequestLocation {
        if let path {
            let exists = await Task.detached {
                var isDirectory: ObjCBool = false
                return path.hasPrefix("/") && assertingOffMain { FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) } && isDirectory.boolValue
            }.value
            guard exists else {
                throw .init(message: "Pass an existing local clone folder to --repo")
            }

            let root = RepositoryRoot.resolve(path)
            guard let origin = await RepositoryRoot.gitHubRepository(at: root) else {
                throw .init(message: "Pass a local clone with a GitHub origin to --repo")
            }
            guard repository == nil || origin.lowercased() == repository?.lowercased() else {
                throw .init(message: "The --repo folder has origin \(origin). Pass a clone of \(repository ?? origin)")
            }

            return ReviewPullRequestLocation(link: PullRequestLink(repository: origin.lowercased(), number: number), root: root)
        }

        let callerRoot = RepositoryRoot.resolve(caller)
        let sessionRoot = RepositoryRoot.resolve(session)
        let roots = callerRoot == sessionRoot ? [callerRoot] : [callerRoot, sessionRoot]
        for root in roots {
            if let origin = await RepositoryRoot.gitHubRepository(at: root)?.lowercased(), repository == nil || origin == repository?.lowercased() {
                return ReviewPullRequestLocation(link: PullRequestLink(repository: origin, number: number), root: root)
            }
        }
        guard let repository = repository?.lowercased() else {
            throw .init(message: "This tab has no GitHub origin. Pass a pull request URL or use --repo <path>")
        }

        refreshLocalClones()
        await waitForLocalClones()
        let link = PullRequestLink(repository: repository, number: number)
        if let clone = localCheckout(of: repository, near: session), await RepositoryRoot.gitHubRepository(at: clone)?.lowercased() == repository {
            return ReviewPullRequestLocation(link: link, root: clone)
        }

        let siblings = await RepositoryRoot.gitHubSiblingClones(of: Set(roots))
        if let clone = siblings.values.flatMap({ $0.filter { $0.value == repository }.keys }).min() {
            return ReviewPullRequestLocation(link: link, root: clone)
        }
        throw .init(message: "No local clone of \(repository). Pass --repo <path> or clone the repository")
    }
}

import BerthCore
import Foundation
import os

extension Store {
    static let addedReviewFoldersKey = "reviewAddedFolders"
    static let hiddenReviewRepositoriesKey = "reviewHiddenRepositories"

    func showChanges(opening paths: [String]) {
        showReviewPane(.changes)
        prepareReviewModel()
        let folder = sessionTab?.cwd ?? ""
        let resolved = paths.map { URL(filePath: MachinePath.placed($0, like: folder)).resolvingSymlinksInPath().path }
        let models = sessionReviewModels.filter { !$0.isSessionFiles }
        Task {
            let loaded = reviewDocument(for: resolved, in: models)
            if let loaded { loaded.model.open(loaded.document) }
            let reloads = loaded?.document.compare != nil ? [] : models.filter { $0.changes == nil || $0 === loaded?.model }
            await withDiscardingTaskGroup { group in
                for model in reloads { group.addTask { await model.load() } }
            }
            let match = reloads.isEmpty ? loaded : reviewDocument(for: resolved, in: models)
            paneLog.info("showChanges reloaded \(reloads.count) models, opened \(match.map { "\($0.document.compare == nil ? "working copy" : "diff") of \($0.document.path)" } ?? "nothing", privacy: .public)")
            guard let match, match.document != loaded?.document else { return }

            match.model.open(match.document)
        }
    }

    private func reviewDocument(for paths: [String], in models: [ReviewModel]) -> (model: ReviewModel, document: ReviewDocument)? {
        let roots = models.compactMap { model in model.changes.map { (model: model, root: URL(filePath: $0.root).resolvingSymlinksInPath().path + "/") } }
        for path in paths {
            for (model, root) in roots where path.hasPrefix(root) {
                if let document = model.changedDocument(at: String(path.dropFirst(root.count))) { return (model, document) }
            }
        }
        for path in paths {
            if let owner = roots.filter({ path.hasPrefix($0.root) }).max(by: { $0.root.count < $1.root.count }) {
                return (owner.model, owner.model.workingDocument(String(path.dropFirst(owner.root.count))))
            }
        }
        return nil
    }

    func dropMissingReviewFolders(of sessionID: String) {
        let present = (addedReviewFolders[sessionID] ?? []).filter { !missingPaths.contains($0) }
        if present != addedReviewFolders[sessionID] ?? [] { addedReviewFolders[sessionID] = present.isEmpty ? nil : present }
    }

    func removeReviewFolder(_ root: String, from sessionID: String) {
        guard root != repositoryRoot(ofSession: sessionID) else { return }

        let kept = (addedReviewFolders[sessionID] ?? []).filter { $0 != root }
        addedReviewFolders[sessionID] = kept.isEmpty ? nil : kept
        let hidden = hiddenReviewRepositories[sessionID] ?? []
        hiddenReviewRepositories[sessionID] = hidden + [root, RepositoryRoot.resolve(root)].filter { !hidden.contains($0) }
        if selectedSessionID == sessionID { prepareReviewModel() }
    }

    func includeReviewFolder(_ root: String, in sessionID: String) {
        let identity = RepositoryRoot.resolve(root)
        let hidden = (hiddenReviewRepositories[sessionID] ?? []).filter { $0 != root && $0 != identity }
        hiddenReviewRepositories[sessionID] = hidden.isEmpty ? nil : hidden
        addedReviewFolders[sessionID] = (addedReviewFolders[sessionID] ?? []).filter { RepositoryRoot.resolve($0) != identity } + [root]
        existingPaths.insert(root)
        missingPaths.remove(root)
        if selectedSessionID == sessionID { prepareReviewModel() }
    }

    func addReviewFolder(_ path: String, to sessionID: String) async -> String? {
        guard let folder = tab(forSession: sessionID)?.cwd else { return "Select the session first" }

        do {
            let changes = try await checkedReviewFolder(path, base: nil, sessionFolder: folder)
            includeReviewFolder(changes.root, in: sessionID)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func showReviewWorktree(_ path: String, replacing root: String, in sessionID: String) async -> String? {
        if let failure = await addReviewFolder(path, to: sessionID) { return failure }

        removeReviewFolder(root, from: sessionID)
        return nil
    }

    func reviewWorktreeChoices(replacing root: String, in sessionID: String) -> [WorktreeEntry] {
        let shown = Set((reviewRepositories[sessionID] ?? []).map(\.root) + [repositoryRoot(ofSession: sessionID)].compactMap(\.self))
        return (reviewWorktrees[root] ?? []).filter { !shown.contains($0.path) }
    }

    func reviewFolderSuggestions(for sessionID: String) -> [WorktreeEntry] {
        let own = repositoryRoot(ofSession: sessionID)
        let shown = Set((reviewRepositories[sessionID] ?? []).map(\.root) + [own].compactMap(\.self))
        let roots = [own].compactMap(\.self) + shown.sorted() + (hiddenReviewRepositories[sessionID] ?? [])
        let worktrees = roots.flatMap { reviewWorktrees[$0] ?? [] }
        let machine = own.flatMap(MachinePath.split)?.machine
        let known = knownFolders.prefix(8).filter { repositoryRoots[$0.path] != nil && MachinePath.split($0.path)?.machine == machine }.map { WorktreeEntry(path: $0.path, branch: nil) }
        var seen = shown
        return (worktrees + known).filter { seen.insert($0.path).inserted }
    }

    func loadReviewWorktrees(_ roots: [String], for sessionID: String) {
        for root in Set(roots) where reviewWorktrees[root] == nil {
            reviewWorktrees[root] = []
            Task {
                reviewWorktrees[root] = await PullRequestCheckout.worktrees(in: root)
                if selectedSessionID == sessionID { prepareReviewModel() }
            }
        }
    }

    func prepareReviewRepositories(_ items: [(repository: ReviewRepository, model: ReviewModel)], loading wanted: Set<String>, of sessionID: String) async {
        await repoStatusLoad?.value
        for item in items where item.model.changes == nil { item.model.cachedSummary = statusCache.summaries[item.model.folder] }
        let live = items.filter { wanted.contains($0.repository.root) || $0.model.cachedSummary == nil }
        let unloaded = live.map(\.model).filter { $0.changes == nil }
        for item in live where item.model.changes == nil && item.model.pullRequestBase == nil {
            guard let summary = item.model.cachedSummary, let key = pullRequestBranch(inRoot: item.repository.root, branch: summary.branch), let base = (pullRequests[key] ?? nil)?.baseRefName else { continue }

            item.model.pullRequestBase = (summary.branch, base)
        }
        for start in stride(from: 0, to: unloaded.count, by: 4) {
            let loads = unloaded[start..<min(start + 4, unloaded.count)].map { model in Task { await model.load() } }
            for load in loads { await load.value }
        }
        let keys = Set(items.compactMap { item in item.model.branch.flatMap { pullRequestBranch(inRoot: item.repository.root, branch: $0) } }.filter { !isFresh($0) })
        if !keys.isEmpty, !Snapshot.fixturesPullRequests { await fetchPullRequests(keys) }
        for item in live {
            let repository = item.repository
            let model = item.model
            guard let branch = model.changes?.branch else { continue }

            if wanted.contains(repository.root), let shown = shownReviewPullRequest(for: model, sessionID: sessionID, root: repository.root), let number = shown.pullRequest?.number, model.pullRequestDetails[number] == nil {
                await model.loadPullRequestDetail(repository: shown.repository, number: number)
            }
            let found = pullRequestBranch(inRoot: repository.root, branch: branch).flatMap { pullRequests[$0] ?? nil }
            let base = found?.baseRefName.map { (branch: branch, base: $0) }
            guard base?.branch != model.pullRequestBase?.branch || base?.base != model.pullRequestBase?.base else { continue }

            model.pullRequestBase = base
            await model.load()
        }
    }

    func reloadReviewWorktrees() {
        for root in reviewWorktrees.keys where machines.canReach(root) {
            Task {
                let fresh = await PullRequestCheckout.worktrees(in: root)
                guard reviewWorktrees[root] != fresh else { return }

                reviewWorktrees[root] = fresh
                prepareReviewModel()
            }
        }
    }

    func worktreeOnPullRequestBranch(_ repository: ReviewRepository, of sessionID: String) -> ReviewRepository {
        let branches = pullRequests(inRoot: repository.root, of: sessionID, branch: nil).compactMap(\.headRefName)
        guard let held = (reviewWorktrees[repository.root] ?? []).first(where: { $0.branch.map(branches.contains) ?? false }), held.path != repository.root else { return repository }

        return ReviewRepository(root: held.path, folder: held.path, isEdited: repository.isEdited)
    }

    func reviewCheckoutChoices(replacing root: String, in sessionID: String) -> [PullRequest] {
        let held = Set((reviewWorktrees[root] ?? []).compactMap(\.branch))
        return pullRequests(inRoot: root, of: sessionID, branch: nil).filter { [.open, .draft].contains($0.state) && $0.headRefName.map { !held.contains($0) } ?? false }
    }

    func checkOutReviewPullRequest(_ pullRequest: PullRequest, replacing root: String, in sessionID: String) async -> String? {
        guard let repository = repositories[RepositoryRoot.resolve(root)] ?? nil else { return "Couldn’t find the GitHub repository of \(URL(filePath: root).lastPathComponent)" }

        do {
            let path = try await pullRequestWorktree(PullRequestLink(repository: repository.lowercased(), number: pullRequest.number), in: RepositoryRoot.resolve(root))
            return await showReviewWorktree(path, replacing: root, in: sessionID)
        } catch {
            return (error as? PullRequestCheckout.Failure)?.message ?? error.localizedDescription
        }
    }

    private func checkedReviewFolder(_ path: String, base: String?, sessionFolder: String) async throws -> ReviewChanges {
        if let base, !ControlReviewMarks.isValidBase(base) { throw ReviewFolderFailure(message: ControlReviewMarks.baseMessage) }

        guard try await MachineFiles.kinds(of: [path]).first?.isFolder == true else { throw ReviewFolderFailure(message: "No folder \(MachinePath.unwrapped(path))") }

        let changes: ReviewChanges
        do {
            changes = try await ReviewGit.changes(in: path, preferredBase: { _, _ in (base, nil) })
        } catch ReviewGitError.notARepository {
            throw ReviewFolderFailure(message: "\(MachinePath.unwrapped(path)) is not inside a Git work tree")
        } catch let ReviewGitError.elsewhere(message) {
            throw ReviewFolderFailure(message: message)
        } catch {
            throw ReviewFolderFailure(message: "Couldn’t read Git changes in \(MachinePath.unwrapped(path))")
        }
        if let base, changes.base != base { throw ReviewFolderFailure(message: "Couldn’t compare \(changes.branch) with \(base). It needs a common ancestor, and the default branch has nothing to compare with") }

        let session = try? await ReviewGit.gitDirectories(in: sessionFolder).directory
        let folder = try? await ReviewGit.gitDirectories(in: changes.root).directory
        guard session == nil || session != folder else { throw ReviewFolderFailure(message: "\(MachinePath.unwrapped(changes.root)) is this session’s own folder, which Review already shows") }

        return changes
    }

    func updateReviewFolders(_ request: ControlRequest, in tabID: Tab.ID) async -> ControlResponse {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) else { return .failure("Enable Review in Settings to add folders") }
        guard let caller = tabs.first(where: { $0.id == tabID }),
              let target = caller.kind == .claude ? caller : tabs.first(where: { $0.id == caller.parentTabID && $0.kind == .claude }),
              let sessionID = target.sessionID
        else { return .failure("Run berth review from a session or its terminal") }

        let added = addedReviewFolders[sessionID] ?? []
        if request.operation == .reviewFolders {
            return ControlResponse(folders: added.map { ControlReviewFolder(path: $0, branch: reviewModels[Self.reviewKey(sessionID, root: $0)]?.changes?.branch) })
        }
        guard let path = request.path, path.hasPrefix("/") else { return .failure("Pass a folder") }

        let resolved = URL(filePath: path).resolvingSymlinksInPath().path
        if request.operation == .reviewRemoveFolder {
            guard let root = added.first(where: { URL(filePath: $0).resolvingSymlinksInPath().path == resolved }) else { return .failure("\(path) is not an added Review folder. Run berth review folders to list them") }

            removeReviewFolder(root, from: sessionID)
            return ControlResponse(text: "Removed \(URL(filePath: root).lastPathComponent) from Review")
        }
        let changes: ReviewChanges
        do {
            changes = try await checkedReviewFolder(path, base: request.base, sessionFolder: target.folder)
        } catch {
            return .failure(error.localizedDescription)
        }

        if let base = request.base {
            var picks = UserDefaults.standard.dictionary(forKey: ReviewModel.baseBranchesKey) as? [String: [String: String]] ?? [:]
            picks[changes.root, default: [:]][changes.branch] = base
            UserDefaults.standard.set(picks, forKey: ReviewModel.baseBranchesKey)
        }
        let summary = "\(URL(filePath: changes.root).lastPathComponent) (\(changes.branch))"
        guard !added.contains(changes.root) else { return ControlResponse(text: "\(summary) is already in Review") }

        if selectedSessionID == sessionID {
            showsReviewPanel = true
            isHarborShown = false
        }
        includeReviewFolder(changes.root, in: sessionID)
        return ControlResponse(text: "Added \(summary) to Review")
    }
}

struct ReviewFolderFailure: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

import BerthCore
import BerthUI
import GhosttyTerminal
import SwiftUI

extension Store {
    func shownReviewPullRequest(for model: ReviewModel, sessionID: String, root: String?, branchOnly: Bool = false) -> (repository: String, pullRequest: PullRequest?)? {
        guard let changes = model.changes else { return nil }

        let branch = changes.branch
        let looked: (repository: String, pullRequest: PullRequest?)? = if let root {
            pullRequestBranch(inRoot: root, branch: branch).flatMap { key in pullRequest(on: key, of: sessionID).map { (key.repository, $0) } }
        } else {
            pullRequest(in: sessionsByID[sessionID]?.checkout ?? model.folder, branch: branch, of: sessionID)
        }
        guard looked?.pullRequest == nil else { return looked }

        let linked = pullRequests(inRoot: root, of: sessionID, branch: branch).filter { !branchOnly || $0.headRefName == branch }
        let lookupRoot = root ?? repositoryRoot(ofSession: sessionID) ?? model.folder
        guard let first = linked.first(where: { [.open, .draft].contains($0.state) }) ?? linked.first,
              let repository = pullRequestBranch(inRoot: lookupRoot, branch: branch)?.repository else { return looked }

        return (repository, first)
    }
}

struct ReviewPanel: View {
    @Environment(Store.self) private var store

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        if let model = store.primaryReviewModel, let sessionID = store.selectedSessionID {
            ReviewFileList(sessionID: sessionID, model: model)
        } else {
            ContentUnavailableView("Select a Session", systemImage: "plus.forwardslash.minus", description: Text("Its branch’s changes show here."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ReviewFileList: View {
    let sessionID: String
    let model: ReviewModel
    @Environment(Store.self) var store
    @Environment(\.ghosttyTheme) private var theme
    @AppStorage("collapsedReviewSections") private var collapsedSections = ""
    @AppStorage(ReviewModel.changesAsTreeKey) var changesAsTree = false
    @FocusState private var focusedList: String?
    @FocusState private var filterIsFocused: Bool
    @State private var keyboardNavigation: (row: ReviewDocument, selection: ReviewDocument?)?
    @State private var folderError: String?

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let shown = model.changes.flatMap { shownPullRequest(root: nil, branch: $0.branch) }
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .task(id: ObjectIdentifier(model)) {
                keyboardNavigation = nil
                folderError = nil

                if !store.showsReviewPanel {
                    guard model.changes == nil, model.error == nil, await (try? Task.sleep(for: .milliseconds(250))) != nil else { return }
                }
                await model.load()
            }
            .onChange(of: store.showsReviewPanel ? ObjectIdentifier(model) : nil, initial: true) { _, visible in
                if visible != nil { movePersistedPanelTab() }
            }
            .alert("Can’t Add Folder", isPresented: Binding(get: { folderError != nil }, set: { if !$0 { folderError = nil } })) {
                Button("OK") {}
            } message: {
                Text(folderError ?? "")
            }
            .task(id: [model.changes?.branch, pullRequest?.pullRequest?.baseRefName]) {
                let base = model.changes.flatMap { changes in pullRequest?.pullRequest?.baseRefName.map { (branch: changes.branch, base: $0) } }
                guard base?.branch != model.pullRequestBase?.branch || base?.base != model.pullRequestBase?.base else { return }

                model.pullRequestBase = base
                await model.load()
            }
            .onChange(of: store.activeReviewRoots[sessionID]) { _, root in
                guard let task = store.task(containing: sessionID), shownRepo != nil, shownRepo != (root ?? ownRoot) else { return }

                store.reviewRepoTabs[task.id] = root ?? ownRoot
            }
            .onChange(of: owners.contains { $0.model.hasUnsavedEdits || !$0.model.comments.isEmpty }) { store.prepareReviewModel() }
            .task(id: store.showsReviewPanel ? selection : nil) {
                if store.showsReviewPanel { await (store.reviewModel ?? model).loadSelectedContents() }
            }
            .task(id: store.showsReviewPanel ? extraStates : []) {
                if store.showsReviewPanel { await store.prepareReviewRepositories(extras.map { ($0.repository, $0.model) }, loading: loadedRoots, of: sessionID) }
            }
            .task(id: store.showsReviewPanel ? [shown?.repository, shown?.pullRequest?.number.formatted(), branchStackKey?.head, branchStackKey?.base] : []) {
                if store.showsReviewPanel { await loadPullRequestDetail() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                guard store.showsReviewPanel else { return }

                Task {
                    for owner in owners {
                        guard let branch = owner.model.changes?.branch,
                              let shown = shownPullRequest(root: owner.repository?.root, branch: branch),
                              let number = shown.pullRequest?.number
                        else { continue }

                        await owner.model.loadPullRequestDetail(repository: shown.repository, number: number, throttled: true, stack: owner.model === model ? branchStackKey : nil)
                    }
                }
            }
            .alert("Review", isPresented: Binding(get: { noticeOwner != nil }, set: { if !$0 { noticeOwner?.notice = nil } }), presenting: noticeOwner?.notice) { _ in
            } message: { notice in
                Text(notice)
            }
            .onChange(of: focusedList) { store.isReviewPanelFocused = focusedList != nil }
            .onDisappear { store.isReviewPanelFocused = false }
    }

    @ViewBuilder private var content: some View {
        let isCutOff = if case ReviewGitError.elsewhere? = model.error { true } else { false }
        if !isCutOff, model.changes != nil || !store.shownReviewPullRequests[sessionID, default: [:]].isEmpty {
            panel(model.changes)
        } else if let error = model.error, case ReviewGitError.notARepository = error, !extras.isEmpty || !sessionFiles.isEmpty {
            panel(nil)
        } else if let error = model.error, case ReviewGitError.notARepository = error {
            let failure = failure(error)
            ContentUnavailableView(failure.title, systemImage: failure.symbol, description: Text(failure.description))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = model.error {
            let failure = failure(error)
            ContentUnavailableView {
                Label(failure.title, systemImage: failure.symbol)
            } description: {
                Text(failure.description)
                if let detail = failure.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(theme.secondary)
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
            } actions: {
                Button("Try Again", action: refresh)
                    .buttonStyle(.bordered)
                    .disabled(model.isLoading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView {
                ProgressView()
            } description: {
                Text("Loading changes…")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func list(name: String, order: [ReviewDocument], @ViewBuilder _ sections: () -> some View) -> some View {
        let content = sections()
        let workingPath = model.selectedDocument.flatMap { $0.compare?.isHistorical == true ? nil : $0.path }
        let filesAreExpanded = filesAreExpanded
        let graphIsVisible = graphIsVisible
        return ScrollViewReader { proxy in
            List { content }
                .focusable()
                .focused($focusedList, equals: name)
                .focusEffectDisabled()
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { _ in step(1, in: order, proxy: proxy) }
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { _ in step(-1, in: order, proxy: proxy) }
                .onKeyPress(phases: .down, action: switchScope)
                .onKeyPress(.escape) {
                    guard isFiltering else { return .ignored }

                    model.fileFilter = ""
                    return .handled
                }
                .onKeyPress(.return) {
                    let target = store.reviewModel ?? model
                    guard !order.isEmpty, let tab = target.selectedTabID else { return .ignored }

                    target.keep(tab)
                    return .handled
                }
                .listStyle(.plain)
                .environment(\.showsSidebarHeadersAsRows, true)
                .environment(\.defaultMinListRowHeight, 0)
                .environment(\.sidebarRowSize, .small)
                .scrollContentBackground(.hidden)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .task(id: graphIsVisible) {
                    guard graphIsVisible, !model.graphHasLoaded, model.graphError == nil else { return }

                    await model.loadGraph()
                }
                .onChange(of: graphIsVisible ? model.selectedCommit : nil, initial: true) { _, sha in
                    if let sha { Task { proxy.scrollTo(sha) } }
                }
                .onChange(of: model.sectionScroll, initial: true) { _, section in
                    guard let section else { return }

                    Task {
                        guard model.sectionScroll == section else { return }

                        proxy.scrollTo(section, anchor: .top)
                        model.sectionScroll = nil
                    }
                }
                .onChange(of: [workingPath, model.filesReveal, filesAreExpanded ? "files" : nil], initial: true) {
                    if model.filesReveal != nil {
                        if let task = store.task(containing: sessionID), shownRepo != ownRoot {
                            store.reviewRepoTabs[task.id] = ownRoot
                        }
                        select(.files)
                    }
                    let followsWorkingPath = keyboardNavigation.map { $0.selection != selection } ?? true
                    guard filesAreExpanded, let path = model.filesReveal ?? (followsWorkingPath ? workingPath : nil) else { return }

                    model.filesReveal = nil
                    model.expandedFolders.formUnion(path.split(separator: "/").dropLast().reduce(into: [String]()) { $0.append(($0.last.map { $0 + "/" } ?? "") + $1) })
                    Task { proxy.scrollTo("file:" + path) }
                }
                .onChange(of: selection) {
                    if keyboardNavigation?.selection != selection { keyboardNavigation = nil }
                    if let root = selection?.root, extras.contains(where: { $0.repository.root == root }) { repositoryExpansion(root).wrappedValue = true }
                }
        }
    }

    private func step(_ offset: Int, in order: [ReviewDocument], proxy: ScrollViewProxy) -> KeyPress.Result {
        guard !order.isEmpty else { return .ignored }

        let current = keyboardNavigation.flatMap { order.firstIndex(of: $0.row) } ?? selection.flatMap { order.firstIndex(of: $0) }
        let next = order[min(max((current ?? (offset > 0 ? -1 : order.count)) + offset, 0), order.count - 1)]
        open(next)
        keyboardNavigation = (next, selection)
        if case let .commit(sha)? = next.compare {
            proxy.scrollTo(sha)
        } else if next.compare == nil, next.root == nil {
            proxy.scrollTo("file:" + next.path)
        } else {
            proxy.scrollTo(next)
        }
        return .handled
    }

    private var filesAreExpanded: Bool {
        hasOwnRepository && scope == .files
    }

    var branchCommits: [ReviewCommit] {
        model.changes?.isDefaultBranch == true ? [] : model.status?.commits ?? []
    }

    private var graphIsVisible: Bool {
        hasOwnRepository && scope == .commits && (model.changes?.isDefaultBranch == true || expansion(of: "history", defaultExpanded: false).wrappedValue)
    }

    private var graphFileOrder: [ReviewDocument] {
        guard graphIsVisible, let sha = model.selectedCommit, let files = model.commitFiles[sha],
              model.graphCommits.prefix(model.graphShown).contains(where: { $0.sha == sha }) else { return [] }

        return files.map { ReviewDocument(path: $0.path, compare: .commit(sha)) }
    }

    private var filesOrder: [ReviewDocument] {
        guard filesAreExpanded else { return [] }

        return filesTree.flatMap { leaves(of: $0, compare: nil, root: nil, in: model) }
    }

    private var filesTree: [ReviewFileTree] {
        isFiltering ? ReviewFileTree.compactNodes(model.tree.flatMap(\.filePaths).filter { $0.localizedStandardContains(filterQuery) }) : model.tree
    }

    private func changeOrder(_ changes: ReviewChanges?, pullRequests: [(entry: ReviewPullRequest, loaded: ReviewPullRequestFiles, model: ReviewModel)]) -> [ReviewDocument] {
        switch scope {
        case .changes: isFiltering ? filteredOrder : repositoryOrder(changes)
        case .pullRequests: pullRequests.flatMap { entry, loaded, model in documents(loaded.files, compare: loaded.compare, in: model, root: entry.location.root, pullRequestLink: entry.id) }
        case .commits: graphFileOrder
        case .files: filesOrder
        case .edited: sessionFileOrder
        }
    }

    private func repositoryOrder(_ changes: ReviewChanges?) -> [ReviewDocument] {
        if let entry = shownStackedPullRequest {
            guard shownModel.expandedPullRequests.contains(entry.id), let loaded = shownModel.pullRequestFiles[entry.location] else { return [] }

            return documents(loaded.files, compare: loaded.compare, in: shownModel, root: entry.location.root, pullRequestLink: entry.id)
        }

        if !isStacked || shownRepo != nil {
            let extra = extras.first { $0.repository.root == shownRepo }
            let root = extra?.repository.root
            let target = extra?.model ?? model
            guard let changes = target.changes else { return [] }

            return documents(changes.uncommitted, compare: .uncommitted, in: target, root: root) + documents(changes.committed, compare: .committed, in: target, root: root)
        }

        let own = changes.flatMap { changes in
            repositoryExpansion(ownRoot).wrappedValue ? documents(changes.uncommitted, compare: .uncommitted, in: model, root: nil) + documents(changes.committed, compare: .committed, in: model, root: nil) : nil
        } ?? []
        let others = extras.flatMap { extra -> [ReviewDocument] in
            guard repositoryExpansion(extra.repository.root).wrappedValue, let changes = extra.model.changes else { return [] }

            return documents(changes.uncommitted, compare: .uncommitted, in: extra.model, root: extra.repository.root) + documents(changes.committed, compare: .committed, in: extra.model, root: extra.repository.root)
        }
        return own + others
    }

    func documents(_ files: [ReviewFile], compare: ReviewCompare, in model: ReviewModel, root: String?, pullRequestLink: PullRequestLink? = nil) -> [ReviewDocument] {
        guard changesAsTree else { return files.map { ReviewDocument(path: $0.path, compare: compare, root: root, pullRequestLink: pullRequestLink) } }

        return ReviewFileTree.compactNodes(files.map(\.path)).flatMap { leaves(of: $0, compare: compare, root: root, in: model, pullRequestLink: pullRequestLink) }
    }

    private func leaves(of node: ReviewFileTree, compare: ReviewCompare?, root: String?, in model: ReviewModel, pullRequestLink: PullRequestLink? = nil) -> [ReviewDocument] {
        guard let children = node.children else { return [ReviewDocument(path: node.path, compare: compare, root: root, pullRequestLink: pullRequestLink)] }

        let folder = ReviewDocument(path: node.path, compare: compare, root: pullRequestLink == nil ? nil : root, pullRequestLink: pullRequestLink)
        let isExpanded = compare == nil ? isFiltering || model.expandedFolders.contains(node.path) : !model.collapsedChangeFolders.contains(folder)
        return isExpanded ? children.flatMap { leaves(of: $0, compare: compare, root: root, in: model, pullRequestLink: pullRequestLink) } : []
    }

    private func open(_ document: ReviewDocument) {
        if let link = document.pullRequestLink {
            let extra = store.shownReviewPullRequests[sessionID]?[link] == nil ? extras.first { $0.repository.root == shownRepo } : nil
            (extra?.model ?? model).open(document)
            return
        }
        let target = document.root.flatMap { store.reviewModels[Store.reviewKey(sessionID, root: $0)] } ?? model
        let plain = ReviewDocument(path: document.path, compare: document.compare)
        target.open(plain.compare == nil ? target.workingDocument(plain.path) : plain)
    }

    private var selection: ReviewDocument? {
        let active = store.reviewModel ?? model
        return active.selectedDocument.map { document in
            if document.pullRequestLink != nil { return document }

            return ReviewDocument(path: document.path, compare: document.compare, root: active === model ? nil : store.activeReviewRoots[sessionID])
        }
    }

    @ViewBuilder
    func changeRows(_ files: [ReviewFile], compare: ReviewCompare, changes: ReviewChanges, in model: ReviewModel, root: String?) -> some View {
        if changesAsTree {
            // swiftlint:disable:next foreach_inline_transform - follow-up: a stored tree on ReviewChanges, shared with the search-filtered rows of ReviewFileFilter
            ForEach(ReviewFileTree.compactNodes(files.map(\.path))) { node in
                ReviewFileNode(node: node, compare: compare, changes: changes, model: model, root: root)
            }
        } else {
            ForEach(files, id: \.path) { file in
                let document = ReviewDocument(path: file.path, compare: compare, root: root)
                ReviewChangeRow(file: file, model: model, showsDirectory: true)
                    .reviewRow()
                    .modifier(ReviewRowChrome(document: document, model: model, opensWorkingFile: file.status != .deleted))
                    .id(document)
            }
        }
    }

    func shownPullRequest(root: String?, branch: String) -> (repository: String, pullRequest: PullRequest?)? {
        let target = root.flatMap { store.reviewModels[Store.reviewKey(sessionID, root: $0)] } ?? model
        guard target.changes?.branch == branch else { return nil }

        return store.shownReviewPullRequest(for: target, sessionID: sessionID, root: root, branchOnly: !isStacked)
    }

    private func branchCard(_ changes: ReviewChanges, _ status: ReviewBranchStatus) -> some View {
        let shown = shownPullRequest(root: nil, branch: changes.branch)
        let detail = shown?.pullRequest.flatMap { model.pullRequestDetails[$0.number] }
        return ReviewBranchCard(changes: changes, status: status, pullRequest: shown.map(\.pullRequest), repository: shown?.repository, detail: detail, isAgentLive: store.liveBySession[sessionID] != nil, createPullRequest: { store.createPullRequest(sessionID: sessionID, model: model) }, unlink: { store.unlinkPullRequest($0, inReviewOf: model) }, showThreads: { showThreadSection(ownRoot) })
    }

    private var allExtras: [(repository: ReviewRepository, model: ReviewModel)] {
        (store.reviewRepositories[sessionID] ?? []).compactMap { repository in
            store.reviewModels[Store.reviewKey(sessionID, root: repository.root)].map { (repository, $0) }
        }
    }

    var extras: [(repository: ReviewRepository, model: ReviewModel)] {
        allExtras.filter { extra in
            guard extra.repository.isEdited, let fileCount = extra.model.fileCount else { return true }

            return fileCount > 0 || !extra.model.comments.isEmpty
        }
    }

    var sessionFilesModel: ReviewModel? { store.reviewModels[Store.reviewKey(sessionID, root: Store.sessionFilesRoot)] }

    var allSessionFiles: [String] {
        guard sessionFilesModel != nil else { return [] }

        let listed = Set(owners.flatMap { owner in owner.model.changes.map { changes in (changes.uncommitted + changes.committed).map { URL(filePath: changes.root).resolvingSymlinksInPath().path + "/" + $0.path } } ?? [] })
        return (store.editedFiles[sessionID] ?? []).filter { !listed.contains($0) }
            .map { $0.hasPrefix(Store.resolvedHome + "/") ? "~" + $0.dropFirst(Store.resolvedHome.count) : String($0.dropFirst()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var sessionFiles: [String] {
        isFiltering ? allSessionFiles.filter { $0.localizedStandardContains(filterQuery) } : allSessionFiles
    }

    var sessionFileOrder: [ReviewDocument] {
        guard scope == .edited, availableScopes.contains(.edited), let filesModel = sessionFilesModel else { return [] }

        let files = sessionFiles
        guard changesAsTree else { return files.map(sessionFileDocument) }

        return ReviewFileTree.compactNodes(files).flatMap { sessionLeaves(of: $0, in: filesModel) }
    }

    private func sessionLeaves(of node: ReviewFileTree, in model: ReviewModel) -> [ReviewDocument] {
        guard let children = node.children else { return [sessionFileDocument(node.path)] }

        return model.collapsedSessionFolders.contains(node.path) ? [] : children.flatMap { sessionLeaves(of: $0, in: model) }
    }

    @ViewBuilder private var editedRows: some View {
        let files = sessionFiles
        if let filesModel = sessionFilesModel, !files.isEmpty {
            if changesAsTree {
                ForEach(ReviewFileTree.compactNodes(files)) { SessionFileNode(node: $0, model: filesModel) }
            } else {
                ForEach(files, id: \.self) { path in
                    SessionFileRow(path: path)
                        .reviewRow(top: 6, bottom: 6)
                        .modifier(ReviewRowChrome(document: sessionFileDocument(path), model: filesModel))
                        .id(sessionFileDocument(path))
                }
            }
        } else {
            ReviewScopeEmpty(title: isFiltering ? "No matching files" : "No edited files", detail: isFiltering ? nil : "Files this session wrote that no change list shows", symbol: "pencil")
        }
    }

    private var owners: [(model: ReviewModel, repository: ReviewRepository?)] {
        [(model, nil)] + allExtras.map { ($0.model, $0.repository) }
    }

    private var noticeOwner: ReviewModel? { owners.first { $0.model.notice != nil }?.model }

    var isStacked: Bool { store.task(containing: sessionID) != nil || !extras.isEmpty }

    private var extraStates: [String] {
        let loaded = loadedRoots
        return extras.map { "\($0.repository.root)|\($0.model.branch ?? "")|\(store.pullRequests(inRoot: $0.repository.root, of: sessionID, branch: $0.model.branch).map { "\($0.number)\($0.baseRefName ?? "")" })|\(loaded.contains($0.repository.root))" }
    }

    private var loadedRoots: Set<String> {
        Set(extras.map(\.repository.root).filter { isOverview || repositoryExpansion($0).wrappedValue || $0 == shownRepo })
    }

    func repositoryExpansion(_ key: String) -> Binding<Bool> {
        Binding {
            store.reviewRepositoryExpansion[key] ?? (key == ownRoot)
        } set: { store.reviewRepositoryExpansion[key] = $0 }
    }

    func otherIssues(besides primary: IssueRef?) -> [ClosingIssue] {
        let known = pullRequest?.pullRequest?.closingIssues ?? []
        let session = store.sessionsByID[sessionID]
        let refs = known.map(\.ref) + [store.task(containing: sessionID)?.issue].compactMap(\.self) + (session?.issueRefs ?? []) + (session?.createdIssues ?? [])
        return refs.reduce(into: [IssueRef]()) { refs, ref in
            if ref != primary, !refs.contains(ref) { refs.append(ref) }
        }.map { ref in known.first { $0.ref == ref } ?? ClosingIssue(ref: ref, title: "", state: store.state(of: ref)) }
    }

    private func extraCard(_ extra: (repository: ReviewRepository, model: ReviewModel), _ changes: ReviewChanges) -> some View {
        let found = shownPullRequest(root: extra.repository.root, branch: changes.branch)
        let detail = found?.pullRequest.flatMap { extra.model.pullRequestDetails[$0.number] }
        return ReviewBranchCard(changes: changes, status: extra.model.status ?? .unknown, pullRequest: found.map(\.pullRequest), repository: found?.repository, detail: detail, isAgentLive: store.liveBySession[sessionID] != nil, createPullRequest: nil, unlink: { store.unlinkPullRequest($0, inReviewOf: extra.model) }, showThreads: { showThreadSection(extra.repository.root) })
    }

    var ownRoot: String { store.repositoryRoot(ofSession: sessionID) ?? model.folder }

    var showsRepositoryList: Bool { !extras.isEmpty || store.hiddenReviewRepositories[sessionID] != nil }

    private func worktreeTitle(_ entry: WorktreeEntry) -> String {
        let name = URL(filePath: entry.path).lastPathComponent
        return entry.branch.map { "\(name) (\($0))" } ?? name
    }

    private func addFolder(_ path: String, replacing root: String? = nil) {
        Task {
            folderError = if let root { await store.showReviewWorktree(path, replacing: root, in: sessionID) } else { await store.addReviewFolder(path, to: sessionID) }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        addFolder(url.path)
    }

    @ViewBuilder var addFolderItems: some View {
        let suggestions = store.reviewFolderSuggestions(for: sessionID)
        ForEach(suggestions, id: \.path) { suggestion in
            Button(worktreeTitle(suggestion)) { addFolder(suggestion.path) }
        }
        if !suggestions.isEmpty { Divider() }
        if !MachinePath.isElsewhere(model.folder) { Button("Choose Folder…", systemImage: "folder", action: chooseFolder) }
    }

    @ViewBuilder
    func repositoryMenu(_ root: String) -> some View {
        if root != ownRoot, root != "all" {
            Button("Remove from Review", systemImage: "minus.circle") { store.removeReviewFolder(root, from: sessionID) }
            let choices = store.reviewWorktreeChoices(replacing: root, in: sessionID)
            if !choices.isEmpty {
                Menu("Show Worktree", systemImage: "arrow.triangle.branch") {
                    ForEach(choices, id: \.path) { choice in
                        Button(worktreeTitle(choice)) { addFolder(choice.path, replacing: root) }
                    }
                }
            }
            ForEach(store.reviewCheckoutChoices(replacing: root, in: sessionID), id: \.number) { pullRequest in
                Button("Check Out PR #\(String(pullRequest.number))", systemImage: "arrow.down.circle") {
                    Task { folderError = await store.checkOutReviewPullRequest(pullRequest, replacing: root, in: sessionID) }
                }
            }
            Divider()
        }
        Menu("Add Folder", systemImage: "plus") { addFolderItems }
    }

    var shownRepo: String? {
        guard let task = store.task(containing: sessionID), let picked = store.reviewRepoTabs[task.id].map({ ReviewRepoSelection($0).root }) else { return nil }

        return extras.contains { $0.repository.root == picked } ? picked : ownRoot
    }

    var shownStackedPullRequest: ReviewPullRequest? {
        guard let task = store.task(containing: sessionID), let root = shownRepo,
              let number = store.reviewRepoTabs[task.id].flatMap({ ReviewRepoSelection($0).pullRequest })
        else { return nil }

        let sources = repositorySources
        return groupedPullRequestEntries.first { sources.indices.contains($0.owner) && sources[$0.owner].id == root && $0.entry.id.number == number }?.entry
    }

    func pullRequestBase(_ changes: ReviewChanges, root: String?) -> String? {
        shownPullRequest(root: root, branch: changes.branch)?.pullRequest?.baseRefName ?? (changes.isDefaultBranch || changes.base == changes.defaultBase ? nil : changes.base)
    }

    @ViewBuilder
    private func repoRows(_ root: String) -> some View {
        if root == ownRoot, let changes = model.changes {
            stackedRows(changes, in: model, root: nil)
        } else if let extra = extras.first(where: { $0.repository.root == root }), let changes = extra.model.changes {
            stackedRows(changes, in: extra.model, root: root)
        } else {
            Text("Loading changes…")
                .foregroundStyle(theme.secondary)
                .reviewRow(bottom: 6)
        }
    }

    @ViewBuilder
    private func stackedSections(_ changes: ReviewChanges?) -> some View {
        if let changes {
            let title = URL(filePath: ownRoot).lastPathComponent
            SidebarSection(isExpanded: repositoryExpansion(ownRoot)) {
                branchCard(changes, model.status ?? .unknown)
                    .reviewRow(bottom: 6)
                threadSection(in: model, root: nil)
                stackedRows(changes, in: model, root: nil)
            } header: { expansion in
                ReviewRepositoryHeader(title: title, help: ownRoot, branch: changes.branch, base: pullRequestBase(changes, root: nil), isExpanded: expansion) {
                    ReviewRepositoryAccessory(pullRequests: store.pullRequests(inRoot: nil, of: sessionID, branch: changes.branch), hiding: expansion.wrappedValue ? shownPullRequest(root: nil, branch: changes.branch)?.pullRequest?.number : nil, fileCount: changes.uncommitted.count + changes.committed.count)
                }
                .contextMenu { repositoryMenu(ownRoot) }
            }
        }
        ForEach(extras, id: \.repository.root) { extra in
            SidebarSection(isExpanded: repositoryExpansion(extra.repository.root)) {
                if let changes = extra.model.changes {
                    extraCard(extra, changes)
                        .reviewRow(bottom: 6)
                    threadSection(in: extra.model, root: extra.repository.root)
                    stackedRows(changes, in: extra.model, root: extra.repository.root)
                } else {
                    Text(extra.model.error == nil ? "Loading changes…" : "Can’t read changes")
                        .foregroundStyle(theme.secondary)
                        .reviewRow(bottom: 6)
                }
            } header: { expansion in
                ReviewRepositoryHeader(title: extra.repository.name, help: MachinePath.unwrapped(extra.repository.folder), branch: extra.model.branch, base: extra.model.changes.flatMap { pullRequestBase($0, root: extra.repository.root) } ?? extra.model.cachedSummary?.base, isExpanded: expansion) {
                    ReviewRepositoryAccessory(pullRequests: store.pullRequests(inRoot: extra.repository.root, of: sessionID, branch: extra.model.branch), hiding: expansion.wrappedValue ? extra.model.changes.flatMap { shownPullRequest(root: extra.repository.root, branch: $0.branch) }?.pullRequest?.number : nil, fileCount: extra.model.fileCount, isStale: extra.model.isShowingCachedStatus)
                }
                .contextMenu { repositoryMenu(extra.repository.root) }
            }
        }
    }

    @ViewBuilder
    private func stackedRows(_ changes: ReviewChanges, in model: ReviewModel, root: String?) -> some View {
        if changes.uncommitted.isEmpty, changes.committed.isEmpty, !changes.isDefaultBranch, let base = changes.base {
            Text("No changes, \(changes.branch) matches \(base)")
                .foregroundStyle(theme.secondary)
                .reviewRow(bottom: 6)
        }
        if !changes.uncommitted.isEmpty {
            ReviewSubheading(title: "Uncommitted", count: changes.uncommitted.count, files: changes.uncommitted)
            changeRows(changes.uncommitted, compare: .uncommitted, changes: changes, in: model, root: root)
        }
        if !changes.committed.isEmpty {
            ReviewSubheading(title: "Committed", count: changes.committed.count, files: changes.committed)
            changeRows(changes.committed, compare: .committed, changes: changes, in: model, root: root)
        }
    }

    private func panel(_ changes: ReviewChanges?) -> some View {
        VStack(spacing: 0) {
            if let task = store.task(containing: sessionID) {
                if isOverview {
                    overviewHeader(changes)
                } else {
                    backRow(task)
                    pathBar(changes)
                }
            } else {
                pathBar(changes)
            }
            movedFolderNotice
            inspector(changes)
            commentsBar
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var movedFolderNotice: some View {
        if let movedFolder = model.movedFolder {
            Label("This session moved to \(MachinePath.display(movedFolder)). Save or undo your edits and send or delete your comments to follow it.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(theme.needsYou)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, ReviewInset.content)
                .padding(.vertical, 6)
        }
    }

    private var refreshButton: some View {
        Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
            .imageScale(.small)
            .disabled(model.isLoading)
            .help("Refresh")
    }

    private func movePersistedPanelTab() {
        switch UserDefaults.standard.string(forKey: "reviewPanelTab") {
        case "preview": model.showPreview()

        case "comments": model.showsCommentList = true

        case "files": select(.files)

        case "graph":
            select(.commits)
            expansion(of: "history", defaultExpanded: false).wrappedValue = true

        default: return
        }
        if store.persistsTabs { UserDefaults.standard.removeObject(forKey: "reviewPanelTab") }
    }

    private var commentCount: Int { owners.reduce(0) { $0 + $1.model.comments.count } }

    private func inspector(_ changes: ReviewChanges?) -> some View {
        VStack(spacing: 0) {
            if let task = store.task(containing: sessionID), isOverview {
                list(name: "review", order: isFiltering ? filteredOrder : []) {
                    if isFiltering { filteredSections } else { overviewRows(task) }
                }
            } else {
                if availableScopes.count > 1 {
                    ReviewScopeBar(scopes: availableScopes.map { (scope: $0, count: count(of: $0), isCapped: $0 == .pullRequests && store.pullRequestMemory.isFull(sessionID)) }, selection: scope, select: select)
                }
                if scope != .pullRequests { pullRequestStrip }
                changesList(changes)
            }
            filterField
        }
    }

    private var filterField: some View {
        FilterCapsule(text: Binding(get: { model.fileFilter }, set: { model.fileFilter = $0 }), isFocused: $filterIsFocused) { press in
            if press.key == .downArrow {
                focusedList = "review"
                return .handled
            }
            guard isFiltering else { return .ignored }

            model.fileFilter = ""
            filterIsFocused = false
            return .handled
        } options: {}
            .onChange(of: model.filterRequests) { filterIsFocused = true }
            .padding(.horizontal, ReviewInset.fill)
            .padding(.vertical, 10)
    }

    private func changesList(_ changes: ReviewChanges?) -> some View {
        let pullRequests = expandedSessionPullRequests(in: changes)
        let changeFolders: [[String]]? = changesAsTree ? changeTreeFolders(changes, pullRequestFiles: pullRequests.map(\.loaded)) : nil
        let order = changeOrder(changes, pullRequests: pullRequests)
        #if DEBUG
        Snapshot.shownChangeOrder = order.map(\.path)
        #endif
        return list(name: "review", order: order) {
            scopeRows(changes)
        }
        .id(changeFolders)
        .id(filterQuery)
        .id(model.tree.flatMap(\.folderPaths))
        .id([shownRepo] + extras.map(\.repository.root))
        .onChange(of: (store.reviewModel ?? model).selectedDocument, initial: true) { _, document in
            guard let document, let compare = document.compare, !compare.isHistorical, let active = store.reviewModel else { return }

            active.collapsedChangeFolders = active.collapsedChangeFolders.filter { $0.compare != compare || !document.path.hasPrefix($0.path + "/") }
        }
    }

    private func changeTreeFolders(_ changes: ReviewChanges?, pullRequestFiles: [ReviewPullRequestFiles]) -> [[String]] {
        let folders: ([String]) -> [String] = { ReviewFileTree.compactNodes($0).flatMap(\.folderPaths) }
        let changeSets: [ReviewChanges] = (changes.map { [$0] } ?? []) + extras.compactMap(\.model.changes)
        let local: [[String]] = changeSets.flatMap { [folders($0.uncommitted.map(\.path)), folders($0.committed.map(\.path))] }
        let stacked: [[String]] = shownStackedPullRequest.flatMap { shownModel.pullRequestFiles[$0.location] }.map { [folders($0.files.map(\.path))] } ?? []
        return local + pullRequestFiles.map { folders($0.files.map(\.path)) } + [folders(sessionFiles)] + stacked
    }

    @ViewBuilder
    private func scopeRows(_ changes: ReviewChanges?) -> some View {
        switch scope {
        case .changes: changeScopeRows(changes)
        case .pullRequests: pullRequestScopeRows(changes)
        case .commits: if let changes { commitRows(changes) }
        case .files: if let changes { fileRows(changes) }
        case .edited: editedRows
        }
    }

    @ViewBuilder
    private func changeScopeRows(_ changes: ReviewChanges?) -> some View {
        if isFiltering {
            filteredSections
        } else if isStacked, shownRepo == nil {
            stackedSections(changes)
        } else if let entry = shownStackedPullRequest {
            if let files = shownModel.pullRequestFiles[entry.location]?.files, !files.isEmpty {
                ReviewSubheading(title: "Committed", count: files.count, files: files)
            }
            ReviewPullRequestFileRows(entry: entry, model: shownModel, changesAsTree: changesAsTree)
        } else if changeCount == 0 {
            let detail = shownModel.changes.flatMap { shown in shown.isDefaultBranch ? nil : shown.base.map { "\(shown.branch) matches \($0)" } }
            ReviewScopeEmpty(title: "No changes", detail: detail, symbol: "plus.forwardslash.minus")
        } else if let shownRepo {
            repoRows(shownRepo)
        } else if let changes {
            stackedRows(changes, in: model, root: nil)
        }
    }

    @ViewBuilder
    private func pullRequestScopeRows(_ changes: ReviewChanges?) -> some View {
        if !isFiltering, !isStacked {
            if let issue = reviewIssue {
                let others = otherIssues(besides: issue.ref)
                ReviewIssueCard(issue: issue)
                    .reviewRow(bottom: others.isEmpty ? 6 : 4)
                ForEach(others, id: \.ref) { other in
                    ReviewCompactIssueCard(issue: other.ref, known: other)
                        .reviewRow(bottom: 4)
                }
            }
            linkedIssuePullRequestRows(changes)
            if let changes { branchPullRequestArea(changes) }
            threadSection(in: model, root: nil)
        } else if !isFiltering, let shownRepo {
            if shownStackedPullRequest == nil { pullRequestCard(changes) }
            threadSection(in: shownModel, root: shownRepo == ownRoot ? nil : shownRepo)
        }
        if showsSessionPullRequests {
            sessionPullRequestRows(changes)
        } else {
            ReviewScopeEmpty(title: "No pull requests", detail: "Each repository shows its own under Changes", symbol: "arrow.triangle.pull")
        }
    }

    private var availableScopes: [ReviewScope] {
        let drillsIntoPullRequest = store.task(containing: sessionID).flatMap { store.reviewRepoTabs[$0.id] }.flatMap { ReviewRepoSelection($0).pullRequest } != nil
        if drillsIntoPullRequest { return [.changes] }

        return ReviewScope.allCases.filter { scope in
            if scope == .commits || scope == .files { return hasOwnRepository }
            if scope == .edited { return shownRepo == nil || shownRepo == ownRoot }
            return true
        }
    }

    var scope: ReviewScope {
        let stored = store.reviewScopes[sessionID].flatMap(ReviewScope.init(rawValue:))
        if let stored, availableScopes.contains(stored) { return stored }

        return [.changes, .edited, .pullRequests].first { count(of: $0) != nil && availableScopes.contains($0) } ?? .changes
    }

    private func select(_ scope: ReviewScope) {
        store.reviewScopes[sessionID] = scope.rawValue
    }

    private func switchScope(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers == .control, let digit = press.key.character.wholeNumberValue,
              ReviewScope.allCases.indices.contains(digit - 1), availableScopes.contains(ReviewScope.allCases[digit - 1])
        else { return .ignored }

        select(ReviewScope.allCases[digit - 1])
        return .handled
    }

    private func count(of scope: ReviewScope) -> Int? {
        let count: Int? = switch scope {
        case .changes: changeCount
        case .pullRequests: (branchPullRequest == nil ? 0 : 1) + issuePullRequests(in: model.changes).count + (showsSessionPullRequests ? sessionPullRequests(in: model.changes).reduce(0) { $0 + $1.entries.count } : 0)
        case .commits: model.changes?.isDefaultBranch == false ? branchCommits.count : nil
        case .files: model.tree.isEmpty ? nil : fileCount(of: model.tree)
        case .edited: allSessionFiles.count
        }
        return count == 0 ? nil : count
    }

    private var shownModel: ReviewModel { extras.first { $0.repository.root == shownRepo }?.model ?? model }

    private var changeCount: Int {
        if let entry = shownStackedPullRequest { return shownModel.pullRequestFiles[entry.location]?.files.count ?? 0 }

        return (shownRepo == nil ? [model] + extras.map(\.model) : [shownModel]).compactMap(\.changes).reduce(0) { $0 + $1.uncommitted.count + $1.committed.count }
    }

    private func issuePullRequests(in changes: ReviewChanges?) -> [ReviewPullRequest] {
        guard !isStacked else { return [] }

        let branchNumber = changes.flatMap { shownPullRequest(root: nil, branch: $0.branch)?.pullRequest?.number }
        return store.issueReviewPullRequests(of: sessionID, excluding: branchNumber)
    }

    @ViewBuilder
    private func linkedIssuePullRequestRows(_ changes: ReviewChanges?) -> some View {
        let entries = issuePullRequests(in: changes)
        if !entries.isEmpty {
            ReviewSubheading(title: "Issue Pull Requests", count: entries.count)
            ReviewOtherPullRequests(entries: entries, model: model, changesAsTree: changesAsTree) { expansion(of: "issuePullRequests." + $0, defaultExpanded: $0 != RecentBucket.older.rawValue) }
        }
    }

    private var showsSessionPullRequests: Bool {
        !isStacked || shownRepo != nil || !store.shownReviewPullRequests[sessionID, default: [:]].isEmpty
    }

    private var branchPullRequest: PullRequest? {
        guard !isStacked || shownRepo != nil else { return nil }

        return shownModel.changes.flatMap { shownPullRequest(root: shownRepo == ownRoot ? nil : shownRepo, branch: $0.branch)?.pullRequest }
    }

    private var reviewIssue: ClosingIssue? {
        if let issue = pullRequest?.pullRequest?.closingIssues.first { return issue }
        guard let issue = store.task(containing: sessionID)?.issue
            ?? store.tasks.tasks.first(where: { $0.sessionIDs == [sessionID] })?.issue
            ?? store.sessionsByID[sessionID]?.issueRefs.first
        else { return nil }

        return ClosingIssue(ref: issue, title: "", state: store.state(of: issue))
    }

    @ViewBuilder
    private func branchPullRequestArea(_ changes: ReviewChanges) -> some View {
        if let shown = pullRequest, let pullRequest = shown.pullRequest {
            let entry = ReviewPullRequest(pullRequest: pullRequest, repository: shown.repository, root: changes.root)
            let detail = model.pullRequestDetails[pullRequest.number]
            ReviewPullRequestCard(entry: entry, model: model, branch: pullRequest.headRefName ?? changes.branch, base: pullRequest.baseRefName ?? changes.base, detail: detail) {
                showThreadSection(ownRoot)
            }
            .reviewRow(bottom: 6)
            if let key = branchStackKey, let stack = model.pullRequestStacks[key], stack.parent != nil || !stack.children.isEmpty {
                ReviewSubheading(title: "Stack", count: 1 + (stack.parent == nil ? 0 : 1) + stack.children.count)
                ReviewPullRequestStackRows(branch: entry, stack: stack, model: model)
            }
        } else {
            ReviewPullRequestEmpty(changes: changes, status: model.status ?? .unknown, sessionID: sessionID, model: model)
                .reviewRow(bottom: 6)
        }
    }

    @ViewBuilder
    private func pullRequestCard(_ changes: ReviewChanges?) -> some View {
        if shownRepo == ownRoot, let changes {
            branchCard(changes, model.status ?? .unknown)
                .reviewRow(bottom: 6)
        } else if let shownRepo, let extra = extras.first(where: { $0.repository.root == shownRepo }), let changes = extra.model.changes {
            extraCard(extra, changes)
                .reviewRow(bottom: 6)
        }
    }

    @ViewBuilder
    private func commitRows(_ changes: ReviewChanges) -> some View {
        let commits = isFiltering ? branchCommits.filter { $0.subject.localizedStandardContains(filterQuery) || $0.sha.hasPrefix(filterQuery.lowercased()) } : branchCommits
        let history = expansion(of: "history", defaultExpanded: false)
        ForEach(commits, id: \.sha) { commit in
            ReviewBranchCommitRow(commit: commit, model: model)
                .font(.callout)
                .lineLimit(1)
                .reviewRow()
        }
        if isFiltering {
            if commits.isEmpty { ReviewScopeEmpty(title: "No matching commits", symbol: "arrow.triangle.branch") }
        } else {
            if !changes.isDefaultBranch {
                SidebarSectionHeader<EmptyView, EmptyView>(title: "History", help: "Browse repository history", count: nil, isExpanded: history, accessory: nil, replacementTitle: nil)
                    .reviewRow(leading: ReviewInset.tree)
            }
            if changes.isDefaultBranch || history.wrappedValue { ReviewGraphRows(model: model, changes: changes) }
        }
    }

    @ViewBuilder
    private func fileRows(_ changes: ReviewChanges) -> some View {
        let nodes = filesTree
        if nodes.isEmpty {
            ReviewScopeEmpty(title: isFiltering ? "No matching files" : "No files", symbol: "folder")
        }
        ForEach(nodes) { ReviewFileNode(node: $0, compare: nil, changes: changes, model: model, forcesExpanded: isFiltering) }
    }

    func sessionPullRequests(in changes: ReviewChanges?) -> [(root: String?, entries: [ReviewPullRequest], model: ReviewModel)] {
        let shown = changes.flatMap { shownPullRequest(root: nil, branch: $0.branch) }
        let entries = store.sessionReviewPullRequests(of: sessionID, changes: !isStacked || shownRepo == ownRoot ? changes : nil, excluding: shown?.pullRequest?.number)
        guard let root = shownRepo, let extra = extras.first(where: { $0.repository.root == root }), let changes = extra.model.changes,
              let repository = store.pullRequestBranch(inRoot: root, branch: changes.branch)?.repository else { return [(nil, entries, model)] }

        let branchNumber = shownPullRequest(root: root, branch: changes.branch)?.pullRequest?.number
        let linked = store.pullRequests(inRoot: root, of: sessionID, branch: changes.branch).compactMap { pullRequest -> ReviewPullRequest? in
            let link = PullRequestLink(repository: repository.lowercased(), number: pullRequest.number)
            guard pullRequest.number != branchNumber, store.shownReviewPullRequests[sessionID]?[link] == nil, !entries.contains(where: { $0.id == link }) else { return nil }

            return ReviewPullRequest(location: ReviewPullRequestLocation(link: link, root: changes.root), pullRequest: pullRequest)
        }
        return [(root, linked, extra.model), (nil, entries, model)]
    }

    private func expandedSessionPullRequests(in changes: ReviewChanges?) -> [(entry: ReviewPullRequest, loaded: ReviewPullRequestFiles, model: ReviewModel)] {
        guard scope == .pullRequests, showsSessionPullRequests else { return [] }

        return (visibleSessionPullRequests(in: changes) + [(root: nil, entries: issuePullRequests(in: changes), model: model)]).flatMap { group in
            group.entries.compactMap { entry in
                guard group.model.expandedPullRequests.contains(entry.id), group.model.loadingPullRequests[entry.location] == nil,
                      let loaded = group.model.pullRequestFiles[entry.location], !loaded.files.isEmpty
                else { return nil }

                return (entry, loaded, group.model)
            }
        }
    }

    private func visibleSessionPullRequests(in changes: ReviewChanges?) -> [(root: String?, entries: [ReviewPullRequest], model: ReviewModel)] {
        let groups = sessionPullRequests(in: changes)
        guard isFiltering else { return groups }

        return groups.map { group in
            (group.root, group.entries.filter { $0.pullRequest.title.localizedStandardContains(filterQuery) || "#\($0.id.number)".contains(filterQuery) }, group.model)
        }
    }

    @ViewBuilder
    private func sessionPullRequestRows(_ changes: ReviewChanges?) -> some View {
        let groups = visibleSessionPullRequests(in: changes)
        let count = groups.reduce(0) { $0 + $1.entries.count }
        if count > 0 || issuePullRequests(in: changes).isEmpty {
            sessionPullRequestHeader(count: count, changes: changes)
        }
        ForEach(groups, id: \.root) { group in
            ReviewOtherPullRequests(entries: group.entries, model: group.model, changesAsTree: changesAsTree) { expansion(of: "pullRequests." + $0, defaultExpanded: $0 != RecentBucket.older.rawValue, root: group.root) }
        }
    }

    @ViewBuilder
    private func sessionPullRequestHeader(count: Int, changes: ReviewChanges?) -> some View {
        HStack(spacing: 4) {
            Text("Session pull requests")
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: "\(count.formatted())\(store.pullRequestMemory.isFull(sessionID) ? "+" : "")")
                .font(.caption.monospacedDigit())
            Button("Add a pull request to Review", systemImage: "plus") { AppAction.showPullRequestInReview.perform(on: store) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Add a pull request to Review")
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color.secondary)
        .frame(height: 22)
        .reviewRow(top: 8)
        if count == 0, isFiltering || changes == nil {
            ReviewScopeEmpty(title: isFiltering ? "No matching pull requests" : "No pull requests", symbol: "arrow.triangle.pull")
        }
    }

    private var hasOwnRepository: Bool {
        model.changes != nil && (shownRepo == nil || shownRepo == ownRoot)
    }

    func expansion(of id: String, defaultExpanded: Bool = true, root: String? = nil) -> Binding<Bool> {
        let id = root.map { id + ":" + $0.replacing("%", with: "%25").replacing(",", with: "%2C") } ?? id
        return Binding {
            let sections = collapsedSections.split(separator: ",")
            if let expanded = model.expansionOverrides[id] { return expanded }
            if sections.contains(where: { $0 == "+" + id }) { return true }
            return defaultExpanded && !sections.contains { $0 == id }
        } set: { expanded in
            if model.expansionOverrides[id] != nil || !store.persistsTabs {
                model.expansionOverrides[id] = expanded
                return
            }
            let others = collapsedSections.split(separator: ",").filter { $0 != id && $0 != "+" + id }.map(String.init)
            if expanded, !defaultExpanded {
                collapsedSections = (others + ["+" + id]).joined(separator: ",")
            } else {
                collapsedSections = (expanded ? others : others + [id]).joined(separator: ",")
            }
        }
    }

    private func showThreadSection(_ root: String) {
        select(isStacked && shownRepo == nil ? .changes : .pullRequests)
        if extras.contains(where: { $0.repository.root == root }) { repositoryExpansion(root).wrappedValue = true }
        model.sectionScroll = "reviewThreads:" + root
    }

    @ViewBuilder
    private func threadSection(in model: ReviewModel, root: String?) -> some View {
        if let shown = store.shownReviewPullRequest(for: model, sessionID: sessionID, root: root, branchOnly: !isStacked)?.pullRequest,
           let detail = model.pullRequestDetails[shown.number], !detail.threads.isEmpty {
            ReviewSubheading(title: "Review Threads", count: detail.threads.count)
                .id("reviewThreads:" + (root ?? ownRoot))
            ReviewThreadRows(threads: detail.threads, open: model.open)
        }
    }

    @ViewBuilder private var commentsBar: some View {
        if commentCount > 0 {
            VStack(spacing: 0) {
                if model.showsCommentList {
                    commentList
                        .frame(maxHeight: 220)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                }
                HStack {
                    Button {
                        model.showsCommentList.toggle()
                    } label: {
                        Label("Comments \(commentCount)", systemImage: model.showsCommentList ? "chevron.down" : "chevron.up")
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.secondary)
                    .help(model.showsCommentList ? "Hide the comment list" : "Show the comment list")
                    Spacer(minLength: 4)
                    Button { Task { await store.sendReviewComments(sessionID: sessionID, model: model) } } label: {
                        Text("Send \(commentCount) \(commentCount == 1 ? "Comment" : "Comments")")
                            .lineLimit(1)
                    }
                    .buttonStyle(.berthPrimary)
                    .controlSize(.large)
                    .layoutPriority(1)
                    .help("Paste every pending comment into the session (⌘↩ in a comment)")
                }
                .padding(10)
                .padding(.leading, ReviewInset.content - 10)
            }
            .overlay(alignment: .top) { Divider() }
        }
    }

    private var commentList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(owners.flatMap { owner in owner.model.comments.map { (owner: owner, comment: $0) } }, id: \.comment.id) { owner, comment in
                    let target = store.shownReviewPullRequest(for: owner.model, sessionID: sessionID, root: owner.repository?.root, branchOnly: !isStacked)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(comment.element.map { "Preview \($0.selector)" } ?? "\(owner.repository.map { "\($0.name):" } ?? "")\(comment.path):\(comment.endLine > comment.line ? "\(String(comment.line))-\(String(comment.endLine))" : "\(String(comment.line))")\(comment.compare == .committed ? ", committed" : "")")
                                .font(.caption)
                                .foregroundStyle(theme.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(comment.text)
                                .lineLimit(3)
                        }
                        .contentShape(.rect)
                        .onTapGesture { open(comment, in: owner.model) }
                        Spacer(minLength: 4)
                        Button("Open", systemImage: "arrow.up.forward.square") { open(comment, in: owner.model) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help(comment.element == nil ? "Open in the diff" : "Open Preview")
                        if comment.element == nil {
                            Button {
                                guard let target, let number = target.pullRequest?.number else { return }

                                Task { await owner.model.sendToPullRequest(comment, repository: target.repository, number: number) }
                            } label: {
                                Label { Text("Add to Pull Request Review") } icon: { OcticonImage(.pullRequest) }
                            }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .disabled(owner.model.isWritingPullRequest || target?.pullRequest.flatMap { owner.model.pullRequestDetails[$0.number]?.id } == nil)
                            .help("Add to your pending review, then submit the review on GitHub")
                        }
                        Button("Delete Comment", systemImage: "xmark") {
                            owner.model.comments.removeAll { $0.id == comment.id }
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
            .padding(12)
        }
    }

    private func open(_ comment: ReviewComment, in model: ReviewModel) {
        guard comment.element == nil else {
            model.showPreview()
            return
        }

        model.open(ReviewDocument(path: comment.path, compare: comment.compare))
        model.editingComment = comment.id
    }

    private var pullRequest: (repository: String, pullRequest: PullRequest?)? {
        guard let changes = model.changes else { return nil }

        if !isStacked { return shownPullRequest(root: nil, branch: changes.branch) }

        return store.pullRequest(in: store.sessionsByID[sessionID]?.checkout ?? model.folder, branch: changes.branch, of: sessionID)
    }

    private var branchStackKey: ReviewPullRequestStackKey? {
        guard !isStacked, let shown = pullRequest, let pullRequest = shown.pullRequest,
              let head = pullRequest.headRefName ?? model.changes?.branch,
              let base = pullRequest.baseRefName ?? model.changes?.defaultBase
        else { return nil }

        return ReviewPullRequestStackKey(repository: shown.repository, head: head, base: base.hasPrefix("origin/") ? String(base.dropFirst("origin/".count)) : base)
    }

    private func loadPullRequestDetail() async {
        guard let pullRequest = model.changes.flatMap({ shownPullRequest(root: nil, branch: $0.branch) }), let number = pullRequest.pullRequest?.number else { return }

        await model.loadPullRequestDetail(repository: pullRequest.repository, number: number, stack: branchStackKey)
    }

    private func overviewHeader(_ changes: ReviewChanges?) -> some View {
        HStack(spacing: 8) {
            Text("Overview")
                .font(.callout.weight(.semibold))
            Spacer(minLength: 4)
            if let changes { panelWarnings(changes, in: model) }
            GlassCapsule {
                treeToggle(changes)
                refreshButton
            }
        }
        .padding(.leading, ReviewInset.content)
        .padding(.trailing, ReviewInset.fill)
        .padding(.vertical, 6)
    }

    private func backRow(_ task: StoredTask) -> some View {
        Button { store.reviewRepoTabs[task.id] = nil } label: {
            Label("Overview", systemImage: "chevron.left")
                .labelStyle(CompactLabel())
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(theme.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, ReviewInset.content)
        .padding(.top, 6)
        .help("Show the task overview")
    }

    private func pathBar(_ ownChanges: ReviewChanges?) -> some View {
        let target = shownModel
        let changes = target === model ? ownChanges : target.changes
        let drilled = shownStackedPullRequest
        let name = shownRepo.flatMap { root in extras.first { $0.repository.root == root }?.repository.name } ?? URL(filePath: ownRoot).lastPathComponent
        let branchPullRequest = changes.flatMap { changes in
            target === model ? pullRequest : shownPullRequest(root: shownRepo, branch: changes.branch).flatMap { $0.pullRequest?.headRefName == changes.branch ? $0 : nil }
        }
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                if changes != nil || drilled != nil {
                    Label(name, systemImage: "folder")
                        .labelStyle(CompactLabel())
                        .font(.caption)
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                        .frame(minWidth: 40, alignment: .leading)
                        .help(MachinePath.unwrapped(shownRepo ?? ownRoot))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(theme.secondary)
                        .accessibilityHidden(true)
                }
                if let drilled {
                    Text(verbatim: "\(drilled.pullRequest.headRefName ?? "#\(drilled.id.number)")\(drilled.pullRequest.baseRefName.map { " → \($0)" } ?? "")")
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let changes {
                    Text((changes.isDefaultBranch || changes.base == nil) && changes.since == nil ? "\(changes.branch), uncommitted only" : changes.branch)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 48, alignment: .leading)
                    if !changes.isDefaultBranch, let base = changes.base {
                        baseMenu(base, candidates: changes.bases, in: target, pullRequestBase: branchPullRequest?.pullRequest?.baseRefName)
                            .layoutPriority(1)
                    }
                    ReviewSinceMenu(model: target, changes: changes, pullRequest: branchPullRequest.flatMap { shown in shown.pullRequest.map { (shown.repository, $0.number) } }).layoutPriority(1)
                }
            }
            .font(.caption.monospaced())
            .foregroundStyle(theme.branch)
            Spacer(minLength: 4)
            if let changes { panelWarnings(changes, in: target) }
            GlassCapsule {
                treeToggle(ownChanges)
                refreshButton
            }
        }
        .font(.callout)
        .padding(.leading, ReviewInset.content)
        .padding(.trailing, ReviewInset.fill)
        .padding(.vertical, 6)
    }

    private var pullRequestStrip: some View {
        Group {
            if let entry = shownStackedPullRequest {
                ReviewPullRequestStrip(entry: entry, model: shownModel, detail: nil, total: nil)
            } else if !isStacked || shownRepo != nil, let changes = shownModel.changes {
                if let found = shownPullRequest(root: shownModel === model ? nil : shownRepo, branch: changes.branch), let pullRequest = found.pullRequest {
                    ReviewPullRequestStrip(entry: ReviewPullRequest(pullRequest: pullRequest, repository: found.repository, root: changes.root), model: shownModel, detail: shownModel.pullRequestDetails[pullRequest.number], total: pullRequest.headRefName == changes.branch ? changes.total : nil)
                } else if !changes.isDefaultBranch, let base = changes.base {
                    ReviewBranchStrip(ahead: (shownModel.status ?? .unknown).ahead, base: base, createPullRequest: shownModel === model ? { store.createPullRequest(sessionID: sessionID, model: model) } : nil, isAgentLive: store.liveBySession[sessionID] != nil)
                }
            }
        }
        .padding(.horizontal, ReviewInset.fill)
        .padding(.bottom, 4)
        .task(id: shownStackedPullRequest?.id) {
            guard let entry = shownStackedPullRequest else { return }

            await shownModel.expandPullRequest(entry)
        }
    }

    private func baseMenu(_ base: String, candidates: [ReviewBase], in target: ReviewModel, pullRequestBase: String?) -> some View {
        Menu {
            Picker("Compare Against", selection: Binding(get: { base }, set: { target.pickBase($0) })) {
                ForEach(candidates, id: \.ref) { candidate in
                    let isPullRequestBase = pullRequestBase.map { candidate.ref == $0 || candidate.ref == "origin/\($0)" } ?? false
                    Text("\(candidate.ref) (\(candidate.distance) \(candidate.distance == 1 ? "commit" : "commits")\(isPullRequestBase ? ", PR base" : ""))")
                        .tag(candidate.ref)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 3) {
                Text("→ \(base)")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("Compare against…")
    }

    @ViewBuilder
    private func panelWarnings(_ changes: ReviewChanges, in target: ReviewModel) -> some View {
        if let fetchError = changes.fetchError {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.needsYou)
                .help("Couldn’t fetch. Comparing local refs. \(fetchError)")
                .accessibilityLabel("Fetch failed")
        }
        if let error = target.error {
            let failure = failure(error)
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.needsYou)
                .help("Couldn’t refresh. Showing the last changes. \(failure.detail ?? failure.description)")
                .accessibilityLabel("Refresh failed")
        }
    }

    @ViewBuilder
    private func treeToggle(_ changes: ReviewChanges?) -> some View {
        if changes.map({ !$0.uncommitted.isEmpty || !$0.committed.isEmpty }) == true || !sessionFiles.isEmpty || extras.contains(where: { $0.model.changes.map { !$0.uncommitted.isEmpty || !$0.committed.isEmpty } == true }) {
            Button(changesAsTree ? "View as List" : "View as Tree", systemImage: changesAsTree ? "list.bullet" : "list.bullet.indent") { changesAsTree.toggle() }
                .help(changesAsTree ? "View as List" : "View as Tree")
        }
    }

    private func refresh() {
        Task {
            await store.refreshReview()
            guard store.primaryReviewModel === model else { return }

            if let repository = pullRequest?.repository, let branch = model.changes?.branch { await store.fetchPullRequests([PullRequestBranch(repository: repository, branch: branch)]) }
            await loadPullRequestDetail()
        }
    }

    private func failure(_ error: any Error) -> (title: String, symbol: String, description: String, detail: String?) {
        let folder = MachinePath.display(model.folder)
        if case ReviewGitError.notARepository = error, store.sessionProject != nil { return ("No Changes for This Folder", "folder", "It holds several repositories, and Changes isn’t available for projects yet.", nil) }
        if case ReviewGitError.notARepository = error { return ("No Git Repository", "folder", "\(folder) isn’t in a git repository, so there are no changes to review.", nil) }
        if case ReviewGitError.folderNotFound = error { return ("Folder Not Found", "questionmark.folder", "\(folder) doesn’t exist anymore.", nil) }
        if case let ReviewGitError.gitNotFound(message) = error { return ("Git Not Found", "exclamationmark.triangle", "Review needs git. Install the Command Line Tools by running xcode-select --install in Terminal.", message) }
        if case let ReviewGitError.elsewhere(message) = error { return ("Can’t Read Changes", "exclamationmark.triangle", message, nil) }
        return ("Can’t Read Changes", "exclamationmark.triangle", "Git couldn’t read the changes in \(folder).", ReviewModel.describe(error))
    }
}

extension Store {
    func sendReviewComments(sessionID: String, model: ReviewModel) async {
        let owners: [(model: ReviewModel, repository: ReviewRepository?)] = [(model, nil)] + (reviewRepositories[sessionID] ?? []).compactMap { repository in
            reviewModels[Self.reviewKey(sessionID, root: repository.root)].map { ($0, repository) }
        }
        let sent = Set(owners.flatMap { $0.model.comments.map(\.id) })
        guard !sent.isEmpty else { return }

        let prompt = owners.filter { !$0.model.comments.isEmpty }.map { owner in
            ReviewComment.prompt(for: owner.model.comments, branch: owner.model.changes?.branch ?? "HEAD", base: owner.model.changes.flatMap { $0.since?.ref ?? ($0.isDefaultBranch ? nil : $0.base) } ?? "HEAD", repository: owner.repository.map { ($0.name, MachinePath.unwrapped($0.root)) })
        }.joined(separator: "\n\n")
        guard await sendReviewPrompt(prompt, sessionID: sessionID, noticeIn: model) else { return }

        for owner in owners { owner.model.comments.removeAll { sent.contains($0.id) } }
    }

    @discardableResult
    func sendReviewPrompt(_ prompt: String, sessionID: String, noticeIn model: ReviewModel) async -> Bool {
        if let tab = tab(forSession: sessionID), showsConversation(tab), let conversation = conversationModels[tab.id] {
            guard let refusal = await conversation.send(prompt: prompt) else { return true }

            model.notice = "\(refusal); comments kept"
            return false
        }
        guard hasStarted(sessionID), let terminal = tab(forSession: sessionID)?.terminal, terminal.paste(text: prompt) else {
            model.notice = "The agent isn’t running in this tab; comments kept"
            return false
        }

        terminal.requestFocus()
        return true
    }

    func createPullRequest(sessionID: String, model: ReviewModel) {
        let base = model.changes.flatMap { $0.base == $0.defaultBase ? nil : $0.base }.map { $0.hasPrefix("origin/") ? String($0.dropFirst("origin/".count)) : $0 }
        let prompt = base.map { "Push this branch and open a pull request for it against \($0) with gh (--base \($0))." } ?? "Push this branch and open a pull request for it with gh."
        if let tab = tab(forSession: sessionID), showsConversation(tab) {
            draftPrompt(prompt, in: tab.id)
            return
        }
        guard hasStarted(sessionID), let terminal = tab(forSession: sessionID)?.terminal, terminal.paste(text: prompt) else {
            model.notice = "The agent isn’t running in this tab"
            return
        }

        terminal.requestFocus()
    }
}

private struct ReviewRowChrome: ViewModifier {
    let document: ReviewDocument?
    let model: ReviewModel
    var followsFilePath = false
    var opensWorkingFile = false
    @State private var isHovering = false
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        let isSelected = document.map { document in
            let matches = model.selectedDocument.map { selected in
                selected.path == document.path && (selected.compare == document.compare || (followsFilePath && selected.compare?.isHistorical != true))
            } ?? false
            return (store.reviewModel.map { $0 === model } ?? true) && matches
        } ?? false
        content
            .contentShape(.rect)
            .listRowSeparator(.hidden)
            .onTapGesture {
                guard let document else { return }

                if opensWorkingFile, NSEvent.modifierFlags.contains(.command) {
                    model.open(ReviewDocument(path: document.path, compare: nil))
                    return
                }
                model.open(document.compare == nil ? model.workingDocument(document.path) : ReviewDocument(path: document.path, compare: document.compare))
                if NSApp.currentEvent?.clickCount == 2 { model.selectedTabID.map(model.keep) }
            }
            .onHover { isHovering = $0 }
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .listRowBackground(RowFill(opacity: isSelected ? 0.18 : isHovering ? 0.06 : 0, color: isSelected ? .accentColor : .primary, cornerRadius: 6, verticalInset: 1))
    }
}

private func sessionFileDocument(_ path: String) -> ReviewDocument {
    let absolute = path.hasPrefix("~") ? Store.resolvedHome + path.dropFirst() : "/" + path
    return ReviewDocument(path: String(absolute.dropFirst()), compare: nil, root: Store.sessionFilesRoot)
}

private struct SessionFileRow: View {
    let path: String
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        let folder = (path as NSString).deletingLastPathComponent
        HStack(spacing: 6) {
            Text((path as NSString).lastPathComponent)
                .font(.subheadline.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(folder.hasPrefix("~") ? folder : MachinePath.display("/" + folder))
                .font(.caption2.monospaced())
                .foregroundStyle(theme.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .layoutPriority(-1)
        }
        .help(path.hasPrefix("~") ? path : MachinePath.display("/" + path))
    }
}

private struct SessionFileNode: View {
    let node: ReviewFileTree
    let model: ReviewModel
    var depth = 0
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        if let children = node.children {
            let isExpanded = !model.collapsedSessionFolders.contains(node.path)
            ReviewFolderRow(isExpanded: isExpanded, depth: depth) {
                if isExpanded { model.collapsedSessionFolders.insert(node.path) } else { model.collapsedSessionFolders.remove(node.path) }
            } label: {
                label
            }
            if isExpanded {
                ForEach(children) { Self(node: $0, model: model, depth: depth + 1) }
            }
        } else {
            label
                .padding(.vertical, 6.5)
                .reviewRow(leading: Double(depth + 1) * ReviewInset.tree)
                .modifier(ReviewRowChrome(document: sessionFileDocument(node.path), model: model))
                .id(sessionFileDocument(node.path))
        }
    }

    private var label: some View {
        Label {
            Text(node.name)
                .monospaced()
                .lineLimit(1)
                .truncationMode(.middle)
                .fontWeight(.regular)
        } icon: {
            Image(systemName: node.children == nil ? "doc" : "folder")
                .foregroundStyle(theme.secondary)
        }
        .font(.subheadline)
        .help(node.path.hasPrefix("~") ? node.path : MachinePath.display("/" + node.path))
    }
}

private struct ReviewChangeRow: View {
    let file: ReviewFile
    let model: ReviewModel
    var showsDirectory = false
    @State private var isHovering = false
    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store

    private var noteCount: Int {
        let marks = store.selectedSessionID.flatMap { store.reviewMarks[$0] }?.count { $0.path == file.path } ?? 0
        let drafts = model.comments.count { $0.path == file.path }
        let threads = model.pullRequestDetails.values.flatMap(\.threads).count { $0.path == file.path }
        return marks + drafts + threads
    }

    private var showsOpenFile: Bool {
        guard file.status != .deleted else { return false }

        #if DEBUG
        if UserDefaults.standard.string(forKey: "snapshotReviewHoverRow") == file.path { return true }
        #endif
        return isHovering
    }

    var body: some View {
        row
            .padding(.vertical, 7)
            .onHover { isHovering = $0 }
            .contextMenu {
                if file.status != .deleted {
                    Button("Open File", systemImage: "doc") { model.open(ReviewDocument(path: file.path, compare: nil)) }
                }
                if let root = model.changes?.root, file.status != .deleted, model.hasFile(file.path) {
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) { store.trashFile(file.path, root: root, in: model) }
                }
            }
            .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
    }

    private var row: some View {
        let status = switch file.status {
        case .added, .untracked: "Added"
        case .modified: "Modified"
        case .deleted: "Deleted"
        case .renamed: "Renamed"
        }
        return HStack(spacing: 6) {
            Text(file.status.rawValue)
                .font(.caption2.weight(.medium).monospaced())
                .foregroundStyle(file.status.color(in: theme))
                .frame(width: 12)
                .accessibilityLabel(status)
            Text((file.path as NSString).lastPathComponent)
                .monospaced()
                .lineLimit(1)
                .truncationMode(.middle)
                .fontWeight(.regular)
            if showsDirectory, case let directory = (file.path as NSString).deletingLastPathComponent, !directory.isEmpty {
                Text(directory)
                    .font(.caption)
                    .foregroundStyle(theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .layoutPriority(-1)
            }
            Spacer(minLength: 4)
            if noteCount > 0 {
                Label("\(noteCount)", systemImage: "text.bubble")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.secondary)
                    .accessibilityLabel("\(noteCount) notes")
            }
            ReviewFileStats(file: file)
                .opacity(showsOpenFile ? 0 : 1)
                .overlay(alignment: .trailing) { openFileSlot }
        }
        .font(.subheadline)
    }

    @ViewBuilder private var openFileSlot: some View {
        if file.status != .deleted {
            Button("Open File", systemImage: "doc") { model.open(ReviewDocument(path: file.path, compare: nil)) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(theme.secondary)
                .help("Open File")
                .fixedSize()
                .padding(.trailing, 2)
                .opacity(showsOpenFile ? 1 : 0)
                .allowsHitTesting(showsOpenFile)
                .accessibilityHidden(!showsOpenFile)
        }
    }
}

private struct ReviewFileNode: View {
    let node: ReviewFileTree
    let compare: ReviewCompare?
    let changes: ReviewChanges
    let model: ReviewModel
    var root: String?
    var depth = 0
    var forcesExpanded = false
    @Environment(\.ghosttyTheme) private var theme

    var body: some View {
        if let children = node.children {
            ReviewFolderRow(isExpanded: isExpanded.wrappedValue, depth: depth, verticalPadding: compare == nil ? 6.5 : 7.5) {
                isExpanded.wrappedValue.toggle()
            } label: {
                label
            }
            .modifier(ReviewRowChrome(document: nil, model: model))
            if isExpanded.wrappedValue {
                ForEach(children) { Self(node: $0, compare: compare, changes: changes, model: model, root: root, depth: depth + 1, forcesExpanded: forcesExpanded) }
            }
        } else if let compare, let file = (compare == .committed ? changes.committed : changes.uncommitted).first(where: { $0.path == node.path }) {
            let document = ReviewDocument(path: node.path, compare: compare, root: root)
            ReviewChangeRow(file: file, model: model)
                .reviewRow(leading: Double(depth + 1) * ReviewInset.tree)
                .modifier(ReviewRowChrome(document: document, model: model, opensWorkingFile: file.status != .deleted))
                .id(document)
        } else {
            let document = ReviewDocument(path: node.path, compare: nil)
            label
                .padding(.vertical, 6.5)
                .reviewRow(leading: Double(depth + 1) * ReviewInset.tree)
                .modifier(ReviewRowChrome(document: document, model: model, followsFilePath: true))
                .id("file:" + node.path)
        }
    }

    private var isExpanded: Binding<Bool> {
        guard let compare else { return Binding { forcesExpanded || model.expandedFolders.contains(node.path) } set: { $0 ? model.expandedFolders.formUnion([node.path]) : model.expandedFolders.subtract([node.path]) } }

        let folder = ReviewDocument(path: node.path, compare: compare)
        return Binding { !model.collapsedChangeFolders.contains(folder) } set: { $0 ? model.collapsedChangeFolders.subtract([folder]) : model.collapsedChangeFolders.formUnion([folder]) }
    }

    private var label: some View {
        let status = (changes.uncommitted.first { $0.path == node.path } ?? changes.committed.first { $0.path == node.path })?.status
        return Label {
            Text(node.name)
                .monospaced()
                .foregroundStyle(status?.color(in: theme) ?? theme.foreground)
                .lineLimit(1)
                .truncationMode(.middle)
                .fontWeight(.regular)
        } icon: {
            Image(systemName: node.children == nil ? "doc" : "folder")
                .foregroundStyle(theme.secondary)
        }
        .font(.subheadline)
        .help(node.path)
    }
}

struct PullRequestStatePill: View {
    let pullRequest: PullRequest
    @Environment(\.ghosttyTheme) private var theme
    @Environment(Store.self) private var store
    @State private var isHovering = false

    var body: some View {
        let color = pullRequest.state.color(in: theme)
        Button { store.reveal(pullRequest) } label: {
            Label { Text(pullRequest.state.rawValue) } icon: { OcticonImage(Octicon(pullRequest.state)) }
                .labelStyle(CompactLabel())
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(color.opacity(isHovering ? 0.28 : 0.16), in: PillKind.pullRequest.shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerStyle(.link)
        .help("Show pull request #\(String(pullRequest.number))")
    }
}

struct GlassCapsule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 0, content: { content })
            .labelStyle(.iconOnly)
            .buttonStyle(GlassCapsuleButtonStyle())
            .font(.caption)
            .padding(.horizontal, 3)
            .frame(height: 24)
            // swiftlint:disable:next glass_in_content - shared toolbar capsule chrome for grouped icon buttons
            .glassEffect(.regular, in: .capsule)
    }
}

private struct GlassCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 22, height: 24)
            .contentShape(.rect)
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
    }
}

struct ReviewDiffColumn: View {
    let store: Store
    var isFiles = false
    @AppStorage(ReviewStyle.colorSchemeKey) private var colorScheme = ReviewColorScheme.terminal
    @AppStorage(ReviewStyle.syntaxColorsKey) private var syntaxColors = SyntaxColorSource.terminal
    @AppStorage(ReviewStyle.fontFamilyKey) private var fontFamily = ""
    @AppStorage(ReviewStyle.fontSizeKey) private var fontSize = 0.0
    @AppStorage(ReviewStyle.lineHeightKey) private var lineHeight = 1.3
    @AppStorage(GeneralSettings.languageServersKey) private var areLanguageServersEnabled = false
    @AppStorage(ReviewDiffLayout.key) private var diffLayout = ReviewDiffLayout.auto
    @AppStorage(ReviewStyle.wrapsLinesKey) private var wrapsLines = false
    @State private var isNarrow = false
    @State private var measuredNarrow = false

    private var isUnified: Bool { diffLayout == .inline || diffLayout == .auto && isNarrow }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let style = ReviewStyle.matching(scheme: colorScheme, fontFamily: fontFamily, fontSize: fontSize, lineHeightMultiple: lineHeight, ghostty: store.theme).withSyntaxColors(syntaxColors)
        VStack(spacing: 0) {
            if !isFiles {
                if let model = store.reviewModel { ReviewDocumentStrip(store: store, model: model, style: style, isUnified: isUnified) } else { Spacer().frame(height: ReviewDocumentStrip.height) }
                Divider()
            }
            Group {
                if let model = store.reviewModel, model.isPreviewSelected, !isFiles {
                    VStack(spacing: 0) {
                        ReviewPreviewView(model: model, rootPID: store.selectedSessionID.flatMap { store.liveBySession[$0]?.pid })
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model), tab.document.pullRequestTab == .details,
                          let link = tab.document.pullRequestLink {
                    VStack(spacing: 0) {
                        ItemPageView(reference: ItemReference(repository: link.repository, number: link.number, isPullRequest: true))
                            .id(link)
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model), let agent = tab.document.agent {
                    VStack(spacing: 0) {
                        ChildAgentTabView(sessionID: agent)
                            .id(agent)
                            .task(id: store.tab(forSession: agent)?.id) {
                                guard let tab = store.tab(forSession: agent), store.isConversationEnabled, tab.agent.harness.supports(.conversation) else { return }

                                store.startSideConversation(for: tab)
                            }
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model), let subagent = tab.document.subagent {
                    VStack(spacing: 0) {
                        SubagentTabView(subagent: subagent)
                            .id(subagent)
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model), let issue = tab.document.issue {
                    VStack(spacing: 0) {
                        ItemPageView(reference: ItemReference(repository: issue.repository, number: issue.number, isPullRequest: false))
                            .id(issue)
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model), tab.document.pullRequestTab == .diff, tab.document.path.isEmpty {
                    VStack(spacing: 0) {
                        ContentUnavailableView("No changed files", systemImage: "doc")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else if let model = store.reviewModel, let tab = shownTab(of: model) {
                    let document = tab.document
                    let path = document.path
                    let sessionID = store.selectedSessionID
                    let root = sessionID.flatMap { store.activeReviewRoots[$0] }
                    let target = sessionID.flatMap { store.shownReviewPullRequest(for: model, sessionID: $0, root: root) }
                    let number = target?.pullRequest?.number
                    let detail = number.flatMap { model.pullRequestDetails[$0] }
                    let isOtherClone = document.root.map { $0 != model.changes?.root } == true
                    let revealLine = model.revealLine.flatMap { $0.document == document ? (line: $0.line, side: $0.side) : nil }
                    let isReadOnly = model.isReadOnly(document)
                    VStack(spacing: 0) {
                        ReviewPathBar(model: model, document: document, style: style)
                            .overlay(alignment: .trailing) { if isFiles { filesActions(document: document, style: style) } }
                        Divider()
                        if !isReadOnly, model.hasDiskConflict(path) { ReviewDiskChangeBar(model: model, path: path) }
                        if isFiles, document.isImage {
                            FilesImageView(url: URL(filePath: model.changes?.root ?? model.folder).appending(path: path))
                                .id(path)
                        } else if !isFiles, document.hasVisualDiff, !(document.isSVG && model.svgSourceDocuments.contains(document)) {
                            ReviewImageDiff(path: path, style: style, reloadToken: model.loadGeneration, load: { try await model.imageSides(for: document) })
                                .id(document)
                        } else if let contents = model.contents[document], isReadOnly || model.editors[path] != nil {
                            ReviewDiffPane(
                                path: path,
                                compare: document.compare,
                                contents: contents,
                                editor: isReadOnly ? nil : model.editors[path],
                                draft: isReadOnly ? .constant(nil) : Binding(get: { model.drafts[path] }, set: { draft in
                                    model.drafts[path] = draft
                                    model.keep(tab.id)
                                }),
                                comments: Bindable(model).comments,
                                threads: detail?.threads.filter { $0.path == path && $0.line != nil && document.compare?.isHistorical != true } ?? [],
                                replyDrafts: Bindable(model).replyDrafts,
                                collapse: Bindable(model).commentCollapse,
                                isWritingPullRequest: model.isWritingPullRequest,
                                style: style,
                                blameHead: model.blameHead,
                                marks: sessionID.flatMap { store.reviewMarks[$0] }?.filter { $0.path == path && document.compare?.isHistorical != true } ?? [],
                                dismissMark: { store.dismissReviewMark($0) },
                                clearMarks: { store.clearReviewMarks() },
                                loadBlame: { [weak store] in
                                    var blame = await model.loadBlame(for: document)
                                    blame?.openLink = { store?.openExternalLink($0) }
                                    return blame
                                },
                                language: areLanguageServersEnabled ? model.language(for: document) : nil,
                                reveal: model.reveal.flatMap { $0.document == document ? $0.range : nil },
                                revealLine: revealLine,
                                isUnified: isUnified || !model.selectedDocumentHasBothSides,
                                takesFocus: model.focusesEditor,
                                changeStep: model.changeStep,
                                onRevealed: { model.reveal = nil },
                                onLineRevealed: {
                                    if let pending = model.revealLine, pending.document == document, pending.line == revealLine?.line, pending.side == revealLine?.side {
                                        model.revealLine = nil
                                    }
                                },
                                onChangeStepped: { model.changeStep = nil },
                                editsComment: model.editingComment,
                                onEditing: { model.editingComment = nil },
                                onDefinition: model.goToDefinition,
                                onCaret: { position, isEdit in model.noteCaret(position, in: tab.id, document: document, isEdit: isEdit) },
                                onReply: { threadID, body in
                                    guard let target, let number else { return false }

                                    return await model.sendReply(repository: target.repository, number: number, threadID: threadID, body: body)
                                },
                                onSendThread: { thread in
                                    guard let sessionID else { return }

                                    let repository = root.map { (URL(filePath: $0).lastPathComponent, MachinePath.unwrapped(model.changes?.root ?? $0)) }
                                    Task { await store.sendReviewPrompt(ReviewThread.prompt(for: thread, repository: repository), sessionID: sessionID, noticeIn: model) }
                                },
                                onSendComment: document.compare?.isHistorical != true && detail?.id != nil ? { comment in
                                    guard let target, let number else { return }

                                    Task { await model.sendToPullRequest(comment, repository: target.repository, number: number) }
                                } : nil,
                                onSendAll: {
                                    guard let sessionID else { return }

                                    Task { await store.sendReviewComments(sessionID: sessionID, model: model) }
                                },
                                workingText: { model.workingText(path) },
                                markdown: store.rendersMarkdown && document.isMarkdown && !isOtherClone ? ReviewMarkdownContext(root: URL(filePath: model.changes?.root ?? model.folder), open: { model.open(model.workingDocument($0)) }) : nil
                            )
                            .id(document)
                            .id(isReadOnly)
                            .task(id: model.focusesEditor) { model.focusesEditor = false }
                        } else {
                            ProgressView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        Text("No File Open")
                            .font(.title2)
                            .foregroundStyle(Color(nsColor: style.secondary))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Color(nsColor: style.foreground))
        .background(Color(nsColor: style.background))
        .overlay { CardBorder() }
        .environment(\.colorScheme, style.isDark ? .dark : .light)
        .onGeometryChange(for: Bool?.self) { $0.size.width > 0 ? $0.size.width < 760 : nil } action: { narrow in
            if let narrow { measuredNarrow = narrow }
        }
        .task(id: measuredNarrow) {
            guard await (try? Task.sleep(for: .milliseconds(50))) != nil else { return }

            isNarrow = measuredNarrow
        }
        .onChange(of: isUnified, initial: true) { store.isReviewDiffUnified = isUnified }
        .environment(store)
        .environment(\.ghosttyTheme, store.theme)
    }

    private func shownTab(of model: ReviewModel) -> ReviewTab? {
        guard isFiles else { return model.selectedTab }

        return model.selectedTab.flatMap { $0.document.compare == nil && $0.document.pullRequestLink == nil && $0.document.root == nil ? $0 : nil }
    }

    private func filesActions(document: ReviewDocument, style: ReviewStyle) -> some View {
        HStack(spacing: 8) {
            if document.isMarkdown {
                let action = store.rendersMarkdown ? AppAction.showMarkdownSource : .showRenderedMarkdown
                Button(action.title, systemImage: action.symbol) { action.perform(on: store) }
                    .foregroundStyle(store.rendersMarkdown ? Color.accentColor : Color(nsColor: style.secondary))
                    .help("\(action.title) (⇧⌘M)")
            }
            if !document.isMarkdown || !store.rendersMarkdown {
                Button("Wrap Lines", systemImage: "arrow.turn.down.left") { wrapsLines.toggle() }
                    .foregroundStyle(wrapsLines ? Color.accentColor : Color(nsColor: style.secondary))
                    .help("Wrap Lines")
            }
            if AppAction.save.isAvailable(in: store) {
                Button(AppAction.save.title, systemImage: AppAction.save.symbol) { AppAction.save.perform(on: store) }
                    .help("\(AppAction.save.title) (⌘S)")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.caption)
        .padding(.horizontal, 10)
    }
}

private struct ReviewDocumentStrip: View {
    static let height = 32.0

    let store: Store
    let model: ReviewModel
    let style: ReviewStyle
    let isUnified: Bool
    @AppStorage(ReviewDiffLayout.key) private var diffLayout = ReviewDiffLayout.auto
    @AppStorage(ReviewStyle.wrapsLinesKey) private var wrapsLines = false
    @State private var isNarrow = false

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        let tab = model.isPreviewSelected ? nil : model.selectedTab
        HStack(spacing: 6) {
            PillButtonGroup {
                Button(AppAction.goBack.title, systemImage: AppAction.goBack.symbol) { model.go(by: -1) }
                    .disabled(tab == nil || !model.canGoBack)
                    .help("\(AppAction.goBack.title) (⌘-)")
                Button(AppAction.goForward.title, systemImage: AppAction.goForward.symbol) { model.go(by: 1) }
                    .disabled(tab == nil || !model.canGoForward)
                    .help("\(AppAction.goForward.title) (⌘⇧-)")
            }
            tabBar
                // swiftlint:disable:next rekeyed_subtree - snaps the 32 pt tab strip on session switch instead of morphing tabs across models
                .id(ObjectIdentifier(model))
                .layoutPriority(1)
            if isNarrow, let tab, tab.document.compare != nil || !tab.document.path.isEmpty {
                PillButtonGroup {
                    Menu("More", systemImage: "ellipsis") {
                        if tab.document.compare != nil { changeButtons }
                        if !tab.document.path.isEmpty { documentButtons(for: tab) }
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                }
            } else if let tab {
                if tab.document.compare != nil {
                    PillButtonGroup { changeButtons }
                }
                if !tab.document.path.isEmpty {
                    PillButtonGroup { documentButtons(for: tab) }
                }
            }
        }
        .foregroundStyle(Color(nsColor: style.secondary))
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        .onGeometryChange(for: Bool.self) { $0.size.width < 360 } action: { isNarrow = $0 }
    }

    @ViewBuilder private var changeButtons: some View {
        Button("Previous Change", systemImage: "chevron.up") { model.changeStep = -1 }
            .help("Previous Change (⌃⌥↑)")
        Button("Next Change", systemImage: "chevron.down") { model.changeStep = 1 }
            .help("Next Change (⌃⌥↓)")
    }

    @ViewBuilder
    private func documentButtons(for tab: ReviewTab) -> some View {
        if tab.document.isMarkdown {
            let action = store.rendersMarkdown ? AppAction.showMarkdownSource : .showRenderedMarkdown
            Button(action.title, systemImage: action.symbol) { action.perform(on: store) }
                .foregroundStyle(store.rendersMarkdown ? Color.accentColor : Color(nsColor: style.secondary))
                .help("\(action.title) (⇧⌘M)")
        }
        if !tab.document.isMarkdown || !store.rendersMarkdown {
            Button("Wrap Lines", systemImage: "arrow.turn.down.left") { wrapsLines.toggle() }
                .foregroundStyle(wrapsLines ? Color.accentColor : Color(nsColor: style.secondary))
                .help("Wrap Lines")
        }
        if model.selectedDocumentHasBothSides {
            Button(isUnified ? "Show Side by Side" : "Show Inline", systemImage: isUnified ? "rectangle.split.2x1" : "rectangle") {
                diffLayout = isUnified ? .sideBySide : .inline
            }
            .help(isUnified ? "Show Side by Side" : "Show Inline")
        }
        if AppAction.save.isAvailable(in: store) {
            Button(AppAction.save.title, systemImage: AppAction.save.symbol) { AppAction.save.perform(on: store) }
                .help("\(AppAction.save.title) (⌘S)")
        }
    }

    private var tabBar: some View {
        DocumentTabBar(
            items: tabItems,
            selection: model.isPreviewSelected ? ReviewModel.previewTabID : model.selectedTabID,
            select: { model.showTab($0) },
            close: { id in
                if id == ReviewModel.previewTabID { model.closePreview() } else { store.closeDiff(tab: id) }
            },
            keep: { model.keep($0) },
            move: { model.moveTab($0, to: $1) },
            actions: { tabActions(for: $0) }
        )
    }

    private var tabItems: [DocumentTabItem] {
        let items = model.tabs.map(tabItem)
        guard model.isPreviewOpen else { return items }

        return items + [DocumentTabItem(id: ReviewModel.previewTabID, title: "Preview", help: "Preview", symbol: "globe", isMovable: false)]
    }

    private func tabItem(_ tab: ReviewTab) -> DocumentTabItem {
        let document = tab.document
        let name = (document.path as NSString).lastPathComponent
        let folders = document.path.split(separator: "/").dropLast()
        let namesakes = Set(model.tabs.map(\.document.path)).subtracting([document.path]).filter { ($0 as NSString).lastPathComponent == name }.map { $0.split(separator: "/").dropLast() }
        let parents = namesakes.isEmpty ? [] : (1..<folders.count + 1).lazy.map { folders.suffix($0) }.first { suffix in namesakes.allSatisfy { $0.suffix(suffix.count) != suffix } } ?? folders
        let compare = switch document.compare {
        case .committed: " (Committed)"
        case .uncommitted: " (Uncommitted)"
        case let .commit(sha): " (\(sha.prefix(7)))"
        case .range: document.pullRequestNumber.map { " (PR #\($0))" } ?? ""
        case nil: ""
        }
        let (title, detail): (String, String?) = if let agent = document.agent {
            (store.sessionsByID[agent]?.title ?? "Agent", nil)
        } else if let subagent = document.subagent {
            (subagent.title, nil)
        } else if let item = document.item {
            ("#\(item.number) \(store.itemTitles[item] ?? "")".trimmingCharacters(in: .whitespaces), nil)
        } else if let number = document.pullRequestNumber {
            document.pullRequestTab == nil ? (name, "PR #\(number)") : ("PR #\(number)", nil)
        } else if document.compare?.isHistorical == true {
            (name + compare, nil)
        } else {
            (name, nil)
        }
        let symbol = if document.agent != nil || document.subagent != nil {
            SidebarSegment.sessions.symbol
        } else if document.issue != nil {
            SidebarSegment.issues.symbol
        } else if document.pullRequestTab == .details {
            SidebarSegment.pullRequests.symbol
        } else if case .commit = document.compare {
            ReviewScope.commits.symbol
        } else if document.compare != nil {
            ReviewScope.changes.symbol
        } else {
            "doc.text"
        }
        let previewHint = if !tab.isPreview { "" } else if model.isReadOnly(document) { ". Double-click to keep this preview tab." } else { ". Double-click or edit to keep this preview tab." }
        return DocumentTabItem(
            id: tab.id,
            title: title,
            detail: parents.isEmpty ? detail : [detail, parents.joined(separator: "/")].compactMap(\.self).joined(separator: " "),
            help: "\(document.path.isEmpty ? title : document.path + compare)\(previewHint)",
            symbol: symbol,
            dot: document.agent.flatMap(agentDot) ?? document.subagent.flatMap(subagentDot),
            isPreview: tab.isPreview
        )
    }

    private func subagentDot(_ subagent: ReviewSubagent) -> Color? {
        store.tasks(ofOpenSession: subagent.sessionID).contains { ($0.agentID == subagent.id || $0.id == subagent.id) && $0.status == .running } ? .accentColor : nil
    }

    private func agentDot(_ sessionID: String) -> Color? {
        switch store.rowState(of: store.liveBySession[sessionID]) {
        case .needsYou: store.theme.needsYou
        case .working, .compacting: .accentColor
        default: nil
        }
    }

    private func tabActions(for id: UUID) -> [DocumentTabAction] {
        guard let tab = model.tabs.first(where: { $0.id == id }) else { return [DocumentTabAction(title: "Close") { model.closePreview() }] }

        let document = tab.document
        var actions: [DocumentTabAction] = []
        if !document.path.isEmpty {
            let absolute = (document.root ?? model.changes?.root).map { ($0 as NSString).appendingPathComponent(document.path) }
            if let absolute {
                actions.append(DocumentTabAction(title: "Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MachinePath.unwrapped(absolute), forType: .string)
                })
            }
            actions.append(DocumentTabAction(title: "Copy Relative Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(document.path, forType: .string)
            })
            actions.append(DocumentTabAction(title: "Reveal in Files", isEnabled: document.pullRequestLink == nil && model === store.primaryReviewModel && model.hasFile(document.path)) {
                model.selectedTabID = id
                model.filesReveal = document.path
            })
        }
        if tab.isPreview { actions.append(DocumentTabAction(title: "Keep Tab", startsSection: true) { model.keep(id) }) }
        actions.append(DocumentTabAction(title: "Close", startsSection: !tab.isPreview) { store.closeDiff(tab: id) })
        actions.append(DocumentTabAction(title: "Close Others", isEnabled: model.tabs.count > 1) {
            model.selectedTabID = id
            for other in model.tabs where other.id != id { model.close(other.id) }
            store.pruneSideConversations()
        })
        return actions
    }
}

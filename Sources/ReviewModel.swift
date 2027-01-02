import BerthCore
import GhosttyTerminal
import SwiftUI

struct ReviewSubagent: Hashable {
    let sessionID: String
    let id: String
    let title: String

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sessionID == rhs.sessionID && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(sessionID)
        hasher.combine(id)
    }
}

struct ReviewDocument: Hashable {
    enum PullRequestTab {
        case diff, details
    }

    let path: String
    let compare: ReviewCompare?
    var root: String?
    var pullRequestLink: PullRequestLink?
    var pullRequestTab: PullRequestTab?
    var pullRequestOrigin: ReviewPullRequestOrigin?
    var issue: IssueRef?
    var agent: String?
    var subagent: ReviewSubagent?

    var showsItemDetails: Bool { issue != nil || agent != nil || subagent != nil || pullRequestTab == .details }
    var pullRequestNumber: Int? { pullRequestLink?.number ?? pullRequestOrigin?.link.number }

    var item: ItemReference? {
        if let issue { return ItemReference(repository: issue.repository, number: issue.number, isPullRequest: false) }
        guard pullRequestTab == .details, let pullRequestLink else { return nil }

        return ItemReference(repository: pullRequestLink.repository, number: pullRequestLink.number, isPullRequest: true)
    }
}

struct ReviewPullRequestOrigin: Hashable {
    let link: PullRequestLink
    let behind: Int
    let ahead: Int

    var drift: String? {
        let parts = [behind > 0 ? "\(behind) behind" : nil, ahead > 0 ? "\(ahead) ahead" : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ") + (ahead == 0 ? " " : " of ") + "PR #\(link.number)"
    }
}

struct ReviewTab: Identifiable {
    let id: UUID
    var history: [ReviewDocument]
    var index: Int
    var isPreview: Bool

    var document: ReviewDocument { history[index] }
}

nonisolated struct ReviewBlameSnapshot: Sendable {
    let id = UUID()
    let root: String
    let entries: [Int: ReviewBlame]
    let lineCount: Int
    var currentUser: String?
    var repository: String?
    var openCommit: (@MainActor (String) -> Void)?
    var openLink: (@MainActor (URL) -> Void)?
}

private struct ReviewBlameKey: Hashable {
    let root: String
    let path: String
    let head: String
    let contentHash: Int
}

enum ReviewDiffLayout: String {
    case auto
    case sideBySide
    case inline

    static let key = "reviewDiffLayout"
}

@Observable
final class ReviewModel {
    static let changesAsTreeKey = "reviewChangesAsTree"
    static let previewTabID = UUID()

    let folder: String
    let isSessionFiles: Bool
    private(set) var changes: ReviewChanges?
    private(set) var status: ReviewBranchStatus?
    var cachedSummary: StatusCache.Summary?
    var since: String?
    private(set) var tree: [ReviewFileTree] = []
    private(set) var pullRequestDetails: [Int: PullRequestDetail] = [:]
    private(set) var pullRequestStacks: [ReviewPullRequestStackKey: ReviewPullRequestStack] = [:]
    private(set) var error: (any Error)?
    private(set) var isLoading = false
    private(set) var loadGeneration = 0
    private(set) var contents: [ReviewDocument: ReviewContents] = [:]
    var blameHead: String? { changes?.head }
    private(set) var language: ReviewLanguage?
    var tabs: [ReviewTab] = [] {
        didSet { onTabsChange?() }
    }

    private(set) var graphCommits: [GraphCommit] = []
    private(set) var graphRows: [GraphRow] = []
    private(set) var graphShown = 0
    private(set) var graphHasMore = false
    private(set) var graphHasLoaded = false
    private(set) var isLoadingGraph = false
    private(set) var graphError: String?
    private(set) var selectedCommit: String?
    private(set) var commitFiles: [String: [ReviewFile]] = [:]
    private(set) var pullRequestFiles: [ReviewPullRequestLocation: ReviewPullRequestFiles] = [:]
    private(set) var loadingPullRequests: [ReviewPullRequestLocation: Task<ReviewPullRequestFiles, any Error>] = [:]
    var pullRequestCopies: [PullRequestLink: ReviewPullRequestCopy] = [:]
    var expandedPullRequests: Set<PullRequestLink> = []
    var svgSourceDocuments: Set<ReviewDocument> = []
    var expansionOverrides: [String: Bool] = [:]
    var selectedTabID: UUID? {
        didSet {
            guard selectedTabID != nil else { return }

            isPreviewSelected = false
            recordTabSelection()
            onTabsChange?()
        }
    }

    var canGoBack = false
    var canGoForward = false
    @ObservationIgnored var locations: [ReviewLocation] = []
    @ObservationIgnored var locationIndex = -1
    @ObservationIgnored var restoringLocation: ReviewLocation?

    var isPreviewOpen = false
    var isPreviewSelected = false
    var showsCommentList = false
    var reveal: (document: ReviewDocument, range: LanguageServerRange)?
    var revealLine: (document: ReviewDocument, line: Int, side: ReviewComment.Side)?
    var changeStep: Int?
    var drafts: [String: String] = [:]
    var comments: [ReviewComment] = []
    var replyDrafts: [String: String] = [:]
    var commentCollapse = ReviewCommentCollapse()
    private(set) var isWritingPullRequest = false
    let preview = ReviewPreviewModel()
    var editingComment: String?
    var notice: String?
    var movedFolder: String?
    var focusesEditor = false
    @ObservationIgnored var pullRequestBase: (branch: String, base: String)?
    @ObservationIgnored var onOpen: () -> Void = {}
    @ObservationIgnored var onTabsChange: (() -> Void)?
    var filesReveal: String?
    var fileFilter = ""
    var filterRequests = 0
    var sectionScroll: String?
    var expandedFolders: Set<String> = []
    var collapsedChangeFolders: Set<ReviewDocument> = []
    var collapsedSessionFolders: Set<String> = []
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var queuedLoad: Task<Void, Never>?
    @ObservationIgnored private var graphLoading: Task<Void, Never>?
    @ObservationIgnored private var graphBranch: (name: String, isDefault: Bool)?
    @ObservationIgnored private var commitSelection = 0
    @ObservationIgnored var rangeFiles: [ReviewDocument: ReviewFile] = [:]
    var buffers: [String: ReviewEditBuffer] = [:]
    @ObservationIgnored private var blameCache: [ReviewBlameKey: Task<ReviewBlameSnapshot?, Never>] = [:]
    @ObservationIgnored private var pullRequestDetailsLoadedAt: [Int: (repository: String, date: Date)] = [:]
    @ObservationIgnored private var loadingPullRequestStacks: Set<ReviewPullRequestStackKey> = []
    @ObservationIgnored private var pullRequestStackDates: [ReviewPullRequestStackKey: Date] = [:]
    @ObservationIgnored private var pullRequestDiffSelection = UUID()
    @ObservationIgnored private(set) var editors: [String: ReviewTextView] = [:]
    @ObservationIgnored private var savedFromCommitted: Set<String> = []
    @ObservationIgnored private var presentFiles: Set<String> = []
    @ObservationIgnored private var saving: Task<Void, Never>?

    var hasUnsavedEdits: Bool { !drafts.isEmpty }
    var selectedTab: ReviewTab? { tabs.first { $0.id == selectedTabID } }
    var selectedDocument: ReviewDocument? { selectedTab?.document }
    var selectedDocumentHasBothSides: Bool {
        guard let document = selectedDocument else { return false }

        let status = listedFile(for: document)?.status
        return status?.hasOriginal == true && status != .deleted
    }

    static let baseBranchesKey = "reviewBaseBranches"
    private static let graphPageSize = 200

    init(folder: String) {
        self.folder = folder
        isSessionFiles = false
    }

    init() {
        folder = "/"
        isSessionFiles = true
    }

    var branch: String? { changes?.branch ?? cachedSummary?.branch }

    var fileCount: Int? { changes.map { $0.uncommitted.count + $0.committed.count } ?? cachedSummary?.changedFiles }

    var isShowingCachedStatus: Bool { changes == nil && cachedSummary != nil }

    func load() async {
        _ = Self.launchPrune
        if let queuedLoad { return await queuedLoad.value }

        let load = Task { [previous = loading] in
            await previous?.value
            queuedLoad = nil
            await loadLists()
            if queuedLoad == nil { isLoading = false }
        }
        queuedLoad = load
        loading = load
        isLoading = true
        await load.value
    }

    private func loadLists() async {
        defer {
            let head = changes?.head
            blameCache = blameCache.filter { $0.key.head == head }
        }
        if isSessionFiles {
            contents = contents.filter { $0.key == selectedDocument }
            if let selectedDocument { await loadContents(of: selectedDocument) }
            return
        }
        let refreshGraph = graphHasLoaded || isLoadingGraph || graphError != nil
        do {
            let picks = UserDefaults.standard.dictionary(forKey: Self.baseBranchesKey) as? [String: [String: String]] ?? [:]
            let pullRequestBase = pullRequestBase
            let changes = try await ReviewGit.changes(in: folder, since: since) { root, branch in (picks[root]?[branch], pullRequestBase?.branch == branch ? pullRequestBase?.base : nil) }
            if Store.shared.persistsTabs, picks[changes.root]?[changes.branch] != nil, changes.baseReason != .picked, changes.defaultBase != nil, !changes.isDefaultBranch {
                var kept = picks
                kept[changes.root]?[changes.branch] = nil
                UserDefaults.standard.set(kept, forKey: Self.baseBranchesKey)
            }
            let files = try await ReviewGit.files(in: changes.root)
            status = try? await ReviewGit.branchStatus(of: changes)
            if changes.since == nil { since = nil }
            self.changes = changes
            loadGeneration += 1
            cachedSummary = nil
            Store.shared.recordRepoStatus(changes, status, in: folder)
            tree = ReviewFileTree.nodes(files)
            error = nil
            if language?.root != changes.root, !MachinePath.isElsewhere(changes.root) {
                language?.stop()
                language = ReviewLanguage(root: changes.root)
                language?.applyEdit = { [weak self] in self?.apply($0) ?? false }
            }
            contents = contents.filter { $0.key == selectedDocument }

            let root = changes.root
            let knownFiles = Set(files)
            let uncheckedPaths = Set(tabs.flatMap { $0.history.map(\.path) }).subtracting(knownFiles)
            let existingExtra = uncheckedPaths.isEmpty ? [] : try await MachineFiles.kinds(of: uncheckedPaths.map { root + "/" + $0 })
            let presentFiles = knownFiles.union(existingExtra.map { String($0.path.dropFirst(root.count + 1)) })
            self.presentFiles = presentFiles
            tabs = tabs.compactMap { tab in
                guard existing(tab.document, knownFiles: presentFiles) != nil else { return nil }

                return ReviewTab(id: tab.id, history: tab.history.compactMap { existing($0, knownFiles: presentFiles) }, index: tab.history[..<tab.index].compactMap { existing($0, knownFiles: presentFiles) }.count, isPreview: tab.isPreview)
            }
            for index in tabs.indices {
                let document = tabs[index].document
                guard document.compare == .committed, savedFromCommitted.contains(document.path), changes.uncommitted.contains(where: { $0.path == document.path }) else { continue }

                if tabs[index].id == selectedTabID, let editor = editors[document.path], editor.window?.firstResponder === editor { focusesEditor = true }
                tabs[index].history[tabs[index].index] = ReviewDocument(path: document.path, compare: .uncommitted)
            }
            savedFromCommitted.subtract(changes.uncommitted.map(\.path))
            if selectedTab == nil { selectedTabID = tabs.last?.id }
        } catch {
            self.error = error
            return
        }
        if let selectedDocument { await loadContents(of: selectedDocument) }
        if refreshGraph {
            await graphLoading?.value
            await loadGraph()
        }
    }

    func loadGraph(more: Bool = false) async {
        if let graphLoading { return await graphLoading.value }
        guard let changes, !more || graphHasMore else { return }

        let root = changes.root
        let skip = more ? graphCommits.count : 0
        let limit = more ? Self.graphPageSize : max(Self.graphPageSize, graphCommits.count)
        isLoadingGraph = true
        let load = Task {
            defer {
                graphLoading = nil
                isLoadingGraph = false
            }
            do {
                let page = try await ReviewGit.graph(in: root, skip: skip, limit: limit)
                let loaded = Set(graphCommits.map(\.sha))
                if more, page.contains(where: { loaded.contains($0.sha) }) {
                    let refreshed = try await ReviewGit.graph(in: root, skip: 0, limit: skip + limit)
                    graphCommits = refreshed
                    graphHasMore = refreshed.count == skip + limit
                } else {
                    graphCommits = more ? graphCommits + page : page
                    graphHasMore = page.count == limit
                }
                graphRows = ReviewGraph.layout(graphCommits)
                if !more, graphBranch?.name != changes.branch || graphBranch?.isDefault != changes.isDefaultBranch {
                    let mergeBaseIndex = changes.isDefaultBranch ? nil : graphCommits.firstIndex { $0.sha == changes.mergeBase }
                    graphShown = mergeBaseIndex.map { $0 + 1 } ?? 10
                    graphBranch = (changes.branch, changes.isDefaultBranch)
                }
                if let selectedCommit, !graphCommits.contains(where: { $0.sha == selectedCommit }) { self.selectedCommit = nil }
                graphHasLoaded = true
                graphError = nil
            } catch {
                graphError = Self.describe(error)
            }
        }
        graphLoading = load
        await load.value
    }

    func showMoreGraph() async {
        guard let changes, !isLoadingGraph, graphBranch?.name == changes.branch, graphBranch?.isDefault == changes.isDefaultBranch else { return }

        let shown = graphShown + 20
        if shown > graphCommits.count, graphHasMore {
            await loadGraph(more: true)
            guard graphError == nil, self.changes?.branch == changes.branch, self.changes?.isDefaultBranch == changes.isDefaultBranch else { return }
        }
        graphShown = max(graphShown, shown)
    }

    func openGraphCommit(at index: Int) async {
        guard graphCommits.indices.contains(index) else { return }

        graphShown = max(graphShown, index + 1)
        await openCommit(graphCommits[index].sha)
    }

    func openCommit(_ sha: String) async {
        guard let root = changes?.root else { return }

        selectedCommit = sha
        commitSelection += 1
        let selection = commitSelection
        do {
            let files = if let cached = commitFiles[sha] { cached } else { try await ReviewGit.commitFiles(sha, in: root) }
            commitFiles[sha] = files
            guard selection == commitSelection, selectedCommit == sha, let first = files.first else { return }

            open(ReviewDocument(path: first.path, compare: .commit(sha)))
        } catch {
            guard selection == commitSelection, selectedCommit == sha else { return }

            selectedCommit = nil
            notice = "Couldn’t read commit \(sha.prefix(7)). \(Self.describe(error))"
        }
    }

    func loadPullRequestFiles(_ entry: ReviewPullRequest) async throws -> ReviewPullRequestFiles {
        let location = entry.location
        let link = location.link
        Self.pullRequestStates[link] = entry.pullRequest.state
        if let pending = loadingPullRequests[location] { return try await pending.value }

        let task = Task {
            defer { loadingPullRequests[location] = nil }
            #if DEBUG
            if Snapshot.output != nil, Snapshot.reviewSections == "single", Snapshot.stackedPullRequestNumbers.contains(link.number) {
                pullRequestFiles[location] = Snapshot.stackedPullRequestFixture
                return Snapshot.stackedPullRequestFixture
            }
            if Snapshot.output != nil, Snapshot.reviewSections == "three", link.repository == "acme/billing", (51...55).contains(link.number) {
                pullRequestFiles[location] = Snapshot.exportPullRequestFixture
                return Snapshot.exportPullRequestFixture
            }
            if Snapshot.output != nil, Snapshot.reviewSelectedPullRequestNumber == link.number {
                pullRequestFiles[location] = Snapshot.reviewDiffFixture
                return Snapshot.reviewDiffFixture
            }
            #endif
            let result = try await ReviewGit.pullRequestFiles(number: link.number, repository: link.repository, base: entry.pullRequest.baseRefName, in: location.root)
            let loaded = ReviewPullRequestFiles(compare: .range(base: result.base, head: result.head), files: result.files)
            for file in loaded.files {
                rangeFiles[ReviewDocument(path: file.path, compare: loaded.compare, root: location.root, pullRequestLink: link)] = file
            }
            pullRequestFiles[location] = loaded
            return loaded
        }
        loadingPullRequests[location] = task
        return try await task.value
    }

    func expandPullRequest(_ entry: ReviewPullRequest) async {
        guard expandedPullRequests.insert(entry.id).inserted else { return }

        do {
            _ = try await loadPullRequestFiles(entry)
        } catch {
            expandedPullRequests.remove(entry.id)
            notice = "Couldn’t read PR #\(entry.id.number). \(Self.describe(error))"
        }
    }

    func openPullRequestDiff(_ entry: ReviewPullRequest) async {
        let link = entry.id
        let selection = UUID()
        pullRequestDiffSelection = selection
        if let tab = tabs.first(where: { $0.document.pullRequestTab == .diff && $0.document.pullRequestLink == link }) {
            open(tab.document)
            return
        }

        let previous = selectedDocument
        do {
            let loaded = try await loadPullRequestFiles(entry)
            guard selection == pullRequestDiffSelection, previous == selectedDocument, !Task.isCancelled else { return }

            open(ReviewDocument(path: loaded.files.first?.path ?? "", compare: loaded.compare, root: entry.location.root, pullRequestLink: link, pullRequestTab: .diff))
        } catch {
            guard selection == pullRequestDiffSelection, previous == selectedDocument, !Task.isCancelled else { return }

            notice = "Couldn’t read PR #\(link.number). \(Self.describe(error))"
        }
    }

    func selectPullRequestFile(_ file: ReviewFile, in document: ReviewDocument) {
        guard document == selectedDocument, let index = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }

        let fileDocument = ReviewDocument(path: file.path, compare: document.compare, root: document.root, pullRequestLink: document.pullRequestLink, pullRequestTab: .diff)
        tabs[index].history[tabs[index].index] = fileDocument
        reveal = nil
        revealLine = nil
    }

    func pullRequestContents(_ document: ReviewDocument) async throws -> ReviewContents {
        #if DEBUG
        if Snapshot.output != nil, document.compare == Snapshot.reviewDiffFixture.compare { return Snapshot.reviewDiffContents }

        #endif
        guard let file = listedFile(for: document), let root = document.root, case let .range(base, head) = document.compare else {
            throw ReviewGitError.notARepository
        }

        return try await ReviewGit.contents(of: file, base: base, head: head, in: root)
    }

    func pickBase(_ ref: String) {
        guard let changes else { return }

        var picks = UserDefaults.standard.dictionary(forKey: Self.baseBranchesKey) as? [String: [String: String]] ?? [:]
        picks[changes.root, default: [:]][changes.branch] = ref
        UserDefaults.standard.set(picks, forKey: Self.baseBranchesKey)
        Task { await load() }
    }

    func open(_ document: ReviewDocument, loaded: ReviewContents? = nil) {
        if let loaded { contents[document] = loaded }
        revealLine = nil
        onOpen()
        if let shown = tabs.first(where: { $0.document == document }) {
            selectedTabID = shown.id
            return
        }
        guard let preview = tabs.firstIndex(where: \.isPreview) else {
            let tab = ReviewTab(id: UUID(), history: [document], index: 0, isPreview: true)
            tabs.insert(tab, at: tabs.firstIndex { $0.id == selectedTabID }.map { $0 + 1 } ?? tabs.count)
            selectedTabID = tab.id
            return
        }

        tabs[preview].history = Array(tabs[preview].history.prefix(tabs[preview].index + 1)) + [document]
        tabs[preview].index += 1
        selectedTabID = tabs[preview].id
    }

    func showTab(_ id: UUID) {
        guard id != Self.previewTabID else { return showPreview() }
        guard id != selectedTabID || isPreviewSelected else { return }

        selectedTabID = id
    }

    func cycleTab(by offset: Int) {
        let ids = tabs.map(\.id) + (isPreviewOpen ? [Self.previewTabID] : [])
        guard ids.count > 1 else { return }

        let index = ids.firstIndex(of: isPreviewSelected ? Self.previewTabID : selectedTabID ?? ids[0]) ?? 0
        showTab(ids[(index + offset + ids.count) % ids.count])
    }

    func moveTab(_ id: UUID, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == id }) else { return }

        let to = min(index, tabs.count - 1)
        guard to != from else { return }

        tabs.insert(tabs.remove(at: from), at: to)
    }

    func showPreview() {
        isPreviewOpen = true
        isPreviewSelected = true
    }

    func closePreview() {
        isPreviewOpen = false
        isPreviewSelected = false
    }

    func keep(_ id: ReviewTab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        tabs[index].isPreview = false
    }

    func existing(_ document: ReviewDocument, knownFiles: Set<String>? = nil) -> ReviewDocument? {
        guard changes != nil else { return nil }

        if document.showsItemDetails || document.pullRequestTab != nil || document.compare?.isHistorical == true || listedFile(for: document) != nil { return document }
        if let knownFiles { return knownFiles.contains(document.path) ? ReviewDocument(path: document.path, compare: nil) : nil }

        return hasFile(document.path) ? ReviewDocument(path: document.path, compare: nil) : nil
    }

    func hasFile(_ path: String) -> Bool {
        guard let root = changes?.root else { return false }

        if MachinePath.isElsewhere(root) { return presentFiles.contains(path) }

        // swiftlint:disable:next main_thread_file_probe - single check on a click or on Back/Forward navigation to a closed tab
        return FileManager.default.fileExists(atPath: URL(filePath: root).appending(path: path).path)
    }

    func close(_ id: ReviewTab.ID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        let showsPreview = isPreviewSelected
        tabs.remove(at: index)
        if selectedTabID == id { selectedTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id }
        isPreviewSelected = showsPreview
        releasePullRequestCopies()
    }

    func changedDocument(at path: String) -> ReviewDocument? {
        if changes?.uncommitted.contains(where: { $0.path == path }) == true { return ReviewDocument(path: path, compare: .uncommitted) }

        return changes?.committed.contains { $0.path == path } == true ? ReviewDocument(path: path, compare: .committed) : nil
    }

    func workingDocument(_ path: String) -> ReviewDocument {
        ReviewDocument(path: path, compare: changes?.uncommitted.contains { $0.path == path } == true ? .uncommitted : nil)
    }

    func open(_ thread: ReviewThread) {
        let document = changes?.committed.contains { $0.path == thread.path } == true ? ReviewDocument(path: thread.path, compare: .committed) : workingDocument(thread.path)
        reveal = nil
        open(document)
        revealLine = thread.line.map { (document, $0, thread.side) }
    }

    func loadPullRequestDetail(repository: String, number: Int, throttled: Bool = false, stack: ReviewPullRequestStackKey? = nil) async {
        async let stackRefresh: Void = loadPullRequestStack(stack, throttled: throttled)
        let lastLoad = pullRequestDetailsLoadedAt[number]
        if let lastLoad, lastLoad.repository == repository {
            guard !throttled || lastLoad.date.timeIntervalSinceNow <= -60 else { return await stackRefresh }
        } else {
            pullRequestDetails[number] = nil
        }

        let started = Date.now
        pullRequestDetailsLoadedAt[number] = (repository, started)
        let detail = Snapshot.output != nil ? Snapshot.fixturePullRequestDetail : await Task.detached { PullRequestStatus.detail(repository: repository, number: number) }.value
        if let detail, pullRequestDetailsLoadedAt[number]?.date == started, pullRequestDetailsLoadedAt[number]?.repository == repository {
            pullRequestDetails[number] = detail
            pullRequestDetailsLoadedAt[number] = (repository, .now)
        }
        await stackRefresh
    }

    private func loadPullRequestStack(_ key: ReviewPullRequestStackKey?, throttled: Bool) async {
        guard let key, !loadingPullRequestStacks.contains(key), !throttled || (pullRequestStackDates[key]?.timeIntervalSinceNow ?? -.infinity) <= -60 else { return }

        loadingPullRequestStacks.insert(key)
        defer { loadingPullRequestStacks.remove(key) }
        let stack = Snapshot.output != nil ? Snapshot.reviewStackFixture : await Task.detached { PullRequestStatus.stack(key) }.value
        if let stack {
            pullRequestStacks[key] = stack
            pullRequestStackDates[key] = .now
        }
    }

    func sendReply(repository: String, number: Int, threadID: String, body: String) async -> Bool {
        guard !isWritingPullRequest else { return false }

        isWritingPullRequest = true
        defer { isWritingPullRequest = false }
        guard Snapshot.output == nil,
              await Task.detached(operation: { PullRequestStatus.reply(repository: repository, threadID: threadID, body: body) }).value
        else {
            notice = "Couldn’t add reply to the pending review"
            return false
        }

        await loadPullRequestDetail(repository: repository, number: number)
        replyDrafts[threadID] = nil
        return true
    }

    func sendToPullRequest(_ comment: ReviewComment, repository: String, number: Int) async {
        guard !isWritingPullRequest, comment.element == nil, comments.contains(comment) else { return }

        isWritingPullRequest = true
        defer { isWritingPullRequest = false }
        guard Snapshot.output == nil, pullRequestDetailsLoadedAt[number]?.repository == repository,
              let pullRequestID = pullRequestDetails[number]?.id,
              await Task.detached(operation: { PullRequestStatus.addThread(pullRequestID: pullRequestID, comment: comment) }).value
        else {
            notice = "Couldn’t add comment to the pending review"
            return
        }

        comments.removeAll { $0 == comment }
        await loadPullRequestDetail(repository: repository, number: number)
        notice = "Added to your pending review on GitHub"
    }

    func loadSelectedContents() async {
        guard let document = selectedDocument, contents[document] == nil else { return }

        await loadContents(of: document)
    }

    func loadBlame(for document: ReviewDocument) async -> ReviewBlameSnapshot? {
        let path = document.path
        guard document.compare == nil || document.compare == .uncommitted, let changes,
              case let .text(text)? = contents[document]?.modified,
              changes.uncommitted.first(where: { $0.path == path })?.status.hasOriginal != false
        else { return nil }

        let contentHash = await Task.detached { text.hashValue }.value
        guard !Task.isCancelled else { return nil }

        let key = ReviewBlameKey(root: changes.root, path: path, head: changes.head, contentHash: contentHash)
        let snapshot = await cachedBlame(for: key, text: text, changes: changes)
        guard var snapshot else { return nil }

        snapshot.openCommit = { [weak self] sha in Task { await self?.openCommit(sha) } }
        return snapshot
    }

    private func cachedBlame(for key: ReviewBlameKey, text: String, changes: ReviewChanges) async -> ReviewBlameSnapshot? {
        if let cached = blameCache[key] { return await cached.value }

        let task = Task.detached(priority: .utility) { () -> ReviewBlameSnapshot? in
            guard let blame = await ReviewGit.blame(key.path, at: changes.head, text: text, in: changes.root) else { return nil }

            async let user = ReviewGit.userName(in: changes.root)
            async let repository = RepositoryRoot.gitHubRepository(at: changes.root)
            return await ReviewBlameSnapshot(root: changes.root, entries: blame.entries, lineCount: blame.lineCount, currentUser: user, repository: repository)
        }
        blameCache[key] = task
        return await task.value
    }

    func listedFile(for document: ReviewDocument) -> ReviewFile? {
        let files: [ReviewFile]
        switch document.compare {
        case .uncommitted: files = changes?.uncommitted ?? []

        case .committed: files = changes?.committed ?? []

        case let .commit(sha): files = commitFiles[sha] ?? []

        case .range:
            var file = document
            file.pullRequestTab = nil
            return rangeFiles[file]

        case nil: return nil
        }
        return files.first { $0.path == document.path }
    }

    func isReadOnly(_ document: ReviewDocument) -> Bool {
        if document.pullRequestTab != nil || document.showsItemDetails { return true }

        return switch document.compare {
        case .commit, .range: true
        case .committed: changes?.uncommitted.contains { $0.path == document.path } != false
        case .uncommitted: false
        case nil: isSessionFiles || changes == nil
        }
    }

    func readOnlyReason(_ document: ReviewDocument) -> String? {
        guard isReadOnly(document) else { return nil }

        if document.pullRequestTab != nil { return "Pull request diffs can’t be edited here. Check out the branch to edit it." }

        return switch document.compare {
        case .commit, .range: "Commit diffs can’t be edited."
        case .committed: "This file also has uncommitted changes. Edit it under Uncommitted."
        case .uncommitted, nil: "This file is outside a repository, so it can’t be edited or commented on."
        }
    }

    private func loadContents(of document: ReviewDocument) async {
        guard !document.showsItemDetails, !document.path.isEmpty else { return }

        if isSessionFiles {
            do {
                let text = try await ReviewGit.text(at: "/" + document.path)
                contents[document] = ReviewContents(original: text, modified: text)
            } catch {
                notice = "Couldn’t read \(MachinePath.unwrapped("/" + document.path)): \(Self.describe(error))"
            }
            return
        }
        do {
            if document.pullRequestLink != nil {
                contents[document] = try await pullRequestContents(document)
                return
            }

            guard let changes else {
                guard document.compare == nil, case ReviewGitError.notARepository? = error else { return }

                let text = try await ReviewGit.text(of: document.path, in: folder)
                contents[document] = ReviewContents(original: text, modified: text)
                return
            }

            let loaded: ReviewContents
            if let listed = listedFile(for: document), let compare = document.compare {
                loaded = try await ReviewGit.contents(of: listed, compare: compare, in: changes)
            } else {
                guard document.compare?.isHistorical != true else { return }

                let text = try await ReviewGit.text(of: document.path, in: changes.root)
                loaded = ReviewContents(original: text, modified: text)
            }
            contents[document] = loaded
            guard !isReadOnly(document) else { return }

            syncBuffer(of: document.path, with: loaded.modified)
            editors[document.path] = editors[document.path] ?? ReviewTextView(usingTextLayoutManager: true)
            setWorkingTreeText(loaded.modified, of: document.path)
        } catch {
            notice = "Couldn’t read \(document.path): \(Self.describe(error))"
        }
    }

    func workingText(_ path: String) -> String? {
        if let editor = editors[path] { return editor.string }
        guard let root = changes?.root, case let .text(text)? = try? ReviewGit.workingTreeText(path, in: root) else { return nil }

        return text
    }

    func save(_ text: String, to path: String) {
        guard selectedDocument?.compare?.isHistorical != true, let changes, changes.uncommitted.first(where: { $0.path == path })?.status != .deleted else {
            notice = "\(path) is read only here"
            return
        }

        let isCommitted = selectedDocument == ReviewDocument(path: path, compare: .committed)
        if MachinePath.isElsewhere(changes.root) {
            saving = Task { [previous = saving, draft = drafts[path]] in
                await previous?.value
                await saveElsewhere(text, to: path, in: changes.root, isCommitted: isCommitted, draft: draft)
            }
            return
        }
        guard isSafeToSave(text, to: path, disk: try? ReviewGit.workingTreeText(path, in: changes.root)) else { return }

        do {
            try ReviewGit.save(text, to: path, in: changes.root)
        } catch {
            notice = "Couldn’t save \(path): \(Self.describe(error))"
            return
        }
        drafts[path] = nil
        noteSaved(text, to: path, isCommitted: isCommitted)
    }

    private func saveElsewhere(_ text: String, to path: String, in root: String, isCommitted: Bool, draft: String?) async {
        guard let base = buffers[path]?.base else {
            notice = "\(path) changed on disk; reload before saving"
            return
        }

        do {
            try await ReviewGit.save(text, to: path, in: root, replacing: base)
        } catch let ReviewGitError.changedOnDisk(disk) {
            guard isSafeToSave(text, to: path, disk: disk) else { return }

            return await saveElsewhere(text, to: path, in: root, isCommitted: isCommitted, draft: draft)
        } catch {
            notice = "Couldn’t save \(path): \(Self.describe(error))"
            return
        }
        // What was typed while the save was on its way is not saved yet.
        if drafts[path] == draft { drafts[path] = nil }
        noteSaved(text, to: path, isCommitted: isCommitted)
    }

    private func noteSaved(_ text: String, to path: String, isCommitted: Bool) {
        buffers[path] = ReviewEditBuffer(base: text)
        if isCommitted { savedFromCommitted.insert(path) }
        setWorkingTreeText(.text(text), of: path)
    }

    private func setWorkingTreeText(_ text: ReviewText?, of path: String) {
        for document in contents.keys where document.path == path && !isReadOnly(document) {
            contents[document] = contents[document].map { ReviewContents(original: document.compare == nil ? text : $0.original, modified: text) }
        }
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case let ReviewGitError.git(_, message), let ReviewGitError.elsewhere(message): message
        default: String(describing: error)
        }
    }
}

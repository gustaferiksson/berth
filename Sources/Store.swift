import AppKit
import BerthCore
import BerthUI
import Combine
import CoreGraphics
import Darwin
import Foundation
import GhosttyTerminal
import Observation
import os
import SwiftUI

let paneLog = Logger(subsystem: "dev.gustaf.berth", category: "panes")

struct Tab: Identifiable {
    enum Kind: String, Codable {
        case shell
        case claude
    }

    enum CloseCause {
        case user
        case terminalExit
        case hostTooOld
    }

    let id: UUID
    let kind: Kind
    var cwd: String
    var sessionID: String?
    var agent = Agent.claude
    var parentTabID: Self.ID?
    let terminal: TerminalViewState
    let host: HostTerminal?
    let opened = Date.now
    var cleared: (sessionID: String, date: Date)?
    var isHosted = false
    var taskTitle: String?
    var remote: RemoteSurface?
    let label: TerminalLabel

    init(id: UUID, kind: Kind, cwd: String, sessionID: String?, agent: Agent = .claude, parentTabID: Self.ID? = nil, terminal: TerminalViewState, host: HostTerminal? = nil, isHosted: Bool = false, taskTitle: String? = nil) {
        self.id = id
        self.kind = kind
        self.cwd = cwd
        self.sessionID = sessionID
        self.agent = agent
        self.parentTabID = parentTabID
        self.terminal = terminal
        self.host = host
        self.isHosted = isHosted
        self.taskTitle = taskTitle
        label = TerminalLabel(terminal, host: host)
    }
}

extension Tab {
    var input: any TerminalInput { host ?? terminal }

    func title(terminalTitle: String, sessionTitle: String?) -> String {
        if let sessionTitle { return sessionTitle }
        let terminalTitle = agent.harness.isStatusTitle(terminalTitle) ? "" : terminalTitle.isEmpty ? remote?.title ?? "" : terminalTitle
        if kind == .claude { return terminalTitle.isEmpty ? "New \(agent.name) Session" : terminalTitle }
        let isPath = terminalTitle.isEmpty || terminalTitle.hasPrefix("/") || terminalTitle.hasPrefix("~")
        return isPath ? URL(filePath: folder).lastPathComponent : terminalTitle
    }

    var folder: String {
        kind == .shell && !isHosted && remote == nil ? label.workingDirectory ?? cwd : cwd
    }

    func relaunched(in terminal: TerminalViewState, host: HostTerminal?, isHosted: Bool, sessionID: String?) -> Self {
        var tab = Self(id: id, kind: kind, cwd: cwd, sessionID: sessionID, agent: agent, parentTabID: parentTabID, terminal: terminal, host: host, isHosted: isHosted, taskTitle: taskTitle)
        tab.cleared = cleared
        return tab
    }
}

enum SidebarItem: Hashable {
    case tab(Tab.ID)
    case session(String)
    case task(String)
    case project(UUID)
}

enum NewSessionCheckout: String, CaseIterable {
    case preferred, main, worktree

    var title: String {
        switch self {
        case .preferred: "Same as new sessions"
        case .main: "Main checkout"
        case .worktree: "Worktree"
        }
    }
}

enum PullRequestOpening {
    case session(SessionSummary)
    case tab(Tab.ID)
    case worktree(String)
    case noCheckout

    var isOpenable: Bool {
        if case .noCheckout = self { return false }

        return true
    }
}

struct ReviewRepository: Hashable {
    let root: String
    let folder: String
    let isEdited: Bool

    var name: String { URL(filePath: RepositoryRoot.resolve(root)).lastPathComponent }
}

typealias StatusCache = RepoStatusCache<PullRequest>

@Observable
final class Store {
    static let shared = Store()
    static let claudeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude")
    nonisolated static let itemListFile = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "item-lists.json")
    nonisolated static let repoStatusFile = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "repo-status.json")
    static let codexDirectory: URL = CodexIndex.home(environment: ProcessInfo.processInfo.environment, user: FileManager.default.homeDirectoryForCurrentUser)
    static let antigravityDirectory: URL = AntigravityIndex.home(user: FileManager.default.homeDirectoryForCurrentUser)

    let updater = AppUpdater()
    @ObservationIgnored var permissionModeCycle: PermissionModeCycle = {
        // swiftlint:disable:next blocking_io - tiny settings.json read once when Store is created
        let settings = try? Data(contentsOf: Store.claudeDirectory.appending(path: "settings.json"))
        return PermissionModeCycle(available: settings.map(PermissionModeCycle.available(settings:)) ?? [])
    }()

    @ObservationIgnored lazy var remote = RemoteServer(store: self)
    @ObservationIgnored lazy var machines = Machines(store: self)
    @ObservationIgnored lazy var control = ControlService(store: self)
    @ObservationIgnored lazy var browser = BrowserModel(store: self)
    @ObservationIgnored private(set) lazy var linkOpeningAction = OpenURLAction { [weak self] url in
        self?.openLink(url)
        return .handled
    }

    @ObservationIgnored lazy var localSimulator = SimulatorModel()

    var tabs = UniqueList<Tab>() {
        didSet {
            bindProjectSessions()
            tabsBySessionID = Dictionary(tabs.filter { $0.kind == .claude }.map { (BrowserModel.key(of: $0), $0) }) { first, _ in first }
            syncSidebarTabs(from: oldValue)
            requestTabSave()
            requestReviewModelPreparation()
            syncConversations()
            syncSidebarRows()
        }
    }

    private var tabsBySessionID: [String: Tab] = [:] {
        didSet { syncSidebarValues(tabsBySessionID.mapValues(\.id), from: oldValue.mapValues(\.id), at: \.tabID) }
    }

    @ObservationIgnored private var isReviewPreparationPending = false
    @ObservationIgnored var isTabSavePending = false
    @ObservationIgnored var isSeenSavePending = false
    @ObservationIgnored var pendingDefaultsSaves: [String: () -> Void] = [:]
    @ObservationIgnored var defaultsSaveTask: Task<Void, Never>?
    @ObservationIgnored var sidebarRows: [SidebarItem: SidebarRowState] = [:]
    @ObservationIgnored var selectedSidebarItems: Set<SidebarItem> = []
    @ObservationIgnored var unreadSessionIDs: Set<String> = []
    @ObservationIgnored var tabPresentations: [Tab.ID: TabPresentation] = [:]
    var launcherFolders: [Launcher.Folder] = []
    @ObservationIgnored var launcherFoldersTask: Task<Void, Never>?
    @ObservationIgnored var checkoutsByFolder: [String: String] = [:]
    @ObservationIgnored var existingPaths: Set<String> = []
    @ObservationIgnored var missingPaths: Set<String> = []

    var selectedTabID: Tab.ID? {
        didSet {
            if let oldValue { tabTouches[oldValue] = .now }
            if let oldValue, let sessionID = tabs.first(where: { $0.id == oldValue })?.sessionID { seenAt[sessionID] = .now }
            if let selected = tabs.first(where: { $0.id == selectedTabID }), let parent = selected.parentTabID { paneTerminalIDs[parent] = selected.id }
            if selectedTabID != oldValue {
                endTerminalSearch()
                refreshEditedRepositories()
                if browser.extensions.isEnabled { browser.extensions.updateWindows(in: browser) }
            }
            requestTabSave()
            requestReviewModelPreparation()
            syncConversations()
            syncSidebarRows()
        }
    }

    var lockedSessionID: String?
    var sessionPanes: [Tab.ID: SessionPane] = [:]
    @ObservationIgnored weak var sessionPaneView: NSView?
    @ObservationIgnored var filesModels: [Tab.ID: FilesModel] = [:]
    var paneTerminalIDs: [Tab.ID: Tab.ID] = [:]
    let backgroundTaskModel = BackgroundTaskModel()
    var selectedBackgroundTaskIDs: [Tab.ID: String] = [:]
    var finishedTerminalTasks: [Tab.ID: [SessionBackgroundTask]] = [:]
    var terminalTaskExitStatuses: [Tab.ID: Int32] = [:]

    #if DEBUG
    var backgroundTaskFixture: BackgroundTaskSource?
    #endif

    var conversationTabIDs: Set<Tab.ID> = [] {
        didSet {
            requestTabSave()
            syncConversations()
        }
    }

    var conversationSuspended: Set<Tab.ID> = [] {
        didSet { syncConversations() }
    }

    @ObservationIgnored var conversationDialogTabs: Set<Tab.ID> = []
    @ObservationIgnored var composerDrafts: [Tab.ID: ComposerDraft] = [:]
    @ObservationIgnored var conversationFiles: [String: [String]] = [:]
    @ObservationIgnored var conversationSlashCommands: [ConversationSlashPicker.Scope: [SlashCommand]] = [:]
    private(set) var conversationModels: [Tab.ID: ConversationModel] = [:]
    var sideConversationModels: [Tab.ID: ConversationModel] = [:]
    @ObservationIgnored private(set) var recentConversationModels: [Tab.ID: (model: ConversationModel, sessionID: String?, agent: Agent, shownAt: ContinuousClock.Instant)] = [:]
    var conversationFocusRequests = 0
    @ObservationIgnored weak var launcherField: LauncherQueryTextField?
    var isConversationTranscriptFocused = false
    private(set) var orphanedSessionIDs: Set<String> = []
    private(set) var hostedSessionIDs: Set<String> = []
    var isRestoringTabs = false
    @ObservationIgnored var hostChildren: [Tab.ID: Int32] = [:]
    var staleTabIDs: Set<Tab.ID> = []
    @ObservationIgnored var reopensAfterTurn: Set<Tab.ID> = []
    var confirmingReopen: PendingReopen?
    @ObservationIgnored var isProbingHosts = false
    @ObservationIgnored private var resumingOrphans: Set<String> = []
    var sidebarCursor: SidebarItem? { didSet { syncSidebarRows() } }
    var multiSelection: [SidebarItem] = [] { didSet { syncSidebarRows() } }
    @ObservationIgnored private var multiSelectionAnchor: SidebarItem?
    var missingFolder: String?
    var pullRequestFailure: String?
    var showPullRequestFailure: String?
    var stopWatchingFailure: String?
    var subagentStopFailure: String?
    var confirmingTurnStop: SessionBackgroundTask?
    var confirmingUnload: PendingUnload?
    var confirmingMove: PendingMove?
    @ObservationIgnored var movingSessionIDs: Set<String> = []
    @ObservationIgnored var startingSessions: [String: LiveSession] = [:]
    @ObservationIgnored var stoppedChildren = Set<String>()
    private(set) var preparingPullRequests = Snapshot.fixturePreparingPullRequests
    @ObservationIgnored private var pullRequestPreparation: Task<Void, Never>?
    var editingGroup: CustomGroup?
    var isStatsRequested = false
    var planUsage: PlanUsage?
    var codexUsage: CodexUsage?
    var antigravityUsage: AntigravityUsage?
    var isSettingsRequested = false
    @ObservationIgnored var pendingIncomingURL: URL?

    var isHarborShown = false {
        didSet {
            if isHarborShown { endTerminalSearch() }
            syncConversations()
            guard oldValue, !isHarborShown else { return }

            DispatchQueue.main.async { [weak self] in self?.focusSelected() }
        }
    }

    var showsDeviceFrame: Bool = UserDefaults.standard.object(forKey: SimulatorSettings.deviceFrameKey) as? Bool ?? true {
        didSet { scheduleDefaultsSave(for: SimulatorSettings.deviceFrameKey) { self.showsDeviceFrame } }
    }

    var simulatorScale: SimulatorScale = UserDefaults.standard.string(forKey: "simulatorScale").flatMap(SimulatorScale.init(rawValue:)) ?? .fit {
        didSet { scheduleDefaultsSave(for: "simulatorScale") { self.simulatorScale.rawValue } }
    }

    var rendersMarkdown = UserDefaults.standard.bool(forKey: "rendersMarkdown") {
        didSet { scheduleDefaultsSave(for: "rendersMarkdown") { self.rendersMarkdown } }
    }

    var showsReviewPanel = UserDefaults.standard.bool(forKey: "showsReviewPanel") {
        didSet {
            scheduleDefaultsSave(for: "showsReviewPanel") { self.showsReviewPanel }
            prepareReviewModel()
            refreshEditedRepositories()
        }
    }

    var isReviewDiffUnified = false
    var isReviewTextFocused = false
    @ObservationIgnored private var reviewWatchers: [FileWatcher] = []
    @ObservationIgnored private var repositoryWatcher: FileWatcher?
    @ObservationIgnored private var reviewReloads: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var reviewIgnored: [String: [String]] = [:]
    @ObservationIgnored private var editedTask: Task<Void, Never>?
    @ObservationIgnored private var editedTranscripts: [String: (url: URL, edits: TranscriptEdits)] = [:]
    var editedRepositories: [String: [String: String]] = [:]
    var editedFiles: [String: [String]] = [:]
    static let sessionFilesRoot = "session-files"
    static let resolvedHome: String = URL(filePath: NSHomeDirectory()).resolvingSymlinksInPath().path
    private(set) var reviewRepositories: [String: [ReviewRepository]] = [:]
    var shownReviewPullRequests: [String: [PullRequestLink: ReviewPullRequest]] = [:]
    var activeReviewRoots: [String: String] = [:]
    var reviewMarks: [String: [ControlReviewMark]] = [:]
    private var openedWorktrees: [String: [String]] = [:]
    var reviewWorktrees: [String: [WorktreeEntry]] = [:]
    @ObservationIgnored var hiddenReviewRepositories: [String: [String]] = UserDefaults.standard.dictionary(forKey: Store.hiddenReviewRepositoriesKey) as? [String: [String]] ?? [:] { didSet { scheduleDefaultsSave(for: Self.hiddenReviewRepositoriesKey) { self.hiddenReviewRepositories } } }
    @ObservationIgnored var addedReviewFolders: [String: [String]] = UserDefaults.standard.dictionary(forKey: Store.addedReviewFoldersKey) as? [String: [String]] ?? [:] { didSet { scheduleDefaultsSave(for: Self.addedReviewFoldersKey) { self.addedReviewFolders } } }

    var reviewRepositoryExpansion: [String: Bool] = UserDefaults.standard.dictionary(forKey: "reviewRepositoryExpansion") as? [String: Bool] ?? [:] { didSet { scheduleDefaultsSave(for: "reviewRepositoryExpansion") { self.reviewRepositoryExpansion } } }
    var reviewRepoTabs: [String: String] = [:]
    var reviewScopes: [String: String] = UserDefaults.standard.dictionary(forKey: "reviewScopes") as? [String: String] ?? [:] { didSet { scheduleDefaultsSave(for: "reviewScopes") { self.reviewScopes } } }
    var reviewModels: [String: ReviewModel] = [:] {
        didSet {
            for (id, model) in oldValue where reviewModels[id] !== model { model.stopLanguages() }
            for (key, model) in reviewModels where oldValue[key] !== model { attachDocumentTabs(to: model, key: key) }
        }
    }

    @ObservationIgnored var documentTabs: [String: StoredDocumentTabs] = (UserDefaults.standard.string(forKey: "documentTabs")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: StoredDocumentTabs].self, from: $0) } ?? [:] {
        didSet { scheduleJSONDefaultsSave(for: "documentTabs") { self.documentTabs } }
    }

    var conversationFind: ConversationFind?

    var terminalSearch: TerminalSearch? {
        didSet {
            guard let terminalSearch, terminalSearch.needle != oldValue?.needle else { return }

            terminalSearch.terminal.performBindingAction("search:\(terminalSearch.needle)")
        }
    }

    var deletingGroup: CustomGroup?
    var launcherActionsShown = false
    var paletteContext: PaletteContext = .terminal
    @ObservationIgnored weak var paletteResponder: NSResponder?
    var launcherMode: LauncherMode? {
        didSet {
            if launcherMode != oldValue { launcherActionsShown = false }
            if launcherMode != .pullRequests { launcherRole = nil }
            guard oldValue != nil, launcherMode == nil else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self, !isHarborShown, terminalSearch == nil else { return }

                focusSelected()
            }
        }
    }

    var sidebarFilter = ""
    var sidebarStatus = SidebarStatus.all
    var sidebarFilterFocusRequests = 0
    var isSidebarListFocused = false
    var isSidebarFilterFocused = false
    var isReviewPanelFocused = false
    var isFilesPanelFocused = false
    var launcherQuery: String = Snapshot.launcherQuery
    var launcherRole: InboxPullRequest.Role?
    var groupingMode: GroupingMode = SidebarLayoutMigration.groupingMode(stored: UserDefaults.standard.string(forKey: "groupingMode")) {
        didSet {
            scheduleDefaultsSave(for: "groupingMode") { self.groupingMode.rawValue }
            applyGroups()
        }
    }

    var usesTaskRows: Bool { groupingMode != .repository }

    var customGroups: [CustomGroup] = (UserDefaults.standard.string(forKey: "customGroups")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([CustomGroup].self, from: $0) } ?? [] {
        didSet {
            scheduleJSONDefaultsSave(for: "customGroups") { self.customGroups }
            applyGroups()
        }
    }

    var tasks: TaskState = Snapshot.fixtureTasks ?? TaskState.stored(UserDefaults.standard.string(forKey: "tasks")).state {
        didSet { scheduleDefaultsSave(for: "tasks") { self.tasks.storage(keeping: self.unreadableTasks) } }
    }

    private(set) var sessionTasks: [SessionTask] = [] {
        didSet {
            sessionTasksByID = Dictionary(sessionTasks.map { ($0.id, $0) }) { first, _ in first }
            singleSessionTasksBySessionID = Dictionary(sessionTasks.compactMap { task in
                task.sessions.count == 1 ? (task.sessions[0].id, task) : nil
            }) { first, _ in first }
            refreshSharedSidebarPullRequests()
        }
    }

    private(set) var sessionTasksByID: [String: SessionTask] = [:] {
        didSet { syncSidebarValues(sessionTasksByID, from: oldValue, at: \.heading, item: SidebarItem.task) }
    }

    private(set) var singleSessionTasksBySessionID: [String: SessionTask] = [:] {
        didSet { syncSidebarValues(singleSessionTasksBySessionID.compactMapValues(\.issue), from: oldValue.compactMapValues(\.issue), at: \.issue) }
    }

    private(set) var sharedSidebarPullRequests: [String: PullRequest] = [:] {
        didSet { syncSidebarValues(sharedSidebarPullRequests, from: oldValue, at: \.sharedPullRequest, item: SidebarItem.task) }
    }

    private(set) var liveSessions: [SessionSummary] = []
    private(set) var taskSuggestions: [String: TaskSuggestion] = [:] {
        didSet { syncSidebarValues(taskSuggestions, from: oldValue, at: \.suggestion) }
    }

    private(set) var groups: [SessionGroup] = []
    private(set) var activeSessions: [SessionSummary] = []
    private(set) var archivedSessions: [SessionSummary] = []
    private(set) var snoozedSessions: [SessionSummary] = []
    private(set) var pinnedSessions: [SessionSummary] = []
    private(set) var sessionsByID: [String: SessionSummary] = [:] {
        didSet { syncSidebarValues(sessionsByID, from: oldValue, at: \.session) }
    }

    private(set) var liveBySession: [String: LiveSession] = [:] {
        didSet { syncSidebarValues(liveBySession, from: oldValue, at: \.live) }
    }

    private(set) var backgroundShellIDs: Set<String> = []
    var backgroundWaits: [String: BackgroundWait] = [:] {
        didSet { syncSidebarValues(backgroundWaits, from: oldValue, at: \.wait) }
    }

    var liveLines: [String: LiveLine] = [:] {
        didSet { syncSidebarValues(liveLines, from: oldValue, at: \.line) }
    }

    private(set) var turnStarts = TurnStarts()
    var screenApprovals: [String: (since: Double?, approval: PendingApproval)] = [:]
    @ObservationIgnored var compactions = CompactionTracker()
    var seenAt: [String: Date] = UserDefaults.standard.dictionary(forKey: "seenSessions") as? [String: Date] ?? [:] {
        didSet {
            requestSeenSave()
            syncSidebarRows()
            machines.marksDidChange()
        }
    }

    var pullRequestMemory = PullRequestMemory(storage: UserDefaults.standard.string(forKey: "sessionPullRequests")) {
        didSet { if pullRequestMemory != oldValue { scheduleDefaultsSave(for: "sessionPullRequests") { self.pullRequestMemory.storage } } }
    }

    @ObservationIgnored private(set) var listedIDs: [Agent: Set<String>] = Dictionary(uniqueKeysWithValues: Agent.allCases.map { ($0, Set(UserDefaults.standard.stringArray(forKey: "\($0.rawValue)SessionIDs") ?? [])) }) {
        didSet {
            for (agent, ids) in listedIDs where ids != oldValue[agent] {
                scheduleDefaultsSave(for: "\(agent.rawValue)SessionIDs") { self.listedIDs[agent]?.sorted() ?? [] }
            }
        }
    }

    var flaggedIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "flaggedSessions") ?? []) {
        didSet {
            scheduleDefaultsSave(for: "flaggedSessions") { self.flaggedIDs.sorted() }
            machines.marksDidChange()
        }
    }

    var isAppActive = true {
        didSet {
            syncSidebarRows()
            guard oldValue, !isAppActive, let sessionID = tabs.first(where: { $0.id == selectedTabID })?.sessionID else { return }

            seenAt[sessionID] = .now
        }
    }

    private(set) var hasScanned = false
    private(set) var theme = GhosttyTheme(values: GhosttyConfig.appliedValues)
    var pullRequests: [PullRequestBranch: PullRequest?] = Snapshot.fixturePullRequests {
        didSet {
            guard oldValue != pullRequests else { return }

            taskSessionInputs += 1
            refreshSharedSidebarPullRequests()
            requestReviewModelPreparation()
        }
    }

    var itemTitles: [ItemReference: String] = [:]

    var linkedPullRequests: [PullRequestLink: PullRequest] = Snapshot.fixtureLinkedPullRequests {
        didSet {
            guard oldValue != linkedPullRequests else { return }

            taskSessionInputs += 1
            refreshSharedSidebarPullRequests()
            requestReviewModelPreparation()
        }
    }

    var issueLinks: IssueLinkMemory = Snapshot.fixtureIssueLinks ?? IssueLinkMemory(storage: UserDefaults.standard.string(forKey: "issueLinks")) {
        didSet {
            guard oldValue != issueLinks else { return }

            taskSessionInputs += 1
            scheduleDefaultsSave(for: "issueLinks") { self.issueLinks.storage }
            formTasks()
        }
    }

    @ObservationIgnored var issueLookedUpAt: [IssueRef: Date] = [:]
    @ObservationIgnored var issueLookup: Task<Void, Never>?
    private(set) var inbox: [InboxPullRequest]? = Snapshot.fixtureInbox
    private(set) var isInboxLoading: Bool = Snapshot.launcherLoading
    private(set) var issueInbox: [InboxIssue]? = Snapshot.fixtureIssueInbox
    private(set) var isIssueInboxLoading: Bool = Snapshot.launcherLoading
    let projects = ProjectsModel()
    private var pullRequestTabs: [PullRequestLink: Tab.ID] = [:]
    private(set) var searchIndexVersion = 0
    private(set) var searchIndexing: (done: Int, total: Int)?
    @ObservationIgnored private(set) var searchIndex = TranscriptSearchIndex()

    @ObservationIgnored var persistsTabs = true
    @ObservationIgnored let itemLists = ItemListsModel(file: Snapshot.output == nil ? Store.itemListFile : nil)
    var folderProjects: [FolderProject] = [] {
        didSet {
            if persistsTabs, let data = try? JSONEncoder().encode(folderProjects) { UserDefaults.standard.set(data, forKey: "folderProjects") }
        }
    }

    var localProjectsEnabled = UserDefaults.standard.bool(forKey: GeneralSettings.localProjectsKey)
    var projectsWithShownTasks = Set((UserDefaults.standard.stringArray(forKey: "projectsWithShownTasks") ?? []).compactMap(UUID.init(uuidString:))) {
        didSet { scheduleDefaultsSave(for: "projectsWithShownTasks") { self.projectsWithShownTasks.map(\.uuidString).sorted() } }
    }

    var projectFailure: String?
    @ObservationIgnored var projectsOpenedForNews: [FolderProject.ID: [PullRequestNews]] = [:]
    var projectsUnreadable = false

    var sidebarSegment: SidebarSegment = UserDefaults.standard.string(forKey: "sidebarSegment").flatMap(SidebarSegment.init(rawValue:)) ?? .sessions {
        didSet { sidebarSegmentDidChange(from: oldValue) }
    }

    @ObservationIgnored var lastKeyInput = Date.distantPast
    @ObservationIgnored var submittingSessions: Set<String> = []
    @ObservationIgnored var interruptedAt: [String: Date] = [:]

    #if DEBUG
    @ObservationIgnored var probeOpened: [(agent: Agent, cwd: String, start: LaunchStart, prompt: String?, command: String)] = []
    @ObservationIgnored var probeIssueOpens: (shown: [String], added: [PullRequestLink]) = ([], [])
    @ObservationIgnored var probeOpenedURLs: [URL] = []
    @ObservationIgnored var probeCopiedStrings: [String] = []
    @ObservationIgnored var probeLauncherQuery = ""
    @ObservationIgnored var probeLauncherIssue: String?
    #endif

    @ObservationIgnored var waitScanState = WaitScanState()
    @ObservationIgnored var watchActivities: [String: (url: URL, activity: TranscriptActivity)] = [:]
    @ObservationIgnored var watchScan: Task<Void, Never>?
    @ObservationIgnored var watchScanRequested = false
    @ObservationIgnored var watchExpiry: Task<Void, Never>?
    var transcriptWatches: [String: PullRequestWatch] = [:]
    @ObservationIgnored private(set) var index = TranscriptIndex(root: Snapshot.launcherSearchRoot ?? claudeDirectory.appending(path: "projects"), cache: scanCache(named: "claude"))
    @ObservationIgnored private(set) var codexIndex = CodexIndex(root: codexDirectory, cache: scanCache(named: "codex"))
    @ObservationIgnored private(set) var antigravityIndex = AntigravityIndex(root: antigravityDirectory)

    @ObservationIgnored var codexWatcher: FileWatcher?
    @ObservationIgnored var antigravityWatcher: FileWatcher?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var isScanQueued = false
    @ObservationIgnored private(set) var searchIndexTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileWatcher?
    @ObservationIgnored private var themeWatcher: FileWatcher?
    @ObservationIgnored var summaries: [SessionSummary] = []
    @ObservationIgnored private(set) var shownTasks: [StoredTask] = [] {
        didSet {
            tasksBySessionID = Dictionary(shownTasks.flatMap { task in task.sessionIDs.map { ($0, task) } }) { first, _ in first }
        }
    }

    private var tasksBySessionID: [String: StoredTask] = [:] {
        didSet { syncSidebarValues(tasksBySessionID, from: oldValue, at: \.task) }
    }

    @ObservationIgnored private var formation = TaskFormationMemo()
    @ObservationIgnored private var unreadableTasks: [String] = TaskState.stored(UserDefaults.standard.string(forKey: "tasks")).unreadable
    @ObservationIgnored private var groupOrder: [String] = []
    @ObservationIgnored var repositoryRoots: [String: String] = [:] {
        didSet {
            guard oldValue != repositoryRoots else { return }

            taskSessionInputs += 1
            refreshSharedSidebarPullRequests()
        }
    }

    @ObservationIgnored private var checkouts: [String: String] = [:]
    @ObservationIgnored private var catalogModels: [String: (window: Int?, name: String?)] = [:]
    var repositories: [String: String?] = Snapshot.fixtureRepositories {
        didSet {
            guard oldValue != repositories else { return }

            taskSessionInputs += 1
            refreshSharedSidebarPullRequests()
            requestReviewModelPreparation()
        }
    }

    #if DEBUG
    func injectLinkedPullRequests(_ injected: [PullRequestLink: PullRequest]) {
        linkedPullRequests.merge(injected) { $1 }
    }
    #endif

    private var siblingClones: [String: [String: String]] = [:]
    @ObservationIgnored private var scannedCloneRoots: Set<String> = []
    @ObservationIgnored private var clonesScannedAt = Date.distantPast
    @ObservationIgnored private var cloneScan: Task<Void, Never>?
    @ObservationIgnored var archivedAt: [String: Date] = UserDefaults.standard.dictionary(forKey: "archivedSessions") as? [String: Date] ?? [:] {
        didSet {
            scheduleDefaultsSave(for: "archivedSessions") { self.archivedAt }
            machines.marksDidChange()
        }
    }

    @ObservationIgnored var snoozes: [String: SessionSnooze] = (UserDefaults.standard.dictionary(forKey: "snoozedSessions") ?? [:]).compactMapValues(SessionSnooze.init(stored:)) {
        didSet {
            scheduleDefaultsSave(for: "snoozedSessions") { self.snoozes.mapValues(\.stored) }
            scheduleSnoozeWake()
            machines.marksDidChange()
        }
    }

    /// The question last dismissed in each session, until the session works again.
    @ObservationIgnored var dismissedQuestions: [String: String] = UserDefaults.standard.dictionary(forKey: "dismissedQuestions") as? [String: String] ?? [:] {
        didSet {
            scheduleDefaultsSave(for: "dismissedQuestions") { self.dismissedQuestions }
            machines.marksDidChange()
        }
    }

    @ObservationIgnored private var snoozeWake: Task<Void, Never>?
    @ObservationIgnored var pinnedIDs: [String] = UserDefaults.standard.stringArray(forKey: "pinnedSessions") ?? [] {
        didSet {
            scheduleDefaultsSave(for: "pinnedSessions") { self.pinnedIDs }
            machines.marksDidChange()
        }
    }

    var pendingHandoffs: [Tab.ID: Agent] = [:]
    var modelCatalogs: [Agent: [HarnessModel]] = [:]
    var launchModels: [Agent: [LaunchModel]] = [:]
    var handoffLaunch: [Tab.ID: LaunchChoice] = [:]
    var launcherLaunch = LaunchChoice()
    var trackedModes: [Tab.ID: String] = [:]
    var handoffLinks: [String: HandoffLink] = (UserDefaults.standard.string(forKey: "handoffLinks")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: HandoffLink].self, from: $0) } ?? [:] {
        didSet { scheduleJSONDefaultsSave(for: "handoffLinks") { self.handoffLinks } }
    }

    @ObservationIgnored var handoffClaims: [Tab.ID: HandoffLink] = [:]
    var delegateStates: [Tab.ID: DelegateState] = [:]
    var delegateSessionIDs = Set(UserDefaults.standard.stringArray(forKey: "delegateSessionIDs") ?? []) {
        didSet { scheduleDefaultsSave(for: "delegateSessionIDs") { self.delegateSessionIDs.sorted() } }
    }

    var takenOverSessionIDs = Set(UserDefaults.standard.stringArray(forKey: "takenOverSessionIDs") ?? []) {
        didSet { scheduleDefaultsSave(for: "takenOverSessionIDs") { self.takenOverSessionIDs.sorted() } }
    }

    @ObservationIgnored var pendingInheritance: [String: String] = [:]
    var parentLinks: [String: String] = (UserDefaults.standard.string(forKey: "parentLinks")?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] {
        didSet {
            let removed = delegateSessionIDs.union(takenOverSessionIDs).filter { oldValue[$0] != nil && parentLinks[$0] == nil }
            if !removed.isEmpty {
                delegateSessionIDs.subtract(removed)
                takenOverSessionIDs.subtract(removed)
            }
            scheduleJSONDefaultsSave(for: "parentLinks") { self.parentLinks }
        }
    }

    @ObservationIgnored var parentClaims: [Tab.ID: (tab: Tab.ID, session: String?)] = [:]
    @ObservationIgnored var pendingChildJoins: Set<String> = []
    @ObservationIgnored var controlDrives = ControlDrives()
    @ObservationIgnored var controlDriveExpiry: Task<Void, Never>?
    var controlledTabs: Set<Tab.ID> = []

    @ObservationIgnored var isPointerInSidebar = false {
        didSet { if !isPointerInSidebar { applyGroups() } }
    }

    @ObservationIgnored var statusCache = StatusCache()
    @ObservationIgnored var taskSessionInputs = 0
    @ObservationIgnored var taskSessionMemo: [String: (summary: SessionSummary, inputs: Int, value: TaskSession)] = [:]
    @ObservationIgnored var taskSessionsVersion = 0
    @ObservationIgnored var repoStatusLoad: Task<Void, Never>?
    @ObservationIgnored var repoStatusSave: Task<Void, Never>?
    @ObservationIgnored var isFetchingPullRequests = false
    @ObservationIgnored private var resolvingRepositories: Set<String> = []
    @ObservationIgnored private var inboxFetchedAt = Date.distantPast
    @ObservationIgnored private var issueInboxFetchedAt = Date.distantPast
    @ObservationIgnored private var planUsageFetchedAt = Date.distantPast
    @ObservationIgnored var codexUsageReadAt = Date.distantPast
    @ObservationIgnored var antigravityUsageFetchedAt = Date.distantPast
    @ObservationIgnored var isFetchingAntigravityUsage = false
    @ObservationIgnored private var planUsageResetRefetch: Task<Void, Never>?
    @ObservationIgnored private var pullRequestPolling: Task<Void, Never>?
    @ObservationIgnored private var signalWatches: [Tab.ID: [AnyCancellable]] = [:]
    @ObservationIgnored var liveExpiry: (date: TimeInterval, task: Task<Void, Never>)?
    @ObservationIgnored private var waitingSessionIDs: Set<String>?
    @ObservationIgnored private var tabTouches: [Tab.ID: Date] = [:]
    @ObservationIgnored private var restoredTabIDs: Set<Tab.ID> = []
    @ObservationIgnored var isTerminating = false
    @ObservationIgnored var recentTabIDs: [Tab.ID] = []
    @ObservationIgnored var mainWindowReturnTabID: Tab.ID?

    var separateWindows: [Tab.ID: SeparateWindow] = [:] {
        didSet {
            syncConversations()
            syncSidebarRows()
        }
    }

    #if DEBUG
    @ObservationIgnored var fakeLiveSessions: [LiveSession] = []
    @ObservationIgnored var fakeLiveLines: [String: LiveLine] = [:]
    @ObservationIgnored var fakeTerminalTasks: [String: [RemoteTask]] = [:]
    var fakeWatches: [String: PullRequestWatch] = [:]
    @ObservationIgnored var fakeContexts: [String: SessionContext] = [:]
    #endif

    private func migrateSidebarLayout() {
        let defaults = UserDefaults.standard
        let version = defaults.integer(forKey: "sidebarLayoutVersion")
        guard persistsTabs, version < SidebarLayoutMigration.version else { return }

        if version < 1 {
            let collapsed = (defaults.string(forKey: "collapsedGroups") ?? "").split(separator: "\n").map(String.init)
            let migrated = SidebarLayoutMigration.collapsedGroups(collapsed, showsCustomGroups: defaults.object(forKey: "showsCustomGroups") as? Bool, customGroupIDs: customGroups.map(\.id))
            defaults.set(migrated.joined(separator: "\n"), forKey: "collapsedGroups")
            defaults.removeObject(forKey: "showsCustomGroups")
            defaults.removeObject(forKey: "showsTriage")
        }
        let migratedMode = SidebarLayoutMigration.migratedGroupingMode(stored: defaults.string(forKey: "groupingMode"), version: version)
        groupingMode = SidebarLayoutMigration.groupingMode(stored: migratedMode)
        defaults.set(SidebarLayoutMigration.version, forKey: "sidebarLayoutVersion")
    }

    func start(restoringTabs: Bool) {
        if persistsTabs, let data = UserDefaults.standard.data(forKey: "folderProjects") {
            do { folderProjects = try JSONDecoder().decode([FolderProject].self, from: data) } catch { projectsUnreadable = true }
        }
        migrateSidebarLayout()
        repoStatusLoad = Task { await loadRepoStatus() }
        updater.busySessions = { [weak self] in self?.busySessionCount ?? 0 }
        updater.isIdle = { [weak self] in self?.isIdle ?? false }
        let sessions = Self.claudeDirectory.appending(path: "sessions").path
        watcher = FileWatcher(paths: [sessions, Self.claudeDirectory.appending(path: "projects").path], latency: 1) { [weak self] paths in
            guard let self else { return }

            if paths.allSatisfy({ $0.hasPrefix(sessions) }) {
                refreshLive()
            } else {
                refresh()
            }
        }
        themeWatcher = FileWatcher(paths: GhosttyConfig.watchedPaths, latency: 0.5) { [weak self] changed in
            guard changed.contains(where: { $0.contains("/ghostty") || $0.contains("/berth/ghostty") }) else { return }

            self?.reloadTheme()
        }
        scheduleSnoozeWake()
        pullRequestPolling = Task { [weak self] in
            // swiftlint:disable:next polling_loop - GitHub has no push to a local app, so pull requests and usage refresh every 5 minutes
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                self?.refreshPullRequests()
                self?.refreshInbox()
                self?.refreshIssueInbox()
                self?.refreshItemLists()
                self?.projects.refresh()
                self?.refreshLocalClones()
                self?.unloadIdleTabs()
                await self?.refreshPlanUsage()
                await self?.refreshCodexUsage()
                await self?.refreshAntigravityUsage()
            }
        }
        applyAntigravitySetting()
        applyCodexSetting()
        refreshInbox()
        refreshIssueInbox()
        projects.refresh()
        Task {
            await refreshPlanUsage()
            await refreshCodexUsage()
            await refreshAntigravityUsage()
        }
        guard restoringTabs else { return }

        browser.restore()
        isRestoringTabs = true
        Task {
            await probeSavedHosts()
            await refreshTask?.value
            await restoreOpenTabs()
            await refreshHostedDirectories()
            isRestoringTabs = false
            saveOpenTabs()
        }
    }

    func applyGroups() {
        let summaries = visibleSummaries
        let enabled = Agent.allCases.filter(Self.isEnabled)
        if hasScanned {
            let idsByAgent = Dictionary(grouping: summaries, by: \.agent).mapValues { Set($0.map(\.id)) }
            let listed = Dictionary(uniqueKeysWithValues: enabled.map { ($0, idsByAgent[$0] ?? []) })
            let merged = listedIDs.merging(listed) { _, new in new }
            if merged != listedIDs { listedIDs = merged }
        }
        let retained: Set<String> = if !hasScanned {
            []
        } else if machines.haveListed {
            Set(Agent.allCases.filter { !enabled.contains($0) }.flatMap { listedIDs[$0] ?? [] })
        } else {
            Set(Array(seenAt.keys) + flaggedIDs + archivedAt.keys + snoozes.keys + pinnedIDs).subtracting(summaries.map(\.id))
        }
        if hasScanned {
            let seen = Dictionary(summaries.map { ($0.id, seenAt[$0.id] ?? .now) }) { first, _ in first }
                .merging(seenAt.filter { retained.contains($0.key) }) { first, _ in first }
            if seen != seenAt { seenAt = seen }

            let flagged = flaggedIDs.intersection(summaries.map(\.id)).union(flaggedIDs.intersection(retained))
            if flagged != flaggedIDs { flaggedIDs = flagged }

            let dismissed = dismissedQuestions.filter { seen[$0.key] != nil }
            if dismissed != dismissedQuestions { dismissedQuestions = dismissed }
        }

        let split = SessionArchive.split(summaries, archivedAt: archivedAt)
        let keptArchive = split.kept.merging(archivedAt.filter { retained.contains($0.key) }) { first, _ in first }
        if hasScanned, keptArchive != archivedAt { archivedAt = keptArchive }
        let archivedChanged = split.archived != archivedSessions
        if archivedChanged { archivedSessions = split.archived }
        let activeChanged = split.active != activeSessions
        if activeChanged { activeSessions = split.active }
        let byID = archivedChanged || activeChanged ? Dictionary((split.active + split.archived).map { ($0.id, $0) }) { first, _ in first } : sessionsByID
        if archivedChanged || activeChanged {
            sessionsByID = byID
            syncSidebarRows()
            refreshLauncherFolders()
        }
        let selected = multiSelection.filter { item in if case let .session(id) = item { byID[id] != nil } else { true } }
        if selected != multiSelection { multiSelection = selected }
        let waiting = Set(liveBySession.values.filter { if case .needsInput = $0.activity { true } else { $0.needsYouReason != nil } }.map(\.sessionId))
        let snooze = SessionSnooze.split(split.active, snoozes: snoozes, waiting: waiting, now: .now)
        let keptSnoozes = snooze.kept.merging(snoozes.filter { retained.contains($0.key) }) { first, _ in first }
        if hasScanned {
            if keptSnoozes != snoozes { snoozes = keptSnoozes }
            for id in snooze.woken { seenAt[id] = .distantPast }
        }
        if snooze.snoozed != snoozedSessions { snoozedSessions = snooze.snoozed }
        let pins = SessionPins.split(snooze.awake, pinned: pinnedIDs)
        let keptPins = pinnedIDs.filter { pins.kept.contains($0) || retained.contains($0) }
        if hasScanned, keptPins != pinnedIDs { pinnedIDs = keptPins }
        if pins.pinned != pinnedSessions { pinnedSessions = pins.pinned }
        let live = grouping.active(snooze.awake, live: liveBySession)
        let liveRank = isPointerInSidebar ? Dictionary(liveSessions.enumerated().map { ($1.id, $0) }) { first, _ in first } : [:]
        let shownLive = isPointerInSidebar ? live.sorted { liveRank[$0.id, default: -1] < liveRank[$1.id, default: -1] } : live
        if shownLive != liveSessions { liveSessions = shownLive }
        let restByID = Dictionary(pins.rest.map { ($0.id, $0) }) { first, _ in first }
        let issueTitles = Dictionary(pullRequests.values.compactMap(\.self).flatMap(\.closingIssues).map { ($0.ref, $0.title) }) { first, _ in first }
        let rows = shownTasks.compactMap { task -> SessionTask? in
            let members = task.sessionIDs.compactMap { restByID[$0] }.sorted { $0.lastPrompt > $1.lastPrompt }
            guard let newest = members.first else { return nil }

            return SessionTask(id: task.id, title: task.name ?? task.issue.flatMap { issueTitles[$0] } ?? newest.title, issue: task.issue, sessions: members)
        }
        if rows != sessionTasks { sessionTasks = rows }
        let fresh = grouping.groups(pins.rest)
        let folders = fresh.compactMap(\.folder)
        let known = Set(groupOrder)
        groupOrder = folders.filter { !known.contains($0) } + groupOrder.filter(folders.contains)
        let automatic = groupOrder.compactMap { folder in fresh.first { $0.folder == folder } } + fresh.filter { $0.custom == nil && $0.folder == nil }
        let ordered = groupingMode == .flat ? fresh : SessionGrouping.place(fresh.filter { $0.custom != nil }, among: automatic)
        let previous = isPointerInSidebar ? Dictionary(groups.map { ($0.id, $0) }) { first, _ in first } : [:]
        let shownGroups = ordered.map { group in
            guard isPointerInSidebar, let shown = previous[group.id] else { return group }

            let rank = Dictionary(shown.sessions.enumerated().map { ($1.id, $0) }) { first, _ in first }
            return SessionGroup(kind: group.kind, sessions: group.sessions.sorted { rank[$0.id, default: -1] < rank[$1.id, default: -1] })
        }
        if shownGroups != groups { groups = shownGroups }
    }

    func formTasks() {
        guard hasScanned else { return }

        let visible = visibleSummaries
        let ids = Set(visible.map(\.id))
        let departed = taskSessionMemo.keys.filter { !ids.contains($0) }
        for id in departed { taskSessionMemo[id] = nil }
        if !departed.isEmpty { taskSessionsVersion += 1 }
        let result = formation.form(applyingPendingChildJoins(in: visible), sessions: visible.map(taskSession), version: taskSessionsVersion, keepsUnlisted: !machines.haveListed)
        if result.state != tasks { tasks = result.state }
        if result.shown != shownTasks { shownTasks = result.shown }
        let suggestions = Dictionary(result.suggestions.flatMap { suggestion in suggestion.sessionIDs.map { ($0, suggestion) } }) { first, _ in first }
        if suggestions != taskSuggestions { taskSuggestions = suggestions }
        applyGroups()
        requestReviewModelPreparation()
    }

    func repositoryRoot(ofSession sessionID: String) -> String? {
        sessionsByID[sessionID].flatMap { repositoryRoots[$0.checkout] }
    }

    func task(containing sessionID: String) -> StoredTask? {
        tasksBySessionID[sessionID]
    }

    private var visibleSummaries: [SessionSummary] {
        grouping.visible(summaries).filter { !isTest($0.id, in: $0.cwd) }
    }

    /// Agents test in temporary folders, so a session there is listed only while a tab here has it or its folder open.
    private func isTest(_ session: String, in folder: String) -> Bool {
        MachinePath.isTemporary(folder) && Snapshot.output == nil && !grouping.showsHeadless && !tabs.contains { $0.sessionID == session || $0.cwd == folder }
    }

    var grouping: SessionGrouping {
        SessionGrouping(mode: groupingMode, customGroups: customGroups, repositoryRoots: repositoryRoots, showsHeadless: UserDefaults.standard.bool(forKey: SidebarSettings.showsHeadlessKey))
    }

    var knownFolders: [(path: String, sessions: Int, lastActivity: Date)] {
        Self.folders(of: activeSessions + archivedSessions)
    }

    func refreshPlanUsage() async {
        guard Snapshot.output == nil, UserDefaults.standard.bool(forKey: PlanUsageFetch.enabledKey) else { return }

        let resetSinceFetch = planUsage?.windows.contains { $0.resetsAt.map { $0 > planUsageFetchedAt && $0 <= .now } ?? false } ?? false
        guard planUsageFetchedAt.timeIntervalSinceNow < -60 || resetSinceFetch else { return }

        planUsageFetchedAt = .now
        let usage = await Task.detached { await PlanUsageFetch.fetch() }.value
        guard let usage else { return }

        planUsage = usage
        planUsageResetRefetch?.cancel()
        guard let nextReset = usage.windows.compactMap(\.resetsAt).filter({ $0 > .now }).min() else { return }

        planUsageResetRefetch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(nextReset.timeIntervalSinceNow + 5))
            guard !Task.isCancelled else { return }

            await self?.refreshPlanUsage()
        }
    }

    func refreshInbox() {
        guard Snapshot.output == nil, inboxFetchedAt.timeIntervalSinceNow < -60 else { return }

        inboxFetchedAt = .now
        isInboxLoading = true
        Task {
            let fetched = await Task.detached { PullRequestStatus.inbox() }.value
            if let fetched, fetched != inbox { inbox = fetched }
            isInboxLoading = false
        }
    }

    func refreshIssueInbox() {
        guard Snapshot.output == nil, !isIssueInboxLoading, issueInboxFetchedAt.timeIntervalSinceNow < -60 else { return }

        issueInboxFetchedAt = .now
        isIssueInboxLoading = true
        Task {
            let fetched = await Task.detached { PullRequestStatus.issueInbox() }.value
            if let fetched, fetched != issueInbox { issueInbox = fetched }
            isIssueInboxLoading = false
        }
    }

    func refreshLocalClones() {
        guard Snapshot.output == nil || Snapshot.tasksReviewLinkedRepos, cloneScan == nil else { return }

        let roots = Set(summaries.compactMap { repositoryRoots[$0.checkout] })
        guard roots != scannedCloneRoots || clonesScannedAt.timeIntervalSinceNow < -300 else { return }

        cloneScan = Task {
            let found = await Task.detached { await RepositoryRoot.gitHubSiblingClones(of: roots) }.value
            let clonePaths = Set(found.values.flatMap(\.keys))
            existingPaths.formUnion(clonePaths)
            missingPaths.subtract(clonePaths)
            if siblingClones != found {
                siblingClones = found
                prepareReviewModel()
            }
            scannedCloneRoots = roots
            clonesScannedAt = .now
            cloneScan = nil
            refreshLocalClones()
        }
    }

    func waitForLocalClones() async {
        while let cloneScan, !Task.isCancelled { await cloneScan.value }
    }

    func opening(of pullRequest: PullRequestLink, near folder: String? = nil) -> PullRequestOpening {
        let matching = sessions(for: pullRequest)
        if let session = matching.first { return .session(session) }
        let repository = pullRequest.repository.lowercased()
        let link = PullRequestLink(repository: repository, number: pullRequest.number)
        if let id = pullRequestTabs[link], tabs.contains(where: { $0.id == id }) { return .tab(id) }

        return localCheckout(of: repository, near: folder).map(PullRequestOpening.worktree) ?? .noCheckout
    }

    /// Next to a folder only its own Mac counts. Otherwise this Mac comes before the others.
    func localCheckout(of repository: String, near folder: String? = nil) -> String? {
        let repository = repository.lowercased()
        let roots = knownFolders.lazy.compactMap { self.repositoryRoots[$0.path] }.filter { root in
            (self.repositories[root] ?? nil)?.lowercased() == repository && !self.missingPaths.contains(root)
        }
        if let machine = folder.flatMap(MachinePath.split)?.machine { return roots.first { MachinePath.split($0)?.machine == machine } }
        if let root = roots.first(where: { !MachinePath.isElsewhere($0) }) { return root }

        let clone = siblingClones.keys.sorted().lazy
            .flatMap { self.siblingClones[$0, default: [:]].filter { $0.value == repository }.keys.sorted() }
            .first { !missingPaths.contains($0) }
        return clone ?? (folder == nil ? roots.first(where: machines.canReach) : nil)
    }

    @discardableResult
    func openPullRequest(_ link: PullRequestLink, url: URL, opening: PullRequestOpening, launch: LaunchChoice? = nil, selectsTab: Bool = true) -> Bool {
        let existing: SidebarItem
        switch opening {
        case let .session(session): existing = .session(session.id)
        case let .tab(id): existing = .tab(id)
        case .noCheckout: return false
        case let .worktree(root):
            let key = PullRequestLink(repository: link.repository.lowercased(), number: link.number)
            guard !preparingPullRequests.contains(key) else { return true }

            if opensAreProbed { return startPullRequestSession(key, in: root, url: url, launch: launch, selectsTab: selectsTab) }

            preparingPullRequests.append(key)
            let previous = pullRequestPreparation
            pullRequestPreparation = Task {
                await previous?.value
                defer { preparingPullRequests.removeAll { $0 == key } }

                do {
                    try await startPullRequestSession(key, in: pullRequestWorktree(key, in: root), url: url, launch: launch, selectsTab: selectsTab)
                } catch {
                    pullRequestFailure = (error as? PullRequestCheckout.Failure)?.message ?? (error as? ReviewFolderFailure)?.message ?? "Couldn’t prepare a worktree for PR #\(key.number)."
                }
            }
            return true
        }
        return activate(existing, selectsTab: selectsTab)
    }

    func pullRequestWorktree(_ key: PullRequestLink, in root: String) async throws -> String {
        if !MachinePath.isElsewhere(root), let worktrunk = PullRequestStatus.worktrunk { return try await PullRequestCheckout.prepare(root: root, number: key.number, worktrunk: worktrunk) }

        guard let head = await Task.detached(operation: { PullRequestStatus.head(of: key) }).value else {
            throw ReviewFolderFailure(message: "Couldn’t read the head branch of PR #\(key.number). Check that the GitHub CLI (gh) is signed in.")
        }

        return try await PullRequestCheckout.prepare(root: root, number: key.number, head: head)
    }

    var opensAreProbed: Bool {
        #if DEBUG
        Snapshot.launcherKeys != nil || Snapshot.issueQuery != nil || Snapshot.issueInboxQuery != nil || UserDefaults.standard.bool(forKey: "snapshotControl")
        #else
        false
        #endif
    }

    @discardableResult
    private func startPullRequestSession(_ key: PullRequestLink, in folder: String, url: URL, launch: LaunchChoice?, selectsTab: Bool) -> Bool {
        let text = (UserDefaults.standard.string(forKey: GeneralSettings.pullRequestPromptKey) ?? GeneralSettings.defaultPullRequestPrompt)
            .replacing("{number}", with: String(key.number))
            .replacing("{url}", with: url.absoluteString)
            .replacing("{repo}", with: key.repository)

        guard let id = openSession(launch?.agent, cwd: folder, checkout: .main, pasting: text.isEmpty ? nil : text, options: launch?.options, selectsTab: selectsTab) else { return false }

        pullRequestTabs[key] = id
        if selectsTab { isHarborShown = false }
        return true
    }

    func issuePullRequestStatus(_ pullRequest: LinkedPullRequest, opening: PullRequestOpening) -> String {
        switch opening {
        case let .session(session): tab(forSession: session.id) == nil ? "Resume Session" : "Switch To Session"
        case .tab: "Switch To Session"
        case .worktree: preparingPullRequests.contains(PullRequestLink(repository: pullRequest.link.repository.lowercased(), number: pullRequest.link.number)) ? "Preparing Worktree" : "New Worktree"
        case .noCheckout: "No local checkout of \(pullRequest.link.repository)"
        }
    }

    private func resolvePullRequests() {
        let unresolved = Set(summaries.compactMap { repositoryRoots[$0.checkout] } + reviewRepositories.values.flatMap { $0.map(\.root) }).filter { repositories[$0] == nil && !resolvingRepositories.contains($0) && machines.canReach($0) }
        resolvingRepositories.formUnion(unresolved)
        Task {
            if !unresolved.isEmpty {
                await repositories.merge(Task.detached { await RepositoryRoot.gitHubRepositories(of: unresolved) }.value) { $1 }
                resolvingRepositories.subtract(unresolved)
                formTasks()
            }
            let sessions = pinnedSessions + groups.flatMap(\.sessions) + archivedSessions
            if sessions.flatMap(pullRequestBranches).contains(where: { pullRequests[$0] == nil }) || sessions.flatMap(\.pullRequests).contains(where: { linkedPullRequests[$0] == nil }) { refreshPullRequests() }
            refreshIssueLinks()
        }
    }

    func refreshSharedSidebarPullRequests() {
        let shared = Dictionary(sessionTasksByID.values.compactMap { task -> (String, PullRequest)? in
            guard let first = task.sessions.first.flatMap({ pullRequests(of: $0).first?.pullRequest }),
                  task.sessions.dropFirst().allSatisfy({ pullRequests(of: $0).first?.pullRequest.url == first.url })
            else { return nil }

            return (task.id, first)
        }) { first, _ in first }
        if shared != sharedSidebarPullRequests { sharedSidebarPullRequests = shared }
    }

    func pullRequestBranches(of session: SessionSummary) -> [PullRequestBranch] {
        guard let repository = repositoryRoots[session.checkout].flatMap({ repositories[$0] ?? nil }) else { return [] }

        let branches = session.branches.map { PullRequestBranch(repository: repository, branch: $0) }
        guard let found = branches.firstIndex(where: { (pullRequest(on: $0, of: session.id) ?? nil) != nil }) else { return branches }

        return Array(branches[...found])
    }

    func reloadTheme() {
        GhosttyConfig.reload()
        let values = GhosttyConfig.appliedValues
        theme = GhosttyTheme(values: values)
        GhosttyConfig.controller.setTerminalConfiguration(GhosttyConfig.colorConfiguration(values))
    }

    func waitForScan() async {
        await refreshTask?.value
    }

    func refresh() {
        isScanQueued = true
        guard refreshTask == nil else { return }

        refreshTask = Task {
            while isScanQueued {
                isScanQueued = false
                let started = ContinuousClock.now
                await scan()
                if isScanQueued { try? await Task.sleep(until: started + .seconds(1)) }
            }
            refreshTask = nil
        }
    }

    private func scan() async {
        #if DEBUG
        let fakeContexts = fakeContexts
        #else
        let fakeContexts: [String: SessionContext] = [:]
        #endif
        let enabled = Set(Agent.allCases.filter(Self.isEnabled))
        let extraPaths = Set(addedReviewFolders.values.flatMap(\.self))
            .union(siblingClones.values.flatMap(\.keys))
            .union(pullRequestMemory.roots)
        let result = await SessionScan(
            indexes: .init(claude: index, codex: codexIndex, antigravity: antigravityIndex),
            enabled: enabled,
            roots: repositoryRoots,
            checkouts: checkouts,
            knownModels: catalogModels,
            fixtures: Snapshot.fixtureSessions,
            fakeContexts: fakeContexts,
            catalogDirectory: Self.claudeDirectory.appending(path: "cache/model-catalog"),
            extraPaths: extraPaths
        ).run()
        let localIDs = Set(result.summaries.map(\.id))
        let summaries = result.summaries + machines.sessions.filter { !localIDs.contains($0.id) }
        let roots = result.roots.merging(machines.roots) { $1 }
        let checkouts = result.checkouts
        let catalog = result.catalog
        (index, codexIndex, antigravityIndex) = (result.indexes.claude, result.indexes.codex, result.indexes.antigravity)
        guard enabled == Set(Agent.allCases.filter(Self.isEnabled)) else { return }

        existingPaths = result.existingPaths
        missingPaths = result.missingPaths.filter { !MachinePath.isElsewhere($0) }

        refreshConversations()
        self.checkouts = checkouts
        catalogModels = catalog
        let listed = Set(summaries.map(\.id))
        let continued = Dictionary(summaries.compactMap { summary in summary.continuedIn.flatMap { listed.contains($0) ? (summary.id, $0) : nil } }) { first, _ in first }
        self.summaries = carryingHandoffTitles(rememberingPullRequests(in: summaries.filter { continued[$0.id] == nil }, continued: continued, listed: listed))
        for index in tabs.indices {
            guard let target = tabs[index].sessionID.flatMap({ continued[$0] }) else { continue }

            rekey(from: BrowserModel.key(of: tabs[index]), to: target)
            tabs[index].sessionID = target
        }
        let pins = pinnedIDs.map { continued[$0] ?? $0 }
        if pins != pinnedIDs { pinnedIDs = pins }
        let flags = Set(flaggedIDs.map { continued[$0] ?? $0 })
        if flags != flaggedIDs { flaggedIDs = flags }
        for index in folderProjects.indices {
            if let target = folderProjects[index].sessions.last.flatMap({ continued[$0] }) { folderProjects[index].sessions.append(target) }
        }
        var followed = tasks
        followed.continuing(continued)
        if followed != tasks { tasks = followed }
        repositoryRoots = roots
        let cwds = Dictionary(self.summaries.map { ($0.id, $0.cwd) }) { first, _ in first }
        for index in tabs.indices {
            guard let cwd = tabs[index].sessionID.flatMap({ cwds[$0] }), cwd != tabs[index].cwd else { continue }

            tabs[index].cwd = cwd
        }
        unclaimClearedTabs(in: summaries)
        claimNewSessions()
        inheritPending()
        if !hasScanned { hasScanned = true }
        formTasks()
        refreshLive()
        refreshPullRequestWatches()
        if searchIndexTask != nil { updateSearchIndex() }
        resolvePullRequests()
        refreshLocalClones()
        refreshEditedRepositories()
    }

    func updateSearchIndex() {
        searchIndexTask = Task { [previous = searchIndexTask, refreshTask] in
            await previous?.value
            await refreshTask?.value
            let sources = await Task.detached { [index, codexIndex, antigravityIndex] in index.searchSources + codexIndex.searchSources + antigravityIndex.searchSources }.value
            let stale = searchIndex.stale(sources).sorted { lhs, rhs in
                let left = lhs.url.path.contains("/subagents/")
                let right = rhs.url.path.contains("/subagents/")
                return left != right ? right : lhs.modified > rhs.modified
            }
            searchIndex.retain(sources)
            searchIndexing = stale.count > 10 ? (0, stale.count) : nil
            for start in stride(from: 0, to: stale.count, by: 10) {
                let batch = stale[start..<min(start + 10, stale.count)]
                searchIndex = await Task.detached { [searchIndex] in
                    batch.reduce(into: searchIndex) { $0.index($1) }
                }.value
                searchIndexing = start + batch.count < stale.count ? (start + batch.count, stale.count) : nil
                searchIndexVersion += 1
            }
            if searchIndexVersion == 0 { searchIndexVersion = 1 }
        }
    }

    func refreshLive() {
        let live = fakeLive + machines.live + Harness.all.flatMap { harness -> [LiveSession] in
            guard Self.isEnabled(harness.agent) else { return [] }

            let openTabs: [LiveProbe.Tab] = harness.liveSource == .tabSignals ? tabs.compactMap { tab in
                guard tab.agent == harness.agent, let sessionID = tab.sessionID else { return nil }

                let transcript = sessionIndex(for: tab.agent).url(ofSession: sessionID)
                return LiveProbe.Tab(sessionID: sessionID, cwd: tab.cwd, terminalTitle: tab.label.title, opened: tab.opened, transcript: transcript, interruptedAt: interruptedAt[sessionID])
            } : []
            return harness.readLive(LiveProbe(directory: agentDirectory(for: harness.agent), tabs: openTabs)).filter { !isTest($0.sessionId, in: $0.cwd) }
        } + startingSessions.values
        let byID = compactions.marking(Dictionary(live.map { ($0.sessionId, $0) }) { $0.pid == 0 && $1.waitingFor == WaitingReason.startQuestion ? $1 : $0 }) { index.url(ofSession: $0) }.mapValues { live in
            let summary = sessionsByID[live.sessionId]
            var live = live
            if live.turnError == nil, live.activity == .idle { live.turnError = summary?.turnError }
            if live.question == nil, [.idle, .shell].contains(live.activity), !MachinePath.isElsewhere(live.cwd) { live.question = summary?.question }
            // A delegate's last message goes to the session that started it.
            if isDelegate(live.sessionId) || live.question == dismissedQuestions[live.sessionId] { live.question = nil }
            return live
        }
        let dismissed = dismissedQuestions.filter { byID[$0.key]?.activity != .working }
        if dismissed != dismissedQuestions { dismissedQuestions = dismissed }
        if byID != liveBySession {
            let previous = liveBySession
            liveBySession = byID
            if previous.mapValues(\.pid) != byID.mapValues(\.pid) || previous.mapValues(\.startedAt) != byID.mapValues(\.startedAt) { refreshPullRequestWatches() }
            refreshConversations()
            applyGroups()
            syncSidebarRows()
            scheduleLiveExpiry()
            reopenFinishedTurns()
        }
        resumeSuspendedConversations()
        // Claude reports `shell` only while idle; a turn shows `busy`, so keep the mark until it reports plain idle.
        let shells = Set(liveBySession.values.filter { $0.activity == .shell || $0.activity != .idle && backgroundShellIDs.contains($0.sessionId) }.map(\.sessionId))
        if shells != backgroundShellIDs { backgroundShellIDs = shells }
        refreshBackgroundWaits()
        let processSessions = liveBySession.values.filter { $0.pid > 0 }
        let processes = Dictionary(processSessions.compactMap { session in ProcessAncestry.facts(of: session.pid).map { (session.pid, $0) } }) { first, _ in first }
        let orphans = OrphanedSessions.ids(live: processSessions, processes: processes)
        if orphans != orphanedSessionIDs { orphanedSessionIDs = orphans }
        let starts = turnStarts.updated(live: liveBySession, sessions: sessionsByID)
        if starts != turnStarts { turnStarts = starts }
        let hostedTabs = hostedTabs(of: processSessions)
        if Set(hostedTabs.keys) != hostedSessionIDs { hostedSessionIDs = Set(hostedTabs.keys) }
        probeNewHosts()
        let claimed = Set(tabs.compactMap(\.sessionID))
        for session in live where session.pid > 0 && !claimed.contains(session.sessionId) {
            let ownPosition = tabs.firstIndex(where: { tab in
                tab.kind == .claude && tab.agent.harness.liveSource == .sessionFiles && tab.cwd == session.cwd && tab.sessionID.map { liveBySession[$0] == nil } ?? true
                    && session.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) >= tab.opened } ?? false
            }).flatMap { ProcessAncestry.isDescendant(session.pid, of: getpid()) ? $0 : nil }
            let hostedPosition = tabs.firstIndex { tab in
                tab.id == hostedTabs[session.sessionId] && tab.kind == .claude && tab.agent.harness.liveSource == .sessionFiles && tab.sessionID.map { liveBySession[$0] == nil } ?? true
            }
            guard let position = ownPosition ?? hostedPosition else { continue }

            rekey(from: BrowserModel.key(of: tabs[position]), to: session.sessionId)
            tabs[position].sessionID = session.sessionId
        }
        let inBerth = Set(tabs.map(BrowserModel.key) + machines.connections.flatMap(\.tabs).map { $0.sessionID ?? $0.id.uuidString })
        let needsYou = NeedsYou.update(previous: waitingSessionIDs, live: Array(liveBySession.values), inBerth: inBerth)
        waitingSessionIDs = needsYou.waiting
        NeedsYouAlerts.update(entered: needsYou.entered, live: Array(liveBySession.values), inBerth: inBerth, needsYouCount: needsYou.needsYou.count, store: self)
    }

    func unloadIdleTabs() {
        refreshLive()
        let threshold = GeneralSettings.unloadIdleThreshold
        let lastClaude = recentTabIDs.first { id in tabs.contains { $0.id == id && $0.kind == .claude && $0.agent.harness.supports(.idleUnload) } }
        let candidates = tabs.filter { $0.kind == .claude && $0.agent.harness.supports(.idleUnload) && $0.id != lastClaude && separateWindows[$0.id] == nil && !remote.isViewed($0.id) }.compactMap { tab in tab.sessionID.map { (id: tab.id, sessionID: $0, touched: restoredTabIDs.contains(tab.id) ? tabTouches[tab.id] ?? .distantPast : max(tab.opened, tabTouches[tab.id] ?? .distantPast)) } }
        let lastActivity = Dictionary(activeSessions.map { ($0.id, $0.lastActivity) }) { first, _ in first }
        let drafting = reviewModels.filter { $0.value.hasUnsavedEdits || !$0.value.comments.isEmpty }.keys.map { String($0.prefix { $0 != "\n" }) }
        for id in IdleTabs.unloadable(candidates, live: liveBySession, lastActivity: lastActivity, pinned: Set(pinnedIDs + drafting), selected: selectedTabID, now: .now, threshold: threshold) where tabs.first(where: { $0.id == id })?.sessionID.flatMap({ pullRequestWatch(for: $0) }) == nil {
            // On another Mac this only stops showing it. That Mac unloads the session itself.
            close(id, cause: tabs.contains { $0.id == id && $0.remote != nil } ? .terminalExit : .user)
        }
    }

    private var fakeLive: [LiveSession] {
        #if DEBUG
        let statuses = UserDefaults.standard.string(forKey: "snapshotFakeStatusOnly").map { [#""status":"\#($0)","pid":1"#] }
            ?? (UserDefaults.standard.bool(forKey: "snapshotFakeStatus") ? [#""status":"waiting","waitingFor":"permission prompt","pid":1"#, #""status":"busy","pid":1"#, #""status":"shell","pid":1"#] : []) + (UserDefaults.standard.bool(forKey: "snapshotFakeStatus") && UserDefaults.standard.bool(forKey: "snapshotRemote") ? [#""status":"idle","pid":1"#, #""status":"idle","pid":2"#] : [])
        return fakeLiveSessions + zip(groups.first { !$0.sessions.isEmpty }?.sessions ?? [], statuses).compactMap { session, status in
            let json = #"{"sessionId":"\#(session.id)","cwd":"\#(session.cwd)","startedAt":0,"statusUpdatedAt":\#(Int((Date.now.timeIntervalSince1970 - 95) * 1000)),\#(status)}"#
            return try? JSONDecoder().decode(LiveSession.self, from: Data(json.utf8))
        }
        #else
        return []
        #endif
    }

    func sessionTitle(of tab: Tab) -> String? {
        if localProjectsEnabled, let project = project(ofTab: tab) { return project.name }
        guard let id = tab.sessionID else { return handoffClaims[tab.id]?.title ?? delegateStates[tab.id]?.title }

        let title = archivedSessions.contains { $0.id == id } ? nil : rowState(of: .session(id)).session?.title
        return title ?? handoffLinks[id]?.title ?? delegateStates[tab.id]?.title
    }

    func tab(forSession id: String) -> Tab? {
        tabsBySessionID[id]
    }

    var busySessionCount: Int {
        tabs.filter { !$0.isHosted && $0.remote == nil }.compactMap(\.sessionID).count { (liveBySession[$0]?.activity ?? .idle) != .idle }
    }

    var isIdle: Bool {
        busySessionCount == 0
            && lastKeyInput.timeIntervalSinceNow < -30
            && !tabs.contains { $0.kind == .shell && !$0.isHosted && $0.remote == nil && $0.title(terminalTitle: $0.terminal.title, sessionTitle: nil) == $0.terminal.title }
            && !reviewModels.values.contains(where: \.hasUnsavedEdits)
    }

    @discardableResult
    func activate(_ item: SidebarItem?, selectsTab: Bool = true) -> Bool {
        if !multiSelection.isEmpty { multiSelection = [] }
        if let item { revealSidebarSegment(of: item) }

        if case let .task(id) = item, let task = sessionTasks.first(where: { $0.id == id }) {
            return activate(.session(task.sessions[0].id), selectsTab: selectsTab)
        }
        if case let .project(id) = item, let project = listedProjects.first(where: { $0.id == id }) {
            open(project)
            return true
        }
        let tabID: Tab.ID
        switch item {
        case let .tab(id):
            guard tabs.contains(where: { $0.id == id }) else { return false }

            tabID = id

        case let .session(id):
            guard let session = (activeSessions + archivedSessions).first(where: { $0.id == id }) else {
                return tab(forSession: id).map { activate(.tab($0.id), selectsTab: selectsTab) } ?? false
            }

            if archivedAt[id] != nil { unarchive(id) }
            // The projects watcher keeps a live session's entry current; only a missing one needs a fresh read before the checks below.
            if tab(forSession: id) == nil || liveBySession[id] == nil { refreshLive() }
            if let tab = tab(forSession: id), session.agent.harness.liveSource == .sessionFiles, liveBySession[id] == nil, tab.opened.timeIntervalSinceNow < -10 {
                close(tab.id)
            }
            if let tab = tab(forSession: id) {
                tabID = tab.id
            } else {
                if let live = liveBySession[id], orphanedSessionIDs.contains(id) {
                    resumeOrphan(session, live: live, selectsTab: selectsTab)
                    return true
                }
                guard !isLockedElsewhere(liveBySession[id]) else {
                    lockedSessionID = id
                    return false
                }
                guard let resumed = resume(session, selectsTab: selectsTab) else { return false }

                tabID = resumed
            }

        default: return false
        }
        guard selectsTab else { return true }

        selectedTabID = tabID
        if let parent = tabs.first(where: { $0.id == tabID })?.parentTabID { sessionPanes[parent] = .terminal }
        recentTabIDs = [tabID] + recentTabIDs.filter { $0 != tabID }
        isHarborShown = false
        focusSelected()
        return true
    }

    func isLockedElsewhere(_ live: LiveSession?) -> Bool {
        live.map { $0.pid > 0 && $0.attachID == nil && !orphanedSessionIDs.contains($0.sessionId) && !hostedSessionIDs.contains($0.sessionId) } ?? false
    }

    func resumeFolder(of session: SessionSummary) -> String {
        let candidates = (session.originalCwd.map { [$0] } ?? []) + [session.cwd, session.checkout]
        // swiftlint:disable:next main_thread_file_probe - single check on resuming a session to fall back from a deleted worktree to its checkout
        return candidates.first { FileManager.default.fileExists(atPath: $0) } ?? candidates[0]
    }

    func end(orphan live: LiveSession) async -> Bool {
        if let facts = ProcessAncestry.facts(of: live.pid), OrphanedSessions.ids(live: [live], processes: [live.pid: facts]).contains(live.sessionId) {
            _ = await ProcessAncestry.end(live.pid)
        }
        refreshLive()
        return liveBySession[live.sessionId] == nil
    }

    private func resumeOrphan(_ session: SessionSummary, live: LiveSession, selectsTab: Bool) {
        guard resumingOrphans.insert(session.id).inserted else { return }

        Task {
            defer { resumingOrphans.remove(session.id) }

            if live.activity != .idle {
                guard !BerthServer.isThisProcess else { return }

                let panel = NSAlert()
                panel.messageText = "“\(session.title)” is still running without a terminal. End it and resume here?"
                panel.addButton(withTitle: "End and Resume")
                panel.addButton(withTitle: "Cancel")
                guard panel.runModal() == .alertFirstButtonReturn else { return }
            }
            guard await end(orphan: live) else {
                lockedSessionID = session.id
                return
            }
            guard resume(session, selectsTab: selectsTab) != nil, selectsTab else { return }

            isHarborShown = false
            focusSelected()
        }
    }

    func toggleMultiSelection(_ item: SidebarItem) {
        if multiSelection.isEmpty, let current = sidebarCursor ?? selection { multiSelection = [current] }
        if multiSelection.contains(item) { multiSelection.removeAll { $0 == item } } else { multiSelection.append(item) }
        multiSelectionAnchor = item
    }

    func extendMultiSelection(to item: SidebarItem, in order: [SidebarItem]) {
        let anchor = multiSelection.isEmpty ? sidebarCursor ?? selection : multiSelectionAnchor
        guard let start = anchor.flatMap(order.firstIndex(of:)), let end = order.firstIndex(of: item) else { return toggleMultiSelection(item) }

        multiSelection = start <= end ? Array(order[start...end]) : order[end...start].reversed()
        multiSelectionAnchor = anchor
    }

    var currentCwd: String {
        tabs.first { $0.id == selectedTabID }?.folder ?? FileManager.default.homeDirectoryForCurrentUser.path
    }

    var isConversationEnabled: Bool {
        UserDefaults.standard.bool(forKey: GeneralSettings.conversationKey)
    }

    func showsConversation(_ tab: Tab) -> Bool {
        tab.kind == .claude && tab.agent.harness.supports(.conversation) && isConversationEnabled && conversationTabIDs.contains(tab.id) && !conversationSuspended.contains(tab.id)
    }

    var selectedShowsConversation: Bool {
        sessionTab.map(showsConversation) ?? false
    }

    var selectedConversationIsVisible: Bool {
        !isHarborShown && isConversationEnabled && mainTabID.flatMap { conversationModels[$0] } != nil
    }

    var selectedStatusBarIsReachable: Bool {
        selectedConversationIsVisible && mainTabID.flatMap { conversationModels[$0]?.openSubagent } == nil
    }

    var canShowConversation: Bool {
        isConversationEnabled && !isHarborShown && sessionTab?.agent.harness.supports(.conversation) == true
    }

    func focusSelected() {
        guard launcherMode == nil, let tab = tabs.first(where: { $0.id == selectedTabID }) else { return }

        if let separate = separateWindows[tab.id] {
            NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeFirstResponder(nil)
            separate.show()
        }
        if showsConversation(tab) { conversationFocusRequests += 1 } else { tab.terminal.requestFocus() }
    }

    func suspendConversation(_ id: Tab.ID) {
        guard conversationTabIDs.contains(id), !conversationSuspended.contains(id) else { return }

        conversationSuspended.insert(id)
        endTerminalSearch()
        DispatchQueue.main.async { [weak self] in self?.focusSelected() }
    }

    private func resumeSuspendedConversations() {
        let resumable = conversationSuspended.subtracting(conversationDialogTabs).filter { id in tabs.first { $0.id == id }.map { ConversationFallback.canLeaveTerminal(live: $0.sessionID.flatMap { liveBySession[$0] }) } ?? true }
        guard !resumable.isEmpty else { return }

        conversationSuspended.subtract(resumable)
        DispatchQueue.main.async { [weak self] in self?.focusSelected() }
    }

    func refreshConversations() {
        for model in conversationModels.values { model.refresh() }
    }

    var focusedTerminal: TerminalViewState? {
        let responder = launcherMode == .palette ? paletteResponder : NSApp.keyWindow?.firstResponder
        let focusedTab = if launcherMode == .palette {
            responder.flatMap { responder in tabs.first { $0.terminal.attachedPlatformView === responder } }
        } else {
            tabs.first { $0.terminal.attachedPlatformView === responder }
        }
        return (focusedTab ?? tabs.first { $0.id == selectedTabID })?.terminal
    }

    func selectFocusedSurface() {
        guard let tab = tabs.first(where: { $0.terminal === focusedTerminal }), tab.id != selectedTabID else { return }

        selectedTabID = tab.id
    }

    var terminals: [Tab] {
        tabs.filter { $0.kind == .shell && $0.parentTabID == nil }
    }

    func openShell(cwd: String, command: String? = nil, id: UUID = UUID(), parent: Tab.ID? = nil, taskTitle: String? = nil) {
        if MachinePath.isElsewhere(cwd) {
            return openRemoteShell(cwd: cwd, command: command, id: id, parent: parent, taskTitle: taskTitle)
        }
        let launch = hostLaunch(command, id: id)
        let surface = terminal(id: id, cwd: cwd, command: launch.command, environment: launch.isHosted && command == nil ? Self.zshIntegrationEnvironment : [:]) { [weak self] in self?.close(id) }
        if let index = tabs.firstIndex(where: { $0.id == id }) {
            tabs[index] = tabs[index].relaunched(in: surface.view, host: surface.host, isHosted: launch.isHosted, sessionID: nil)
            return
        }

        tabs.append(Tab(id: id, kind: .shell, cwd: cwd, sessionID: nil, parentTabID: parent, terminal: surface.view, host: surface.host, isHosted: launch.isHosted, taskTitle: taskTitle))
        selectedTabID = id
    }

    func newTerminal(in folder: String? = nil) {
        launcherMode = nil
        openShell(cwd: folder ?? currentCwd)
        activate(selectedTabID.map(SidebarItem.tab))
    }

    func newTerminal(for parent: Tab.ID) {
        guard let tab = tabs.first(where: { $0.id == parent && $0.kind == .claude }) else { return }

        launcherMode = nil
        openShell(cwd: tab.folder, parent: parent)
        activate(selectedTabID.map(SidebarItem.tab))
    }

    static func reviewKey(_ sessionID: String, root: String?) -> String {
        root.map { "\(sessionID)\n\($0)" } ?? sessionID
    }

    var selectedSessionID: String? {
        sessionTab.map { $0.sessionID ?? $0.id.uuidString }
    }

    var mainTabID: Tab.ID? {
        let tabs = tabs
        return tabs.firstIndex { $0.id == selectedTabID }.map { tabs[$0].parentTabID ?? tabs[$0].id }
    }

    var sessionTab: Tab? {
        let main = mainTabID
        return tabs.first { $0.id == main && $0.kind == .claude }
    }

    var sessionPane: SessionPane {
        mainTabID.flatMap { main in tabs.contains { $0.id == main && $0.kind == .claude } ? sessionPanes[main] : nil } ?? .changes
    }

    var isSearchingPaneTerminal: Bool {
        tabs.contains { $0.parentTabID != nil && $0.terminal === terminalSearch?.terminal }
    }

    func paneTerminal(of parent: Tab.ID) -> Tab? {
        let owned = tabs.filter { $0.parentTabID == parent }
        return owned.first { $0.id == paneTerminalIDs[parent] } ?? owned.last
    }

    func showTerminalPane() {
        guard let session = sessionTab else { return }

        launcherMode = nil
        isHarborShown = false
        if let terminal = paneTerminal(of: session.id) { activate(.tab(terminal.id)) } else { newTerminal(for: session.id) }
    }

    func selectPane(_ mode: SessionPane) {
        let before = shownPane
        defer { paneLog.info("selectPane \(mode.rawValue, privacy: .public) shown \(before?.rawValue ?? "none", privacy: .public) to \(self.shownPane?.rawValue ?? "none", privacy: .public)") }

        if shownPane == mode {
            hideSessionPanel()
        } else if mode == .terminal {
            showTerminalPane()
        } else {
            mode.action.perform(on: self)
        }
    }

    func showReviewPane(_ mode: SessionPane) {
        let session = sessionTab
        if mode == .files, session == nil || !UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) { return }

        showsReviewPanel = true
        isHarborShown = false
        leaveTerminalPane(of: session)
        if mode == .files, let session { sessionPanes[session.id] = .files }
    }

    func filesModel(for session: Tab) -> FilesModel {
        if let model = filesModels[session.id] { return model }

        let model = FilesModel()
        filesModels[session.id] = model
        return model
    }

    func openFile(_ path: String, in files: FilesModel, review: ReviewModel) {
        files.selected = path
        files.cursor = path
        review.open(ReviewDocument(path: path, compare: nil))
        if let session = sessionTab { sessionPanes[session.id] = .files }
    }

    func openIncomingURL(_ url: URL) {
        guard WebAddress.allows(url) || url.isFileURL && ["html", "htm", "xhtml"].contains(url.pathExtension.lowercased()) else { return }

        if sessionTab == nil, let session = tabs.last(where: { $0.kind == .claude }) { activate(.tab(session.id)) }
        guard let session = sessionTab else {
            pendingIncomingURL = url
            launcherMode = .newSession
            return
        }

        browser.open(url, in: BrowserModel.key(of: session))
        showBrowserPane()
    }

    func hideSessionPanel() {
        showsReviewPanel = false
        leaveTerminalPane(of: sessionTab)
    }

    func leaveTerminalPane(of session: Tab?) {
        guard let session, sessionPanes[session.id] != nil else { return }

        sessionPanes[session.id] = nil
        guard tabs.first(where: { $0.id == selectedTabID })?.parentTabID == session.id else { return }

        selectedTabID = session.id
        focusSelected()
    }

    var primaryReviewModel: ReviewModel? {
        selectedSessionID.flatMap { reviewModels[$0] }
    }

    var reviewModel: ReviewModel? {
        guard let sessionID = selectedSessionID else { return nil }

        return activeReviewRoots[sessionID].flatMap { reviewModels[Self.reviewKey(sessionID, root: $0)] } ?? reviewModels[sessionID]
    }

    var sessionReviewModels: [ReviewModel] {
        guard let sessionID = selectedSessionID else { return [] }

        return ([reviewModels[sessionID], reviewModels[Self.reviewKey(sessionID, root: Self.sessionFilesRoot)]] + (reviewRepositories[sessionID] ?? []).map { reviewModels[Self.reviewKey(sessionID, root: $0.root)] }).compactMap(\.self)
    }

    func showPullRequestInReview(number: Int, repository: String?, repositoryPath: String? = nil, in tabID: Tab.ID) async -> Result<PullRequestLink, ReviewPullRequestFailure> {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) else { return .failure(.init(message: "Enable Review in Settings to show a pull request")) }
        guard let caller = tabs.first(where: { $0.id == tabID }),
              let target = caller.kind == .claude ? caller : tabs.first(where: { $0.id == caller.parentTabID && $0.kind == .claude }),
              let sessionID = target.sessionID
        else { return .failure(.init(message: "Select a session tab or run berth show-pr from a session or its terminal")) }
        guard number > 0, repository.map({ PullRequestLink.validatedRepository($0) != nil }) ?? true else {
            return .failure(.init(message: "Pass a positive PR number or a GitHub pull request URL"))
        }

        let location: ReviewPullRequestLocation
        do {
            location = try await resolveReviewPullRequest(number: number, repository: repository, path: repositoryPath, caller: caller.folder, session: target.folder)
        } catch {
            return .failure(error)
        }

        let link = location.link
        let pullRequest: PullRequest? = if Snapshot.output != nil {
            Snapshot.fixtureShownPullRequests[link] ?? Snapshot.fixtureLinkedPullRequests[link]
        } else {
            await PullRequestStatus.fetch([], linked: [link]).linked[link]
        }
        guard let pullRequest else {
            return .failure(.init(message: "Couldn’t load \(link.repository) PR #\(number). Check the PR number and that gh is signed in with access to the repository"))
        }
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) else { return .failure(.init(message: "Enable Review in Settings to show a pull request")) }
        guard activate(.tab(target.id)) else { return .failure(.init(message: "The session tab closed. Open it and try again")) }

        if !showsReviewPanel { showsReviewPanel = true }
        guard let model = reviewModels[sessionID] else { return .failure(.init(message: "Review couldn’t open for this session tab")) }

        let entry = ReviewPullRequest(location: location, pullRequest: pullRequest)
        let document: ReviewDocument
        let contents: ReviewContents
        do {
            let loaded = try await model.loadPullRequestFiles(entry)
            guard let first = loaded.files.first else { return .failure(.init(message: "PR #\(number) has no changed files")) }

            document = ReviewDocument(path: first.path, compare: loaded.compare, root: location.root, pullRequestLink: link)
            contents = try await model.pullRequestContents(document)
        } catch {
            return .failure(.init(message: "Couldn’t load changed files for \(link.repository) PR #\(number). \(ReviewModel.describe(error))"))
        }
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) else { return .failure(.init(message: "Enable Review in Settings to show a pull request")) }
        guard activate(.tab(target.id)) else { return .failure(.init(message: "The session tab closed. Open it and try again")) }

        if !showsReviewPanel { showsReviewPanel = true }
        guard reviewModels[sessionID] === model else {
            return .failure(.init(message: "The session’s Review changed while loading the PR. Try again"))
        }

        shownReviewPullRequests[sessionID, default: [:]][link] = entry
        pullRequestMemory.add(link, root: location.root, to: sessionID)
        reviewScopes[sessionID] = ReviewScope.pullRequests.rawValue
        model.expandedPullRequests.insert(link)
        model.open(document, loaded: contents)
        return .success(link)
    }

    func requestReviewModelPreparation() {
        guard !isReviewPreparationPending else { return }

        isReviewPreparationPending = true
        Task {
            isReviewPreparationPending = false
            prepareReviewModel()
        }
    }

    func prepareReviewModel() {
        guard UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey),
              let tab = sessionTab
        else { return }

        let sessionID = tab.sessionID ?? tab.id.uuidString
        if let model = reviewModels[sessionID], model.folder == tab.cwd || model.hasUnsavedEdits || !model.comments.isEmpty {
            let moved = model.folder == tab.cwd ? nil : tab.cwd
            if model.movedFolder != moved { model.movedFolder = moved }
        } else {
            let model = ReviewModel(folder: tab.cwd)
            model.onOpen = reviewOpener(of: sessionID)
            reviewModels[sessionID] = model
        }
        if showsReviewPanel { prepareRepositoryModels(of: sessionID, folder: tab.cwd) }
    }

    private func prepareRepositoryModels(of sessionID: String, folder: String) {
        dropMissingReviewFolders(of: sessionID)
        let wanted = reviewRepositories(of: sessionID, folder: folder)
        let kept = (reviewRepositories[sessionID] ?? []).filter { repository in
            guard let model = reviewModels[Self.reviewKey(sessionID, root: repository.root)] else { return false }

            return model.hasUnsavedEdits || !model.comments.isEmpty
        }
        let shown = wanted + kept.filter { kept in !wanted.contains { $0.root == kept.root } }
        for repository in shown {
            let key = Self.reviewKey(sessionID, root: repository.root)
            if let model = reviewModels[key], model.folder == repository.folder || model.hasUnsavedEdits || !model.comments.isEmpty { continue }

            let model = ReviewModel(folder: repository.folder)
            model.onOpen = { [weak self] in
                self?.activeReviewRoots[sessionID] = repository.root
                self?.leaveTerminalPane(of: self?.tab(forSession: sessionID))
            }
            reviewModels[key] = model
            if activeReviewRoots[sessionID] == repository.root { activeReviewRoots[sessionID] = nil }
        }
        let prefix = sessionID + "\n"
        let filesKey = Self.reviewKey(sessionID, root: Self.sessionFilesRoot)
        for key in reviewModels.keys where key.hasPrefix(prefix) && key != filesKey && !shown.contains(where: { Self.reviewKey(sessionID, root: $0.root) == key }) { reviewModels[key] = nil }
        let showsFiles = !(editedFiles[sessionID]?.isEmpty ?? true)
        if !showsFiles, reviewModels[filesKey] != nil {
            reviewModels[filesKey] = nil
        } else if showsFiles, reviewModels[filesKey] == nil {
            let model = ReviewModel()
            model.onOpen = { [weak self] in self?.activeReviewRoots[sessionID] = Self.sessionFilesRoot }
            reviewModels[filesKey] = model
        }
        if reviewRepositories[sessionID] ?? [] != shown {
            reviewRepositories[sessionID] = shown
            if shown.contains(where: { repositories[$0.root] == nil }) { resolvePullRequests() }
        }
    }

    private func reviewRepositories(of sessionID: String, folder: String) -> [ReviewRepository] {
        let own = sessionsByID[sessionID].flatMap { repositoryRoots[$0.checkout] } ?? RepositoryRoot.resolve(folder)
        let members = task(containing: sessionID)?.sessionIDs.compactMap { sessionsByID[$0] }.sorted { $0.lastPrompt > $1.lastPrompt } ?? []
        let tasked = members.compactMap { member -> ReviewRepository? in
            guard member.id != sessionID, let root = repositoryRoots[member.checkout], !missingPaths.contains(member.cwd) else { return nil }

            return ReviewRepository(root: root, folder: member.cwd, isEdited: false)
        }
        let linked = linkedReviewRepositories(of: sessionID, members: members, excluding: repositories[own] ?? nil)
        let edited = (editedRepositories[sessionID] ?? [:]).sorted { $0.key < $1.key }.map { ReviewRepository(root: $0.key, folder: $0.value, isEdited: true) }
        let added = (addedReviewFolders[sessionID] ?? []).map { ReviewRepository(root: $0, folder: $0, isEdited: false) }
        let hidden = hiddenReviewRepositories[sessionID] ?? []
        let opened = (openedWorktrees[sessionID] ?? []).map { ReviewRepository(root: $0, folder: $0, isEdited: true) }
        let detected = tasked + linked + edited + opened
        loadReviewWorktrees(detected.map(\.root) + added.map(\.root) + hidden + [own], for: sessionID)
        var seen = Set(added.map { RepositoryRoot.resolve($0.root) }).union([own]).union(hidden)
        return detected.map { worktreeOnPullRequestBranch($0, of: sessionID) }.filter { seen.insert(RepositoryRoot.resolve($0.root)).inserted } + added
    }

    func openWorktreeFile(_ path: String, in worktree: CheckedOutWorktree, origin: ReviewPullRequestOrigin, from source: ReviewModel) async -> Bool {
        let filePath = (worktree.path as NSString).appendingPathComponent(path)
        guard await (try? MachineFiles.kinds(of: [filePath]))?.isEmpty == false,
              let sessionID = reviewModels.first(where: { $0.value === source })?.key.split(separator: "\n").first.map(String.init)
        else { return false }

        let resolved = URL(filePath: worktree.path).resolvingSymlinksInPath().path
        let sessionModels = reviewModels.filter { $0.key == sessionID || $0.key.hasPrefix(sessionID + "\n") }.values
        let existing = sessionModels.first { URL(filePath: $0.changes?.root ?? $0.folder).resolvingSymlinksInPath().path == resolved }
        if existing == nil {
            openedWorktrees[sessionID, default: []].append(worktree.path)
            prepareReviewModel()
        }
        guard let target = existing ?? reviewModels[Self.reviewKey(sessionID, root: worktree.path)] else { return false }

        await target.load()
        guard target.changes != nil else { return false }

        var document = target.workingDocument(path)
        document.pullRequestOrigin = origin
        target.open(document)
        return true
    }

    func refreshReview(inRoot root: String) async {
        for model in reviewModels.values where (model.changes?.root ?? model.folder) == root { await model.load() }
    }

    func refreshReview() async {
        await ReviewGit.resetFetchThrottle()
        refresh()
        await waitForScan()
        reloadReviewWorktrees()
        prepareReviewModel()
        for model in sessionReviewModels where !model.isShowingCachedStatus { await model.load() }
    }

    func pullRequests(inRoot root: String?, of sessionID: String, branch: String?) -> [PullRequest] {
        let own = root.map(RepositoryRoot.resolve) ?? sessionsByID[sessionID].flatMap { repositoryRoots[$0.checkout] }
        let repository = own.flatMap { repositories[$0] ?? nil }
        let task = task(containing: sessionID)
        let sessions = (task?.sessionIDs ?? [sessionID]).compactMap { sessionsByID[$0] }.filter { $0.id == sessionID || repositoryRoots[$0.checkout] == own }
        let fromSessions = sessions.flatMap { currentPullRequests(of: $0, in: task) }.filter { $0.repository.lowercased() == repository?.lowercased() }.map(\.pullRequest)
        let fromBranch = repository.flatMap { repository in branch.flatMap { pullRequest(on: PullRequestBranch(repository: repository, branch: $0), of: sessionID) ?? nil } }
        var seen: Set<Int> = []
        return (fromSessions + [fromBranch].compactMap(\.self)).filter { seen.insert($0.number).inserted }.sorted { $0.number < $1.number }
    }

    func pullRequestBranch(inRoot root: String, branch: String) -> PullRequestBranch? {
        (repositories[root] ?? nil).map { PullRequestBranch(repository: $0, branch: branch) }
    }

    func refreshEditedRepositories() {
        guard showsReviewPanel, UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey), let tab = sessionTab, let sessionID = tab.sessionID else { return }

        editedTask = Task { [previous = editedTask] in
            await previous?.value
            let machine = MachinePath.split(tab.cwd)?.machine
            let found = if let machine { try? await MachineFiles.edits(ofSession: sessionID, on: machine) } else { await edits(ofSession: sessionID, by: tab.agent) }
            guard let found, editedRepositories[sessionID] ?? [:] != found.repositories || editedFiles[sessionID] ?? [] != found.files else { return }

            editedRepositories[sessionID] = found.repositories
            editedFiles[sessionID] = found.files
            prepareReviewModel()
            resolvePullRequests()
        }
    }

    func edits(ofSession sessionID: String, by agent: Agent) async -> SessionEdits? {
        guard let url = sessionIndex(for: agent).url(ofSession: sessionID) else { return nil }

        let cached = editedTranscripts[sessionID].flatMap { $0.url == url ? $0.edits : nil } ?? TranscriptEdits(agent: agent)
        let (edits, files) = await Task.detached {
            var edits = cached
            edits.read(url)
            return (edits, edits.existingFiles)
        }.value
        let open = Set(tabs.compactMap(\.sessionID))
        editedTranscripts = editedTranscripts.filter { open.contains($0.key) }.merging([sessionID: (url, edits)]) { $1 }
        return SessionEdits(repositories: edits.repositories, files: files)
    }

    func watchReview(_ roots: [String]) async {
        reviewWatchers = []
        reviewReloads.values.forEach { $0.cancel() }
        reviewReloads = [:]
        reviewIgnored = [:]
        var watchers: [FileWatcher] = []
        for root in roots {
            guard let location = try? await ReviewGit.gitDirectories(in: root) else { continue }

            reviewIgnored[root] = await (try? ReviewGit.ignoredDirectories(in: root)) ?? []
            let watched = [location.directory + "/HEAD", location.directory + "/index", location.common + "/packed-refs"]
            watchers.append(FileWatcher(paths: [root, location.common], latency: 0.5) { [weak self] paths in
                guard let self else { return }

                let isRelevant = paths.contains { path in
                    path.hasPrefix(location.common + "/") || path.hasPrefix(location.directory + "/")
                        ? watched.contains(path) || path.hasPrefix(location.common + "/refs/") && !path.hasSuffix(".lock")
                        : !(reviewIgnored[root] ?? []).contains(where: (path + "/").hasPrefix)
                }
                guard isRelevant else { return }

                reviewReloads[root]?.cancel()
                reviewReloads[root] = Task {
                    guard await (try? Task.sleep(for: .milliseconds(500))) != nil else { return }

                    reviewIgnored[root] = await (try? ReviewGit.ignoredDirectories(in: root)) ?? reviewIgnored[root]
                    await refreshReview(inRoot: root)
                }
            })
        }
        guard !Task.isCancelled else { return }

        reviewWatchers = watchers
    }

    func watchForRepository(in folder: String?) {
        repositoryWatcher = nil
        guard let folder else { return }

        let dotGit = URL(filePath: folder).resolvingSymlinksInPath().appending(path: ".git").path
        repositoryWatcher = FileWatcher(paths: [folder], latency: 0.5) { [weak self] paths in
            guard paths.contains(where: { $0.hasSuffix("/.git") && URL(filePath: $0).resolvingSymlinksInPath().path == dotGit }) else { return }

            Task { await self?.refreshReview() }
        }
    }

    func closeDiff(tab id: ReviewTab.ID? = nil) {
        guard let model = reviewModel else { return }

        if id == nil, model.isPreviewSelected {
            model.closePreview()
            return
        }
        guard let id = id ?? model.selectedTabID else { return }

        let isSelected = id == model.selectedTabID
        model.tabs.first { $0.id == id }.map { clearReviewMarks(path: $0.document.path) }
        model.close(id)
        pruneSideConversations()
        if model.tabs.isEmpty, let sessionID = selectedSessionID { activeReviewRoots[sessionID] = nil }
        if model.tabs.isEmpty { focusSelected() } else if isSelected { model.focusesEditor = true }
    }

    func startTerminalSearch(in terminal: TerminalViewState, needle: String?) {
        guard focusedTerminal === terminal else { return }

        if terminalSearch?.terminal !== terminal { terminalSearch = TerminalSearch(terminal: terminal) }
        if let needle { terminalSearch?.needle = needle }
        terminalSearch?.focusRequests += 1
    }

    func endTerminalSearch() {
        guard let terminalSearch else { return }

        terminalSearch.terminal.performBindingAction("end_search")
        self.terminalSearch = nil
    }

    func switchTerminal() {
        launcherMode = nil
        if !isHarborShown, let session = sessionTab {
            if sessionPanes[session.id] == .terminal {
                sessionPanes[session.id] = nil
                activate(.tab(session.id))
            } else {
                showTerminalPane()
            }
            return
        }

        let kind: Tab.Kind = !isHarborShown && tabs.first { $0.id == selectedTabID }?.kind == .shell ? .claude : .shell
        let recent = recentTabIDs.lazy.compactMap { id in self.tabs.first { $0.id == id && $0.kind == kind } }.first
        if let target = recent ?? tabs.last(where: { $0.kind == kind }) {
            activate(.tab(target.id))
            return
        }
        if kind == .shell { newTerminal() }
    }

    static func canStartInWorktree(_ agent: Agent, in path: String) -> Bool {
        guard agent.harness.supports(.worktrees) else { return false }

        let root = RepositoryRoot.resolve(path)
        if MachinePath.isElsewhere(root) { return (shared.repositories[root] ?? nil) != nil }

        // swiftlint:disable:next main_thread_file_probe - single check when launching a session to decide worktree vs main checkout
        return FileManager.default.fileExists(atPath: URL(filePath: root).appending(path: ".git").path)
    }

    @discardableResult
    func openSession(_ agent: Agent? = nil, cwd: String, resuming sessionID: String? = nil, checkout: NewSessionCheckout = .preferred, pasting prompt: String? = nil, options: LaunchOptions? = nil, selectsTab: Bool = true, replacing existing: Tab.ID? = nil, orchestrating project: FolderProject.ID? = nil) -> Tab.ID? {
        let agent = agent ?? defaultAgent(on: machines.connection(for: cwd))
        if MachinePath.isElsewhere(cwd) {
            return openRemoteSession(agent, cwd: cwd, resuming: sessionID, checkout: checkout, pasting: prompt, options: options, selectsTab: selectsTab)
        }
        let harness = agent.harness
        let session = sessionID ?? (harness.claimsNewSession ? nil : UUID().uuidString.lowercased())
        let attachID = session.flatMap { liveBySession[$0]?.attachID }
        let start: LaunchStart = if attachID != nil {
            .attach
        } else if sessionID != nil {
            .resume
        } else if checkout == .worktree || checkout == .preferred && UserDefaults.standard.bool(forKey: GeneralSettings.worktreeKey), Self.canStartInWorktree(agent, in: cwd) {
            .newInWorktree
        } else {
            .new
        }
        let id = existing ?? UUID()
        let orchestrated = localProjectsEnabled ? folderProjects.firstIndex { $0.id == project || $0.tabID == id || session != nil && $0.sessions.last == session } : nil
        let mcp = control.mcpEnvironment(for: agent, needsChannels: orchestrated != nil)
        let instructions = UserDefaults.standard.bool(forKey: ControlService.enabledKey) ? orchestrated.map { folderProjects[$0].instructions } : nil
        let chosen = options ?? LaunchChoice(agent: agent).options
        let options = LaunchOptions(model: chosen.model, effort: chosen.effort, berthMCP: !mcp.isEmpty, berthChannels: mcp[ControlEnvironment.channels] != nil, startsInPlan: chosen.startsInPlan, trustsFolder: chosen.trustsFolder || folderProjects.contains { $0.folder == cwd && $0.agent == agent }, hasInstructions: instructions != nil)
        #if DEBUG
        if opensAreProbed {
            probeOpened.append((agent, cwd, start, prompt, harness.command(start, options)))
            return id
        }
        #endif
        // swiftlint:disable:next main_thread_file_probe - single check before spawning a terminal pty so a missing folder shows the alert
        guard FileManager.default.fileExists(atPath: cwd) else {
            missingFolder = cwd
            return nil
        }

        var environment = (session.map { [ClaudeLaunch.sessionVariable: attachID ?? $0] } ?? [:]).merging(mcp) { current, _ in current }
        if let variable = start == .resume ? AntigravityLaunch.promptVariable : harness.launchPromptVariable, let prompt, start != .attach {
            environment[variable] = prompt
        }
        if let instructions, start != .attach { environment[harness.instructionsVariable] = instructions }
        if agent == .antigravity, options.trustsFolder {
            environment[AntigravityLaunch.settingsVariable] = AntigravityLaunch.trustingSettings(for: cwd, start: start)
        }
        if agent == .codex, options.trustsFolder, start != .attach {
            environment[CodexLaunch.trustVariable] = CodexLaunch.trustingOverride(for: cwd, start: start)
        }
        #if DEBUG
        let builtCommand = harness.command(start, options)
        Snapshot.launchedCommands.append(builtCommand)
        let command = Snapshot.launchCommandOverride ?? builtCommand
        #else
        let command = harness.command(start, options)
        #endif
        let launch = hostLaunch(command, id: id)
        let surface = terminal(id: id, cwd: cwd, command: launch.command, environment: environment) { [weak self] in self?.close(id, cause: .terminalExit) }
        if let orchestrated { folderProjects[orchestrated].tabID = id }
        if let index = tabs.firstIndex(where: { $0.id == existing }) {
            tabs[index] = tabs[index].relaunched(in: surface.view, host: surface.host, isHosted: launch.isHosted, sessionID: session)
        } else {
            tabs.append(Tab(id: id, kind: .claude, cwd: cwd, sessionID: session, agent: agent, terminal: surface.view, host: surface.host, isHosted: launch.isHosted))
        }
        applyConversationView(to: id, agent: agent, saved: existing.map { conversationTabIDs.contains($0) })
        if start != .attach { Task { await answerStart(in: id, trustsFolder: options.trustsFolder) } }
        if selectsTab {
            selectedTabID = id
            recentTabIDs = [id] + recentTabIDs.filter { $0 != id }
        }
        if let prompt, start != .resume, session != nil || harness.launchPromptVariable == nil {
            if let tab = tabs.first(where: { $0.id == id }), showsConversation(tab) {
                draftPrompt(prompt, in: id)
            } else if let session {
                Task { await paste(prompt, intoStartingSession: session, tab: id) }
            } else {
                Task { await deliver(prompt, to: id, sends: false) }
            }
        }
        if selectsTab, let url = pendingIncomingURL {
            pendingIncomingURL = nil
            openIncomingURL(url)
        }
        return id
    }

    func applyConversationView(to id: Tab.ID, agent: Agent, saved: Bool?) {
        guard isConversationEnabled, agent.harness.supports(.conversation) else { return }

        let isShown = saved ?? (UserDefaults.standard.string(forKey: GeneralSettings.conversationViewKey) == "conversation")
        if isShown { conversationTabIDs.insert(id) } else { conversationTabIDs.remove(id) }
    }

    @discardableResult
    private func resume(_ session: SessionSummary, selectsTab: Bool = true) -> Tab.ID? {
        let folder = resumeFolder(of: session)
        return openSession(session.agent, cwd: folder, resuming: session.id, selectsTab: selectsTab)
    }

    private func claimNewSessions() {
        var claimed = Set(tabs.compactMap(\.sessionID))
        for index in tabs.indices where tabs[index].sessionID == nil {
            let tab = tabs[index]
            let opened = tab.cleared?.date ?? control.delegates[tab.id]?.startedAt ?? tab.opened
            guard let claim = tab.agent.harness.claim, let session = claim(opened, tab.cwd, summaries, claimed) else { continue }

            rekey(from: BrowserModel.key(of: tabs[index]), to: session.id)
            tabs[index].sessionID = session.id
            finishClaim(of: tabs[index].id, session: session.id)
            claimed.insert(session.id)
        }
        resolveParentClaims()
    }

    private func paste(_ prompt: String, intoStartingSession sessionID: String, tab id: Tab.ID) async {
        let deadline = Date.now + 120
        while !hasStarted(sessionID) || liveBySession[sessionID]?.status == "waiting" {
            guard Date.now < deadline || startingSessions[sessionID] != nil, tabs.contains(where: { $0.id == id }), await (try? Task.sleep(for: .milliseconds(250))) != nil else { return }

            refreshLive()
        }
        let tabAge = tabs.first { $0.id == id }.map { Date.now.timeIntervalSince($0.opened) } ?? 0
        try? await Task.sleep(for: .seconds(max(2, 5 - tabAge)))
        refreshLive()
        guard let tab = tabs.first(where: { $0.id == id }), liveBySession[sessionID].map({ $0.status != "waiting" }) == true else { return }

        if showsConversation(tab) {
            draftPrompt(prompt, in: id)
            return
        }

        let terminal = tab.input
        if let clear = TerminalKeyPress(typing: "u", modifiers: .ctrl) {
            terminal.sendKey(clear)
            try? await Task.sleep(for: .milliseconds(200))
        }
        refreshLive()
        guard tabs.contains(where: { $0.id == id && $0.sessionID == sessionID }),
              liveBySession[sessionID].map({ $0.status != "waiting" }) == true, terminal.paste(text: prompt)
        else { return }

        if selectedTabID == id, launcherMode == nil { tab.terminal.requestFocus() }
    }

    private func terminal(id: UUID, cwd: String, command: String?, environment: [String: String] = [:], onClose: @escaping () -> Void) -> (view: TerminalViewState, host: HostTerminal?) {
        let environment = environment.merging(control.environment(for: id)) { current, _ in current }
        let terminal = TerminalViewState(controller: GhosttyConfig.controller)
        // A tab moving between windows must get its existing view back: a new view starts a new shell.
        terminal.makePlatformView = { [weak terminal] in terminal?.attachedPlatformView ?? VisibleDropTerminalView(frame: .zero) }
        terminal.configuration = TerminalSurfaceOptions(
            backend: .exec,
            workingDirectory: cwd,
            envVars: environment,
            command: command,
            waitAfterCommand: false,
            resizeThrottleMilliseconds: 100
        )
        terminal.onClose = { _ in onClose() }
        let host = BerthServer.isThisProcess ? hostSocket(of: id).map { socket in
            HostTerminal(socketPath: socket, command: command ?? "false", folder: cwd, environment: environment) { [weak self] cause in
                cause == .hostTooOld ? self?.close(id, cause: cause) : onClose()
            }
        } : nil
        signalWatches[id] = [
            (host?.titles ?? terminal.$title.eraseToAnyPublisher()).map { [weak self] title in self?.tabs.first { $0.id == id }?.agent.harness.liveTitleState(title) }.removeDuplicates().dropFirst().sink { [weak self] _ in Task { self?.refreshLive() } },
            terminal.$workingDirectory.removeDuplicates().dropFirst().sink { [weak self] _ in Task { await self?.refreshHostedDirectories() } },
        ]
        return (terminal, host)
    }

    func save(_ group: CustomGroup) {
        if let index = customGroups.firstIndex(where: { $0.id == group.id }) {
            customGroups[index] = group
        } else {
            customGroups.append(group)
        }
    }

    func addFolder(_ folder: String, to groupID: CustomGroup.ID) {
        guard let index = customGroups.firstIndex(where: { $0.id == groupID }), !customGroups[index].rules.contains(where: { $0.path == folder }) else { return }

        customGroups[index].rules.append(FolderRule(path: folder, includesSubfolders: false))
    }

    func moveGroup(_ id: String, before target: String?) {
        let shown = sidebarGroups.map(\.group)
        guard let source = shown.firstIndex(where: { $0.id == id && $0.custom != nil }) else { return }

        let moved = SessionGrouping.moving(shown, from: source, to: shown.firstIndex { $0.id == target } ?? shown.count)
        guard moved.count == customGroups.count else { return }

        customGroups = moved
    }

    private func scheduleSnoozeWake() {
        snoozeWake?.cancel()
        let due = snoozes.values.compactMap { snooze -> Date? in if case let .until(date) = snooze { date } else { nil } }.min()
        guard let due else { return }

        snoozeWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(due.timeIntervalSinceNow, 0) + 0.5))
            guard !Task.isCancelled else { return }

            self?.applyGroups()
        }
    }

    func close(_ id: Tab.ID, stopsTask: Bool = false, cause: Tab.CloseCause = .user) {
        let closingTab = tabs.first { $0.id == id }
        let shouldArchive = if let closingTab, delegateStates[id] != nil { control.delegateTabClosing(closingTab, cause: cause) } else { false }
        delegateStates[id] = nil
        for terminal in tabs.filter({ $0.parentTabID == id }) { close(terminal.id, cause: terminal.remote == nil ? .user : cause) }
        if let window = separateWindows.removeValue(forKey: id) {
            window.unmount()
            window.window.close()
        }
        let parent = closingTab?.parentTabID
        if let closingTab, let parent, let title = closingTab.taskTitle {
            let exit = terminalTaskExitStatuses.removeValue(forKey: id) ?? ControlService.terminalExitStatus(of: id)
            let status: SessionBackgroundTask.Status = exit.map { .exit(Int($0)) } ?? (stopsTask ? .stopped : .finished)
            finishedTerminalTasks[parent, default: []].append(SessionBackgroundTask(id: id.uuidString, kind: .terminal, title: title, started: closingTab.opened, status: status))
        }
        let processes = ProcessAncestry.descendants()
        let sessionID = closingTab?.sessionID
        if !isTerminating, cause != .hostTooOld, closingTab?.isHosted == true { hangUpHost(of: id) }
        closingTab?.remote?.close(endsTab: cause == .user && !isTerminating)
        hostChildren[id] = nil
        staleTabIDs.remove(id)
        reopensAfterTurn.remove(id)
        signalWatches[id] = nil
        if let pid = sessionID.flatMap({ liveBySession[$0]?.pid }), pid > 0, ProcessAncestry.isDescendant(pid, of: getpid()) {
            for signal in [SIGHUP, SIGTERM] { kill(pid, signal) }
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            ProcessAncestry.hangUpOrphans(of: processes)
            try? await Task.sleep(for: .seconds(1))
            refreshLive()
        }
        if let sessionID {
            stoppedChildren.remove(sessionID)
            interruptedAt[sessionID] = nil
            reviewModels = reviewModels.filter { $0.key != sessionID && !$0.key.hasPrefix(sessionID + "\n") }
            activeReviewRoots[sessionID] = nil
            shownReviewPullRequests[sessionID] = nil
            reviewRepositories[sessionID] = nil
            openedWorktrees[sessionID] = nil
            editedRepositories[sessionID] = nil
            editedFiles[sessionID] = nil
        }
        conversationTabIDs.remove(id)
        conversationSuspended.remove(id)
        conversationDialogTabs.remove(id)
        composerDrafts[id] = nil
        if let closing = tabs.first(where: { $0.id == id && $0.kind == .claude }) { browser.release(BrowserModel.key(of: closing)) }
        sessionPanes[id] = nil
        filesModels[id] = nil
        paneTerminalIDs[id] = nil
        selectedBackgroundTaskIDs[id] = nil
        finishedTerminalTasks[id] = nil
        tabs.remove(id: id)
        if shouldArchive, let sessionID { archiveKeepingTab(sessionID) }
        parentClaims[id] = nil
        if let sessionID, !summaries.contains(where: { $0.id == sessionID }) {
            parentLinks[sessionID] = nil
            pendingChildJoins.remove(sessionID)
        }
        controlDrives.release(id.uuidString)
        if controlledTabs.contains(id) { refreshControlDrives() }
        if let parent, sessionPanes[parent] == .terminal, !tabs.contains(where: { $0.parentTabID == parent }) { sessionPanes[parent] = nil }
        pullRequestTabs = pullRequestTabs.filter { $0.value != id }
        recentTabIDs.removeAll { $0 == id }
        if multiSelection.contains(.tab(id)) { multiSelection.removeAll { $0 == .tab(id) } }
        guard selectedTabID == id else { return }

        let sibling = parent.flatMap { owner in recentTabIDs.first { recent in tabs.contains { $0.id == recent && $0.parentTabID == owner } } }
        selectedTabID = sibling ?? parent ?? recentTabIDs.first ?? tabs.last?.id
        guard !isHarborShown else { return }

        focusSelected()
    }

    func reattach(id: UUID, kind: Tab.Kind, cwd: String, sessionID: String?, agent: Agent = .claude, parent: Tab.ID? = nil, taskTitle: String? = nil, showsConversation: Bool? = nil) {
        guard !tabs.contains(where: { $0.id == id }), let command = attachCommand(of: id) else { return }

        let environment = sessionID.map { [ClaudeLaunch.sessionVariable: $0] } ?? [:]
        let surface = terminal(id: id, cwd: cwd, command: command, environment: environment) { [weak self] in self?.close(id, cause: .terminalExit) }
        tabs.append(Tab(id: id, kind: kind, cwd: cwd, sessionID: sessionID, agent: agent, parentTabID: parent, terminal: surface.view, host: surface.host, isHosted: true, taskTitle: taskTitle))
        selectedTabID = id
        recentTabIDs = [id] + recentTabIDs.filter { $0 != id }
        guard kind == .claude else { return }

        restoredTabIDs.insert(id)
        applyConversationView(to: id, agent: agent, saved: showsConversation)
        Task { await answerStart(in: id, trustsFolder: false) }
    }

    func restoreOpenTabs() async {
        let saved = savedTabs()
        let journal = control.savedDelegates()
        defer { control.restoreDelegates(journal) }
        guard !saved.isEmpty else { return }

        let threshold = GeneralSettings.unloadIdleThreshold
        var selected: Tab.ID?
        var restored: [Tab.ID: Tab.ID] = [:]
        for tab in saved {
            let parent = tab.parentID.flatMap { restored[$0] }.flatMap { id in tabs.contains { $0.id == id && $0.kind == .claude } ? id : nil }
            if let id = tab.id, hostChildren[id] != nil {
                reattach(id: id, kind: tab.kind, cwd: tab.cwd, sessionID: tab.sessionID, agent: tab.agent ?? .claude, parent: parent, taskTitle: tab.isTaskTerminal == true ? "Session terminal" : nil, showsConversation: tab.showsConversation)
                if tabs.contains(where: { $0.id == id }) { restored[id] = id }
                if tab.isSelected == true { selected = id }
                continue
            }
            if let record = tab.id.flatMap({ journal?.records[$0] }), record.lastStatus != .takenOver { continue }

            if tab.kind == .shell {
                openShell(cwd: tab.cwd, parent: parent)
            } else {
                guard let session = activeSessions.first(where: { $0.id == tab.sessionID && $0.agent == (tab.agent ?? .claude) }), !isLockedElsewhere(liveBySession[session.id]) else { continue }

                let folder = resumeFolder(of: session)
                let exists = await Task.detached { assertingOffMain { FileManager.default.fileExists(atPath: folder) } }.value
                guard exists else { continue }

                if let live = liveBySession[session.id], orphanedSessionIDs.contains(session.id) {
                    guard live.activity == .idle, await end(orphan: live) else { continue }
                }

                let isStale = threshold > 0 && tab.isSelected != true && !pinnedIDs.contains(session.id) && Date.now.timeIntervalSince(session.lastActivity) > threshold
                guard !isStale else { continue }

                resume(session)
                if let id = selectedTabID {
                    restoredTabIDs.insert(id)
                    applyConversationView(to: id, agent: session.agent, saved: tab.showsConversation)
                }
            }
            if let id = tab.id { restored[id] = selectedTabID }
            if tab.isSelected == true { selected = selectedTabID }
        }
        let parents = Dictionary(uniqueKeysWithValues: saved.compactMap { tab -> (Tab.ID, Tab.ID)? in
            guard let id = tab.id.flatMap({ restored[$0] }), let parent = tab.parentID.flatMap({ restored[$0] }),
                  tabs.contains(where: { $0.id == parent && $0.kind == .claude }) else { return nil }

            return (id, parent)
        })
        tabs.replaceAll(tabs.map { tab in
            var tab = tab
            if tab.kind == .shell { tab.parentTabID = parents[tab.id] }
            return tab
        })
        activate((selected ?? tabs.first { $0.kind == .claude }?.id ?? tabs.first?.id).map(SidebarItem.tab))
        for id in restoredTabIDs { tabTouches[id] = nil }
    }
}

extension Store {
    func syncConversations() {
        defer { syncTabPresentations() }
        let shown = tabs.filter { ($0.id == mainTabID && !isHarborShown || separateWindows[$0.id] != nil) && showsConversation($0) }
        let shownIDs = Set(shown.map(\.id))
        recentConversationModels = recentConversationModels.filter { id, recent in
            tabs.contains { $0.id == id && $0.sessionID == recent.sessionID && $0.agent == recent.agent }
        }
        for id in conversationModels.keys where !shownIDs.contains(id) || recentConversationModels[id] == nil {
            conversationModels[id]?.stop()
            conversationModels[id] = nil
        }
        for tab in shown where conversationModels[tab.id] == nil {
            let model = recentConversationModels[tab.id]?.model ?? ConversationModel(tabID: tab.id, store: self)
            recentConversationModels[tab.id] = (model, tab.sessionID, tab.agent, .now)
            if recentConversationModels.count > 4,
               let oldest = recentConversationModels.filter({ !shownIDs.contains($0.key) }).min(by: { $0.value.shownAt < $1.value.shownAt }) {
                recentConversationModels[oldest.key] = nil
            }
            conversationModels[tab.id] = model
            model.start()
        }
    }

    var isBrowserShown: Bool {
        sessionPane == .browser && !isHarborShown
    }

    var shownPane: SessionPane? {
        if isHarborShown { return nil }
        if sessionPane == .simulator { return isSimulatorAvailable ? .simulator : nil }
        if [.terminal, .browser, .tasks].contains(sessionPane) { return sessionPane }
        return UserDefaults.standard.bool(forKey: GeneralSettings.reviewKey) && showsReviewPanel ? sessionPane : nil
    }

    func showBrowserPane() {
        guard let session = sessionTab else { return }

        launcherMode = nil
        isHarborShown = false
        leaveTerminalPane(of: session)
        sessionPanes[session.id] = .browser
        if let tab = browser.shownTab {
            tab.focusesBlankAddress = true
        } else {
            browser.open(nil, in: BrowserModel.key(of: session))
        }
    }

    func canShowAgentBrowser(in key: String) -> Bool {
        browser.sessionKey == key && canShowAgentPane
    }

    func canShowAgentSimulator(in key: String) -> Bool {
        sessionTab.map(BrowserModel.key(of:)) == key && canShowAgentPane
    }

    private var canShowAgentPane: Bool {
        guard !isHarborShown, launcherMode == nil else { return false }
        guard let pane = sessionPaneView, let responder = pane.window?.firstResponder as? NSView else { return true }

        if responder.isDescendant(of: pane) || (responder as? NSTextView)?.isFieldEditor == true { return false }

        return !tabs.contains { $0.parentTabID != nil && $0.terminal.attachedPlatformView === responder }
    }

    func showAgentBrowser(in session: Tab) {
        if sessionTab?.id == session.id,
           tabs.first(where: { $0.id == selectedTabID })?.parentTabID == session.id {
            selectedTabID = session.id
        }
        sessionPanes[session.id] = .browser
    }
}

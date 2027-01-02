import CryptoKit
import Foundation
import Observation
import os
import Security
import UIKit
import UserNotifications

private let log = Logger(subsystem: "dev.gustaf.berth.remote", category: "remote")

@Observable
final class RemoteClient {
    enum UploadState: Equatable {
        case uploading
        case done
        case failed(String)
    }

    struct ItemKey: Hashable {
        let repository: String
        let number: Int
    }

    enum ItemPageLoad: Equatable {
        case loading
        case loaded(RemoteItemPage)
        case failed
    }

    enum ItemActionState {
        case sending
        case failed
    }

    struct ItemList: Equatable {
        enum Phase {
            case loading
            case loaded
            case failed
        }

        let scope: String
        let state: String
        let text: String
        var items: [RemoteListedItem] = []
        var endCursor: String?
        var openCount = 0
        var closedCount = 0
        var phase = Phase.loading
        var requestedAfter: String?
    }

    struct PullRequestKey: Hashable {
        let sessionID: String
        let number: Int?
    }

    enum PullRequestLoad: Equatable {
        case loaded(RemotePullRequestDetail)
        case failed
    }

    enum PullRequestFilesLoad: Equatable {
        case loaded(files: [RemoteChangedFile], total: Int)
        case failed
    }

    enum PullRequestCommitsLoad: Equatable {
        case loaded([RemotePullRequestCommit])
        case failed
    }

    enum ChangesLoad: Equatable {
        case loaded(RemoteChanges)
        case failed
    }

    enum DiffLoad: Equatable {
        case loaded(RemoteFileDiff)
        case failed
    }

    enum ImageLoad: Equatable {
        case loading
        case loaded(Data)
        case failed
    }

    enum ToolOutputLoad: Equatable {
        case loading
        case loaded(RemoteToolOutput)
        case failed
    }

    struct ToolOutputKey: Hashable {
        let sessionID: String
        let toolID: String
    }

    struct ImageKey: Hashable {
        let id: String
        let variant: RemoteImageVariant
    }

    struct ChangeKey: Hashable {
        enum Source: Hashable {
            case uncommitted
            case committed
            case pullRequest(Int?)
            case edited
        }

        let sessionID: String
        let path: String
        let source: Source
    }

    enum State: Equatable {
        case disconnected(String?)
        case connecting
        case connected
        case reconnecting
    }

    private enum TokenLookup: Equatable {
        case found(String)
        case missing
        case unreadable
    }

    private static let launchedAt = ProcessInfo.processInfo.systemUptime
    private static let signInSent = "Sent your sign-in to the Mac."

    private static func tokenQuery(of mac: RemoteMac) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "dev.gustaf.berth.remote", kSecAttrAccount as String: mac.id]
    }

    // A push can launch the app while the phone is locked, when the Keychain refuses reads: that is not an unpaired phone.
    private static func lookUpToken(of mac: RemoteMac) -> TokenLookup {
        #if DEBUG
        if ProcessInfo.processInfo.systemUptime - launchedAt < UserDefaults.standard.double(forKey: "snapshotKeychainLockedFor") { return .unreadable }
        #endif
        var result: CFTypeRef?
        let status = SecItemCopyMatching(tokenQuery(of: mac).merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return .missing }
        guard status == errSecSuccess, let data = result as? Data else { return .unreadable }

        return .found(String(decoding: data, as: UTF8.self))
    }

    var savedToken: String? {
        guard case let .found(token) = Self.lookUpToken(of: mac) else { return nil }

        return token
    }

    var mac: RemoteMac

    private(set) var state = State.disconnected(nil) {
        didSet {
            guard state != .connected else { return }

            if case let .disconnected(reason?) = state { reportBlocked(reason) }
            for request in projectRequests.values { request.resume(returning: "Connection lost. Check the projects before you try again.") }
            projectRequests = [:]
            activity = [:]
            launchOptions = nil
            inbox = nil
            itemScopes = nil
            itemList = nil
            itemPages = [:]
            itemActions = [:]
            pullRequests = [:]
            pullRequestFiles = [:]
            pullRequestCommits = [:]
            changes = [:]
            diffs = [:]
            taskDetails = [:]
            subagentTranscripts = [:]
            slashCommands = [:]
            fileMatches = [:]
            requestedFileQueries = [:]
            requestedSlashCommands = []
            images = images.filter { if case .loaded = $0.value { true } else { false } }
            toolOutputs = toolOutputs.filter { $0.value != .loading }
            for (id, upload) in uploads where upload == .uploading { uploads[id] = .failed("The connection dropped") }
        }
    }

    private(set) var projects: [RemoteProject] = []
    @ObservationIgnored private var projectRequests: [UUID: CheckedContinuation<String?, Never>] = [:]
    private(set) var groups: [RemoteGroup] = []
    private(set) var folders: [String] = []
    private(set) var launchOptions: RemoteLaunchOptions?
    private(set) var inbox: RemoteInbox?
    private(set) var itemScopes: [RemoteItemScope]?
    private(set) var itemList: ItemList?
    private(set) var itemPages: [ItemKey: ItemPageLoad] = [:]
    private(set) var itemActions: [ItemKey: ItemActionState] = [:]
    private(set) var entries: [String: [RemoteEntry]] = [:]
    private(set) var transcriptResets: [String: Int] = [:]
    private(set) var earlierStart: [String: Int] = [:]
    private(set) var loadingEarlier: Set<String> = []
    @ObservationIgnored private var tailStart: [String: Int] = [:]
    @ObservationIgnored private var prependedCount: [String: Int] = [:]
    private(set) var queued: [String: [String]] = [:]
    private(set) var pending: [String: [PendingPrompt]] = [:]
    @ObservationIgnored private(set) var pendingAttachments: [String: [Date: [Attachment]]] = [:]
    private(set) var activity: [String: RemoteActivity] = [:]
    private(set) var pullRequests: [PullRequestKey: PullRequestLoad] = [:]
    private(set) var pullRequestFiles: [PullRequestKey: PullRequestFilesLoad] = [:]
    private(set) var pullRequestCommits: [PullRequestKey: PullRequestCommitsLoad] = [:]
    private(set) var changes: [String: ChangesLoad] = [:]
    private(set) var diffs: [ChangeKey: DiffLoad] = [:]
    private(set) var taskDetails: [String: RemoteTaskDetail] = [:]
    private(set) var subagentTranscripts: [String: [RemoteEntry]] = [:]
    private(set) var features: [String] = []
    private(set) var moveMacs: [RemoteMoveMac] = []
    private(set) var slashCommands: [String: [SlashCommand]] = [:]
    private(set) var fileMatches: [String: [String]] = [:]
    private var requestedFileQueries: [String: String] = [:]
    private(set) var usage: PlanUsage?
    private(set) var accessRequests: [RemoteAccessRequest] = []
    private(set) var browserTabs: [String: [RemoteBrowserTab]] = [:]
    var signIn: BrowserSignIn?
    private(set) var codexUsage: CodexUsage?
    private(set) var antigravityUsage: AntigravityUsage?
    private(set) var images: [ImageKey: ImageLoad] = [:]
    private(set) var toolOutputs: [ToolOutputKey: ToolOutputLoad] = [:]
    private(set) var transcriptSearch: (query: String, hits: [RemoteSearchHit], isIndexing: Bool)?
    var searchJump: (sessionID: String, snippet: RemoteSnippet)?
    private(set) var uploads: [String: UploadState] = [:] {
        didSet {
            for case let (id, .failed(reason)) in uploads where uploads[id] != oldValue[id] { reportBlocked("Upload failed, \(reason)") }
        }
    }

    var draftTexts: [String: String] {
        didSet {
            #if DEBUG
            if Self.isDemo { return }
            #endif
            UserDefaults.standard.set(draftTexts.filter { !$0.value.isEmpty }, forKey: mac.draftsKey)
        }
    }

    var draftAttachments: [String: [Attachment]] = [:]
    var notice: String? {
        didSet { if let notice, notice != Self.signInSent { reportBlocked(notice) } }
    }

    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var sessionsReceived = 0
    @ObservationIgnored private(set) var subscribedSessionID: String?
    @ObservationIgnored private var connectStartedAt = ContinuousClock.now
    @ObservationIgnored private var changesRequestedAt: [String: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var openTiming: (sessionID: String, tappedAt: ContinuousClock.Instant, hasResponse: Bool)?
    @ObservationIgnored private var requestedSlashCommands: Set<String> = []
    @ObservationIgnored private var lastSent: (sessionID: String, date: Date)?
    @ObservationIgnored private var lastBlocked: (sessionID: String?, reason: String, date: Date)?
    @ObservationIgnored private var lastPong = ContinuousClock.now
    @ObservationIgnored private var unsentBlocked: [(sessionID: String?, reason: String, date: Date)] = []

    init(mac: RemoteMac) {
        self.mac = mac
        draftTexts = UserDefaults.standard.dictionary(forKey: mac.draftsKey) as? [String: String] ?? [:]
        SecItemUpdate(Self.tokenQuery(of: mac) as CFDictionary, [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly] as CFDictionary)
        if Self.lookUpToken(of: mac) != .missing { state = .reconnecting }
    }

    var canStartSession: Bool { state == .connected && !folders.isEmpty }
    var canChangeProjects: Bool { state == .connected && features.contains(RemoteProjectFeature.name) }

    static func url(from address: String) -> URL? {
        guard let url = URL(string: address), url.host()?.isEmpty == false else { return nil }

        #if DEBUG
        if url.scheme == "ws", url.host() == "127.0.0.1" || url.host() == "localhost" { return url }
        #endif
        return url.scheme == "wss" ? url : nil
    }

    /// Returns why it could not connect.
    func connect(token: String) async -> String? {
        usage = nil
        codexUsage = nil
        antigravityUsage = nil
        let wasPaired = state == .connected || state == .reconnecting
        state = .connecting
        open(token: token)
        while state == .connecting { try? await Task.sleep(for: .milliseconds(100)) }
        if case let .disconnected(reason) = state {
            // A token mistyped for a Mac already added keeps the one that works.
            if wasPaired {
                state = .reconnecting
                resume()
            }
            return reason ?? "Couldn’t connect."
        }
        guard save(token: token) else {
            disconnect()
            return "Couldn’t save the token in the Keychain."
        }

        return nil
    }

    func resume() {
        guard state == .reconnecting, task == nil else {
            log.info("resume skipped, state \(String(describing: self.state)), task \(self.task == nil ? "none" : "open")")
            return
        }

        switch Self.lookUpToken(of: mac) {
        case let .found(token):
            open(token: token)

        case .missing:
            state = .disconnected(nil)

        case .unreadable:
            reportBlocked("The Keychain can’t be read, so Berth Remote isn’t connecting")
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }

                self?.resume()
            }
        }
    }

    #if DEBUG
    private static let demoSectionsFile = UserDefaults.standard.string(forKey: "snapshotDemoSectionsFile")
    static let isDemo = UserDefaults.standard.bool(forKey: "snapshotDemo") || demoSectionsFile != nil
    static let showsDemoNewSession = UserDefaults.standard.bool(forKey: "snapshotDemoNewSession")
    static let showsDemoNewProject = UserDefaults.standard.bool(forKey: "snapshotDemoNewProject")
    private static let showsDemoProjects = UserDefaults.standard.bool(forKey: "snapshotDemoProjects")
    static let showsDemoList = UserDefaults.standard.bool(forKey: "snapshotDemoList") || demoSectionsFile != nil

    static let demoMacs: [RemoteMac] = {
        let names = UserDefaults.standard.string(forKey: "snapshotDemoMacs") == nil ? ["MacBook"] : ["MacBook", "Mac mini"]
        return names.compactMap { name in
            URL(string: "wss://\(name.lowercased().replacing(" ", with: "-")).example.ts.net").map { url in
                var mac = RemoteMac(id: name, url: url)
                mac.name = name
                return mac
            }
        }
    }()

    private func seedSecondDemoMac() {
        let now = Date.now
        features = [RemoteTriageFeature.name, RemoteLaunchOptions.feature, RemoteProjectFeature.name]
        folders = ["/Projects/harbor-log", "/Projects/lighthouse"]
        if Self.showsDemoProjects {
            projects = [RemoteProject(id: UUID(), name: "Lighthouse", sessionID: "mini-idle", decisions: [], tasks: [ProjectTask(id: "lamps", state: .todo, title: "Replace the lamp schedule")], waiting: false, folder: "/Projects/lighthouse", agent: "claude")]
        }
        launchOptions = RemoteLaunchOptions(agents: [RemoteLaunchAgent(id: "claude", name: "Claude", asset: "HarnessClaude", worktreeFolders: [])], defaultAgent: "claude", startsInWorktree: false)
        groups = [
            RemoteGroup(id: "active", title: "Active", sessions: [
                RemoteSession(id: "mini-busy", title: "Run the nightly import", folder: "/Projects/lighthouse", branch: "feature/nightly-import", lastActivity: now.addingTimeInterval(-60), status: "busy", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, turnStartedAt: now.addingTimeInterval(-60)),
            ]),
            RemoteGroup(id: "recent:today", title: "Today", sessions: [
                RemoteSession(id: "mini-idle", title: "Move the backups to the new disk", folder: "/Projects/lighthouse", branch: "main", lastActivity: now.addingTimeInterval(-10 * 60), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, line: Self.showsDemoProjects ? "The backups run on the new disk now." : nil),
            ]),
        ]
        state = UserDefaults.standard.string(forKey: "snapshotDemoMacs") == "away" ? .reconnecting : .connected
    }

    func seedDemo() {
        defer { RemoteMacs.shared.sessionsChanged(of: self) }
        guard mac == Self.demoMacs.first else { return seedSecondDemoMac() }

        if Self.showsDemoProjects {
            projects = [
                RemoteProject(id: UUID(), name: "Commerce", sessionID: "demo", decisions: ["Keep the old export endpoint for one more release? Two clients still use it."], tasks: [
                    ProjectTask(id: "web", state: .doing, title: "Verify web export", pullRequests: [RemotePullRequest(number: 142, state: "Open", url: URL(string: "https://github.com/acme/fieldnotes/pull/142")!, checks: "failed")]),
                    ProjectTask(id: "clients", state: .blocked, title: "Retire the old endpoint"),
                    ProjectTask(id: "docs", state: .todo, title: "Describe the new export in the handbook"),
                    ProjectTask(id: "api", state: .done, title: "Update billing API", pullRequests: [RemotePullRequest(number: 83, state: "Merged", url: URL(string: "https://github.com/acme/tidewater/pull/83")!)]),
                ], waiting: false, folder: "/Projects/commerce", agent: "claude"),
                RemoteProject(id: UUID(), name: "Harbor", sessionID: "demo-harbor", decisions: [], tasks: [
                    ProjectTask(id: "berths", state: .doing, title: "Number the new berths"),
                    ProjectTask(id: "log", state: .done, title: "Print the harbor log"),
                ], waiting: false, folder: "/Projects/harbor", agent: "claude"),
                RemoteProject(id: UUID(), name: "Tidewater", sessionID: nil, decisions: [], tasks: [], waiting: false, folder: "/Projects/tidewater", agent: "codex"),
            ]
        }

        state = UserDefaults.standard.bool(forKey: "snapshotDemoReconnecting") ? .reconnecting : .connected
        features = [RemoteTriageFeature.name, RemoteTaskDetail.feature, RemoteSubagentTranscriptFeature.name, RemotePullRequestDiffFeature.name, RemotePullRequestUnlinkFeature.name, RemoteSessionScopesFeature.name, RemotePushPreferencesFeature.name, RemoteInbox.feature, RemoteItemFeature.name]
        if Self.showsDemoProjects { features += [RemoteProjectFeature.name, RemoteProjectFeature.openName, RemoteChangesFeature.name] }
        if UserDefaults.standard.bool(forKey: "snapshotSignIn") {
            features.append(RemoteBrowserHandoffFeature.name)
            browserTabs["demo"] = [RemoteBrowserTab(id: "tab1", title: "Sign in to Acme", url: "https://example.com/login")]
            signIn = BrowserSignIn(sessionID: "demo", tabID: "tab1", url: URL(string: "https://example.com/login")!, title: "Sign in to Acme")
        }
        if Self.showsDemoNewSession || Self.showsDemoNewProject || Self.showsDemoProjects {
            let folders = ["/Projects/fieldnotes", "/Projects/atlas-api", "/Projects/tidewater"] + (Self.showsDemoNewProject ? ["/private/tmp/scratch", "/Projects/fieldnotes/.build"] : [])
            self.folders = folders
            features.append(RemoteLaunchOptions.feature)
            launchOptions = RemoteLaunchOptions(
                agents: [
                    RemoteLaunchAgent(id: "claude", name: "Claude", asset: "HarnessClaude", worktreeFolders: Array(folders.prefix(2))),
                    RemoteLaunchAgent(id: "codex", name: "Codex", asset: "HarnessCodex", worktreeFolders: Array(folders.prefix(1)), needsPrompt: true),
                ],
                defaultAgent: "claude",
                startsInWorktree: true
            )
        }
        let updated = Date.now.addingTimeInterval(-3600)
        inbox = RemoteInbox(
            pullRequests: [
                RemoteInboxItem(kind: .pullRequest, repository: "acme/fieldnotes", number: 142, title: "Keep the activity feed anchored when a new entry arrives", group: "Review Requested", isOpenable: true, updatedAt: updated, author: "mara", branch: "fix/anchor-feed", isDraft: false, checks: "passed"),
                RemoteInboxItem(kind: .pullRequest, repository: "acme/atlas-api", number: 67, title: "Sketch the offline cache", group: "Review Requested", isOpenable: false, updatedAt: updated, author: "jun", branch: "draft/offline-cache", isDraft: true, checks: "running"),
                RemoteInboxItem(kind: .pullRequest, repository: "acme/fieldnotes", number: 139, title: "Rank journal search by tag", group: "Mine", isOpenable: true, updatedAt: updated, author: "you", branch: "feature/rank-search", isDraft: false, checks: "failed"),
            ],
            issues: [
                RemoteInboxItem(kind: .issue, repository: "acme/fieldnotes", number: 377, title: "Export fails for entries with attachments", group: "Assigned to you", isOpenable: true, updatedAt: updated, author: "mara"),
                RemoteInboxItem(kind: .issue, repository: "acme/tidewater", number: 21, title: "Tide chart labels overlap", group: "Mentioned", isOpenable: true, updatedAt: updated, author: "jun"),
            ]
        )
        if let file = Self.demoSectionsFile {
            do {
                // swiftlint:disable:next blocking_io - DEBUG-only demo fixture
                groups = try JSONDecoder().decode([RemoteGroup].self, from: Data(contentsOf: URL(filePath: file)))
            } catch {
                print("Could not load demo sections from \(file): \(error)")
            }
            return
        }

        let now = Date.now
        let isAsking = UserDefaults.standard.bool(forKey: "snapshotDemoQuestions")
        let isApproving = UserDefaults.standard.bool(forKey: "snapshotDemoApproval")
        let isWaiting = isAsking || isApproving
        let isAntigravity = UserDefaults.standard.string(forKey: "snapshotDemoAgent") == "antigravity"
        let session = RemoteSession(id: "demo", title: "Refine the activity feed", folder: "/Projects/fieldnotes", branch: "main", lastActivity: now, status: isWaiting ? "waiting" : UserDefaults.standard.bool(forKey: "snapshotDemoBusy") ? "busy" : "idle", waitingFor: isWaiting ? "permission prompt" : nil, waitingSince: isWaiting ? now.addingTimeInterval(-45).timeIntervalSince1970 * 1000 : nil, isOpen: true, isLocked: false, agent: isAntigravity ? RemoteAgent(name: "Antigravity", asset: "HarnessAntigravity", canChangeSettings: false, canAttach: true, models: [RemoteModelOption(slug: "gemini-neon-high", title: "Gemini 4 Neon (High)"), RemoteModelOption(slug: "gemini-neon-low", title: "Gemini 4 Neon (Low)")]) : isAsking ? RemoteAgent(name: "Claude", asset: "HarnessClaude", canChangeSettings: true, canAttach: true, canRunBash: true, canAnswerWithText: true) : .legacyClaude)
        groups = Self.showsDemoList ? demoListGroups(session: session, now: now) : [RemoteGroup(id: "recent:active", title: "Active", sessions: [session])]
        entries[session.id] = [
            RemoteEntry(id: "prompt-1", kind: .prompt, text: "Find out why the activity feed jumps when a new entry arrives."),
            RemoteEntry(id: "reply-1", kind: .reply, text: "The feed rebuilds every row when a new entry arrives. Because the rows use their positions as identifiers, inserting at the top changes the identity of every visible row."),
            RemoteEntry(id: "prompt-2", kind: .prompt, text: "Use the entry IDs and preserve the reader’s position."),
            RemoteEntry(id: "reply-2", kind: .reply, text: "The feed now identifies rows by entry ID. When someone is reading older entries, it keeps the first visible row in place. At the top of the feed, new entries still appear automatically."),
            RemoteEntry(id: "prompt-3", kind: .prompt, text: "What should I verify before shipping?"),
            RemoteEntry(id: "reply-3", kind: .reply, text: """
            Start at the top of the activity feed and wait for a new entry. It should appear above the existing entries without a visible jump. Scroll down a few screens and repeat the check. The entry you were reading should stay in place, even when several updates arrive together.

            Then open a detail view and return to the feed. Check that you land on the same entry you left, including when the feed refreshed in the background. Try this once more with larger text, where a single entry can span most of the screen.

            Finally, reload the feed from an empty state and confirm that the first page appears at the top. If the entry you were reading has been deleted, the feed should restore the nearest remaining entry.
            """),
        ]
        #if DEBUG
        if let count = UserDefaults.standard.string(forKey: "snapshotDemoLongSession").flatMap(Int.init) {
            entries[session.id] = Self.longSessionFixture(count: count, now: now)
            SessionTiming.mark("entries set (\(count))")
        }
        #endif
        if UserDefaults.standard.bool(forKey: "snapshotDemoNotices") {
            entries[session.id]?.append(contentsOf: [
                RemoteEntry(id: "notice-task", kind: .toolResult, text: "Ledger export finished", name: "notice", command: "task", detail: "completed"),
                RemoteEntry(id: "notice-reply", kind: .reply, text: "The export finished and all 412 rows are in place."),
                RemoteEntry(id: "notice-peer", kind: .toolResult, text: "The totals match last month's report.", name: "notice", command: "peer", detail: "reviewer"),
                RemoteEntry(id: "notice-recap", kind: .toolResult, text: "Ledger export verified against last month: all 412 rows are present and the totals match the March report to the cent. The nightly job still needs a retry policy for the bucket upload, and the two invoices with a missing currency code were left out on purpose. Next step is to add the retry policy, rerun the export for April and compare the row counts again.", name: "notice", command: "recap"),
                RemoteEntry(id: "notice-warning", kind: .toolResult, text: "Context is 90% full", name: "notice", command: "warning"),
            ])
        }
        if UserDefaults.standard.bool(forKey: "snapshotDemoCode") {
            let path = String(repeating: "/Users/x/Projects/fieldnotes/git/refs/heads/browser-read-access", count: 3)
            let command = "cd /tmp && for i in 408 409 410 412 325; do gh issue close $i -R acme/fieldnotes -r completed; done; gh pr close 381 -R acme/fieldnotes; gh pr close 382 -R acme/fieldnotes; gh api -X DELETE repos/acme/fieldnotes/git/refs/heads/browser-read-access"
            let output = [408, 409, 410, 412, 325].map { "Closed issue #\($0)" } + [381, 382].map { "Closed pull request #\($0)" }
            entries[session.id]?.append(contentsOf: [
                RemoteEntry(id: "reply-code", kind: .reply, text: "```\n\(path)\n```"),
                RemoteEntry(id: "prompt-shell", kind: .prompt, text: command, name: "bash", command: command),
                RemoteEntry(id: "output-shell", kind: .toolResult, text: output.prefix(3).joined(separator: "\n"), name: "bash-output"),
                RemoteEntry(id: "prompt-shell-long", kind: .prompt, text: command, name: "bash", command: command),
                RemoteEntry(id: "output-shell-long", kind: .toolResult, text: output.joined(separator: "\n"), name: "bash-output"),
            ])
        }
        if UserDefaults.standard.bool(forKey: "snapshotDemoMentions") {
            let document = "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/Folder/Option Agreement 20260526.pdf"
            let mentions = [
                RemoteMention(token: "@\(document)", name: "Option Agreement 20260526.pdf", exists: true, isDirectory: false),
                RemoteMention(token: "@/Users/x/Screenshots/Screenshot 2026-05-26.png", name: "Screenshot 2026-05-26.png", exists: true, isDirectory: false),
                RemoteMention(token: "@./Reports", name: "Reports", exists: true, isDirectory: true),
                RemoteMention(token: "@./notes.md", name: "notes.md", exists: false, isDirectory: false),
            ]
            var prompt = RemoteEntry(id: "prompt-mentions", kind: .prompt, text: "\(mentions.map(\.token).joined(separator: " ")) reason I ask is that the option dates differ between these.")
            prompt.mentions = mentions
            entries[session.id]?.append(prompt)
        }
        if UserDefaults.standard.bool(forKey: "snapshotDemoImageOnly") {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160)).pngData { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
            }
            entries[session.id]?.append(RemoteEntry(id: "prompt-image", kind: .prompt, text: "[Image #1]", images: [image], imageNumbers: [1]))
        }
        if UserDefaults.standard.bool(forKey: "snapshotDemoImagePrompt") {
            let image = { (color: UIColor) in
                UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160)).pngData { context in
                    color.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 240, height: 160))
                }
            }
            entries[session.id]?.append(RemoteEntry(id: "prompt-images", kind: .prompt, text: "Please compare these screens and fix the spacing. [Image #12] [Image #13]", images: [image(.systemTeal), image(.systemIndigo)], imageNumbers: [12, 13]))
        }
        let agentTasks = UserDefaults.standard.bool(forKey: "snapshotDemoSubagent") ? [RemoteTask(id: "demo-agent", kind: RemoteTask.agent, title: "Audit the feed rows", started: now.addingTimeInterval(-95), agentType: "Explore", toolCount: 3, tokens: 18_400)] : []
        if !agentTasks.isEmpty {
            taskDetails["demo-agent"] = RemoteTaskDetail(calls: [RemoteToolCall(name: "Grep", summary: "ForEach in Sources/Feed"), RemoteToolCall(name: "Read", summary: "Sources/Feed/FeedRow.swift")], reply: "Rows are keyed by position.")
            subagentTranscripts["demo-agent"] = [
                RemoteEntry(id: "sub-prompt", kind: .prompt, text: "Audit how the feed rows are identified and report anything that depends on their position."),
                RemoteEntry(id: "sub-use-1", kind: .toolUse, text: "{\"pattern\":\"ForEach\"}", toolID: "t1", name: "Grep", detail: "ForEach in Sources/Feed"),
                RemoteEntry(id: "sub-result-1", kind: .toolResult, text: "Sources/Feed/EntryList.swift:42:    ForEach(entries.indices, id: \\.self) { index in", toolID: "t1"),
                RemoteEntry(id: "sub-use-2", kind: .toolUse, text: "{\"file_path\":\"Sources/Feed/FeedRow.swift\"}", toolID: "t2", name: "Read", filePath: "Sources/Feed/FeedRow.swift"),
                RemoteEntry(id: "sub-result-2", kind: .toolResult, text: "struct FeedRow: View { let index: Int }", toolID: "t2"),
                RemoteEntry(id: "sub-reply", kind: .reply, text: "Rows are identified by their index in EntryList.swift, so inserting an entry at the top gives every visible row a new identity. FeedRow also stores its index, which would need to become the entry ID."),
            ]
        }
        let tasks = UserDefaults.standard.bool(forKey: "snapshotDemoTasks") ? [
            RemoteTask(id: "bg-shell", kind: RemoteTask.shell, title: "Watch the build", started: now.addingTimeInterval(-340), command: "npm run watch"),
            RemoteTask(id: "bg-agent", kind: RemoteTask.agent, title: "Audit the import checks", started: now.addingTimeInterval(-95), agentType: "Explore", toolCount: 12, tokens: 31_400, call: RemoteToolCall(name: "Grep", summary: "validateImport")),
            RemoteTask(id: "bg-monitor", kind: RemoteTask.monitor, title: "Tail the deploy log", started: now.addingTimeInterval(-600)),
        ] : []
        if !tasks.isEmpty { features.append(RemoteTaskStopFeature.name) }
        if isAsking {
            let questions = #"{"questions":[{"header":"Format","question":"Which format should the export use?","multiSelect":false,"options":[{"label":"CSV","description":"Opens in any spreadsheet","preview":"id,name,plan\n1,Ada,Pro"},{"label":"JSON","description":"Keeps nested fields","preview":"{\n  \"id\": 1,\n  \"name\": \"Ada\"\n}"}]},{"header":"Fields","question":"Which fields should it include?","multiSelect":true,"options":[{"label":"Name","description":"The display name"},{"label":"Email","description":"The contact address"},{"label":"Plan","description":"The subscription tier"}]}]}"#
            entries[session.id]?.append(RemoteEntry(id: "tool-questions", kind: .toolUse, text: questions, toolID: "toolu_questions", name: "AskUserQuestion"))
            features += [RemoteQuestionsFeature.name, RemoteQuestionTextFeature.name]
        }
        if isApproving {
            entries[session.id]? += [
                RemoteEntry(id: "approval-prompt", kind: .prompt, text: "Add the plan column, then rebuild."),
                RemoteEntry(id: "approval-reply", kind: .reply, text: "I’ll add the column and have an agent review the docs."),
                RemoteEntry(id: "approval-read", kind: .toolUse, text: "{}", toolID: "read", name: "Read", filePath: "Sources/Export.swift"),
                RemoteEntry(id: "approval-read-result", kind: .toolResult, text: "struct Export {}", toolID: "read"),
                RemoteEntry(id: "approval-edit", kind: .toolUse, text: "{}", toolID: "edit", name: "Edit", filePath: "Sources/Export.swift"),
                RemoteEntry(id: "approval-edit-result", kind: .toolResult, text: "Updated", toolID: "edit"),
                RemoteEntry(id: "approval-agent", kind: .toolUse, text: #"{"subagent_type":"Explore"}"#, toolID: "bg-agent", name: "Agent", detail: "Audit the import checks"),
                RemoteEntry(id: "approval-build", kind: .toolUse, text: "{}", toolID: "build", name: "Bash", command: "rm -rf .build && swift build -c release 2>&1 | tail -20", detail: "Clean and rebuild in release mode"),
            ]
        }
        let mode = UserDefaults.standard.string(forKey: "snapshotDemoMode")
        if mode != nil { features += [RemotePermissionModeFeature.name, RemotePermissionModeFeature.menuName] }
        activity[session.id] = RemoteActivity(tasks: tasks + agentTasks, context: RemoteContext(model: isAntigravity ? "Gemini 4 Neon (High)" : "claude-opus-5-5", tokens: 48_000, window: 200_000, date: .now, compactions: 0, lastCompaction: nil, effort: "medium"), permissionMode: mode, permissionModes: mode.map { current in
            let order = ["default", "acceptEdits", "plan", "auto"]
            return order.firstIndex(of: current).map { Array(order[$0...] + order[..<$0]) } ?? [current]
        })
        let resets = Date.now.addingTimeInterval(3 * 3600)
        usage = PlanUsage(windows: [
            UsageWindow(id: "five_hour", title: "Session", length: 5 * 3600, used: 0.42, resetsAt: resets),
            UsageWindow(id: "seven_day", title: "Week", length: 7 * 86_400, used: 0.81, resetsAt: resets.addingTimeInterval(3 * 86_400)),
        ])
        codexUsage = CodexUsage(usage: PlanUsage(windows: [
            UsageWindow(id: "five_hour", title: "Session", length: 5 * 3600, used: 0.18, resetsAt: resets),
            UsageWindow(id: "seven_day", title: "Week", length: 7 * 86_400, used: 0.47, resetsAt: resets.addingTimeInterval(3 * 86_400)),
        ]), recordedAt: .now.addingTimeInterval(-2 * 3600))
        let sessionReset = resets.ISO8601Format()
        let weekReset = resets.addingTimeInterval(3 * 86_400).ISO8601Format()
        antigravityUsage = AntigravityUsage.parse("""
        Gemini Models\tFive Hour Limit Remaining\t69%\t\(sessionReset)
        Gemini Models\tWeekly Limit Remaining\t48%\t\(weekReset)
        Claude and GPT models\tFive Hour Limit Remaining\t86%\t\(sessionReset)
        Claude and GPT models\tWeekly Limit Remaining\t9%\t\(weekReset)
        """, at: now)
        if UserDefaults.standard.bool(forKey: "snapshotDemoSlashCommands") {
            slashCommands[session.id] = SlashCommand.claudeBuiltIns + [
                SlashCommand(RemoteSlashCommand(name: "/compare", summary: "Compare two revisions", source: "project", requiresArguments: false, argumentHint: "<revision>")),
                SlashCommand(RemoteSlashCommand(name: "/coverage", summary: "Generate a coverage report", source: "user", requiresArguments: false, argumentHint: nil)),
            ]
            draftTexts[session.id] = "/co"
        }
        if UserDefaults.standard.bool(forKey: "snapshotSearchJump") {
            searchJump = (session.id, RemoteSnippet(text: "…The feed rebuilds every row when a new entry arrives…", highlights: []))
        }
        seedDemoChanges(for: session.id)
        if !Self.showsDemoList { RemoteMacs.shared.openedSessionID = session.id }
        if let id = UserDefaults.standard.string(forKey: "snapshotContinueSession") {
            let activity = NSUserActivity(activityType: SessionHandoff.activityType)
            activity.userInfo = [SessionHandoff.sessionIDKey: id]
            RemoteMacs.shared.continueHandoff(activity)
        }
    }

    #if DEBUG
    func demoApply(_ message: RemoteServerMessage) { apply(message) }

    func demoDrop() { state = .reconnecting }

    func demoSend(_ text: String, to sessionID: String) {
        pending[sessionID, default: []].append(PendingPrompt(text: text, sentAt: .now, baseline: PendingPrompts.recordedCount(text: text, attachmentCount: 0, entries: promptEntries(in: sessionID))))
    }

    private static func longSessionFixture(count: Int, now: Date) -> [RemoteEntry] {
        let prose = "The feed keys every row by its **entry ID**, so inserting at the top no longer rebuilds the visible rows. See `FeedRow.swift` for the anchor logic and check the empty state too."
        return (0..<max(count / 5, 1)).flatMap { index -> [RemoteEntry] in
            let date = now.addingTimeInterval(Double(index - count) * 60)
            return [
                RemoteEntry(id: "p\(index)", kind: .prompt, text: "Turn \(index): check the feed after the last change and tell me what still jumps.", date: date),
                RemoteEntry(id: "u\(index)", kind: .toolUse, text: "", toolID: "t\(index)", name: "Bash", command: "swift test --filter FeedTests\(index)", date: date.addingTimeInterval(5)),
                RemoteEntry(id: "r\(index)", kind: .toolResult, text: "Test run with 12 tests passed", toolID: "t\(index)", name: "Bash", date: date.addingTimeInterval(9)),
                RemoteEntry(id: "m\(index)", kind: .reply, text: "The tests pass, so the jump comes from the row’s identity.", date: date.addingTimeInterval(12)),
                RemoteEntry(id: "e\(index)", kind: .toolUse, text: "", toolID: "e\(index)", name: "Edit", filePath: "/Projects/fieldnotes/Sources/Feed/FeedRow.swift", oldText: "let id = index", newText: "let id = entry.id", date: date.addingTimeInterval(20)),
                RemoteEntry(id: "a\(index)", kind: .reply, text: "\(prose)\n\n- First check\n- Second check\n\n```swift\nlet id = entry.id\n```", date: date.addingTimeInterval(40)),
            ]
        }
    }
    #endif

    private func seedDemoChanges(for sessionID: String) {
        let demo = [
            (RemoteChangedFile(path: "Sources/Feed/FeedRow.swift", oldPath: nil, status: "M", additions: 0, deletions: 0), false, """
            @@ -8,9 +8,12 @@
             struct FeedRow: View {
                 let entry: Entry
            -    @State private var isExpanded = false
            +    @Binding var isExpanded: Bool
            +    let anchor: Entry.ID?

                 var body: some View {
            -        Label(entry.title, systemImage: "doc")
            +        Label(entry.title, systemImage: "doc").id(entry.id)
            +            .accessibilityLabel("Entry \\(entry.title), posted \\(entry.posted.formatted(.relative(presentation: .named)))")
                         .lineLimit(isExpanded ? nil : 2)
                 }
             }
            @@ -40,6 +43,7 @@
                 private func rebuild() {
                     rows = entries.map { FeedRow(entry: $0) }
            +        scrollTarget = anchor
                 }
            """),
            (RemoteChangedFile(path: "Sources/Feed/EntryList.swift", oldPath: "Sources/Feed/ActivityList.swift", status: "R", additions: 0, deletions: 0), false, """
            @@ -1,5 +1,5 @@
            -struct ActivityList: View {
            +struct EntryList: View {
                 let entries: [Entry]
             }
            """),
            (RemoteChangedFile(path: "Sources/Feed/Entry+Anchor.swift", oldPath: nil, status: "A", additions: 0, deletions: 0), false, """
            @@ -0,0 +1,6 @@
            +extension Entry {
            +    func isAnchor(in list: [Entry]) -> Bool {
            +        list.first?.id == id
            +    }
            +}
            +
            """),
            (RemoteChangedFile(path: "Tests/FeedTests/AnchorTests.swift", oldPath: nil, status: "A", additions: 0, deletions: 0), true, """
            @@ -0,0 +1,3 @@
            +func testAnchorKeepsPosition() {
            +    XCTAssertTrue(Entry.sample.isAnchor(in: [Entry.sample]))
            +}
            """),
        ]
        let files = demo.map { file, _, text -> (RemoteChangedFile, Bool, RemoteFileDiff) in
            let diff = Self.demoDiff(text)
            return (RemoteChangedFile(path: file.path, oldPath: file.oldPath, status: file.status, additions: diff.lines.count { $0.kind == .added }, deletions: diff.lines.count { $0.kind == .removed }), demo.first { $0.0.path == file.path }?.1 ?? false, diff)
        }
        let empty = RemoteChangedFile(path: "scratch/9", oldPath: nil, status: "A", additions: 0, deletions: 0)
        let edited = [
            RemoteChangedFile(path: "/Users/demo/notes/anchor-plan.md", oldPath: nil, status: "M", additions: nil, deletions: nil),
            RemoteChangedFile(path: "/Users/demo/.config/fieldnotes/feed.json", oldPath: nil, status: "M", additions: nil, deletions: nil),
        ]
        let sessionPullRequests = [
            RemoteSessionPullRequest(repository: "acme/fieldnotes", number: 142, title: "Keep the activity feed anchored when a new entry arrives", state: "Open", url: URL(string: "https://example.invalid/fieldnotes/pull/142") ?? URL(filePath: "/"), checks: "failed"),
            RemoteSessionPullRequest(repository: "acme/fieldnotes", number: 139, title: "Rank journal search by tag", state: "Merged", url: URL(string: "https://example.invalid/fieldnotes/pull/139") ?? URL(filePath: "/"), checks: "passed"),
        ]
        changes[sessionID] = .loaded(RemoteChanges(branch: "fix/restore-feed-position", base: "origin/main", uncommitted: [empty] + files.filter { !$0.1 }.map(\.0), committed: files.filter(\.1).map(\.0), isTruncated: false, edited: edited, pullRequests: sessionPullRequests))
        diffs[ChangeKey(sessionID: sessionID, path: empty.path, source: .uncommitted)] = .loaded(RemoteFileDiff(lines: [], isBinary: false, isTruncated: false))
        for (file, isCommitted, diff) in files {
            diffs[ChangeKey(sessionID: sessionID, path: file.path, source: isCommitted ? .committed : .uncommitted)] = .loaded(diff)
        }
        diffs[ChangeKey(sessionID: sessionID, path: edited[0].path, source: .edited)] = .loaded(Self.demoFile("# Anchor plan\n\nKeep the feed anchored on the newest entry.\nRows are keyed by entry ID, never by position."))
        diffs[ChangeKey(sessionID: sessionID, path: edited[1].path, source: .edited)] = .loaded(Self.demoFile("{\n  \"anchor\": \"newest\",\n  \"pageSize\": 40\n}"))
        let pullRequestFiles = files.map(\.0)
        let detail = Self.demoPullRequest(files: pullRequestFiles)
        for number in [nil, 142] where !UserDefaults.standard.bool(forKey: "snapshotPullRequestLoading") {
            let key = PullRequestKey(sessionID: sessionID, number: number)
            pullRequests[key] = .loaded(detail)
            self.pullRequestFiles[key] = .loaded(files: pullRequestFiles, total: pullRequestFiles.count)
            pullRequestCommits[key] = .loaded([
                RemotePullRequestCommit(sha: "3fa91c2", subject: "Anchor the feed to the newest entry", date: .now.addingTimeInterval(-2 * 86_400)),
                RemotePullRequestCommit(sha: "b7d04e8", subject: "Key feed rows by entry ID", date: .now.addingTimeInterval(-30 * 3600)),
                RemotePullRequestCommit(sha: "09c5ae1", subject: "Add anchor tests", date: .now.addingTimeInterval(-3 * 3600)),
            ])
            for (file, _, diff) in files { diffs[ChangeKey(sessionID: sessionID, path: file.path, source: .pullRequest(number))] = .loaded(diff) }
        }
    }

    private static func demoFile(_ text: String) -> RemoteFileDiff {
        RemoteFileDiff(lines: text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { RemoteDiffLine(kind: .context, old: $0 + 1, new: $0 + 1, text: String($1)) }, isBinary: false, isTruncated: false)
    }

    private static func demoPullRequest(files: [RemoteChangedFile]) -> RemotePullRequestDetail {
        let body = "The activity feed rebuilt every row when a new entry arrived, so the scroll position jumped.\n\n## What changed\n- Rows are keyed by entry ID instead of their position.\n- The list scrolls to the anchor entry after a rebuild.\n- Added tests for the anchor rules.\n\n## Notes\nThe old behaviour is still available by setting the anchor to none in the feed settings, in case a reader prefers the newest entry to push the list down."
        return RemotePullRequestDetail(
            number: 142, title: "Keep the activity feed anchored when a new entry arrives", state: "Open", url: URL(string: "https://example.invalid/fieldnotes/pull/142") ?? URL(filePath: "/"),
            repository: "acme/fieldnotes", head: "fix/anchor-feed", base: "main", checks: "failed", checksPassed: 4, checksFailed: 1, checksRunning: 1, reviewDecision: "CHANGES_REQUESTED", unresolvedThreads: 2,
            additions: files.reduce(0) { $0 + ($1.additions ?? 0) }, deletions: files.reduce(0) { $0 + ($1.deletions ?? 0) }, changedFiles: files.count, commits: 3,
            author: "mara", createdAt: .now.addingTimeInterval(-2 * 86_400), body: body,
            reviewers: [RemotePullRequestReviewer(login: "jun", state: "APPROVED"), RemotePullRequestReviewer(login: "lee", state: "CHANGES_REQUESTED"), RemotePullRequestReviewer(login: "sam", state: "requested")],
            checkItems: [
                RemotePullRequestCheck(name: "Unit tests", outcome: "failed", seconds: 184),
                RemotePullRequestCheck(name: "Lint", outcome: "running"),
                RemotePullRequestCheck(name: "Build iOS", outcome: "passed", seconds: 412),
                RemotePullRequestCheck(name: "Build macOS", outcome: "passed", seconds: 367),
                RemotePullRequestCheck(name: "Type check", outcome: "passed", seconds: 48),
                RemotePullRequestCheck(name: "Docs", outcome: "passed", seconds: 22),
                RemotePullRequestCheck(name: "Release notes", outcome: "skipped"),
            ]
        )
    }

    private static func demoDiff(_ text: String) -> RemoteFileDiff {
        var old = 0
        var new = 0
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> RemoteDiffLine in
            if line.hasPrefix("@@") {
                let numbers = line.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                old = max(numbers[0], 1) - (numbers[1] == 0 ? 1 : 0)
                new = max(numbers[2], 1) - (numbers[3] == 0 ? 1 : 0)
                return RemoteDiffLine(kind: .hunk, old: nil, new: nil, text: String(line))
            }
            let body = String(line.dropFirst())
            if line.hasPrefix("+") {
                new += 1
                return RemoteDiffLine(kind: .added, old: nil, new: new, text: body)
            }
            if line.hasPrefix("-") {
                old += 1
                return RemoteDiffLine(kind: .removed, old: old, new: nil, text: body)
            }
            old += 1
            new += 1
            return RemoteDiffLine(kind: .context, old: old, new: new, text: body)
        }
        return RemoteFileDiff(lines: lines, isBinary: false, isTruncated: false)
    }

    private func demoListGroups(session: RemoteSession, now: Date) -> [RemoteGroup] {
        guard let pullRequests = URL(string: "https://example.invalid") else { return [] }

        let fieldnotes = session.folder
        let harborLog = "/Projects/harbor-log"
        let tidewater = "/Projects/tidewater"
        let atlasAPI = "/Projects/atlas-api"
        let yesterday = Calendar.current.startOfDay(for: now).addingTimeInterval(-12 * 3600)
        let waitingSince = now.addingTimeInterval(-46)
        let waiting = [
            RemoteSession(id: "demo-waiting", title: "Repair the import checks", folder: fieldnotes, branch: "fix/import-checks", lastActivity: waitingSince, status: "waiting", waitingFor: "permission", waitingSince: waitingSince.timeIntervalSince1970, isOpen: true, isLocked: false, pullRequest: RemotePullRequest(number: 142, state: "Open", url: pullRequests.appending(path: "fieldnotes/pull/142"), checks: "failed")),
        ]
        let working = [
            RemoteSession(id: "demo-harbor", title: "Coordinate the harbor release", folder: "/Projects/harbor", branch: nil, lastActivity: now.addingTimeInterval(-60), status: "busy", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, turnStartedAt: now.addingTimeInterval(-60), line: "Handing the berth numbers to a delegate"),
            RemoteSession(id: "demo-busy-index", title: "Rebuild the index", folder: atlasAPI, branch: "fix/rebuild-index", lastActivity: now.addingTimeInterval(-4), status: "busy", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, turnStartedAt: now.addingTimeInterval(-4), waitingChildren: 1),
            RemoteSession(id: "demo-busy-charts", title: "Update the tide charts", folder: tidewater, branch: "feature/tide-charts", lastActivity: now.addingTimeInterval(-3 * 60), status: "busy", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, pullRequest: RemotePullRequest(number: 93, state: "Open", url: pullRequests.appending(path: "tidewater/pull/93"), checks: "running"), turnStartedAt: now.addingTimeInterval(-3 * 60)),
        ]
        let unread = [
            RemoteSession(id: "demo-unread-feed", title: "Keep the feed anchored", folder: fieldnotes, branch: "feature/anchor-the-activity-feed-scroll-position-for-large-text", lastActivity: now.addingTimeInterval(-9 * 60), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, pullRequest: RemotePullRequest(number: 139, state: "Open", url: pullRequests.appending(path: "fieldnotes/pull/139"), checks: "passed"), isUnread: true),
            RemoteSession(id: "demo-unread-routes", title: "Review route naming", folder: atlasAPI, branch: "feature/route-names", lastActivity: now.addingTimeInterval(-12 * 60), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, isUnread: true, isFlagged: true),
        ]
        let pinned = [
            RemoteSession(id: "demo-pinned", title: "Add a printable harbor log", folder: harborLog, branch: "feature/print-log", lastActivity: now.addingTimeInterval(-18 * 60), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, pullRequest: RemotePullRequest(number: 28, state: "Merged", url: pullRequests.appending(path: "harbor-log/pull/28")), isPinned: true, question: "Should each day start on a new page?", line: "Should each day start on a new page?"),
        ]
        let today = [
            RemoteSession(id: "demo-starting", title: "New Session", folder: harborLog, branch: nil, lastActivity: now, status: nil, waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false),
            session,
            RemoteSession(id: "demo-shell", title: "Export the tide archive", folder: tidewater, branch: "main", lastActivity: now.addingTimeInterval(-6 * 60), status: "shell", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false),
            RemoteSession(id: "demo-locked", title: "Reconcile vessel records", folder: harborLog, branch: "fix/vessel-records", lastActivity: now.addingTimeInterval(-21 * 60), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: true),
            RemoteSession(id: "demo-draft", title: "Sketch the offline cache", folder: atlasAPI, branch: "draft/offline-cache", lastActivity: now.addingTimeInterval(-28 * 60), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, pullRequest: RemotePullRequest(number: 67, state: "Draft", url: pullRequests.appending(path: "atlas-api/pull/67"))),
            RemoteSession(id: "demo-closed", title: "Retire the old height table", folder: tidewater, branch: "cleanup/height-table", lastActivity: now.addingTimeInterval(-39 * 60), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, pullRequest: RemotePullRequest(number: 83, state: "Closed", url: pullRequests.appending(path: "tidewater/pull/83"))),
            RemoteSession(id: "demo-long-title", title: "Investigate why the activity feed loses its place when a reader returns from an entry after the first page refreshes in the background", folder: fieldnotes, branch: "fix/restore-feed-position", lastActivity: now.addingTimeInterval(-55 * 60), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false),
        ]
        let previous = [
            RemoteSession(id: "demo-yesterday-search", title: "Tune the journal search", folder: fieldnotes, branch: "feature/rank-search-results-by-matching-journal-entry-and-tag", lastActivity: yesterday.addingTimeInterval(6 * 3600), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false),
            RemoteSession(id: "demo-yesterday-watch", title: "Watch the manifest importer", folder: harborLog, branch: "feature/import-manifests", lastActivity: yesterday.addingTimeInterval(2 * 3600), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false, pullRequestWatch: PullRequestWatch(number: 31, since: yesterday)),
            RemoteSession(id: "demo-yesterday-tides", title: "Check the tide station map", folder: tidewater, branch: "main", lastActivity: yesterday, status: "idle", waitingFor: nil, waitingSince: nil, isOpen: true, isLocked: false),
        ]
        let older = [
            RemoteSession(id: "demo-older-pagination", title: "Document pagination limits", folder: atlasAPI, branch: "docs/pagination", lastActivity: now.addingTimeInterval(-9 * 86_400), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false),
            RemoteSession(id: "demo-older-fixtures", title: "Refresh the harbor fixtures", folder: harborLog, branch: "main", lastActivity: now.addingTimeInterval(-16 * 86_400), status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false),
        ]
        let snoozed = [
            RemoteSession(id: "demo-snoozed", title: "Plan the schema migration", folder: atlasAPI, branch: "feature/schema-migration", lastActivity: now.addingTimeInterval(-3 * 3600), status: "idle", waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false),
        ]
        let done = [
            RemoteSession(id: "demo-done", title: "Ship the harbor log export", folder: harborLog, branch: "feature/export", lastActivity: yesterday, status: nil, waitingFor: nil, waitingSince: nil, isOpen: false, isLocked: false, pullRequest: RemotePullRequest(number: 25, state: "Merged", url: pullRequests.appending(path: "harbor-log/pull/25")), isFlagged: true),
        ]
        return [
            RemoteGroup(id: "active", title: "Active", sessions: waiting + (Self.showsDemoProjects ? working : Array(working.dropFirst()))),
            RemoteGroup(id: "unread", title: "Unread", sessions: unread),
            RemoteGroup(id: "pinned", title: "Pinned", sessions: pinned),
            RemoteGroup(id: "recent:today", title: "Today", sessions: today, isCollapsed: false, visibleCount: 6),
            RemoteGroup(id: "recent:yesterday", title: "Yesterday", sessions: previous, isCollapsed: false),
            RemoteGroup(id: "recent:older", title: "Older", sessions: older, isCollapsed: true),
            RemoteGroup(id: RemoteTriageFeature.snoozedGroupID, title: "Snoozed", sessions: snoozed, isCollapsed: false),
            RemoteGroup(id: RemoteTriageFeature.doneGroupID, title: "Done", sessions: done, isCollapsed: false),
        ]
    }
    #endif

    func retryNow() {
        log.info("retry now, state \(String(describing: self.state)), task \(self.task == nil ? "none" : "open")")
        guard state == .reconnecting, task == nil else { return }

        retry?.cancel()
        resume()
    }

    func refresh() async {
        let before = sessionsReceived
        let deadline = ContinuousClock.now + .seconds(5)
        send(.refresh)
        loadUsage()
        while sessionsReceived == before, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func suspend() {
        guard state == .connected || state == .reconnecting else { return }

        log.info("suspending")
        failures = 0
        retry?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        accessRequests = []
        browserTabs = [:]
        state = .reconnecting
    }

    private func enablePush() {
        Task {
            guard await (try? UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return }

            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func sendPushToken() {
        guard features.contains(RemotePushFeature.name), let pushToken = RemoteMacs.shared.pushToken else { return }

        send(.pushToken(token: pushToken, isSandbox: Self.isSandboxBuild))
        sendPushPreferences()
    }

    func sendPushPreferences() {
        guard features.contains(RemotePushPreferencesFeature.name), let pushToken = RemoteMacs.shared.pushToken else { return }

        let muted = RemotePushPreferencesFeature.kinds.filter { UserDefaults.standard.object(forKey: "notify.\($0)") as? Bool == false }
        send(.pushPreferences(token: pushToken, muted: muted))
    }

    #if DEBUG
    static let isSandboxBuild = true
    #else
    static let isSandboxBuild = false
    #endif

    func disconnect() {
        retry?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        lastSent = nil
        pending = [:]
        pendingAttachments = [:]
        entries = [:]
        transcriptResets = [:]
        earlierStart = [:]
        loadingEarlier = []
        tailStart = [:]
        prependedCount = [:]
        queued = [:]
        subscribedSessionID = nil
        groups = []
        accessRequests = []
        browserTabs = [:]
        usage = nil
        codexUsage = nil
        antigravityUsage = nil
        state = .disconnected(nil)
    }

    func subscribe(to sessionID: String) {
        if let subscribedSessionID, subscribedSessionID != sessionID {
            reconcilePending(in: subscribedSessionID, queued: [])
        }
        subscribedSessionID = sessionID
        openTiming = (sessionID, .now, false)
        log.notice("open \(sessionID, privacy: .public) tapped, state \(String(describing: self.state), privacy: .public), socket \(self.task == nil ? "none" : "open", privacy: .public)")
        let isSent = send(.subscribe(sessionID: sessionID))
        log.notice("open \(sessionID, privacy: .public) request \(isSent ? "sent" : "deferred until connected", privacy: .public)")
    }

    /// Stops the transcript when a session of another Mac is opened.
    func unsubscribe() {
        guard let open = subscribedSessionID else { return }

        reconcilePending(in: open, queued: [])
        subscribedSessionID = nil
        send(.subscribe(sessionID: ""))
    }

    func rendered(_ sessionID: String, turns: Int) {
        guard let timing = openTiming, timing.sessionID == sessionID, timing.hasResponse else { return }

        openTiming = nil
        log.notice("open \(sessionID, privacy: .public) first rows rendered, \(turns) turns, \(Int((ContinuousClock.now - timing.tappedAt) / .milliseconds(1))) ms after tap")
    }

    func requestTaskDetail(_ taskID: String, in sessionID: String) {
        guard features.contains(RemoteTaskDetail.feature) else { return }

        send(.taskDetail(sessionID: sessionID, taskID: taskID))
    }

    func requestSubagentTranscript(_ taskID: String, in sessionID: String) {
        guard features.contains(RemoteSubagentTranscriptFeature.name) else { return }

        send(.subagentTranscript(sessionID: sessionID, taskID: taskID))
    }

    func stopTask(_ taskID: String, in sessionID: String) {
        guard features.contains(RemoteTaskStopFeature.name) else { return }

        send(.stopTask(sessionID: sessionID, taskID: taskID))
    }

    func loadPullRequest(_ key: PullRequestKey) {
        let current = groups.lazy.flatMap(\.sessions).first { $0.id == key.sessionID }?.pullRequest?.number
        if key.number == nil, let current, case let .loaded(detail) = pullRequests[key], detail.number != current {
            pullRequests[key] = nil
            pullRequestFiles[key] = nil
            pullRequestCommits[key] = nil
        }
        send(.pullRequest(sessionID: key.sessionID, number: key.number))
    }

    func loadPullRequestFiles(_ key: PullRequestKey, offset: Int = 0) {
        guard features.contains(RemotePullRequestDiffFeature.name) else { return }

        send(.pullRequestFiles(sessionID: key.sessionID, number: key.number, offset: offset))
    }

    func loadPullRequestCommits(_ key: PullRequestKey) {
        guard features.contains(RemotePullRequestDiffFeature.name) else { return }

        send(.pullRequestCommits(sessionID: key.sessionID, number: key.number))
    }

    func unlinkPullRequest(_ url: URL, from sessionID: String) {
        guard features.contains(RemotePullRequestUnlinkFeature.name), send(.unlinkPullRequest(sessionID: sessionID, url: url)) else { return }

        if changes[sessionID] != nil { loadChanges(of: sessionID) }
    }

    func answer(_ request: RemoteAccessRequest, isAllowed: Bool) {
        guard send(.accessDecision(id: request.id, isAllowed: isAllowed)) else { return }

        accessRequests.removeAll { $0.id == request.id }
    }

    func loadBrowserTabs(sessionID: String) {
        guard features.contains(RemoteBrowserHandoffFeature.name) else { return }

        send(.browserTabs(sessionID: sessionID))
    }

    func signInOnPhone(sessionID: String, tab: RemoteBrowserTab) {
        guard let url = URL(string: tab.url) else { return }

        signIn = BrowserSignIn(sessionID: sessionID, tabID: tab.id, url: url, title: tab.title)
    }

    func signInOnPhone(_ request: RemoteAccessRequest) {
        guard features.contains(RemoteBrowserHandoffFeature.name), let sessionID = request.sessionID, let url = request.url.flatMap(URL.init(string:)) else { return }

        signIn = BrowserSignIn(sessionID: sessionID, tabID: nil, url: url, title: request.title)
    }

    func sendCookies(_ cookies: [RemoteCookie], hosts: [String], from signIn: BrowserSignIn) {
        send(.browserCookies(sessionID: signIn.sessionID, tabID: signIn.tabID, hosts: hosts, cookies: cookies))
    }

    func reportBlocked(_ reason: String) {
        if let lastBlocked, lastBlocked.sessionID == subscribedSessionID, lastBlocked.reason == reason, Date.now.timeIntervalSince(lastBlocked.date) < 60 { return }

        lastBlocked = (subscribedSessionID, reason, .now)
        log.error("blocked \(self.subscribedSessionID ?? "-", privacy: .public) \(reason, privacy: .public)")
        unsentBlocked = unsentBlocked.suffix(99) + [(subscribedSessionID, reason, .now)]
        sendBlocked()
    }

    private func sendBlocked() {
        guard state == .connected else { return }

        if features.contains(RemoteBlockedFeature.name) {
            for blocked in unsentBlocked { send(.blocked(sessionID: blocked.sessionID, reason: blocked.reason, date: blocked.date)) }
        }
        unsentBlocked = []
    }

    private func loadAccessRequests() {
        guard features.contains(RemoteAccessFeature.name) else { return }

        send(.accessRequests)
    }

    func loadUsage() {
        if features.contains(RemoteUsageFeature.name) { send(.usage) }
        if features.contains(RemoteCodexUsageFeature.name) { send(.codexUsage) }
        if features.contains(RemoteAntigravityUsageFeature.name) { send(.antigravityUsage) }
    }

    func loadChanges(of sessionID: String) {
        changesRequestedAt[sessionID] = .now
        log.notice("changes \(sessionID, privacy: .public) requested, state \(String(describing: self.state), privacy: .public)")
        send(.changes(sessionID: sessionID))
    }

    func loadLaunchOptions() {
        guard features.contains(RemoteLaunchOptions.feature) else { return }

        send(.launchOptions)
    }

    func loadInbox() {
        guard features.contains(RemoteInbox.feature) else { return }

        send(.inbox)
    }

    func loadItemScopes() {
        guard features.contains(RemoteItemFeature.name) else { return }

        send(.itemScopes)
    }

    func loadItems(scope: String, state: String, text: String, after: String? = nil) {
        guard features.contains(RemoteItemFeature.name) else { return }

        var list = itemList.flatMap { $0.scope == scope && $0.state == state && $0.text == text ? $0 : nil } ?? ItemList(scope: scope, state: state, text: text)
        list.phase = .loading
        list.requestedAfter = after
        itemList = list
        if !send(.itemList(scope: scope, state: state, text: text, after: after)) { itemList?.phase = .failed }
    }

    func loadItemPage(repository: String, number: Int) {
        guard features.contains(RemoteItemFeature.name) else { return }

        let key = ItemKey(repository: repository, number: number)
        if itemPages[key] == nil || itemPages[key] == .failed { itemPages[key] = .loading }
        if !send(.itemPage(repository: repository, number: number)), itemPages[key] == .loading { itemPages[key] = .failed }
    }

    func performItemAction(_ action: RemoteItemAction, repository: String, number: Int) {
        guard features.contains(RemoteItemFeature.name) else { return }

        let key = ItemKey(repository: repository, number: number)
        guard itemActions[key] != .sending else { return }

        itemActions[key] = .sending
        guard send(.itemAction(repository: repository, number: number, action: action)) else {
            itemActions[key] = .failed
            notice = "Berth Remote isn’t connected to your Mac"
            return
        }
    }

    func loadSlashCommands(for sessionID: String) {
        guard features.contains(RemoteSlashCommand.feature), !requestedSlashCommands.contains(sessionID), send(.commands(sessionID: sessionID)) else { return }

        requestedSlashCommands.insert(sessionID)
    }

    private func store(_ chunk: [RemoteEntry], isContinuation: Bool, tailOffset: Int?, in sessionID: String) -> String {
        let held = prependedCount[sessionID] ?? 0
        let keepsEarlier = !isContinuation && held > 0 && tailStart[sessionID] == tailOffset ?? 0
        let current = entries[sessionID] ?? []
        if !isContinuation {
            loadingEarlier.remove(sessionID)
            if !keepsEarlier {
                tailStart[sessionID] = tailOffset ?? 0
                prependedCount[sessionID] = 0
                earlierStart[sessionID] = tailOffset
            }
        }
        if isContinuation {
            entries[sessionID] = current + chunk
            return "continuation"
        }
        if entries[sessionID] != nil, current.dropFirst(keepsEarlier ? held : 0) == chunk[...] { return "identical" }

        entries[sessionID] = (keepsEarlier ? Array(current.prefix(held)) : []) + chunk
        transcriptResets[sessionID, default: 0] += 1
        return "replace"
    }

    func showEarlier(in sessionID: String) {
        guard features.contains(RemoteHistoryFeature.name), let before = earlierStart[sessionID], !loadingEarlier.contains(sessionID), send(.earlier(sessionID: sessionID, before: before)) else { return }

        loadingEarlier.insert(sessionID)
    }

    func loadFiles(matching query: String, for sessionID: String) {
        guard features.contains(RemoteFileMentionsFeature.name) else { return }

        requestedFileQueries[sessionID] = query
        send(.files(sessionID: sessionID, query: query))
    }

    func loadImage(_ id: String, variant: RemoteImageVariant) {
        let key = ImageKey(id: id, variant: variant)
        guard images[key] == nil, features.contains(RemoteImagesFeature.name), let subscribedSessionID else { return }

        images[key] = .loading
        if !send(.image(sessionID: subscribedSessionID, id: id, variant: variant)) { images[key] = nil }
    }

    func toolOutput(_ toolID: String) -> ToolOutputLoad? {
        subscribedSessionID.flatMap { toolOutputs[ToolOutputKey(sessionID: $0, toolID: toolID)] }
    }

    func loadToolOutput(_ toolID: String) {
        guard features.contains(RemoteToolOutputFeature.name), let subscribedSessionID else { return }

        let key = ToolOutputKey(sessionID: subscribedSessionID, toolID: toolID)
        guard toolOutputs[key] == nil || toolOutputs[key] == .failed else { return }

        toolOutputs[key] = .loading
        if !send(.toolOutput(sessionID: subscribedSessionID, toolID: toolID)) { toolOutputs[key] = nil }
    }

    func loadDiff(_ key: ChangeKey) {
        switch key.source {
        case .uncommitted: send(.changeDiff(sessionID: key.sessionID, path: key.path, isCommitted: false))
        case .committed: send(.changeDiff(sessionID: key.sessionID, path: key.path, isCommitted: true))
        case let .pullRequest(number): send(.pullRequestDiff(sessionID: key.sessionID, number: number, path: key.path))
        case .edited: send(.editedFile(sessionID: key.sessionID, path: key.path))
        }
    }

    func press(_ keys: [RemoteKey], in session: RemoteSession) async {
        await answer(keys.map(RemoteQuestion.Step.key), in: session)
    }

    func answer(_ steps: [RemoteQuestion.Step], in session: RemoteSession) async {
        for step in steps {
            let message: RemoteClientMessage = switch step {
            case let .key(key): .key(sessionID: session.id, key: key, waitingFor: session.waitingFor, waitingSince: session.waitingSince)
            case let .text(text): .answerText(sessionID: session.id, text: text, waitingFor: session.waitingFor, waitingSince: session.waitingSince)
            }
            guard send(message) else { return }

            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    @discardableResult
    func send(_ message: RemoteClientMessage) -> Bool {
        #if DEBUG
        if Self.isDemo, let reply = demoItemReply(to: message) {
            apply(reply)
            return true
        }
        if Self.isDemo, answerDemoProject(message) { return true }
        if Self.isDemo, case .setting = message, UserDefaults.standard.bool(forKey: "snapshotDemoRefuseModel") {
            notice = "The Mac refused the change"
            return true
        }
        #endif
        guard let task, state == .connected, let data = try? JSONEncoder().encode(message) else { return false }

        Task { try? await task.send(.string(String(decoding: data, as: UTF8.self))) }
        return true
    }

    /// Returns why the Mac didn't do it.
    func askAboutProject(_ message: (_ request: UUID) -> RemoteClientMessage) async -> String? {
        let request = UUID()
        guard send(message(request)) else { return "Reconnect to \(mac.name) and try again." }

        return await withCheckedContinuation { continuation in
            projectRequests[request] = continuation
            Task {
                try? await Task.sleep(for: .seconds(45))
                projectRequests.removeValue(forKey: request)?.resume(returning: "\(mac.name) didn’t answer. Check the projects before you try again.")
            }
        }
    }

    func sendDraft(to sessionID: String) -> Bool {
        let text = draftTexts[sessionID, default: ""]
        let attachments = draftAttachments[sessionID, default: []].enumerated().sorted { lhs, rhs in
            let positions = [lhs, rhs].map { $0.element.number.flatMap { text.range(of: "[Image #\($0)]")?.lowerBound } }
            guard let first = positions[0] else { return positions[1] == nil ? lhs.offset < rhs.offset : true }
            guard let second = positions[1] else { return false }

            return first < second
        }.map(\.element)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return false }

        draftTexts[sessionID] = nil
        draftAttachments[sessionID] = nil
        return sendPrompt(text, attachments: attachments, to: sessionID)
    }

    func retryPrompt(_ prompt: PendingPrompt, in sessionID: String) {
        guard state == .connected, let index = pending[sessionID]?.firstIndex(where: { $0.sentAt == prompt.sentAt && $0.isFailed }) else { return }

        let attachments = pendingAttachments[sessionID]?[prompt.sentAt] ?? []
        pendingAttachments[sessionID]?[prompt.sentAt] = nil
        _ = sendPrompt(prompt.text, attachments: attachments, to: sessionID, replacing: index)
    }

    func dismissPrompt(_ prompt: PendingPrompt, in sessionID: String) {
        pending[sessionID]?.removeAll { $0.sentAt == prompt.sentAt && $0.isFailed }
        reconcilePending(in: sessionID)
    }

    private func sendPrompt(_ text: String, attachments: [Attachment], to sessionID: String, replacing index: Int? = nil) -> Bool {
        let entries = promptEntries(in: sessionID)
        let baseline = PendingPrompts.recordedCount(text: text, attachmentCount: attachments.count, entries: entries)
        let promptBaseline = entries.count { $0.name != "bash" }
        let date = Date.now
        let prompt = PendingPrompt(text: text, sentAt: date, attachmentCount: attachments.count, baseline: baseline, promptBaseline: promptBaseline, isFailed: state != .connected || task == nil)
        pendingAttachments[sessionID, default: [:]][date] = attachments
        if let index {
            pending[sessionID]?[index] = prompt
        } else if prompt.isFailed || text.split(whereSeparator: \.isWhitespace).first?.lowercased() != "/clear" {
            pending[sessionID, default: []].append(prompt)
        }
        guard let task, !prompt.isFailed else { return false }

        lastSent = (sessionID, date)
        let message = RemoteClientMessage.prompt(sessionID: sessionID, text: text, attachments: attachments.isEmpty ? nil : attachments.map(\.id))
        Task { [weak self] in
            do {
                try await task.send(.string(String(decoding: JSONEncoder().encode(message), as: UTF8.self)))
            } catch {
                self?.failPrompt(sentAt: date, in: sessionID)
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(PendingPrompts.grace + 1))
            self?.reconcilePending(in: sessionID)
        }
        return true
    }

    private func failPrompt(sentAt: Date, in sessionID: String) {
        guard let index = pending[sessionID]?.firstIndex(where: { $0.sentAt == sentAt }) else { return }

        pending[sessionID]?[index].isFailed = true
    }

    private func reconcilePending(in sessionID: String, queued: [String]? = nil, dequeued: [String] = []) {
        guard let prompts = pending[sessionID] else { return }

        let kept = PendingPrompts.reconcile(prompts, entries: promptEntries(in: sessionID), queued: queued ?? self.queued[sessionID] ?? [], dequeued: dequeued, now: .now)
        pendingAttachments[sessionID] = kept.isEmpty ? nil : pendingAttachments[sessionID]?.filter { date, _ in kept.contains { $0.sentAt == date } }
        if kept.isEmpty || kept != prompts { pending[sessionID] = kept.isEmpty ? nil : kept }
    }

    /// Codex and Antigravity name a project's session at its first message. Until then it has the id of its tab.
    private func continueSession(_ old: String, as new: String) {
        if let draft = draftTexts.removeValue(forKey: old) { draftTexts[new] = draft }
        if let attachments = draftAttachments.removeValue(forKey: old) { draftAttachments[new] = attachments }
        if entries[old]?.isEmpty != false, let prompts = pending.removeValue(forKey: old) {
            pending[new] = prompts
            pendingAttachments[new] = pendingAttachments.removeValue(forKey: old)
            reconcilePending(in: new)
        }
        if subscribedSessionID == old { RemoteMacs.shared.opened(new, on: self) }
    }

    private func promptEntries(in sessionID: String) -> [RemoteEntry] {
        (entries[sessionID] ?? []).compactMap { entry in
            guard entry.kind == .prompt else { return nil }
            guard let images = entry.images, !images.isEmpty, entry.text.firstMatch(of: PromptTextPart.imageToken) == nil else { return entry }

            let tokens = (entry.imageNumbers ?? Array(1...images.count)).map { "[Image #\($0)]" }.joined(separator: " ")
            return RemoteEntry(id: entry.id, kind: .prompt, text: "\(tokens) \(entry.text)", name: entry.name, date: entry.date)
        }
    }

    func upload(_ data: Data, id: String, name: String) async {
        uploads[id] = .uploading
        guard let task, state == .connected, features.contains(RemoteUpload.feature) else {
            uploads[id] = .failed("Not connected to Berth")
            return
        }

        do {
            for offset in stride(from: 0, to: max(data.count, 1), by: RemoteUpload.chunkBytes) {
                let end = min(offset + RemoteUpload.chunkBytes, data.count)
                let message = RemoteClientMessage.upload(id: id, name: name, offset: offset, chunk: data.subdata(in: offset..<end), isLast: end == data.count)
                try await task.send(.string(String(decoding: JSONEncoder().encode(message), as: UTF8.self)))
            }
        } catch {
            uploads[id] = .failed("The upload was interrupted")
        }
    }

    func deleteToken() {
        SecItemDelete(Self.tokenQuery(of: mac) as CFDictionary)
    }

    private func save(token: String) -> Bool {
        deleteToken()
        let item = Self.tokenQuery(of: mac).merging([kSecValueData as String: Data(token.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private func open(token: String) {
        connectStartedAt = .now
        log.notice("connect started, \(self.failures) earlier failures, state \(String(describing: self.state), privacy: .public)")
        retry?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        let task = URLSession.shared.webSocketTask(with: mac.url)
        task.maximumMessageSize = 16 << 20
        self.task = task
        task.resume()
        Task { await run(task, token: token) }
        Task { await watch(task) }
    }

    // A Mac that sleeps or loses its network never closes the socket. Only an unanswered ping shows it.
    private func watch(_ task: URLSessionWebSocketTask) async {
        while self.task === task {
            let sent = ContinuousClock.now
            task.sendPing { [weak self] error in
                guard error == nil else { return }

                Task { @MainActor in self?.lastPong = .now }
            }
            try? await Task.sleep(for: .seconds(20))
            if self.task === task, lastPong < sent { task.cancel(with: .abnormalClosure, reason: nil) }
        }
    }

    private func run(_ task: URLSessionWebSocketTask, token: String) async {
        do {
            while true {
                guard case let .string(text) = try await task.receive() else { continue }
                guard self.task === task else { return }

                let message = try JSONDecoder().decode(RemoteServerMessage.self, from: Data(text.utf8))
                guard case let .challenge(nonce) = message else {
                    apply(message)
                    continue
                }

                let hmac = Data(HMAC<SHA256>.authenticationCode(for: nonce, using: SymmetricKey(data: Data(token.utf8))))
                try await task.send(.string(String(decoding: JSONEncoder().encode(RemoteClientMessage.auth(hmac: hmac)), as: UTF8.self)))
            }
        } catch {
            guard self.task === task else { return }

            log.notice("closed, code \(task.closeCode.rawValue), \(error.localizedDescription)")
            self.task = nil
            accessRequests = []
            browserTabs = [:]
            if task.closeCode == .policyViolation {
                state = .disconnected("Berth rejected the token.")
                return
            }
            if state == .connecting {
                state = .disconnected("Couldn’t connect. Check the address.")
                return
            }

            reportBlocked("Connection lost, \(error.localizedDescription)")
            state = .reconnecting
            RemoteMacs.shared.connectionLost()
            let delay = [1, 2, 3][min(failures, 2)]
            failures += 1
            log.notice("retrying in \(delay) s")
            retry = Task {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }

                resume()
            }
        }
    }

    private func applyItems(_ message: RemoteServerMessage) {
        switch message {
        case let .itemScopes(scopes):
            itemScopes = scopes

        case let .itemList(scope, state, text, after, page):
            guard var list = itemList, list.scope == scope, list.state == state, list.text == text, list.requestedAfter == after, list.phase == .loading else { return }

            if let page {
                let known = Set(list.items.map(\.id))
                list.items = after == nil ? page.items : list.items + page.items.filter { !known.contains($0.id) }
                list.endCursor = page.endCursor
                list.openCount = page.openCount
                list.closedCount = page.closedCount
                list.phase = .loaded
            } else {
                list.phase = .failed
            }
            itemList = list

        case let .itemPage(repository, number, page):
            let key = ItemKey(repository: repository, number: number)
            guard itemPages[key] != nil else { return }

            if let page {
                itemPages[key] = .loaded(page)
            } else if itemPages[key] == .loading {
                itemPages[key] = .failed
            }

        case let .itemActionResult(repository, number, error, page):
            let key = ItemKey(repository: repository, number: number)
            guard itemActions[key] == .sending else { return }

            itemActions[key] = error == nil ? nil : .failed
            if let page { itemPages[key] = .loaded(page) }
            if let error { notice = error }

        default:
            return
        }
    }

    // swiftlint:disable:next cyclomatic_complexity
    private func apply(_ message: RemoteServerMessage) {
        if let failure = message.failure { reportBlocked(failure) }
        switch message {
        case let .projectResult(request, error):
            projectRequests.removeValue(forKey: request)?.resume(returning: error)

        case let .sessions(groups, folders, features, projects):
            let previousProjects = self.projects
            self.projects = projects ?? []
            let previousFeatures = self.features
            sessionsReceived += 1
            self.groups = groups
            self.folders = folders
            self.features = features ?? []
            RemoteMacs.shared.sessionsChanged(of: self)
            for project in self.projects {
                guard let new = project.sessionID, let old = previousProjects.first(where: { $0.id == project.id })?.sessionID, old != new else { continue }

                continueSession(old, as: new)
            }
            if !self.features.contains(RemoteUsageFeature.name) { usage = nil }
            if !self.features.contains(RemoteCodexUsageFeature.name) { codexUsage = nil }
            if !self.features.contains(RemoteAntigravityUsageFeature.name) { antigravityUsage = nil }
            guard state != .connected else {
                let usageFeatures = [RemoteUsageFeature.name, RemoteCodexUsageFeature.name, RemoteAntigravityUsageFeature.name]
                if usageFeatures.contains(where: { self.features.contains($0) && !previousFeatures.contains($0) }) {
                    loadUsage()
                }
                if self.features.contains(RemotePushFeature.name), !previousFeatures.contains(RemotePushFeature.name) { enablePush() }
                if !previousFeatures.contains(RemoteAccessFeature.name) { loadAccessRequests() }
                return
            }

            state = .connected
            log.notice("connected \(Int((ContinuousClock.now - self.connectStartedAt) / .milliseconds(1))) ms after connect started, \(groups.count) groups")
            failures = 0
            loadUsage()
            loadAccessRequests()
            RemoteMacs.shared.liveActivities.resendTokens()
            sendBlocked()
            if self.features.contains(RemoteSessionUpdate.feature) { send(.sessionUpdates) }
            if self.features.contains(RemotePushFeature.name) { enablePush() }
            moveMacs = []
            if self.features.contains(RemoteMoveMac.feature) { send(.moveMacs) }
            RemoteMacs.shared.moving = RemoteMacs.shared.moving.filter { $0.value.asked !== self }
            loadingEarlier = []
            if let subscribedSessionID {
                log.notice("open \(subscribedSessionID, privacy: .public) request sent after connecting, \(self.openTiming.map { Int((ContinuousClock.now - $0.tappedAt) / .milliseconds(1)) } ?? 0) ms after tap")
                send(.subscribe(sessionID: subscribedSessionID))
            }

        case let .sessionUpdate(update, folders):
            apply(.sessions(groups: update.applied(to: groups), folders: folders ?? self.folders, features: features, projects: projects))

        case let .transcript(sessionID, chunk, isContinuation, queued, dequeued, activity, tailOffset):
            if let timing = openTiming, timing.sessionID == sessionID, !timing.hasResponse {
                openTiming?.hasResponse = true
                log.notice("open \(sessionID, privacy: .public) response received, \(chunk.count) entries, \(Int((ContinuousClock.now - timing.tappedAt) / .milliseconds(1))) ms after tap")
            }
            let entriesBefore = entries[sessionID]?.count ?? 0
            let mode = store(chunk, isContinuation: isContinuation, tailOffset: tailOffset, in: sessionID)
            self.queued[sessionID] = queued ?? []
            self.activity[sessionID] = activity
            reconcilePending(in: sessionID, dequeued: dequeued ?? [])
            let turnCount = Turn.turns(from: entries[sessionID] ?? []).count
            log.notice("transcript \(mode, privacy: .public) \(sessionID, privacy: .public), chunk \(chunk.count), entries \(entriesBefore) to \(self.entries[sessionID]?.count ?? 0), turns \(turnCount), queued \(self.queued[sessionID]?.count ?? 0), pending \(self.pending[sessionID]?.count ?? 0)")
            if dequeued?.isEmpty == false {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(PendingPrompts.grace + 1))
                    self?.reconcilePending(in: sessionID)
                }
            }

        case let .opened(sessionID):
            RemoteMacs.shared.opened(sessionID, on: self)

        case let .moveMacs(macs):
            moveMacs = macs

        case let .sessionMoved(from, to, error):
            if let error { notice = error }
            RemoteMacs.shared.finishMove(of: from, as: to)

        case let .accessRequests(requests):
            accessRequests = requests

        case let .browserTabs(sessionID, tabs):
            browserTabs[sessionID] = tabs

        case let .browserCookiesApplied(_, applied, _):
            notice = applied > 0 ? Self.signInSent : "The Mac didn’t accept any sign-in cookies."

        case let .notice(message):
            notice = message
            if let lastSent, Date.now.timeIntervalSince(lastSent.date) < 5 {
                failPrompt(sentAt: lastSent.date, in: lastSent.sessionID)
            }
            lastSent = nil

        case let .taskDetail(_, taskID, detail):
            taskDetails[taskID] = detail

        case let .subagentTranscript(_, taskID, entries):
            subagentTranscripts[taskID] = entries ?? []

        case let .uploaded(id, error, _):
            uploads[id] = error.map(UploadState.failed) ?? .done

        case let .pullRequest(sessionID, number, detail):
            pullRequests[PullRequestKey(sessionID: sessionID, number: number)] = detail.map(PullRequestLoad.loaded) ?? .failed

        case let .pullRequestFiles(sessionID, number, page):
            let key = PullRequestKey(sessionID: sessionID, number: number)
            guard let page else {
                pullRequestFiles[key] = .failed
                return
            }

            let earlier: [RemoteChangedFile] = if case let .loaded(files, _) = pullRequestFiles[key] { Array(files.prefix(page.offset)) } else { [] }
            pullRequestFiles[key] = .loaded(files: earlier + page.files, total: page.total)

        case let .pullRequestDiff(sessionID, number, path, diff):
            diffs[ChangeKey(sessionID: sessionID, path: path, source: .pullRequest(number))] = diff.map(DiffLoad.loaded) ?? .failed

        case let .pullRequestCommits(sessionID, number, commits):
            pullRequestCommits[PullRequestKey(sessionID: sessionID, number: number)] = commits.map(PullRequestCommitsLoad.loaded) ?? .failed

        case let .editedFile(sessionID, path, diff):
            diffs[ChangeKey(sessionID: sessionID, path: path, source: .edited)] = diff.map(DiffLoad.loaded) ?? .failed

        case let .searchResults(query, hits, isIndexing):
            transcriptSearch = (query, hits, isIndexing)

        case let .changes(sessionID, changes):
            self.changes[sessionID] = changes.map(ChangesLoad.loaded) ?? .failed
            log.notice("changes \(sessionID, privacy: .public) received, \(self.changesRequestedAt[sessionID].map { Int((ContinuousClock.now - $0) / .milliseconds(1)) } ?? 0) ms after request")

        case let .toolOutput(sessionID, toolID, output):
            toolOutputs[ToolOutputKey(sessionID: sessionID, toolID: toolID)] = output.map(ToolOutputLoad.loaded) ?? .failed

        case let .image(_, id, variant, data):
            images[ImageKey(id: id, variant: variant)] = data.map(ImageLoad.loaded) ?? .failed

        case let .changeDiff(sessionID, path, isCommitted, diff):
            diffs[ChangeKey(sessionID: sessionID, path: path, source: isCommitted ? .committed : .uncommitted)] = diff.map(DiffLoad.loaded) ?? .failed

        case let .usage(usage):
            if features.contains(RemoteUsageFeature.name) { self.usage = usage }

        case let .commands(sessionID, commands):
            slashCommands[sessionID] = commands.map { SlashCommand($0) }

        case let .files(sessionID, query, paths):
            guard requestedFileQueries[sessionID] == query else { break }

            fileMatches[sessionID] = paths

        case let .earlier(sessionID, before, chunk, start):
            loadingEarlier.remove(sessionID)
            guard earlierStart[sessionID] == before, start != before else { break }

            let known = Set((entries[sessionID] ?? []).map(\.id))
            let fresh = chunk.filter { !known.contains($0.id) }
            entries[sessionID] = fresh + (entries[sessionID] ?? [])
            prependedCount[sessionID, default: 0] += fresh.count
            earlierStart[sessionID] = start

        case let .launchOptions(options):
            launchOptions = options

        case let .inbox(inbox):
            self.inbox = inbox

        case .itemScopes, .itemList, .itemPage, .itemActionResult:
            applyItems(message)

        case let .codexUsage(usage):
            if features.contains(RemoteCodexUsageFeature.name) { codexUsage = usage }

        case let .antigravityUsage(usage):
            if features.contains(RemoteAntigravityUsageFeature.name) { antigravityUsage = usage }

        case .challenge:
            return
        }
    }
}

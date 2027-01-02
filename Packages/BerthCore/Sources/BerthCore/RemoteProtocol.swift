import Foundation

public struct RemoteApprovalKeys: Codable, Sendable, Hashable {
    public let approve: RemoteKey
    public let always: RemoteKey?
    public let deny: RemoteKey
}

public struct RemoteModelOption: Codable, Sendable, Hashable {
    public let slug: String
    public let title: String

    public init(slug: String, title: String) {
        self.slug = slug
        self.title = title
    }
}

public struct RemoteAgent: Codable, Sendable, Hashable {
    public let name: String
    public let asset: String
    public let canChangeSettings: Bool
    public let canAttach: Bool
    public let canRunBash: Bool?
    public let canAnswerWithText: Bool?
    public let approvalKeys: RemoteApprovalKeys?
    public let models: [RemoteModelOption]?

    private enum CodingKeys: String, CodingKey {
        case name, canChangeSettings, canAttach, canRunBash, canAnswerWithText, approvalKeys, models
        case asset = "glyph"
    }

    public init(name: String, asset: String, canChangeSettings: Bool, canAttach: Bool, canRunBash: Bool? = nil, canAnswerWithText: Bool? = nil, approvalKeys: RemoteApprovalKeys? = nil, models: [RemoteModelOption]? = nil) {
        self.name = name
        self.asset = asset
        self.canChangeSettings = canChangeSettings
        self.canAttach = canAttach
        self.canRunBash = canRunBash
        self.canAnswerWithText = canAnswerWithText
        self.approvalKeys = approvalKeys
        self.models = models
    }
}

public enum WaitingReason {
    public static let permissionPrompt = "permission prompt"
    // Claude Code 2.1.346 writes input needed for AskUserQuestion, where 2.1.341 wrote permission prompt
    public static let inputNeeded: Set = ["input needed", startQuestion]
    // Berth's own reason while Claude asks something before it starts. Escape would end Claude, so it isn't offered
    public static let startQuestion = "needs input"

    public static func isAnswerable(_ waitingFor: String?, tool: String?) -> Bool {
        guard let waitingFor else { return false }

        if waitingFor == permissionPrompt { return true }

        return inputNeeded.contains(waitingFor) && (tool == "AskUserQuestion" || tool == "ExitPlanMode")
    }
}

public struct RemoteSession: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let folder: String
    public let branch: String?
    public let lastActivity: Date
    public let status: String?
    public let waitingFor: String?
    public let waitingSince: Double?
    public let isOpen: Bool
    public let isLocked: Bool
    public let lastPrompt: Date?
    public let pullRequest: RemotePullRequest?
    public let isUnread: Bool?
    public let turnStartedAt: Date?
    public let agent: RemoteAgent?
    public let pullRequestWatch: PullRequestWatch?
    public let isPinned: Bool?
    public let isFlagged: Bool?
    public let isCompacting: Bool?
    public let parentID: String?
    public let waitingChildren: Int?
    public let turnError: String?
    public let question: String?
    public let line: String?

    public init(id: String, title: String, folder: String, branch: String?, lastActivity: Date, status: String?, waitingFor: String?, waitingSince: Double?, isOpen: Bool, isLocked: Bool, lastPrompt: Date? = nil, pullRequest: RemotePullRequest? = nil, isUnread: Bool? = nil, turnStartedAt: Date? = nil, agent: RemoteAgent? = nil, pullRequestWatch: PullRequestWatch? = nil, isPinned: Bool? = nil, isFlagged: Bool? = nil, isCompacting: Bool? = nil, parentID: String? = nil, waitingChildren: Int? = nil, turnError: String? = nil, question: String? = nil, line: String? = nil) {
        self.id = id
        self.title = title
        self.folder = folder
        self.branch = branch
        self.lastActivity = lastActivity
        self.status = status
        self.waitingFor = waitingFor
        self.waitingSince = waitingSince
        self.isOpen = isOpen
        self.isLocked = isLocked
        self.lastPrompt = lastPrompt
        self.pullRequest = pullRequest
        self.isUnread = isUnread
        self.turnStartedAt = turnStartedAt
        self.agent = agent
        self.pullRequestWatch = pullRequestWatch
        self.isPinned = isPinned
        self.isFlagged = isFlagged
        self.isCompacting = isCompacting
        self.parentID = parentID
        self.waitingChildren = waitingChildren
        self.turnError = turnError
        self.question = question
        self.line = line
    }

    public nonisolated var needsYouReason: String? { turnError ?? question }
}

public struct PullRequestWatch: Codable, Sendable, Hashable {
    public let number: Int?
    public let repository: String?
    public let since: Date

    public init(number: Int?, repository: String? = nil, since: Date) {
        self.number = number
        self.repository = repository
        self.since = since
    }

    public var expiresAt: Date { since.addingTimeInterval(7 * 86_400) }

    public var title: String {
        number.map { "Watching #\($0)" } ?? "Watching PR"
    }
}

public struct RemotePullRequest: Codable, Sendable, Hashable {
    public let number: Int
    public let state: String
    public let url: URL
    public let checks: String?

    public init(number: Int, state: String, url: URL, checks: String? = nil) {
        self.number = number
        self.state = state
        self.url = url
        self.checks = checks
    }
}

public struct RemotePullRequestDetail: Codable, Sendable, Hashable {
    public let number: Int
    public let title: String
    public let state: String
    public let url: URL
    public let repository: String?
    public let head: String?
    public let base: String?
    public let checks: String?
    public let checksPassed: Int?
    public let checksFailed: Int?
    public let checksRunning: Int?
    public let reviewDecision: String?
    public let unresolvedThreads: Int?
    public let additions: Int?
    public let deletions: Int?
    public let changedFiles: Int?
    public let commits: Int?
    public let author: String?
    public let createdAt: Date?
    public let body: String?
    public let reviewers: [RemotePullRequestReviewer]?
    public let checkItems: [RemotePullRequestCheck]?

    public init(number: Int, title: String, state: String, url: URL, repository: String?, head: String?, base: String?, checks: String?, checksPassed: Int?, checksFailed: Int?, checksRunning: Int?, reviewDecision: String?, unresolvedThreads: Int?, additions: Int?, deletions: Int?, changedFiles: Int?, commits: Int?, author: String? = nil, createdAt: Date? = nil, body: String? = nil, reviewers: [RemotePullRequestReviewer]? = nil, checkItems: [RemotePullRequestCheck]? = nil) {
        self.number = number
        self.title = title
        self.state = state
        self.url = url
        self.repository = repository
        self.head = head
        self.base = base
        self.checks = checks
        self.checksPassed = checksPassed
        self.checksFailed = checksFailed
        self.checksRunning = checksRunning
        self.reviewDecision = reviewDecision
        self.unresolvedThreads = unresolvedThreads
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.commits = commits
        self.author = author
        self.createdAt = createdAt
        self.body = body
        self.reviewers = reviewers
        self.checkItems = checkItems
    }
}

public struct RemotePullRequestReviewer: Codable, Sendable, Hashable {
    public let login: String
    public let state: String

    public init(login: String, state: String) {
        self.login = login
        self.state = state
    }
}

public struct RemotePullRequestCheck: Codable, Sendable, Hashable {
    public let name: String
    public let outcome: String
    public let seconds: Double?

    public init(name: String, outcome: String, seconds: Double? = nil) {
        self.name = name
        self.outcome = outcome
        self.seconds = seconds
    }
}

public struct RemotePullRequestCommit: Codable, Sendable, Hashable, Identifiable {
    public let sha: String
    public let subject: String
    public let date: Date

    public var id: String { sha }

    public init(sha: String, subject: String, date: Date) {
        self.sha = sha
        self.subject = subject
        self.date = date
    }
}

public struct RemotePullRequestFiles: Codable, Sendable, Hashable {
    public let files: [RemoteChangedFile]
    public let offset: Int
    public let total: Int

    public init(files: [RemoteChangedFile], offset: Int, total: Int) {
        self.files = files
        self.offset = offset
        self.total = total
    }
}

public struct ProjectTask: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        case todo, doing, blocked, done
    }

    public let id: String
    public let state: State
    public let title: String
    public var pullRequests: [RemotePullRequest]?

    public init(id: String, state: State, title: String, pullRequests: [RemotePullRequest]? = nil) {
        self.id = id
        self.state = state
        self.title = title
        self.pullRequests = pullRequests
    }
}

public struct RemoteProject: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let sessionID: String?
    public let decisions: [String]
    public let tasks: [ProjectTask]
    public let waiting: Bool
    public let folder: String?
    public let agent: String?

    public init(id: UUID, name: String, sessionID: String?, decisions: [String], tasks: [ProjectTask], waiting: Bool, folder: String? = nil, agent: String? = nil) {
        self.id = id
        self.name = name
        self.sessionID = sessionID
        self.decisions = decisions
        self.tasks = tasks
        self.waiting = waiting
        self.folder = folder
        self.agent = agent
    }
}

public nonisolated enum RemoteProjectFeature {
    public static let name = "projects"
    /// The Mac answers `openProject` and starts the session of a project as soon as it is created.
    public static let openName = "projectOpening"

    /// The folders that hold several known ones, those holding most first, then the known ones and the folders that hold one. Leaves out temporary and hidden folders.
    public static func suggestedFolders(from known: [String]) -> [String] {
        var seen = Set<String>()
        let lasting = known.filter { path in
            let names = MachinePath.unwrapped(path).split(separator: "/")
            return !["private", "tmp", "var"].contains(names.first) && !names.contains { $0.hasPrefix(".") } && seen.insert(path).inserted
        }
        let parents = lasting.map { ($0 as NSString).deletingLastPathComponent }.filter { !["", "/", "/Users"].contains(MachinePath.unwrapped($0)) }
        let counts = Dictionary(parents.map { ($0, 1) }, uniquingKeysWith: +)
        let shared = parents.filter { counts[$0, default: 0] > 1 }.sorted { counts[$0, default: 0] > counts[$1, default: 0] }
        seen = []
        return (shared + lasting + parents).filter { seen.insert($0).inserted }
    }
}

public struct RemoteGroup: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let sessions: [RemoteSession]
    public let isCollapsed: Bool?
    public let visibleCount: Int?

    public init(id: String, title: String, sessions: [RemoteSession], isCollapsed: Bool? = nil, visibleCount: Int? = nil) {
        self.id = id
        self.title = title
        self.sessions = sessions
        self.isCollapsed = isCollapsed
        self.visibleCount = visibleCount
    }
}

public struct RemoteSessionUpdate: Codable, Sendable, Hashable {
    public static let feature = "sessionUpdates"

    private struct Group: Codable, Hashable {
        let id: String
        let title: String
        let sessionIDs: [String]?
        let isCollapsed: Bool?
        let visibleCount: Int?
    }

    private let groups: [Group]
    private let changed: [RemoteSession]

    public init(from old: [RemoteGroup], to new: [RemoteGroup]) {
        let known = Dictionary(old.flatMap(\.sessions).map { ($0.id, $0) }) { first, _ in first }
        let order = Dictionary(old.map { ($0.id, $0.sessions.map(\.id)) }) { first, _ in first }
        changed = new.flatMap(\.sessions).filter { known[$0.id] != $0 }
        groups = new.map { group in
            let ids = group.sessions.map(\.id)
            return Group(id: group.id, title: group.title, sessionIDs: order[group.id] == ids ? nil : ids, isCollapsed: group.isCollapsed, visibleCount: group.visibleCount)
        }
    }

    public func applied(to old: [RemoteGroup]) -> [RemoteGroup] {
        let sessions = Dictionary((changed + old.flatMap(\.sessions)).map { ($0.id, $0) }) { first, _ in first }
        let order = Dictionary(old.map { ($0.id, $0.sessions.map(\.id)) }) { first, _ in first }
        return groups.map { group in
            RemoteGroup(id: group.id, title: group.title, sessions: (group.sessionIDs ?? order[group.id] ?? []).compactMap { sessions[$0] }, isCollapsed: group.isCollapsed, visibleCount: group.visibleCount)
        }
    }
}

public struct RemoteMention: Codable, Sendable, Hashable {
    public let token: String
    public let name: String
    public let exists: Bool
    public let isDirectory: Bool

    public init(token: String, name: String, exists: Bool, isDirectory: Bool) {
        self.token = token
        self.name = name
        self.exists = exists
        self.isDirectory = isDirectory
    }
}

public struct RemoteEntry: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case prompt, reply, toolUse, toolResult
    }

    public static let delegateResultName = "delegate-result"

    public let id: String
    public let kind: Kind
    public var text: String
    public let toolID: String?
    public let name: String?
    public let command: String?
    public let filePath: String?
    public let oldText: String?
    public let newText: String?
    public let isError: Bool
    public let date: Date?
    public let detail: String?
    public let images: [Data]?
    public let imageNumbers: [Int]?
    public var imageRefs: [RemoteImageRef]?
    public var mentions: [RemoteMention]?
    public var shellOutput: String?
    public var shellError: String?
    public var parentID: String?
    public var fullLength: Int?
    public var lineCount: Int?
    public var hunks: [RemoteHunk]?
    public var issueCount: Int?
    public var recordID: String?

    public init(id: String, kind: Kind, text: String, toolID: String? = nil, name: String? = nil, command: String? = nil, filePath: String? = nil, oldText: String? = nil, newText: String? = nil, isError: Bool = false, date: Date? = nil, detail: String? = nil, images: [Data]? = nil, imageNumbers: [Int]? = nil, imageRefs: [RemoteImageRef]? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.toolID = toolID
        self.name = name
        self.command = command
        self.filePath = filePath
        self.oldText = oldText
        self.newText = newText
        self.isError = isError
        self.date = date
        self.detail = detail
        self.images = images
        self.imageNumbers = imageNumbers
        self.imageRefs = imageRefs
    }
}

public struct RemoteHunk: Codable, Sendable, Hashable {
    public let oldStart: Int
    public let newStart: Int
    public let lines: [String]

    public init(oldStart: Int, newStart: Int, lines: [String]) {
        self.oldStart = oldStart
        self.newStart = newStart
        self.lines = lines
    }
}

public struct RemoteToolOutput: Codable, Sendable, Hashable {
    public var text: String?
    public var oldText: String?
    public var newText: String?

    public init(text: String? = nil, oldText: String? = nil, newText: String? = nil) {
        self.text = text
        self.oldText = oldText
        self.newText = newText
    }
}

public nonisolated enum RemoteToolOutputFeature {
    public static let name = "toolOutput"
    public static let maxFieldCharacters = 200_000
}

public extension String {
    // Lines as a reader counts them: a trailing newline does not start another one
    var physicalLineCount: Int {
        isEmpty ? 0 : split(separator: "\n", omittingEmptySubsequences: false).count - (hasSuffix("\n") ? 1 : 0)
    }
}

public extension RemoteEntry {
    // text and newText are cut to the transcript cap; fullLength and lineCount describe what was cut
    var totalLineCount: Int { lineCount ?? (newText ?? text).physicalLineCount }

    var hiddenCharacters: Int { fullLength.map { max(0, $0 - (newText ?? text).count) } ?? 0 }

    mutating func markCut(full: String, limit: Int) {
        // JSONSerialization returns bridged strings, which count and split many times slower than native ones
        var full = full
        full.makeContiguousUTF8()
        let count = full.count
        guard count > limit else { return }

        fullLength = count
        lineCount = full.physicalLineCount
    }
}

public struct RemoteImageRef: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let bytes: Int

    public init(id: String, bytes: Int) {
        self.id = id
        self.bytes = bytes
    }
}

public enum RemoteImageVariant: String, Codable, Sendable {
    case thumbnail, full
}

public nonisolated enum RemoteImagesFeature {
    public static let name = "images"
    public static let maxSourceBytes = 20 << 20
    public static let maxReplyBytes = 700_000
}

public struct RemoteApproval: Codable, Sendable, Hashable {
    public let call: RemoteEntry
    public let waitingSince: Double?

    public init(call: RemoteEntry, waitingSince: Double?) {
        self.call = call
        self.waitingSince = waitingSince
    }
}

public struct RemoteActivity: Codable, Sendable, Hashable {
    public let tasks: [RemoteTask]
    public let context: RemoteContext?
    public let approval: RemoteApproval?
    public let permissionMode: String?
    public let permissionModes: [String]?

    public init(tasks: [RemoteTask], context: RemoteContext?, approval: RemoteApproval? = nil, permissionMode: String? = nil, permissionModes: [String]? = nil) {
        self.tasks = tasks
        self.context = context
        self.approval = approval
        self.permissionMode = permissionMode
        self.permissionModes = permissionModes
    }

    public func adding(_ extra: [RemoteTask], approval dialog: RemoteApproval? = nil) -> Self {
        Self(tasks: tasks + extra, context: context, approval: approval ?? dialog, permissionMode: permissionMode, permissionModes: permissionModes)
    }
}

public struct RemoteTask: Codable, Sendable, Hashable, Identifiable {
    public static let agent = "agent"
    public static let shell = "shell"
    public static let monitor = "monitor"
    public static let terminal = "terminal"

    public let id: String
    public let kind: String
    public let title: String
    public let started: Date
    public let command: String?
    public let agentType: String?
    public let toolCount: Int?
    public let tokens: Int?
    public let call: RemoteToolCall?
    public let toolUseID: String?

    public init(id: String, kind: String, title: String, started: Date, command: String? = nil, agentType: String? = nil, toolCount: Int? = nil, tokens: Int? = nil, call: RemoteToolCall? = nil, toolUseID: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.started = started
        self.command = command
        self.agentType = agentType
        self.toolCount = toolCount
        self.tokens = tokens
        self.call = call
        self.toolUseID = toolUseID
    }
}

public extension RemoteTask {
    var symbol: String {
        kind == Self.agent ? "person.2" : kind == Self.monitor ? "eye" : kind == Self.terminal ? "apple.terminal" : "terminal"
    }

    var kindName: String {
        kind == Self.agent ? "Agent" : kind == Self.shell ? "Shell" : kind == Self.monitor ? "Monitor" : kind == Self.terminal ? "Terminal" : "Task"
    }

    static func summary(of tasks: [Self]) -> String {
        let counts = [([agent], "agent", "agents"), ([shell], "shell", "shells"), ([monitor], "monitor", "monitors"), ([terminal], "terminal", "terminals")]
            .compactMap { kinds, one, many -> String? in
                let count = tasks.count { kinds.contains($0.kind) }
                return count == 0 ? nil : "\(count) \(count == 1 ? one : many)"
            }
        return counts.isEmpty ? "\(tasks.count) running" : counts.formatted(.list(type: .and))
    }
}

public struct RemoteToolCall: Codable, Sendable, Hashable {
    public let name: String
    public let summary: String
    public let date: Date?

    public init(name: String, summary: String, date: Date? = nil) {
        self.name = name
        self.summary = summary
        self.date = date
    }

    public var phrase: String {
        let verbs = ["Grep": "Searching for", "Glob": "Finding", "Read": "Reading", "Edit": "Editing", "Write": "Writing", "Bash": "Running", "WebFetch": "Fetching", "WebSearch": "Searching the web for"]
        return [verbs[name] ?? name, summary].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public struct RemoteTaskDetail: Codable, Sendable, Hashable {
    public static let feature = "taskDetail"

    public let output: String?
    public let calls: [RemoteToolCall]?
    public let reply: String?

    public init(output: String? = nil, calls: [RemoteToolCall]? = nil, reply: String? = nil) {
        self.output = output
        self.calls = calls
        self.reply = reply
    }
}

public nonisolated enum RemoteSubagentTranscriptFeature {
    public static let name = "subagentTranscript"
    public static let byteBudget = 8 << 20

    public static func fitting(_ entries: [RemoteEntry]) -> [RemoteEntry] {
        var used = 0
        let kept = entries.reversed().prefix { entry in
            used += entry.text.utf8.count + (entry.images ?? []).reduce(0) { $0 + $1.count }
            return used <= byteBudget
        }
        return kept.reversed()
    }
}

public nonisolated enum RemoteTaskStopFeature {
    public static let name = "taskStop"
}

public nonisolated enum SessionHandoff {
    public static let activityType = "dev.gustaf.berth.session"
    public static let sessionIDKey = "sessionID"

    public static func sessionID(in activity: NSUserActivity) -> String? {
        guard activity.activityType == activityType, let id = activity.userInfo?[sessionIDKey] as? String, !id.isEmpty else { return nil }

        return id
    }
}

public struct RemoteContext: Codable, Sendable, Hashable {
    public let model: String
    public let tokens: Int?
    public let window: Int?
    public let date: Date
    public let compactions: Int
    public let lastCompaction: Date?
    public let effort: String?
    public var costUSD: Double?
    public var linesAdded: Int?
    public var linesRemoved: Int?
    public var isCostPartial: Bool?

    public init(model: String, tokens: Int?, window: Int?, date: Date, compactions: Int, lastCompaction: Date?, effort: String? = nil) {
        self.model = model
        self.tokens = tokens
        self.window = window
        self.date = date
        self.compactions = compactions
        self.lastCompaction = lastCompaction
        self.effort = effort
    }
}

public nonisolated enum RemoteSessionSettingsFeature {
    public static let name = "sessionSettings"
}

public enum ModelChoice: String, Codable, Sendable, CaseIterable {
    case `default`, opus, fable, sonnet, haiku

    public var title: String {
        self == .default ? "Default" : rawValue.capitalized
    }

    public init?(modelID: String) {
        guard let family = Self.allCases.first(where: { $0 != .default && modelID.localizedStandardContains($0.rawValue) }) else { return nil }

        self = family
    }
}

public enum EffortLevel: String, Codable, Sendable, CaseIterable {
    case low, medium, high, xhigh, max

    public var title: String {
        self == .xhigh ? "Extra High" : rawValue.capitalized
    }
}

public enum RemoteSessionSetting: Codable, Sendable, Hashable {
    case model(ModelChoice)
    case effort(EffortLevel)
    case modelSlug(String)
}

public enum RemoteKey: String, Codable, Sendable, CaseIterable {
    case enter, escape, shiftTab, arrowDown, digit1, digit2, digit3, digit4, digit5, digit6, digit7, digit8, digit9
}

public enum RemoteSessionAction: String, Codable, Sendable {
    case show, pin, unpin, markRead, markUnread, archive, interrupt
    case flag, unflag, unarchive, snoozeOneHour, snoozeTomorrow, snoozeUntilNeedsYou, unsnooze, dismissQuestion
}

/// Another Mac this one can move sessions to. The host is the one in its pairing link.
public struct RemoteMoveMac: Codable, Sendable, Hashable {
    public static let feature = "moves"

    public let name: String
    public let host: String?

    public init(name: String, host: String?) {
        self.name = name
        self.host = host
    }
}

public nonisolated enum RemoteFileMentionsFeature {
    public static let name = "fileMentions"
    public static let limit = 30
}

public nonisolated enum RemoteHistoryFeature {
    public static let name = "history"
    public static let maxBytes = 2 << 20
}

public nonisolated enum RemoteTriageFeature {
    public static let name = "triage"
    public static let snoozedGroupID = "snoozed"
    public static let doneGroupID = "archived"
}

public nonisolated enum RemoteUpload {
    public static let feature = "upload"
    public static let maxBytes = 20 << 20
    public static let maxBytesFromMac = 2 << 30
    public static let chunkBytes = 512 << 10
}

public nonisolated enum RemotePullRequestFeature {
    public static let name = "pullRequest"
}

public nonisolated enum RemotePullRequestDiffFeature {
    public static let name = "pullRequestDiff"
    public static let pageSize = 100
    public static let maxCommits = 100
    public static let maxBodyCharacters = 6000
}

public nonisolated enum RemotePullRequestUnlinkFeature {
    public static let name = "pullRequestUnlink"
}

public nonisolated enum RemoteSessionScopesFeature {
    public static let name = "sessionScopes"
}

public nonisolated enum RemoteSearchFeature {
    public static let name = "search"
    public static let minimumQueryLength = 3
}

public struct RemoteSnippet: Codable, Sendable, Hashable {
    public let text: String
    public let highlights: [Range<Int>]

    public init(text: String, highlights: [Range<Int>]) {
        self.text = text
        self.highlights = highlights
    }
}

public struct RemoteSearchHit: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let folder: String
    public let lastActivity: Date
    public let snippets: [RemoteSnippet]

    public init(id: String, title: String, folder: String, lastActivity: Date, snippets: [RemoteSnippet]) {
        self.id = id
        self.title = title
        self.folder = folder
        self.lastActivity = lastActivity
        self.snippets = snippets
    }
}

public nonisolated enum RemoteUsageFeature {
    public static let name = "usage"
}

public nonisolated enum RemoteCodexUsageFeature {
    public static let name = "codexUsage"
}

public nonisolated enum RemoteAntigravityUsageFeature {
    public static let name = "antigravityUsage"
}

public nonisolated enum RemotePushFeature {
    public static let name = "push"
}

public nonisolated enum RemotePushPreferencesFeature {
    public static let name = "pushPreferences"
    public static let kinds = ["needsYou", "finished", "browserAccess", "simulatorAccess"]
}

public nonisolated enum RemoteAccessFeature {
    public static let name = "accessRequests"
}

public nonisolated enum RemoteBlockedFeature {
    public static let name = "blocked"
    public static let maxLength = 300
}

public nonisolated enum RemoteBrowserHandoffFeature {
    public static let name = "browserHandoff"
}

public struct RemoteBrowserTab: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let url: String

    public init(id: String, title: String, url: String) {
        self.id = id
        self.title = title
        self.url = url
    }
}

public struct RemoteCookie: Codable, Sendable, Hashable {
    public let name: String
    public let value: String
    public let domain: String
    public let path: String
    public let expires: Double?
    public let isSecure: Bool
    public let isHTTPOnly: Bool
    public let sameSite: String?

    public init(name: String, value: String, domain: String, path: String, expires: Double?, isSecure: Bool, isHTTPOnly: Bool, sameSite: String?) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expires = expires
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
        self.sameSite = sameSite
    }
}

public struct RemoteAccessRequest: Codable, Sendable, Hashable, Identifiable {
    public enum Subject: String, Codable, Sendable {
        case browser
        case simulator
    }

    public let id: String
    public let subject: Subject
    public let title: String
    public let folder: String
    public let url: String?
    public let sessionID: String?

    public init(id: String, subject: Subject, title: String, folder: String, url: String?, sessionID: String? = nil) {
        self.id = id
        self.subject = subject
        self.title = title
        self.folder = folder
        self.url = url
        self.sessionID = sessionID
    }
}

public nonisolated enum RemoteChangesFeature {
    public static let name = "changes"
    public static let maxFiles = 200
    public static let maxDiffBytes = 300_000
}

public struct RemoteChangedFile: Codable, Sendable, Hashable, Identifiable {
    public let path: String
    public let oldPath: String?
    public let status: String
    public let additions: Int?
    public let deletions: Int?

    public var id: String { path }

    public init(path: String, oldPath: String?, status: String, additions: Int?, deletions: Int?) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.additions = additions
        self.deletions = deletions
    }
}

public struct RemoteChanges: Codable, Sendable, Hashable {
    public let branch: String
    public let base: String?
    public let uncommitted: [RemoteChangedFile]
    public let committed: [RemoteChangedFile]
    public let isTruncated: Bool
    public let edited: [RemoteChangedFile]?
    public let pullRequests: [RemoteSessionPullRequest]?

    public init(branch: String, base: String?, uncommitted: [RemoteChangedFile], committed: [RemoteChangedFile], isTruncated: Bool, edited: [RemoteChangedFile]? = nil, pullRequests: [RemoteSessionPullRequest]? = nil) {
        self.branch = branch
        self.base = base
        self.uncommitted = uncommitted
        self.committed = committed
        self.isTruncated = isTruncated
        self.edited = edited
        self.pullRequests = pullRequests
    }
}

public struct RemoteSessionPullRequest: Codable, Sendable, Hashable, Identifiable {
    public let repository: String
    public let number: Int
    public let title: String
    public let state: String
    public let url: URL
    public let checks: String?
    public let reviewDecision: String?

    public var id: String { "\(repository)#\(number)" }

    public init(repository: String, number: Int, title: String, state: String, url: URL, checks: String?, reviewDecision: String? = nil) {
        self.repository = repository
        self.number = number
        self.title = title
        self.state = state
        self.url = url
        self.checks = checks
        self.reviewDecision = reviewDecision
    }
}

public struct RemoteDiffLine: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case context, added, removed, hunk
    }

    public let kind: Kind
    public let old: Int?
    public let new: Int?
    public let text: String

    public init(kind: Kind, old: Int?, new: Int?, text: String) {
        self.kind = kind
        self.old = old
        self.new = new
        self.text = text
    }
}

public struct RemoteFileDiff: Codable, Sendable, Hashable {
    public let lines: [RemoteDiffLine]
    public let isBinary: Bool
    public let isTruncated: Bool

    public init(lines: [RemoteDiffLine], isBinary: Bool, isTruncated: Bool) {
        self.lines = lines
        self.isBinary = isBinary
        self.isTruncated = isTruncated
    }
}

public struct RemoteSlashCommand: Codable, Equatable, Sendable {
    public static let feature = "commands"

    public let name: String
    public let summary: String
    public let source: String
    public let requiresArguments: Bool
    public let argumentHint: String?

    public init(name: String, summary: String, source: String, requiresArguments: Bool, argumentHint: String?) {
        self.name = name
        self.summary = summary
        self.source = source
        self.requiresArguments = requiresArguments
        self.argumentHint = argumentHint
    }
}

public enum RemoteCheckout: String, Codable, Sendable {
    case main, worktree
}

public struct RemoteLaunchModel: Codable, Sendable, Hashable, Identifiable {
    public let slug: String
    public let title: String
    public let efforts: [String]

    public var id: String { slug }

    public init(slug: String, title: String, efforts: [String]) {
        self.slug = slug
        self.title = title
        self.efforts = efforts
    }
}

public struct RemoteLaunchAgent: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let asset: String
    public let worktreeFolders: [String]
    public let models: [RemoteLaunchModel]?
    public let defaultModel: String?
    public let defaultEffort: String?
    public let needsPrompt: Bool?

    public init(id: String, name: String, asset: String, worktreeFolders: [String], models: [RemoteLaunchModel]? = nil, defaultModel: String? = nil, defaultEffort: String? = nil, needsPrompt: Bool? = nil) {
        self.id = id
        self.name = name
        self.asset = asset
        self.worktreeFolders = worktreeFolders
        self.models = models
        self.defaultModel = defaultModel
        self.defaultEffort = defaultEffort
        self.needsPrompt = needsPrompt
    }
}

public struct RemoteLaunchOptions: Codable, Sendable, Equatable {
    public static let feature = "launchOptions"

    public let agents: [RemoteLaunchAgent]
    public let defaultAgent: String
    public let startsInWorktree: Bool

    public init(agents: [RemoteLaunchAgent], defaultAgent: String, startsInWorktree: Bool) {
        self.agents = agents
        self.defaultAgent = defaultAgent
        self.startsInWorktree = startsInWorktree
    }
}

public struct RemoteSessionStart: Codable, Sendable, Equatable {
    public let folder: String
    public let prompt: String
    public let agent: String?
    public let checkout: RemoteCheckout?
    public let model: String?
    public let effort: String?

    public init(folder: String, prompt: String, agent: String? = nil, checkout: RemoteCheckout? = nil, model: String? = nil, effort: String? = nil) {
        self.folder = folder
        self.prompt = prompt
        self.agent = agent
        self.checkout = checkout
        self.model = model
        self.effort = effort
    }
}

public struct RemoteInboxItem: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case pullRequest, issue
    }

    public let kind: Kind
    public let repository: String
    public let number: Int
    public let title: String
    public let group: String
    public let isOpenable: Bool
    public let updatedAt: Date
    public let author: String?
    public let branch: String?
    public let isDraft: Bool?
    public let checks: String?

    public var id: String { "\(kind.rawValue)/\(repository)#\(number)" }

    public init(kind: Kind, repository: String, number: Int, title: String, group: String, isOpenable: Bool, updatedAt: Date, author: String? = nil, branch: String? = nil, isDraft: Bool? = nil, checks: String? = nil) {
        self.kind = kind
        self.repository = repository
        self.number = number
        self.title = title
        self.group = group
        self.isOpenable = isOpenable
        self.updatedAt = updatedAt
        self.author = author
        self.branch = branch
        self.isDraft = isDraft
        self.checks = checks
    }
}

public struct RemoteInbox: Codable, Sendable, Equatable {
    public static let feature = "inbox"

    public let pullRequests: [RemoteInboxItem]?
    public let issues: [RemoteInboxItem]?

    public init(pullRequests: [RemoteInboxItem]?, issues: [RemoteInboxItem]?) {
        self.pullRequests = pullRequests
        self.issues = issues
    }
}

public enum RemoteItemFeature {
    public static let name = "items"
}

public struct RemoteItemScope: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: RemoteInboxItem.Kind
    public let title: String
    public let symbol: String
    public let isRepository: Bool

    public init(id: String, kind: RemoteInboxItem.Kind, title: String, symbol: String, isRepository: Bool) {
        self.id = id
        self.kind = kind
        self.title = title
        self.symbol = symbol
        self.isRepository = isRepository
    }
}

public struct RemoteListedItem: Codable, Sendable, Hashable, Identifiable {
    public let kind: RemoteInboxItem.Kind
    public let repository: String
    public let number: Int
    public let title: String
    public let state: String
    public let author: String?
    public let updatedAt: Date
    public let labels: [String]
    public let commentCount: Int
    public let reviewDecision: String?
    public let checks: String?

    public var id: String { "\(kind.rawValue)/\(repository)#\(number)" }

    public init(kind: RemoteInboxItem.Kind, repository: String, number: Int, title: String, state: String, author: String?, updatedAt: Date, labels: [String], commentCount: Int, reviewDecision: String?, checks: String?) {
        self.kind = kind
        self.repository = repository
        self.number = number
        self.title = title
        self.state = state
        self.author = author
        self.updatedAt = updatedAt
        self.labels = labels
        self.commentCount = commentCount
        self.reviewDecision = reviewDecision
        self.checks = checks
    }
}

public struct RemoteItemListPage: Codable, Sendable, Hashable {
    public let items: [RemoteListedItem]
    public let endCursor: String?
    public let openCount: Int
    public let closedCount: Int

    public init(items: [RemoteListedItem], endCursor: String?, openCount: Int, closedCount: Int) {
        self.items = items
        self.endCursor = endCursor
        self.openCount = openCount
        self.closedCount = closedCount
    }
}

public struct RemoteItemEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: Int
    public let author: String?
    public let date: Date?
    public let kind: String
    public let text: String
    public let state: String?

    public init(id: Int, author: String?, date: Date?, kind: String, text: String, state: String?) {
        self.id = id
        self.author = author
        self.date = date
        self.kind = kind
        self.text = text
        self.state = state
    }
}

public struct RemoteItemPage: Codable, Sendable, Hashable {
    public let kind: RemoteInboxItem.Kind
    public let repository: String
    public let number: Int
    public let title: String
    public let state: String
    public let url: URL
    public let author: String?
    public let body: String
    public let labels: [String]
    public let reviewDecision: String?
    public let checks: String?
    public let additions: Int?
    public let deletions: Int?
    public let changedFiles: Int?
    public let timeline: [RemoteItemEntry]
    public let isOpen: Bool
    public let canReview: Bool

    public init(kind: RemoteInboxItem.Kind, repository: String, number: Int, title: String, state: String, url: URL, author: String?, body: String, labels: [String], reviewDecision: String?, checks: String?, additions: Int?, deletions: Int?, changedFiles: Int?, timeline: [RemoteItemEntry], isOpen: Bool, canReview: Bool) {
        self.kind = kind
        self.repository = repository
        self.number = number
        self.title = title
        self.state = state
        self.url = url
        self.author = author
        self.body = body
        self.labels = labels
        self.reviewDecision = reviewDecision
        self.checks = checks
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.timeline = timeline
        self.isOpen = isOpen
        self.canReview = canReview
    }

    public var id: String { "\(kind.rawValue)/\(repository)#\(number)" }
}

public enum RemoteItemAction: Codable, Sendable, Hashable {
    case comment(String)
    case approve(String)
    case requestChanges(String)
    case close
    case reopen
}

public enum RemoteClientMessage: Codable, Sendable {
    case projectPrompt(project: UUID, request: UUID, text: String)
    case auth(hmac: Data)
    case subscribe(sessionID: String)
    case prompt(sessionID: String, text: String, attachments: [String]?)
    case key(sessionID: String, key: RemoteKey, waitingFor: String?, waitingSince: Double?)
    case permissionMode(sessionID: String, to: String)
    case newSession(folder: String, prompt: String)
    case session(sessionID: String, action: RemoteSessionAction)
    case refresh
    case upload(id: String, name: String, offset: Int, chunk: Data, isLast: Bool)
    case pullRequest(sessionID: String, number: Int?)
    case search(query: String)
    case changes(sessionID: String)
    case changeDiff(sessionID: String, path: String, isCommitted: Bool)
    case pullRequestFiles(sessionID: String, number: Int?, offset: Int)
    case pullRequestDiff(sessionID: String, number: Int?, path: String)
    case pullRequestCommits(sessionID: String, number: Int?)
    case unlinkPullRequest(sessionID: String, url: URL)
    case editedFile(sessionID: String, path: String)
    case toolOutput(sessionID: String, toolID: String)
    case usage
    case codexUsage
    case taskDetail(sessionID: String, taskID: String)
    case image(sessionID: String, id: String, variant: RemoteImageVariant)
    case setting(sessionID: String, setting: RemoteSessionSetting, from: RemoteSessionSetting)
    case commands(sessionID: String)
    case answerText(sessionID: String, text: String, waitingFor: String?, waitingSince: Double?)
    case files(sessionID: String, query: String)
    case earlier(sessionID: String, before: Int)
    case launchOptions
    case startSession(RemoteSessionStart)
    case inbox
    case startItem(kind: RemoteInboxItem.Kind, repository: String, number: Int)
    case subagentTranscript(sessionID: String, taskID: String)
    case stopTask(sessionID: String, taskID: String)
    case pushToken(token: String, isSandbox: Bool)
    case liveActivityStartToken(token: String, isSandbox: Bool, isStandby: Bool?)
    case liveActivityUpdateToken(token: String, isSandbox: Bool)
    case liveActivityEnded
    case pushPreferences(token: String, muted: [String])
    case accessRequests
    case accessDecision(id: String, isAllowed: Bool)
    case browserTabs(sessionID: String)
    case browserCookies(sessionID: String, tabID: String?, hosts: [String], cookies: [RemoteCookie])
    case antigravityUsage
    case itemScopes
    case itemList(scope: String, state: String, text: String, after: String?)
    case itemPage(repository: String, number: Int)
    case itemAction(repository: String, number: Int, action: RemoteItemAction)
    case blocked(sessionID: String?, reason: String, date: Date)
    case sessionUpdates
    case createProject(request: UUID, folder: String, agent: String)
    case removeProject(request: UUID, project: UUID)
    case openProject(request: UUID, project: UUID)
    case moveMacs
    /// Without a Mac it moves to the one that gets this.
    case moveSession(sessionID: String, to: String?)
    #if os(macOS)
    case mac(MacClientMessage)
    #endif
}

public enum RemoteServerMessage: Codable, Sendable {
    case projectResult(request: UUID, error: String?)
    case challenge(nonce: Data)
    case sessions(groups: [RemoteGroup], folders: [String], features: [String]?, projects: [RemoteProject]? = nil)
    // swiftlint:disable:next enum_case_associated_values_count
    case transcript(sessionID: String, entries: [RemoteEntry], isContinuation: Bool, queued: [String]?, dequeued: [String]?, activity: RemoteActivity?, earlierStart: Int?)
    case opened(sessionID: String)
    case notice(message: String)
    case uploaded(id: String, error: String?, path: String?)
    case pullRequest(sessionID: String, number: Int?, detail: RemotePullRequestDetail?)
    case searchResults(query: String, hits: [RemoteSearchHit], isIndexing: Bool)
    case changes(sessionID: String, changes: RemoteChanges?)
    case changeDiff(sessionID: String, path: String, isCommitted: Bool, diff: RemoteFileDiff?)
    case pullRequestFiles(sessionID: String, number: Int?, page: RemotePullRequestFiles?)
    case pullRequestDiff(sessionID: String, number: Int?, path: String, diff: RemoteFileDiff?)
    case pullRequestCommits(sessionID: String, number: Int?, commits: [RemotePullRequestCommit]?)
    case editedFile(sessionID: String, path: String, diff: RemoteFileDiff?)
    case toolOutput(sessionID: String, toolID: String, output: RemoteToolOutput?)
    case usage(PlanUsage?)
    case codexUsage(CodexUsage?)
    case taskDetail(sessionID: String, taskID: String, detail: RemoteTaskDetail?)
    case image(sessionID: String, id: String, variant: RemoteImageVariant, data: Data?)
    case commands(sessionID: String, commands: [RemoteSlashCommand])
    case files(sessionID: String, query: String, paths: [String])
    case earlier(sessionID: String, before: Int, entries: [RemoteEntry], start: Int?)
    case launchOptions(RemoteLaunchOptions)
    case inbox(RemoteInbox)
    case subagentTranscript(sessionID: String, taskID: String, entries: [RemoteEntry]?)
    case accessRequests([RemoteAccessRequest])
    case browserTabs(sessionID: String, tabs: [RemoteBrowserTab])
    case browserCookiesApplied(sessionID: String, applied: Int, refused: Int)
    case antigravityUsage(AntigravityUsage?)
    case itemScopes([RemoteItemScope])
    case itemList(scope: String, state: String, text: String, after: String?, page: RemoteItemListPage?)
    case itemPage(repository: String, number: Int, page: RemoteItemPage?)
    case itemActionResult(repository: String, number: Int, error: String?, page: RemoteItemPage?)
    case sessionUpdate(RemoteSessionUpdate, folders: [String]?)
    case moveMacs([RemoteMoveMac])
    case sessionMoved(from: String, to: String?, error: String?)
    #if os(macOS)
    case mac(MacServerMessage)
    #endif

    public var failure: String? {
        switch self {
        case let .pullRequest(_, number, nil): return "Couldn’t load pull request \(number.map(String.init) ?? "of the session")"

        case let .pullRequestFiles(_, number, nil): return "Couldn’t load the files of pull request \(number.map(String.init) ?? "of the session")"

        case let .pullRequestCommits(_, number, nil): return "Couldn’t load the commits of pull request \(number.map(String.init) ?? "of the session")"

        case .changes(_, nil): return "Couldn’t load changes"

        case let .toolOutput(_, toolID, nil): return "Couldn’t load the output of \(toolID)"

        case let .taskDetail(_, taskID, nil): return "Couldn’t load task \(taskID)"

        case let .subagentTranscript(_, taskID, nil): return "Couldn’t load the transcript of subagent \(taskID)"

        case let .image(_, id, _, nil): return "Couldn’t load image \(id)"

        case let .itemList(scope, _, _, _, nil): return "Couldn’t list \(scope)"

        case let .itemPage(repository, number, nil): return "Couldn’t load \(repository) #\(number)"

        case let .changeDiff(_, path, _, diff), let .pullRequestDiff(_, _, path, diff), let .editedFile(_, path, diff):
            guard let diff else { return "Couldn’t load the diff of \(path)" }

            return diff.isBinary ? "Can’t show the binary file \(path)" : diff.isTruncated && diff.lines.isEmpty ? "\(path) is too large to show" : nil

        default: return nil
        }
    }
}

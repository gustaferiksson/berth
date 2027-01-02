import Darwin
import Foundation

public enum Capability: String, CaseIterable, Sendable {
    case needsYou, approvals, permissionModes, modelEffortMenu, attachments, contextSize, pullRequestLinks, backgroundTasks, idleUnload, worktrees, remote, conversation, bashMode, sendsWhileWorking, questionText, channelEvents
}

public enum LaunchStart: Sendable {
    case new, newInWorktree, resume, attach
}

public struct LaunchOptions: Sendable {
    public let model: String?
    public let effort: String?
    public let berthMCP: Bool
    public let berthChannels: Bool
    public let startsInPlan: Bool
    public let trustsFolder: Bool
    public let hasInstructions: Bool

    public init(model: String? = nil, effort: String? = nil, berthMCP: Bool = false, berthChannels: Bool = false, startsInPlan: Bool = false, trustsFolder: Bool = false, hasInstructions: Bool = false) {
        self.berthMCP = berthMCP
        self.berthChannels = berthChannels
        self.startsInPlan = startsInPlan
        self.trustsFolder = trustsFolder
        self.hasInstructions = hasInstructions
        let validValue = /[A-Za-z0-9._-]+/
        self.model = model.flatMap { $0.wholeMatch(of: validValue) == nil ? nil : $0 }
        self.effort = effort.flatMap { $0.wholeMatch(of: validValue) == nil ? nil : $0 }
    }
}

public struct LiveProbe: Sendable {
    public struct Tab: Sendable {
        public let sessionID: String
        public let cwd: String
        public let terminalTitle: String
        public let opened: Date
        public let transcript: URL?
        public let interruptedAt: Date?

        public init(sessionID: String, cwd: String, terminalTitle: String, opened: Date, transcript: URL?, interruptedAt: Date? = nil) {
            self.sessionID = sessionID
            self.cwd = cwd
            self.terminalTitle = terminalTitle
            self.opened = opened
            self.transcript = transcript
            self.interruptedAt = interruptedAt
        }
    }

    public static let busyWindow: TimeInterval = 300

    public let directory: URL
    public let tabs: [Tab]

    public init(directory: URL, tabs: [Tab]) {
        self.directory = directory
        self.tabs = tabs
    }
}

public enum ModelSwitchAction: Sendable, Equatable {
    case submit(String)
    case picker(command: String, keys: [PickerKey])
}

public struct ModelSwitching: Sendable {
    public let list: @Sendable () async -> [HarnessModel]
    public let action: @Sendable (_ slug: String, _ catalog: [HarnessModel]) -> ModelSwitchAction?
    public let savesDefault: Bool
}

public struct ModeTracking: Sendable {
    public let start: String
    public let cycle: PermissionModeCycle

    public init(start: String, cycle: PermissionModeCycle) {
        self.start = start
        self.cycle = cycle
    }
}

public struct Harness: Sendable {
    public enum LiveSource: Sendable {
        case sessionFiles, tabSignals
    }

    public typealias Claim = @Sendable (_ opened: Date, _ cwd: String, _ sessions: [SessionSummary], _ claimed: Set<String>) -> SessionSummary?
    public typealias ReadTranscript = @Sendable (_ url: URL, _ offset: Int?, _ queue: [String]) -> TranscriptTail.Chunk?

    public typealias ReadEarlier = @Sendable (_ url: URL, _ before: Int, _ maxBytes: Int) -> TranscriptTail.Chunk?

    public typealias SearchScan = @Sendable (_ url: URL, _ offset: UInt64, _ budget: Int, _ cursor: String?) -> TranscriptSearchIndex.Scan
    public typealias ReadEditedPaths = @Sendable (_ line: UnsafeRawBufferPointer) -> [String]
    public typealias ReadToolOutput = @Sendable (_ toolID: String, _ transcript: URL) -> RemoteToolOutput?
    public typealias ReadImage = @Sendable (_ id: String, _ variant: RemoteImageVariant, _ transcript: URL, _ line: Range<Int>?) -> Data?

    public typealias LocateSubagent = @Sendable (_ root: URL, _ session: URL, _ agentID: String?, _ toolUseID: String?) -> Subagent?

    public let agent: Agent
    public let name: String
    public let asset: String
    public let isOptIn: Bool
    public let capabilities: Set<Capability>
    public let liveSource: LiveSource
    public let readLive: @Sendable (LiveProbe) -> [LiveSession]
    public let isStatusTitle: @Sendable (String) -> Bool
    public let liveTitleState: @Sendable (String) -> String?
    public let command: @Sendable (LaunchStart, LaunchOptions) -> String
    public let launchPromptVariable: String?
    public let instructionsVariable: String
    public let claim: Claim?
    public let readTranscript: ReadTranscript?
    let readLiveTranscript: ReadTranscript
    public let readEarlier: ReadEarlier?
    public let searchScan: SearchScan
    public let readEditedPaths: ReadEditedPaths
    public let readImage: ReadImage
    public let readToolOutput: ReadToolOutput

    public let approvalKeys: RemoteApprovalKeys
    public let readApproval: (@Sendable (URL) -> PendingApproval?)?
    public let readTasks: (@Sendable (_ root: URL, _ session: URL) -> [RemoteTask])?
    public let locateSubagent: LocateSubagent
    public let readSubagentTranscript: ReadTranscript
    public let summaryContext: (@Sendable (SessionSummary) -> RemoteContext?)?
    public let readyTerminalProcess: (@Sendable (String) -> (name: String, excludedChildren: Set<String>)?)?
    public let modelSwitching: ModelSwitching?
    public let modeTracking: ModeTracking?
    public let readMode: (@Sendable (URL) -> ModeTracking?)?
    public let launchModels: @Sendable () async -> [LaunchModel]

    public var usesTranscriptActivity: Bool { supports(.backgroundTasks) && readTasks == nil }

    public var claimsNewSession: Bool { claim != nil }

    public func supports(_ capability: Capability) -> Bool {
        capabilities.contains(capability)
    }

    public static let claude = Self(
        agent: .claude,
        name: "Claude",
        asset: "HarnessClaude",
        isOptIn: false,
        capabilities: Set(Capability.allCases),
        liveSource: .sessionFiles,
        readLive: { probe in
            LiveSession.load(from: probe.directory.appending(path: "sessions")) { kill($0, 0) == 0 || errno == EPERM }
        },
        isStatusTitle: { _ in false },
        liveTitleState: { _ in nil },
        command: ClaudeLaunch.command,
        launchPromptVariable: nil,
        instructionsVariable: ClaudeLaunch.instructionsVariable,
        claim: nil,
        readTranscript: { TranscriptTail.read($0, after: $1, queue: $2) },
        readLiveTranscript: { TranscriptTail.read($0, after: $1, queue: $2) },
        readEarlier: { TranscriptTail.readEarlier($0, before: $1, maxBytes: $2) },
        searchScan: TranscriptSearchIndex.claudeScan,
        readEditedPaths: TranscriptEdits.claudePaths,
        readImage: { TranscriptImages.image(id: $0, variant: $1, in: $2, line: $3) },
        readToolOutput: TranscriptTail.toolOutput,
        approvalKeys: RemoteApprovalKeys(approve: .digit1, always: nil, deny: .escape),
        readApproval: nil,
        readTasks: nil,
        locateSubagent: { _, session, agentID, toolUseID in Subagent.locate(session: session, agentID: agentID, toolUseID: toolUseID) },
        readSubagentTranscript: { TranscriptTail.read($0, after: $1, queue: $2, includeSidechain: true) },
        summaryContext: nil,
        readyTerminalProcess: nil,
        modelSwitching: nil,
        modeTracking: nil,
        readMode: nil,
        launchModels: { ClaudeLaunch.models.map { LaunchModel(slug: $0, title: $0.capitalized, efforts: ClaudeLaunch.efforts) } }
    )

    public static let codex = Self(
        agent: .codex,
        name: "Codex",
        asset: "HarnessCodex",
        isOptIn: true,
        capabilities: [.conversation, .contextSize, .pullRequestLinks, .needsYou, .approvals, .backgroundTasks, .idleUnload, .worktrees, .remote, .sendsWhileWorking, .permissionModes, .attachments, .bashMode],
        liveSource: .tabSignals,
        readLive: CodexLive.sessions,
        isStatusTitle: { CodexRunState(title: $0) != nil },
        liveTitleState: { CodexRunState(title: $0)?.rawValue },
        command: CodexLaunch.command,
        launchPromptVariable: nil,
        instructionsVariable: CodexLaunch.instructionsVariable,
        claim: { CodexLaunch.claim(for: $0, cwd: $1, in: $2, excluding: $3) },
        readTranscript: CodexTranscript.read,
        readLiveTranscript: { CodexTranscript.read($0, after: $1, queue: $2, tools: .live) },
        readEarlier: CodexTranscript.readEarlier,
        searchScan: CodexTranscript.scan,
        readEditedPaths: TranscriptEdits.codexPaths,
        readImage: CodexTranscript.image,
        readToolOutput: CodexTranscript.toolOutput,
        approvalKeys: RemoteApprovalKeys(approve: .digit1, always: .digit2, deny: .digit3),
        readApproval: CodexTranscript.pendingApproval,
        readTasks: CodexSubagents.tasks,
        locateSubagent: CodexSubagents.locate,
        readSubagentTranscript: CodexTranscript.read,
        summaryContext: CodexModels.context,
        readyTerminalProcess: { CodexRunState(title: $0) == .ready ? ("codex", ["codex-code-mode-host", "berth-cli"]) : nil },
        modelSwitching: ModelSwitching(list: CodexModels.choices, action: CodexModels.switchAction, savesDefault: false),
        modeTracking: ModeTracking(start: "auto", cycle: PermissionModeCycle(fixedOrder: ["auto", "plan"])),
        readMode: CodexRollout.mode,
        launchModels: { CodexModels.launchModels() }
    )

    public static let antigravity = Self(
        agent: .antigravity,
        name: "Antigravity",
        asset: "HarnessAntigravity",
        isOptIn: true,
        capabilities: [.conversation, .needsYou, .approvals, .idleUnload, .remote, .sendsWhileWorking, .permissionModes, .attachments, .bashMode, .pullRequestLinks, .backgroundTasks, .worktrees],
        liveSource: .tabSignals,
        readLive: AntigravityLive.sessions,
        isStatusTitle: { _ in false },
        liveTitleState: { _ in nil },
        command: AntigravityLaunch.command,
        launchPromptVariable: AntigravityLaunch.promptVariable,
        instructionsVariable: AntigravityLaunch.instructionsVariable,
        claim: { AntigravityLaunch.claim(for: $0, cwd: $1, in: $2, excluding: $3) },
        readTranscript: AntigravityTranscript.read,
        readLiveTranscript: { AntigravityTranscript.read($0, after: $1, queue: $2, failures: []) },
        readEarlier: AntigravityTranscript.readEarlier,
        searchScan: AntigravityTranscript.scan,
        readEditedPaths: TranscriptEdits.antigravityPaths,
        readImage: { _, _, _, _ in nil },
        readToolOutput: AntigravityTranscript.toolOutput,
        approvalKeys: RemoteApprovalKeys(approve: .digit1, always: .digit2, deny: .escape),
        readApproval: AntigravityApproval.pending,
        readTasks: AntigravityTranscript.tasks,
        locateSubagent: { _, _, _, _ in nil },
        readSubagentTranscript: { _, _, _ in nil },
        summaryContext: AntigravityModels.context,
        readyTerminalProcess: nil,
        modelSwitching: ModelSwitching(list: AntigravityModels.catalog, action: { slug, _ in .submit("/model \(slug)") }, savesDefault: true),
        modeTracking: ModeTracking(start: "auto", cycle: PermissionModeCycle(fixedOrder: ["auto", "plan", "default", "acceptEdits"])),
        readMode: nil,
        launchModels: { await AntigravityModels.catalog().map { LaunchModel(slug: $0.slug, title: $0.title) } }
    )

    public static let all = [claude, codex, antigravity]
}

public extension Agent {
    var harness: Harness {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .antigravity: .antigravity
        }
    }
}

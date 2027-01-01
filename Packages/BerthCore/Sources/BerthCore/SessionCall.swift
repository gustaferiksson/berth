import Foundation

/// What a Mac asks the Mac that runs a session. The comment names the reply; no reply means nothing was found.
public enum SessionCall: Codable, Sendable {
    public static let feature = "sessionCalls"

    /// `TranscriptTail.Chunk`
    case transcript(after: Int?, queue: [String])
    /// `TranscriptTail.Chunk`
    case earlier(before: Int)
    /// `SessionState`
    case state(recorded: Set<String>)
    /// `SessionProcesses`
    case processes
    /// `RemoteToolOutput`
    case toolOutput(id: String)
    /// `Data`
    case toolImage(id: String, variant: RemoteImageVariant, line: Range<Int>?)
    /// `Data`
    case promptImage(entryID: String, index: Int, line: Range<Int>)
    /// `Subagent`
    case subagent(agentID: String?, toolUseID: String?)
    /// `SubagentReading`
    case subagentTranscript(Subagent, after: Int?, queue: [String])
    /// `[SessionBackgroundTask]`
    case tasks
    /// `String`
    case taskOutput(URL)
    /// `Bool`
    case stopTask(output: URL)
    /// `Bool`
    case stopShell(id: String)
    /// `SessionExcerpt`
    case excerpt
    /// `String`
    case path
    /// `Date`, which may differ from the clock here
    case now
    /// `Bool`. The keys of a sent /clear don't tell the other Mac that its tab gets a new session.
    case clear
    /// `Data`, the last 64 KB of the transcript
    case tail
    /// `String`
    case advisorModel
    /// `[SlashCommand]`
    case commands(folder: String, agent: Agent)
    /// `[String]`
    case files(folder: String)
    /// `[HarnessModel]`
    case models(Agent)
}

public struct SessionState: Codable, Sendable {
    public var report: RemoteActivity?
    public var permissionMode: String?
    public var permissionModeRecords = 0
    public var runningScripts: Set<String> = []
    public var tasks: [RemoteTask]?
    public var approval: PendingApproval?
    public var shells: [RemoteTask]?
    public var trackedMode: String?
    public var permissionModeCycle: PermissionModeCycle?

    public init() {}
}

/// What the sidebar says about the sessions at work.
public struct SessionProgress: Codable, Equatable, Sendable {
    public let lines: [String: LiveLine]
    public let waits: [String: BackgroundWait]
    public let watches: [String: PullRequestWatch]

    public init(lines: [String: LiveLine] = [:], waits: [String: BackgroundWait] = [:], watches: [String: PullRequestWatch] = [:]) {
        self.lines = lines
        self.waits = waits
        self.watches = watches
    }
}

public struct SessionProcesses: Codable, Sendable {
    public let tasks: [RemoteTask]
    public let foreground: ProcessShells.Foreground?

    public init(tasks: [RemoteTask], foreground: ProcessShells.Foreground?) {
        self.tasks = tasks
        self.foreground = foreground
    }
}

public struct SubagentReading: Codable, Sendable {
    public let chunk: TranscriptTail.Chunk?
    public let subagent: Subagent?

    public init(chunk: TranscriptTail.Chunk?, subagent: Subagent?) {
        self.chunk = chunk
        self.subagent = subagent
    }
}

public struct SessionExcerpt: Codable, Sendable {
    public let prompt: String
    public let reply: String?

    public init?(_ entries: [RemoteEntry]) {
        guard let prompt = entries.last(where: { $0.kind == .prompt }) else { return nil }

        self.prompt = String(prompt.text.prefix(400))
        reply = entries.last { $0.kind == .reply }.map { String($0.text.prefix(400)) }
    }
}

import Foundation

public struct SessionBackgroundTask: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: Codable, Sendable {
        case shell, agent, terminal, monitor
    }

    public enum Status: Codable, Equatable, Sendable {
        case running, completed, failed, stopped, finished, exit(Int)
    }

    public let id: String
    public let kind: Kind
    public var title: String
    public let started: Date
    public let toolUseID: String?
    public let agentID: String?
    public let prompt: String?
    public var status: Status
    public var outputFile: URL?
    public var result: String?
    public var runsInForeground: Bool

    public init(id: String, kind: Kind, title: String, started: Date, toolUseID: String? = nil, agentID: String? = nil, prompt: String? = nil, status: Status = .running, outputFile: URL? = nil, result: String? = nil, runsInForeground: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.started = started
        self.toolUseID = toolUseID
        self.agentID = agentID
        self.prompt = prompt
        self.status = status
        self.outputFile = outputFile
        self.result = result
        self.runsInForeground = runsInForeground
    }

    public init(_ task: RemoteTask) {
        let kind: Kind = switch task.kind {
        case RemoteTask.agent: .agent
        case RemoteTask.monitor: .monitor
        case RemoteTask.terminal: .terminal
        default: .shell
        }
        self.init(id: task.id, kind: kind, title: task.title, started: task.started, toolUseID: task.toolUseID, agentID: kind == .agent ? task.id : nil, prompt: task.command, result: task.call?.phrase)
    }

    public func elapsed(at date: Date) -> Duration {
        .seconds(max(0, date.timeIntervalSince(started)).rounded(.down))
    }
}

public extension RemoteTask {
    init(terminal task: SessionBackgroundTask) {
        self.init(id: task.id, kind: Self.terminal, title: task.title, started: task.started)
    }
}

public struct BackgroundTaskGroups: Sendable {
    public let running: [SessionBackgroundTask]
    public let finished: [SessionBackgroundTask]

    public init(_ tasks: [SessionBackgroundTask]) {
        let ordered = tasks.sorted { ($0.started, $0.id) > ($1.started, $1.id) }
        running = ordered.filter { $0.status == .running }
        finished = ordered.filter { $0.status != .running }
    }
}

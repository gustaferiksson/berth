import Foundation

public struct SessionMarks: Codable, Sendable, Equatable {
    public let archivedAt: Date?
    public let snooze: SessionSnooze?
    public let isPinned: Bool
    public let isFlagged: Bool
    public let seenAt: Date?
    public let dismissedQuestion: String?

    public init(archivedAt: Date?, snooze: SessionSnooze?, isPinned: Bool, isFlagged: Bool, seenAt: Date?, dismissedQuestion: String?) {
        self.archivedAt = archivedAt
        self.snooze = snooze
        self.isPinned = isPinned
        self.isFlagged = isFlagged
        self.seenAt = seenAt
        self.dismissedQuestion = dismissedQuestion
    }
}

public struct RemoteTab: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public let isShell: Bool
    public let agent: Agent
    public let sessionID: String?
    public let parentSessionID: String?
    public let title: String
    public let folder: String

    public init(id: UUID, isShell: Bool, agent: Agent, sessionID: String?, parentSessionID: String?, title: String, folder: String) {
        self.id = id
        self.isShell = isShell
        self.agent = agent
        self.sessionID = sessionID
        self.parentSessionID = parentSessionID
        self.title = title
        self.folder = folder
    }
}

public struct SessionLink: Codable, Sendable, Equatable {
    public let parent: String?
    public let isDelegate: Bool
    public let isTakenOver: Bool
    public let handoff: HandoffLink?

    public init(parent: String?, isDelegate: Bool, isTakenOver: Bool, handoff: HandoffLink?) {
        self.parent = parent
        self.isDelegate = isDelegate
        self.isTakenOver = isTakenOver
        self.handoff = handoff
    }
}

public struct RemotePage: Codable, Sendable, Hashable, Identifiable {
    public static let maxCount = 200

    public let id: UUID
    public let sessionID: String
    public let url: String
    public let title: String
    public let isDrivenByAgent: Bool

    public init(id: UUID, sessionID: String, url: String, title: String, isDrivenByAgent: Bool) {
        self.id = id
        self.sessionID = sessionID
        self.url = url
        self.title = title
        self.isDrivenByAgent = isDrivenByAgent
    }

    public var link: URL? {
        URL(string: url).flatMap { WebAddress.allows($0) ? $0 : nil }
    }
}

public struct RemoteTerminalStart: Codable, Sendable, Equatable {
    public let id: UUID
    public let folder: String
    /// Nil opens a shell.
    public let agent: Agent?
    public let parentSessionID: String?
    public let command: String?
    public let checkout: RemoteCheckout?
    public let prompt: String?
    public let model: String?
    public let effort: String?
    public let startsInPlan: Bool
    public let trustsFolder: Bool
    /// The session to resume, or nil for a new one.
    public let sessionID: String?

    public init(id: UUID, folder: String, agent: Agent? = nil, parentSessionID: String? = nil, command: String? = nil, checkout: RemoteCheckout? = nil, prompt: String? = nil, model: String? = nil, effort: String? = nil, startsInPlan: Bool = false, trustsFolder: Bool = false, sessionID: String? = nil) {
        self.id = id
        self.folder = folder
        self.agent = agent
        self.parentSessionID = parentSessionID
        self.command = command
        self.checkout = checkout
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.startsInPlan = startsInPlan
        self.trustsFolder = trustsFolder
        self.sessionID = sessionID
    }
}

/// What another Mac needs to list this Mac's sessions as its own.
public struct RemoteLibrary: Codable, Sendable, Equatable {
    public static let feature = "library"
    public static let maxInputBytes = 256 << 10
    /// A longer message ends the connection.
    public static let maxMessageBytes = 1 << 20

    public let home: String
    public let sessionIDs: [String]
    /// Only the sessions that changed since the last library this client got.
    public let changed: [SessionSummary]
    public let live: [LiveSession]
    public let compacting: [String]
    public let tabs: [RemoteTab]
    public let marks: [String: SessionMarks]
    public let roots: [String: String]
    public let repositories: [String: String]
    /// How many `marks` messages of this client are in `marks`.
    public let marksReceived: Int
    /// Nil from a Berth that doesn't send them yet.
    public let pages: [RemotePage]?
    /// The agents a session can start with there. Nil from a Berth that doesn't send them yet.
    public let agents: [Agent]?
    /// The sessions another session started or handed over. Nil from a Berth that doesn't send them yet.
    public let links: [String: SessionLink]?

    public init(home: String, sessionIDs: [String], changed: [SessionSummary], live: [LiveSession], compacting: [String], tabs: [RemoteTab], marks: [String: SessionMarks], roots: [String: String], repositories: [String: String], marksReceived: Int = 0, pages: [RemotePage]? = nil, agents: [Agent]? = nil, links: [String: SessionLink]? = nil) {
        self.home = home
        self.sessionIDs = sessionIDs
        self.changed = changed
        self.live = live
        self.compacting = compacting
        self.tabs = tabs
        self.marks = marks
        self.roots = roots
        self.repositories = repositories
        self.marksReceived = marksReceived
        self.pages = pages
        self.agents = agents
        self.links = links
    }

    public func located(on machine: String) -> Self {
        let place = { (path: String) in MachinePath.wrapped(path, on: machine) }
        return Self(
            home: place(home),
            sessionIDs: sessionIDs,
            changed: changed.map { session in
                var placed = session
                placed.cwd = place(session.cwd)
                placed.originalCwd = session.originalCwd.map(place)
                placed.checkout = place(session.checkout)
                return placed
            },
            // The pid means nothing here, and 0 keeps this Mac from signalling its own process with that number.
            live: live.map { session in
                var placed = LiveSession(pid: 0, sessionId: session.sessionId, cwd: place(session.cwd), kind: session.kind, status: session.status, waitingFor: session.waitingFor, statusUpdatedAt: session.statusUpdatedAt, startedAt: session.startedAt, observesWaiting: session.observesWaiting, version: session.version, turnError: session.turnError, question: session.question)
                placed.isCompacting = compacting.contains(session.sessionId)
                return placed
            },
            compacting: compacting,
            tabs: tabs.map { RemoteTab(id: $0.id, isShell: $0.isShell, agent: $0.agent, sessionID: $0.sessionID, parentSessionID: $0.parentSessionID, title: $0.title, folder: place($0.folder)) },
            marks: marks,
            roots: Dictionary(roots.map { (place($0.key), place($0.value)) }) { first, _ in first },
            repositories: Dictionary(repositories.map { (place($0.key), $0.value) }) { first, _ in first },
            marksReceived: marksReceived,
            pages: pages,
            agents: agents,
            links: links
        )
    }
}

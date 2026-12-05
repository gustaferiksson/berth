import Foundation

public nonisolated enum RemoteLiveActivityFeature {
    public static let name = "liveActivityOverview"
}

public nonisolated struct LiveActivityState: Codable, Sendable, Hashable {
    public enum Phase: String, Codable, Sendable {
        case approval, input, working, shell, done

        var rank: Int {
            switch self {
            case .approval: 0
            case .input: 1
            case .working: 2
            case .shell: 3
            case .done: 4
            }
        }
    }

    public struct Row: Codable, Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let repo: String
        public let phase: Phase
        public let isCompacting: Bool?

        public init(id: String, title: String, repo: String, phase: Phase, isCompacting: Bool? = nil) {
            self.id = id
            self.title = title
            self.repo = repo
            self.phase = phase
            self.isCompacting = isCompacting
        }
    }

    public struct Source: Sendable {
        public let id: String
        public let title: String
        public let folder: String
        public let status: String?
        public let waitingFor: String?
        public let isCompacting: Bool

        public init(id: String, title: String, folder: String, status: String?, waitingFor: String?, isCompacting: Bool = false) {
            self.id = id
            self.title = title
            self.folder = folder
            self.status = status
            self.waitingFor = waitingFor
            self.isCompacting = isCompacting
        }
    }

    public static let startRetryAfter: TimeInterval = 10 * 60
    public static let maxRows = 4
    public static let maxTitle = 60
    public static let doneVisible: TimeInterval = 120
    public static let staleAfter = 8 * 3600
    public static let staleAfterWithoutPush: TimeInterval = 10 * 60
    public static let dismissAfter = 120

    public let rows: [Row]
    public let active: Int
    public let attention: Int
    public var updatedAt: Date?

    public init(rows: [Row], active: Int, attention: Int, updatedAt: Date? = nil) {
        self.rows = rows
        self.active = active
        self.attention = attention
        self.updatedAt = updatedAt
    }

    public func updated(at date: Date) -> Self {
        var copy = self
        copy.updatedAt = date
        return copy
    }

    public func hasSameContent(as other: Self) -> Bool {
        rows == other.rows && active == other.active && attention == other.attention
    }
}

public nonisolated struct LiveActivityTracker: Sendable {
    private var lastActive: [String: LiveActivityState.Row] = [:]
    private var done: [String: (row: LiveActivityState.Row, at: Date)] = [:]

    public init() {}

    public mutating func state(from sources: [LiveActivityState.Source], now: Date) -> LiveActivityState? {
        let current = Dictionary(sources.compactMap { source -> (String, LiveActivityState.Row)? in
            let phase: LiveActivityState.Phase
            switch source.status {
            case "busy": phase = .working
            case "shell": phase = .shell
            case "waiting": phase = source.waitingFor == "needs input" ? .input : .approval
            default: return nil
            }
            return (source.id, .init(id: source.id, title: String(source.title.prefix(LiveActivityState.maxTitle)), repo: URL(filePath: source.folder).lastPathComponent, phase: phase, isCompacting: phase == .working && source.isCompacting ? true : nil))
        }) { first, _ in first }

        for (id, row) in lastActive where current[id] == nil {
            done[id] = (.init(id: id, title: row.title, repo: row.repo, phase: .done), now)
        }
        for id in current.keys { done[id] = nil }
        done = done.filter { now.timeIntervalSince($0.value.at) < LiveActivityState.doneVisible }
        lastActive = current

        let active = current.values.sorted { ($0.phase.rank, $0.title, $0.id) < ($1.phase.rank, $1.title, $1.id) }
        let finished = done.values.sorted { $0.at > $1.at }.map(\.row)
        let rows = Array((active + finished).prefix(LiveActivityState.maxRows))
        guard !rows.isEmpty else { return nil }

        return LiveActivityState(rows: rows, active: active.count, attention: active.count { $0.phase == .approval || $0.phase == .input })
    }
}

public nonisolated struct LiveActivityPushPlanner: Sendable {
    public enum Action: Equatable, Sendable {
        case start, update
    }

    public private(set) var lastSent: LiveActivityState?
    private var startedAt: Date?

    public init() {}

    public mutating func action(for state: LiveActivityState, hasUpdateToken: Bool, hasStartToken: Bool, now: Date) -> Action? {
        guard state != lastSent else { return nil }

        if hasUpdateToken {
            lastSent = state
            startedAt = nil
            return .update
        }
        guard hasStartToken, now.timeIntervalSince(startedAt ?? .distantPast) > LiveActivityState.startRetryAfter else { return nil }

        lastSent = state
        startedAt = now
        return .start
    }

    public mutating func updateTokenArrived() {
        startedAt = nil
    }

    public mutating func activityEnded() {
        startedAt = nil
        lastSent = nil
    }
}

public nonisolated enum RemoteSessionLink {
    public static func url(for sessionID: String) -> URL {
        var components = URLComponents()
        components.scheme = "berthremote"
        components.host = "session"
        components.path = "/" + sessionID
        return components.url ?? URL(filePath: "/")
    }

    public static func sessionID(in url: URL) -> String? {
        guard url.scheme == "berthremote", url.host() == "session" else { return nil }

        let id = url.lastPathComponent
        return id.isEmpty || id == "/" ? nil : id
    }
}

import Foundation

public nonisolated enum RemoteLiveActivityFeature {
    public static let name = "liveActivityOverview"
    public static let standbyName = "liveActivityStandby"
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
        public let since: Date?
        public let step: String?

        public init(id: String, title: String, repo: String, phase: Phase, isCompacting: Bool? = nil, since: Date? = nil, step: String? = nil) {
            self.id = id
            self.title = title
            self.repo = repo
            self.phase = phase
            self.isCompacting = isCompacting
            self.since = since
            self.step = step
        }
    }

    public struct Source: Sendable {
        public let id: String
        public let title: String
        public let folder: String
        public let status: String?
        public let waitingFor: String?
        public let isCompacting: Bool
        public let statusSince: Date?
        public let step: String?

        public init(id: String, title: String, folder: String, status: String?, waitingFor: String?, isCompacting: Bool = false, statusSince: Date? = nil, step: String? = nil) {
            self.id = id
            self.title = title
            self.folder = folder
            self.status = status
            self.waitingFor = waitingFor
            self.isCompacting = isCompacting
            self.statusSince = statusSince
            self.step = step
        }
    }

    public enum Change: Equatable, Sendable {
        case unchanged, step, structural
    }

    public static let startRetryAfter: TimeInterval = 10 * 60
    public static let heartbeatInterval: TimeInterval = 5 * 60
    public static let stepPushInterval: TimeInterval = 20
    public static let maxRows = 3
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
        guard active == other.active, attention == other.attention, rows.count == other.rows.count else { return false }

        return zip(rows, other.rows).allSatisfy { row, other in
            (row.id, row.title, row.repo, row.phase, row.isCompacting) == (other.id, other.title, other.repo, other.phase, other.isCompacting)
        }
    }

    public func carrying(from other: Self) -> Self {
        let rows = rows.map { row in
            guard let previous = other.rows.first(where: { $0.id == row.id && $0.phase == row.phase }) else { return row }

            return Row(id: row.id, title: row.title, repo: row.repo, phase: row.phase, isCompacting: row.isCompacting, since: previous.since ?? row.since, step: row.step ?? previous.step)
        }
        return Self(rows: rows, active: active, attention: attention, updatedAt: updatedAt)
    }

    public func change(from previous: Self) -> Change {
        guard hasSameContent(as: previous), updatedAt == previous.updatedAt, rows.map(\.since) == previous.rows.map(\.since) else { return .structural }

        return rows == previous.rows ? .unchanged : .step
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
            case "waiting": phase = ["input needed", "needs input"].contains(source.waitingFor) ? .input : .approval
            default: return nil
            }
            let previous = lastActive[source.id]
            let since = (previous?.phase == phase ? previous?.since : nil) ?? source.statusSince ?? now
            let step = phase == .working ? source.step.map { String($0.prefix(LiveActivityState.maxTitle)) } : nil
            return (source.id, .init(id: source.id, title: String(source.title.prefix(LiveActivityState.maxTitle)), repo: URL(filePath: source.folder).lastPathComponent, phase: phase, isCompacting: phase == .working && source.isCompacting ? true : nil, since: since, step: step))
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
    private var lastPushAt: Date?
    private var stepDeferred = false

    public init() {}

    public mutating func action(for state: LiveActivityState, hasUpdateToken: Bool, hasStartToken: Bool, now: Date) -> Action? {
        let change = lastSent.map { state.change(from: $0) } ?? .structural

        if hasUpdateToken {
            let elapsed = now.timeIntervalSince(lastPushAt ?? .distantPast)
            stepDeferred = change == .step && elapsed < LiveActivityState.stepPushInterval
            guard !stepDeferred, change != .unchanged || state.active > 0 && elapsed >= LiveActivityState.heartbeatInterval else { return nil }

            startedAt = nil
        } else {
            guard hasStartToken, change != .unchanged, now.timeIntervalSince(startedAt ?? .distantPast) > LiveActivityState.startRetryAfter else { return nil }

            startedAt = now
        }

        lastSent = state
        lastPushAt = now
        stepDeferred = false
        return hasUpdateToken ? .update : .start
    }

    public func nextDue(now: Date) -> Date? {
        guard let lastPushAt, let lastSent, lastSent.active > 0 else { return nil }

        let heartbeat = lastPushAt + LiveActivityState.heartbeatInterval
        if stepDeferred { return min(lastPushAt + LiveActivityState.stepPushInterval, heartbeat) }

        return lastSent.rows.contains { $0.phase == .working } ? min(now + LiveActivityState.stepPushInterval, heartbeat) : heartbeat
    }

    public mutating func updateTokenArrived() {
        startedAt = nil
    }

    public mutating func activityEnded() {
        startedAt = nil
        lastSent = nil
        lastPushAt = nil
        stepDeferred = false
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

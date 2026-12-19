import Foundation

public enum GroupingMode: String, CaseIterable, Sendable {
    case tasks, flat, repository

    public var title: String {
        switch self {
        case .tasks: "Tasks"
        case .flat: "Activity"
        case .repository: "Repository"
        }
    }
}

public struct FolderRule: Codable, Hashable, Sendable {
    public var path: String
    public var includesSubfolders: Bool

    public init(path: String, includesSubfolders: Bool) {
        self.path = path
        self.includesSubfolders = includesSubfolders
    }

    public func matches(_ folder: String) -> Bool {
        let base = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        return folder == base || includesSubfolders && folder.hasPrefix(base == "/" ? base : base + "/")
    }
}

public struct CustomGroup: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var rules: [FolderRule]
    public var slot: Int?

    public init(id: UUID = UUID(), name: String, rules: [FolderRule], slot: Int? = nil) {
        self.id = id
        self.name = name
        self.rules = rules
        self.slot = slot
    }

    public func matches(_ folder: String) -> Bool {
        rules.contains { $0.matches(folder) }
    }
}

public enum RecentBucket: String, CaseIterable, Sendable {
    case today, yesterday, thisWeek, older

    public var title: String {
        if self == .today { return "Today" }
        if self == .yesterday { return "Yesterday" }
        if self == .thisWeek { return "This Week" }
        return "Older"
    }

    public init(date: Date, now: Date, calendar: Calendar) {
        self = Boundaries(now: now, calendar: calendar).bucket(for: date)
    }

    fileprivate struct Boundaries {
        let today: Date
        let yesterday: Date
        let sixDaysAgo: Date

        init(now: Date, calendar: Calendar) {
            today = calendar.startOfDay(for: now)
            yesterday = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: today) ?? today)
            sixDaysAgo = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -6, to: today) ?? today)
        }

        func bucket(for date: Date) -> RecentBucket {
            if date >= today { return .today }
            if date >= yesterday { return .yesterday }
            if date >= sixDaysAgo { return .thisWeek }
            return .older
        }
    }
}

public struct SessionGroup: Identifiable, Sendable, Equatable {
    public enum Kind: Hashable, Sendable {
        case tasks
        case custom(CustomGroup)
        case folder(String)
        case recent(RecentBucket)
        case active
    }

    public let kind: Kind
    public let sessions: [SessionSummary]

    public init(kind: Kind, sessions: [SessionSummary]) {
        self.kind = kind
        self.sessions = sessions
    }

    public var id: String {
        if kind == .tasks { return "tasks" }
        if case let .custom(group) = kind { return "custom:\(group.id.uuidString)" }
        if case let .recent(bucket) = kind { return "recent:\(bucket.rawValue)" }
        if kind == .active { return "active" }
        return folder ?? ""
    }

    public var title: String {
        if kind == .tasks { return "Tasks" }
        if case let .custom(group) = kind { return group.name }
        if case let .recent(bucket) = kind { return bucket.title }
        if kind == .active { return "Active" }
        return URL(filePath: folder ?? "/").lastPathComponent
    }

    public var folder: String? {
        guard case let .folder(folder) = kind else { return nil }

        return folder
    }

    public var lastPrompt: Date { sessions.first?.lastPrompt ?? .distantPast }

    public var custom: CustomGroup? {
        guard case let .custom(group) = kind else { return nil }

        return group
    }
}

public struct SessionGrouping: Sendable {
    public let mode: GroupingMode
    public let customGroups: [CustomGroup]
    public let repositoryRoots: [String: String]
    public let gitRoots: Set<String>
    public let showsHeadless: Bool
    public let now: Date
    public let calendar: Calendar
    private let recentBoundaries: RecentBucket.Boundaries?

    public init(mode: GroupingMode, customGroups: [CustomGroup], repositoryRoots: [String: String], gitRoots: Set<String> = [], showsHeadless: Bool = false, now: Date = .now, calendar: Calendar = .current) {
        self.mode = mode
        self.customGroups = customGroups
        self.repositoryRoots = repositoryRoots
        self.gitRoots = gitRoots
        self.showsHeadless = showsHeadless
        self.now = now
        self.calendar = calendar
        recentBoundaries = mode == .flat ? RecentBucket.Boundaries(now: now, calendar: calendar) : nil
    }

    public func visible(_ sessions: [SessionSummary]) -> [SessionSummary] {
        showsHeadless ? sessions : sessions.filter { !$0.isHeadless }
    }

    public func kind(forFolder folder: String, lastPrompt: Date) -> SessionGroup.Kind {
        if mode == .tasks { return .tasks }
        if let group = customGroups.first(where: { $0.matches(folder) }) { return .custom(group) }
        let root = repositoryRoots[folder] ?? folder
        guard let recentBoundaries, !gitRoots.contains(root) else { return .folder(root) }

        let bucket = recentBoundaries.bucket(for: lastPrompt)
        return .recent(bucket == .yesterday ? .thisWeek : bucket)
    }

    public func groups(_ sessions: [SessionSummary]) -> [SessionGroup] {
        let byKind = Dictionary(grouping: sessions) { kind(forFolder: $0.checkout, lastPrompt: $0.lastPrompt) }
            .mapValues { $0.sorted { ($0.lastPrompt, $1.id) > ($1.lastPrompt, $0.id) } }
        if mode == .tasks {
            return byKind[.tasks].map { [SessionGroup(kind: .tasks, sessions: $0)] } ?? []
        }

        let custom = customGroups.map { SessionGroup(kind: .custom($0), sessions: byKind[.custom($0)] ?? []) }
        let folders = byKind.compactMap { kind, sessions in if case .folder = kind { SessionGroup(kind: kind, sessions: sessions) } else { nil } }
            .sorted { $0.lastPrompt > $1.lastPrompt }
        let recent = RecentBucket.allCases.compactMap { bucket in byKind[.recent(bucket)].map { SessionGroup(kind: .recent(bucket), sessions: $0) } }
        return Self.place(custom, among: folders + recent)
    }

    public func active(_ sessions: [SessionSummary], live: [String: LiveSession]) -> [SessionSummary] {
        sessions
            .filter { live[$0.id]?.status != nil }
            .sorted { ($0.lastPrompt, $1.id) > ($1.lastPrompt, $0.id) }
    }

    public static func place(_ custom: [SessionGroup], among automatic: [SessionGroup]) -> [SessionGroup] {
        var placed = automatic
        var next = 0
        for group in custom {
            next = min(max(group.custom?.slot ?? next, next), placed.count)
            placed.insert(group, at: next)
            next += 1
        }
        return placed
    }

    public static func moving(_ groups: [SessionGroup], from source: Int, to destination: Int) -> [CustomGroup] {
        var order = groups
        order.insert(order.remove(at: source), at: destination > source ? destination - 1 : destination)
        return order.enumerated().compactMap { index, group in
            guard var custom = group.custom else { return nil }

            custom.slot = index
            return custom
        }
    }
}

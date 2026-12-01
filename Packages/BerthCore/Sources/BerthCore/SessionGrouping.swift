import Foundation

public enum GroupingMode: String, CaseIterable, Sendable {
    case flat, repository

    public var title: String { self == .flat ? "Activity" : "Repository" }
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
        let today = calendar.startOfDay(for: now)
        let day = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        self = day >= 0 ? .today : day == -1 ? .yesterday : day >= -6 ? .thisWeek : .older
    }
}

public struct SessionGroup: Identifiable, Sendable, Equatable {
    public enum Kind: Hashable, Sendable {
        case custom(CustomGroup)
        case folder(String)
        case flat
    }

    public let kind: Kind
    public let sessions: [SessionSummary]

    public init(kind: Kind, sessions: [SessionSummary]) {
        self.kind = kind
        self.sessions = sessions
    }

    public var id: String {
        if case let .custom(group) = kind { return "custom:\(group.id.uuidString)" }
        if kind == .flat { return "flat" }
        return folder ?? ""
    }

    public var title: String {
        if case let .custom(group) = kind { return group.name }
        if kind == .flat { return "Recent" }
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

    public init(mode: GroupingMode, customGroups: [CustomGroup], repositoryRoots: [String: String]) {
        self.mode = mode
        self.customGroups = customGroups
        self.repositoryRoots = repositoryRoots
    }

    public func kind(forFolder folder: String) -> SessionGroup.Kind {
        if let group = customGroups.first(where: { $0.matches(folder) }) { return .custom(group) }
        if mode == .flat { return .flat }
        return .folder(repositoryRoots[folder] ?? folder)
    }

    public func groups(_ sessions: [SessionSummary]) -> [SessionGroup] {
        let byKind = Dictionary(grouping: sessions) { kind(forFolder: $0.checkout) }
            .mapValues { $0.sorted { ($0.lastPrompt, $1.id) > ($1.lastPrompt, $0.id) } }
        let custom = customGroups.map { SessionGroup(kind: .custom($0), sessions: byKind[.custom($0)] ?? []) }
        let automatic = byKind.filter { if case .custom = $0.key { false } else { true } }
            .map { SessionGroup(kind: $0.key, sessions: $0.value) }
            .sorted { $0.lastPrompt > $1.lastPrompt }
        return Self.place(custom, among: automatic)
    }

    public static func needingYou(_ sessions: [SessionSummary], tasks: [SessionTask], waiting: Set<String>) -> [GroupEntry] {
        let single = sessions.filter { waiting.contains($0.id) }.map { (entry: GroupEntry.session($0.id), id: $0.id, prompt: $0.lastPrompt) }
        let grouped = tasks.compactMap { task -> (entry: GroupEntry, id: String, prompt: Date)? in
            guard let newest = task.sessions.filter({ waiting.contains($0.id) }).map(\.lastPrompt).max() else { return nil }

            return (.task(task.id), task.id, newest)
        }
        return (single + grouped)
            .sorted { ($0.prompt, $1.id) > ($1.prompt, $0.id) }
            .map(\.entry)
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

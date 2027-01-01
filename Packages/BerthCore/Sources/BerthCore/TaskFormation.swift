import Foundation

public struct IssueRef: Codable, Hashable, Sendable {
    public let repository: String
    public let number: Int

    public init(repository: String, number: Int) {
        self.repository = repository.lowercased()
        self.number = number
    }

    public var key: String { "issue:\(repository)#\(number)" }

    public var url: URL? { URL(string: "https://github.com/\(repository)/issues/\(number)") }

    public static func shortNumbers(in text: String) -> [Int] {
        guard text.contains("#") || text.localizedCaseInsensitiveContains("issue") else { return [] }

        let prose = text.replacing(/\[[^\]\n]{0,40}#[0-9]+[^\]\n]*\]/, with: "")
        let words = prose.matches(of: /(?i:\bissues?\s+#?)([0-9]{1,7})\b/).map(\.1)
        let hashes = prose.matches(of: /(?:^|[^\w\/&#.])#([0-9]{1,7})\b/).map(\.1)
        return (words + hashes).reduce(into: []) { numbers, digits in
            guard let number = Int(digits), number > 0, !numbers.contains(number) else { return }

            numbers.append(number)
        }
    }

    public static func typed(in text: String) -> [Self] {
        guard text.contains("/issues/") else { return [] }

        return text.matches(of: /github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/issues\/([0-9]+)/).compactMap { match in
            Int(match.3).map { Self(repository: "\(match.1)/\(match.2)", number: $0) }
        }
    }
}

extension PullRequestLink {
    var key: String { "pr:\(repository.lowercased())#\(number)" }
}

public struct StoredTask: Codable, Hashable, Identifiable, Sendable {
    public enum Origin: String, Codable, Sendable {
        case auto, local, agent
    }

    public var id: String
    public var name: String?
    public var issue: IssueRef?
    public var origin: Origin
    public var sessionIDs: [String]
    public var excluded: [String]
    public var agentEdited: Bool?

    public init(id: String = "task:\(UUID().uuidString.lowercased())", name: String? = nil, issue: IssueRef? = nil, origin: Origin, sessionIDs: [String] = [], excluded: [String] = []) {
        self.id = id
        self.name = name
        self.issue = issue
        self.origin = origin
        self.sessionIDs = sessionIDs
        self.excluded = excluded
    }
}

public struct TaskSession: Sendable, Equatable {
    public let id: String
    public let lastPrompt: Date
    public let repository: String?
    public let repositories: Set<String>
    public let typedIssues: [IssueRef]
    public let closingIssues: [IssueRef]
    public let pullRequests: [PullRequestLink]
    public let issuePullRequests: [PullRequestLink]
    public let branches: [String]

    public init(id: String, lastPrompt: Date, repository: String?, repositories: Set<String>, typedIssues: [IssueRef] = [], closingIssues: [IssueRef] = [], pullRequests: [PullRequestLink] = [], issuePullRequests: [PullRequestLink] = [], branches: [String] = []) {
        self.id = id
        self.lastPrompt = lastPrompt
        self.repository = repository
        self.repositories = repositories
        self.typedIssues = typedIssues
        self.closingIssues = closingIssues
        self.pullRequests = pullRequests
        self.issuePullRequests = issuePullRequests
        self.branches = branches
    }

    var spannedRepositories: Set<String> {
        repositories.union(issuePullRequests.map { $0.repository.lowercased() })
    }

    var isSweep: Bool {
        pullRequests.count >= TaskFormation.sweepPullRequests || Set(typedIssues).count >= TaskFormation.sweepIssues
    }

    var issues: [IssueRef] {
        isSweep ? [] : Array(NSOrderedSet(array: typedIssues + closingIssues).array.compactMap { $0 as? IssueRef }.prefix(TaskFormation.maxIssues))
    }

    var pullRequestKeys: [String] { (pullRequests + issuePullRequests).map(\.key) }

    public var keys: [String] {
        isSweep ? [] : issues.map(\.key) + pullRequestKeys
    }
}

public struct TaskSuggestion: Hashable, Sendable {
    public let key: String
    public let taskID: String?
    public let sessionIDs: [String]
}

public struct TaskState: Codable, Equatable, Sendable {
    public var version = 1
    public var tasks: [StoredTask] = []
    public var dismissed: Set<String> = []

    public init(tasks: [StoredTask] = [], dismissed: Set<String> = []) {
        self.tasks = tasks
        self.dismissed = dismissed
    }

    public static func stored(_ json: String?) -> (state: Self, unreadable: [String]) {
        guard let json, let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return (Self(), []) }

        let fragments = (object["tasks"] as? [Any] ?? []).compactMap { element in
            (try? JSONSerialization.data(withJSONObject: element, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) }
        }
        let decoded = fragments.map { (fragment: $0, task: try? JSONDecoder().decode(StoredTask.self, from: Data($0.utf8))) }
        let dismissed = Set(object["dismissed"] as? [String] ?? [])
        return (Self(tasks: decoded.compactMap(\.task), dismissed: dismissed), decoded.filter { $0.task == nil }.map(\.fragment))
    }

    public func storage(keeping unreadable: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let readable = tasks.compactMap { (try? encoder.encode($0)).map { String(decoding: $0, as: UTF8.self) } }
        let dismissedJSON = (try? encoder.encode(dismissed.sorted())).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return #"{"version":\#(version),"tasks":[\#((readable + unreadable).joined(separator: ","))],"dismissed":\#(dismissedJSON)}"#
    }

    public mutating func continuing(_ continued: [String: String]) {
        let follow = { (ids: [String]) in ids.map { continued[$0] ?? $0 }.reduce(into: [String]()) { ids, id in if !ids.contains(id) { ids.append(id) } } }
        for index in tasks.indices {
            tasks[index].sessionIDs = follow(tasks[index].sessionIDs)
            tasks[index].excluded = follow(tasks[index].excluded)
        }
    }

    public mutating func rename(_ id: String, to name: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tasks[index].name = trimmed.isEmpty ? nil : trimmed
    }

    public mutating func remove(_ sessionID: String, from id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }

        tasks[index].sessionIDs.removeAll { $0 == sessionID }
        if !tasks[index].excluded.contains(sessionID) { tasks[index].excluded.append(sessionID) }
    }

    public mutating func delete(_ id: String, dismissing keys: Set<String>) {
        guard let task = tasks.first(where: { $0.id == id }) else { return }

        tasks.removeAll { $0.id == id }
        if task.origin == .auto { dismissed.formUnion(keys + (task.issue.map { [$0.key] } ?? [])) }
    }

    public mutating func join(_ sessionIDs: [String], to id: String) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }

        for other in tasks.indices where other != index { tasks[other].sessionIDs.removeAll { sessionIDs.contains($0) } }
        for sessionID in sessionIDs where !tasks[index].sessionIDs.contains(sessionID) {
            tasks[index].sessionIDs.append(sessionID)
        }
        tasks[index].excluded.removeAll { sessionIDs.contains($0) }
    }

    @discardableResult
    public mutating func makeTask(_ sessionIDs: [String], origin: StoredTask.Origin, name: String? = nil) -> String {
        let task = StoredTask(name: name, origin: origin)
        tasks.append(task)
        join(sessionIDs, to: task.id)
        return task.id
    }
}

public enum TaskFormation {
    static let sweepPullRequests = 6
    static let sweepIssues = 4
    static let maxIssues = 3
    static let genericBranches: Set = ["main", "master", "develop", "dev", "trunk", "wip", "fix", "test", "tmp", "HEAD"]

    public static func form(_ stored: TaskState, sessions: [TaskSession], keepsUnlisted: Bool = false, makeID: () -> String = { "task:\(UUID().uuidString.lowercased())" }) -> (state: TaskState, shown: [StoredTask], suggestions: [TaskSuggestion]) {
        var state = stored
        let byID = Dictionary(sessions.map { ($0.id, $0) }) { first, _ in first }
        let ordered = sessions.sorted { ($0.lastPrompt, $1.id) > ($1.lastPrompt, $0.id) }
        for index in state.tasks.indices {
            let task = state.tasks[index]
            let excluded = Set(task.excluded)
            state.tasks[index].sessionIDs = task.sessionIDs.filter { (keepsUnlisted || byID[$0] != nil) && !excluded.contains($0) }
            state.tasks[index].excluded = task.excluded.filter { keepsUnlisted || byID[$0] != nil }
        }

        var memberOf = Dictionary(state.tasks.flatMap { task in task.sessionIDs.map { ($0, task.id) } }) { first, _ in first }
        let excludedBy = state.tasks.indices.reduce(into: [String: Set<Int>]()) { excludedBy, index in
            for id in state.tasks[index].excluded { excludedBy[id, default: []].insert(index) }
        }
        let tasksByIssue = Dictionary(grouping: state.tasks.indices.filter { state.tasks[$0].issue != nil }) { state.tasks[$0].issue }
        var tasksByPullRequest = state.tasks.indices.reduce(into: [String: Set<Int>]()) { owners, index in
            for key in state.tasks[index].sessionIDs.flatMap({ byID[$0]?.pullRequestKeys ?? [] }) { owners[key, default: []].insert(index) }
        }
        for session in ordered where memberOf[session.id] == nil {
            let barred = excludedBy[session.id] ?? []
            let byIssue = session.issues.lazy.filter { !state.dismissed.contains($0.key) }.compactMap { issue in tasksByIssue[issue]?.first { !barred.contains($0) } }.first
            let byPullRequest = Set(session.keys).subtracting(state.dismissed).reduce(into: Set<Int>()) { $0.formUnion(tasksByPullRequest[$1] ?? []) }.subtracting(barred)
            let matches = byPullRequest.union(byIssue.map { [$0] } ?? [])
            guard matches.count == 1, let index = matches.first else { continue }

            state.tasks[index].sessionIDs.append(session.id)
            memberOf[session.id] = state.tasks[index].id
            for key in byID[session.id]?.pullRequestKeys ?? [] { tasksByPullRequest[key, default: []].insert(index) }
        }

        let blockedBy = Dictionary(uniqueKeysWithValues: Set(excludedBy.values.joined()).map { ($0, owned(by: state.tasks[$0], in: byID)) })
        let keyed = ordered.filter { memberOf[$0.id] == nil }.map { session in
            let blocked = (excludedBy[session.id] ?? []).reduce(into: Set<String>()) { $0.formUnion(blockedBy[$1] ?? []) }
            return (id: session.id, keys: Set(session.keys).subtracting(state.dismissed).subtracting(blocked))
        }
        let rank = Dictionary(ordered.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let formed = components(of: keyed)
            .map { $0.sorted { rank[$0, default: 0] < rank[$1, default: 0] } }
            .filter { $0.count >= 2 || byID[$0[0]].map { $0.spannedRepositories.count >= 2 } == true }
            .sorted { rank[$0[0], default: 0] < rank[$1[0], default: 0] }
        for members in formed {
            let task = StoredTask(id: makeID(), origin: .auto, sessionIDs: members)
            state.tasks.append(task)
            for member in members { memberOf[member] = task.id }
        }

        let sessionsByID = Dictionary(grouping: ordered, by: \.id)
        var held = Set(state.tasks.compactMap(\.issue))
        for index in state.tasks.indices where state.tasks[index].issue == nil {
            let members = Set(state.tasks[index].sessionIDs).sorted { rank[$0, default: 0] < rank[$1, default: 0] }
            let named = members.flatMap { sessionsByID[$0] ?? [] }.flatMap(\.issues).filter { !state.dismissed.contains($0.key) && !held.contains($0) }
            let counts = Dictionary(named.map { ($0, 1) }, uniquingKeysWith: +)
            state.tasks[index].issue = named.max { counts[$0, default: 0] < counts[$1, default: 0] }
            if let issue = state.tasks[index].issue { held.insert(issue) }
        }

        let isShown = { (task: StoredTask) in
            task.sessionIDs.count >= 2 || task.name != nil || task.origin != .auto
                || task.sessionIDs.count == 1 && (byID[task.sessionIDs[0]]?.spannedRepositories.count ?? 0) >= 2
        }
        state.tasks.removeAll { task in
            task.origin == .auto && (task.sessionIDs.isEmpty || !isShown(task) && task.excluded.isEmpty)
        }
        let shown = state.tasks.filter(isShown)
        return (state, shown, suggestions(for: ordered, tasks: shown, dismissed: state.dismissed))
    }

    private static func components(of items: [(id: String, keys: Set<String>)]) -> [[String]] {
        let keyed = items.filter { !$0.keys.isEmpty }
        var parents = Array(keyed.indices)
        var firstHolder: [String: Int] = [:]
        for (index, item) in keyed.enumerated() {
            for key in item.keys {
                guard let holder = firstHolder[key] else {
                    firstHolder[key] = index
                    continue
                }

                parents[root(of: index, in: &parents)] = root(of: holder, in: &parents)
            }
        }

        var slots: [Int: Int] = [:]
        var members: [[String]] = []
        for index in keyed.indices {
            let root = root(of: index, in: &parents)
            if let slot = slots[root] {
                members[slot].append(keyed[index].id)
            } else {
                slots[root] = members.count
                members.append([keyed[index].id])
            }
        }
        return members
    }

    private static func root(of index: Int, in parents: inout [Int]) -> Int {
        var current = index
        while parents[current] != current {
            parents[current] = parents[parents[current]]
            current = parents[current]
        }
        return current
    }

    private static func owned(by task: StoredTask, in sessions: [String: TaskSession]) -> Set<String> {
        Set((task.issue.map { [$0.key] } ?? []) + task.sessionIDs.flatMap { sessions[$0]?.pullRequestKeys ?? [] })
    }

    private static func suggestions(for sessions: [TaskSession], tasks: [StoredTask], dismissed: Set<String>) -> [TaskSuggestion] {
        let taskOf = Dictionary(tasks.flatMap { task in task.sessionIDs.map { ($0, task) } }) { first, _ in first }
        let swept = sessions.filter { !$0.isSweep }
        let byBranch = Dictionary(grouping: swept.flatMap { session in session.branches.filter { !genericBranches.contains($0) }.map { ($0, session) } }, by: \.0)
        return byBranch.keys.sorted().compactMap { branch in
            let named = byBranch[branch]?.map(\.1) ?? []
            let key = "branch:\(branch)"
            let taskIDs = Set(named.compactMap { taskOf[$0.id]?.id })
            guard !dismissed.contains(key), Set(named.compactMap(\.repository)).count >= 2, taskIDs.count <= 1 else { return nil }

            let task = named.lazy.compactMap { taskOf[$0.id] }.first
            let loose = named.filter { taskOf[$0.id] == nil && task?.excluded.contains($0.id) != true }
            guard !loose.isEmpty else { return nil }

            return TaskSuggestion(key: key, taskID: task?.id, sessionIDs: loose.map(\.id))
        }
    }
}

public enum GroupEntry: Hashable, Sendable {
    case session(String)
    case task(String)
}

public struct SessionTask: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let issue: IssueRef?
    public let sessions: [SessionSummary]

    public init(id: String, title: String, issue: IssueRef?, sessions: [SessionSummary]) {
        self.id = id
        self.title = title
        self.issue = issue
        self.sessions = sessions
    }

    public static func entries(of sessions: [SessionSummary], tasks: [Self], liveIDs: Set<String> = []) -> [GroupEntry] {
        let taskOf = Dictionary(tasks.flatMap { task in task.sessions.map { ($0.id, task) } }) { first, _ in first }
        return sessions.compactMap { session in
            guard let task = taskOf[session.id] else { return liveIDs.contains(session.id) ? nil : .session(session.id) }
            guard !task.sessions.contains(where: { liveIDs.contains($0.id) }) else { return nil }

            return task.sessions.first?.id == session.id ? .task(task.id) : nil
        }
    }

    public static func activeEntries(of live: [SessionSummary], tasks: [Self]) -> [GroupEntry] {
        taskEntries(of: live, tasks: tasks)
    }

    public static func taskEntries(of sessions: [SessionSummary], tasks: [Self]) -> [GroupEntry] {
        let taskOf = Dictionary(tasks.flatMap { task in task.sessions.map { ($0.id, task.id) } }) { first, _ in first }
        var shown = Set<String>()
        return sessions.compactMap { session in
            guard let taskID = taskOf[session.id] else { return .session(session.id) }

            return shown.insert(taskID).inserted ? .task(taskID) : nil
        }
    }

    public static func orderedMembers(_ members: [String], parentLinks: [String: String], driven: Set<String>) -> [String] {
        let memberIDs = Set(members)
        let links = members.compactMap { id -> (parent: String, child: String)? in
            guard driven.contains(id), let parent = parentLinks[id], parent != id, memberIDs.contains(parent) else { return nil }

            return (parent, id)
        }
        let children = Dictionary(grouping: links, by: \.parent).mapValues { $0.map(\.child) }
        let attached = Set(links.map(\.child))
        var ordered: [String] = []
        var shown = Set<String>()
        func append(_ id: String) {
            guard shown.insert(id).inserted else { return }

            ordered.append(id)
            for child in children[id, default: []] { append(child) }
        }
        for id in members where !attached.contains(id) { append(id) }
        for id in members where !shown.contains(id) { append(id) }
        return ordered
    }
}

public struct TaskFormationMemo {
    public typealias Result = (state: TaskState, shown: [StoredTask], suggestions: [TaskSuggestion])

    private var last: (tasks: TaskState, version: Int, keepsUnlisted: Bool, result: Result)?

    public init() {}

    public mutating func form(_ tasks: TaskState, sessions: [TaskSession], version: Int, keepsUnlisted: Bool = false) -> Result {
        if let last, last.version == version, last.keepsUnlisted == keepsUnlisted, last.tasks == tasks { return last.result }

        let result = TaskFormation.form(tasks, sessions: sessions, keepsUnlisted: keepsUnlisted)
        last = nil
        if result.state == tasks { last = (tasks, version, keepsUnlisted, result) }
        return result
    }
}

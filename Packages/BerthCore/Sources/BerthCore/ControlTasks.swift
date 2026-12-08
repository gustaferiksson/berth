import Foundation

public extension TaskState {
    mutating func makeAgentTask(name: String, sessionIDs: [String]) -> String {
        let previous = tasks
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = makeTask(sessionIDs, origin: .agent, name: trimmed.isEmpty ? "Task" : trimmed)
        recordAgentMembershipChanges(from: previous)
        return id
    }

    mutating func agentJoin(_ sessionIDs: [String], to taskID: String) {
        let previous = tasks
        join(sessionIDs, to: taskID)
        recordAgentMembershipChanges(from: previous)
    }

    @discardableResult
    mutating func agentRemove(_ sessionID: String) -> Bool {
        guard let index = tasks.firstIndex(where: { $0.sessionIDs.contains(sessionID) }) else { return false }

        remove(sessionID, from: tasks[index].id)
        tasks[index].agentEdited = true
        return true
    }

    mutating func agentRename(_ taskID: String, to name: String) {
        guard let index = tasks.firstIndex(where: { $0.id == taskID }) else { return }

        let previousName = tasks[index].name
        rename(taskID, to: name)
        if tasks[index].name != previousName { tasks[index].agentEdited = true }
    }

    mutating func joinParent(child: String, parent: String, parentTitle: String) {
        guard child != parent else { return }
        guard let task = tasks.first(where: { $0.sessionIDs.contains(parent) }) else {
            _ = makeAgentTask(name: parentTitle, sessionIDs: [parent, child])
            return
        }
        guard !task.sessionIDs.contains(child), !task.excluded.contains(child) else { return }

        agentJoin([child], to: task.id)
    }

    private mutating func recordAgentMembershipChanges(from previous: [StoredTask]) {
        for index in previous.indices where tasks[index].sessionIDs != previous[index].sessionIDs || tasks[index].excluded != previous[index].excluded {
            tasks[index].agentEdited = true
        }
    }
}

public enum ControlReference: Equatable, Sendable {
    case found(String)
    case unknown
    case ambiguous

    public static func resolveSession(_ reference: String, in sessions: [(sessionID: String, tabID: String?)]) -> Self {
        guard !reference.isEmpty else { return .unknown }

        if sessions.contains(where: { $0.sessionID == reference }) { return .found(reference) }

        let prefix = reference.lowercased()
        let matches = sessions.filter { $0.tabID?.lowercased().hasPrefix(prefix) == true }
        guard let match = matches.first else { return .unknown }

        return matches.count == 1 ? .found(match.sessionID) : .ambiguous
    }

    public static func resolveTask(_ reference: String, in tasks: [StoredTask], title: (StoredTask) -> String) -> Self {
        guard !reference.isEmpty else { return .unknown }

        if tasks.contains(where: { $0.id == reference }) { return .found(reference) }

        let matches = tasks.filter { title($0).caseInsensitiveCompare(reference) == .orderedSame }
        guard let match = matches.first else { return .unknown }

        return matches.count == 1 ? .found(match.id) : .ambiguous
    }
}

public struct ControlDrives: Sendable {
    public static let window: TimeInterval = 60

    private struct Drive {
        var expires: Date?
        var waits = 0
    }

    private var drives: [String: Drive] = [:]

    public init() {}

    public mutating func record(_ child: String, now: Date) {
        drives[child, default: Drive()].expires = now.addingTimeInterval(Self.window)
    }

    public mutating func beginWait(_ child: String) {
        drives[child, default: Drive()].waits += 1
    }

    public mutating func endWait(_ child: String, now: Date) {
        guard let drive = drives[child], drive.waits > 0 else { return }

        drives[child]?.waits -= 1
        record(child, now: now)
    }

    public func isControlled(_ child: String, now: Date) -> Bool {
        guard let drive = drives[child] else { return false }

        return drive.waits > 0 || drive.expires.map { now < $0 } == true
    }

    public mutating func release(_ child: String) {
        drives.removeValue(forKey: child)
    }

    public func nextExpiry(now: Date) -> Date? {
        drives.values.compactMap { drive in
            guard drive.waits == 0, let expires = drive.expires, now < expires else { return nil }

            return expires
        }.min()
    }
}

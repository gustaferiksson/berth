import Foundation

public struct BackgroundWait: Codable, Equatable, Sendable {
    public let tasks: String
    public let since: Date?
    public let waitsOnAgent: Bool

    public var title: String { "Waiting on \(tasks)" }

    public init(tasks: String, since: Date?, waitsOnAgent: Bool = false) {
        self.tasks = tasks
        self.since = since
        self.waitsOnAgent = waitsOnAgent
    }

    // Claude stays busy while its last call is a wait, so the status alone can't tell waiting from working.
    public init?(entries: [RemoteEntry], tasks: () -> [SessionBackgroundTask]) {
        let entries = entries.filter { $0.toolID?.hasPrefix("repl_") != true }
        let waitIDs = Set(entries.filter { $0.kind == .toolUse && Self.isWait($0) }.compactMap(\.toolID))
        let answeredIDs = Set(entries.filter { $0.kind == .toolResult }.compactMap(\.toolID))
        let streak = entries.reversed().prefix { waitIDs.contains($0.toolID ?? "") }
        guard streak.contains(where: { $0.kind == .toolUse && !answeredIDs.contains($0.toolID ?? "") }) else { return nil }

        let running = tasks().filter { $0.status == .running && !$0.runsInForeground }
        guard !running.isEmpty else { return nil }

        let counts = [(SessionBackgroundTask.Kind.agent, "agent", "agents"), (.shell, "shell", "shells"), (.monitor, "monitor", "monitors")].compactMap { kind, one, many -> String? in
            let count = running.count { $0.kind == kind }
            return count == 0 ? nil : "\(count) \(count == 1 ? one : many)"
        }
        self.init(tasks: counts.isEmpty ? "background tasks" : counts.formatted(.list(type: .and)), since: streak.compactMap(\.date).min(), waitsOnAgent: running.contains { $0.kind == .agent })
    }

    static func isWait(_ use: RemoteEntry) -> Bool {
        let input = use.text.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        switch use.name {
        case "Poll", "Monitor": return true
        case "TaskOutput": return input["block"] as? Bool ?? true
        case "Bash": return input["run_in_background"] as? Bool != true && isSleepCommand(input["command"] as? String ?? "")
        case "REPL": return isSleepScript(input["code"] as? String ?? "")
        default: return false
        }
    }

    static func isSleepCommand(_ command: String) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("until ") || trimmed.hasPrefix("while ") { return trimmed.contains("sleep") && trimmed.hasSuffix("done") }

        let statements = trimmed.split(whereSeparator: { ";&\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
        return !statements.isEmpty && statements.allSatisfy { $0 == "wait" || $0.wholeMatch(of: /sleep\s+[0-9.]+[smhd]?/) != nil }
    }

    static func isSleepScript(_ code: String) -> Bool {
        let rest = code.replacing(/await\s+(sleep\(\s*[0-9_.]+\s*\)|\$`sleep\s+[0-9.]+`)\s*;?/, with: "")
        return rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rest != code
    }
}

import Foundation

public nonisolated struct UsageGroup: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case claude = "Claude"
        case codex = "Codex"
        case antigravity = "Antigravity"
    }

    public struct ModelGroup: Sendable, Equatable {
        public let name: String
        public let windows: [UsageWindow]
    }

    public let kind: Kind
    public let windows: [UsageWindow]
    public let staleSince: Date?
    public let subtitle: String?
    public let alsoTracked: [ModelGroup]

    public var session: UsageWindow? { windows.first { $0.length < 2 * 86_400 } }
    public var week: UsageWindow? { windows.first { $0.length >= 2 * 86_400 } }

    public static func longWindowTitle(in groups: [Self]) -> String {
        let titles = groups.compactMap { $0.week?.title }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return titles.isEmpty ? "Week" : titles.joined(separator: " / ")
    }

    public var id: String { name }
    public var name: String { kind.rawValue }

    public static func groups(claude: PlanUsage?, codex: CodexUsage?, antigravity: AntigravityUsage? = nil, at now: Date) -> [Self] {
        let claudeGroup = claude.map { Self(kind: .claude, windows: $0.current(at: now), staleSince: nil, subtitle: nil, alsoTracked: []) }
        let codexGroup = codex.map { usage in
            Self(kind: .codex, windows: usage.usage.current(at: now), staleSince: usage.isStale(at: now) ? usage.recordedAt : nil, subtitle: nil, alsoTracked: [])
        }
        let groups = [claudeGroup, codexGroup].compactMap(\.self).filter { !$0.windows.isEmpty }
        guard let antigravity else { return groups }

        let modelGroups = antigravity.groups.compactMap { group -> ModelGroup? in
            guard group.name == AntigravityUsage.geminiModels || group.usage.windows.contains(where: { $0.used > 0 }) else { return nil }

            return ModelGroup(name: group.name, windows: group.usage.current(at: now))
        }
        let nearestLimit = modelGroups.max { ($0.windows.map(\.used).max() ?? 0) < ($1.windows.map(\.used).max() ?? 0) }
        guard let nearestLimit else { return groups }

        return groups + [
            Self(
                kind: .antigravity,
                windows: nearestLimit.windows,
                staleSince: antigravity.isStale(at: now) ? antigravity.recordedAt : nil,
                subtitle: nearestLimit.name,
                alsoTracked: modelGroups.filter { $0.name != nearestLimit.name }
            ),
        ]
    }
}

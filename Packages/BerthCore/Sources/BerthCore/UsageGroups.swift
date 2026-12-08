import Foundation

public nonisolated struct UsageGroup: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        case claude = "Claude"
        case codex = "Codex"
        case antigravity = "Antigravity"
    }

    public let kind: Kind
    public let windows: [UsageWindow]
    public let staleSince: Date?
    public let subtitle: String?

    public var id: String { name }
    public var name: String {
        guard let subtitle else { return kind.rawValue }

        return "\(kind.rawValue) \(subtitle)"
    }

    public static func groups(claude: PlanUsage?, codex: CodexUsage?, antigravity: AntigravityUsage? = nil, at now: Date) -> [Self] {
        let claudeGroup = claude.map { Self(kind: .claude, windows: $0.current(at: now), staleSince: nil, subtitle: nil) }
        let codexGroup = codex.map { usage in
            Self(kind: .codex, windows: usage.usage.current(at: now), staleSince: usage.isStale(at: now) ? usage.recordedAt : nil, subtitle: nil)
        }
        let groups = [claudeGroup, codexGroup].compactMap(\.self).filter { !$0.windows.isEmpty }
        guard let antigravity else { return groups }

        let staleSince = antigravity.isStale(at: now) ? antigravity.recordedAt : nil
        let antigravityGroups = antigravity.groups.compactMap { name, usage -> Self? in
            guard name == AntigravityUsage.geminiModels || usage.windows.contains(where: { $0.used > 0 }) else { return nil }

            return Self(kind: .antigravity, windows: usage.current(at: now), staleSince: staleSince, subtitle: name)
        }
        return groups + antigravityGroups
    }
}

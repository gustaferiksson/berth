import Foundation

public nonisolated struct UsageWindow: Codable, Sendable, Hashable, Identifiable {
    public enum Severity: Sendable {
        case normal, warning, critical
    }

    public let id: String
    public let title: String
    public let length: TimeInterval
    public let used: Double
    public let resetsAt: Date?

    public init(id: String, title: String, length: TimeInterval, used: Double, resetsAt: Date?) {
        self.id = id
        self.title = title
        self.length = length
        self.used = min(max(used, 0), 1)
        self.resetsAt = resetsAt
    }

    public func isCurrent(at now: Date) -> Bool {
        (resetsAt ?? .distantPast) > now
    }

    public func rolledOver(at now: Date) -> Self {
        isCurrent(at: now) ? self : Self(id: id, title: title, length: length, used: 0, resetsAt: nil)
    }

    public func pace(at now: Date) -> Double {
        guard let resetsAt else { return 0 }

        return min(max(1 - resetsAt.timeIntervalSince(now) / length, 0), 1)
    }

    public var dayDividers: [Double] {
        length == 7 * 86_400 ? (1..<7).map { Double($0) / 7 } : []
    }

    public var hourDividers: [Double] {
        let hours = Int((length / 3600).rounded())
        return length < 2 * 86_400 && hours > 1 ? (1..<hours).map { Double($0) / Double(hours) } : []
    }

    public var usedPercent: Int {
        Int((used * 100).rounded())
    }

    public func summary(at now: Date, harness: String = "Claude") -> String {
        guard let resetsAt, isCurrent(at: now) else { return "Resets when you next use \(harness) · 0% used" }

        let minutes = max(Int(resetsAt.timeIntervalSince(now) / 60), 1)
        let days = minutes / 1440
        let hours = minutes / 60 % 24
        let remaining = days > 0 ? "\(days)d \(hours)h" : hours > 0 ? "\(hours)h \(minutes % 60)m" : "\(minutes)m"
        return "Resets in \(remaining) · \(usedPercent)% used · pace \(Int((pace(at: now) * 100).rounded()))%"
    }

    public func isAhead(at now: Date) -> Bool {
        isCurrent(at: now) && used > pace(at: now)
    }

    public func severity(at now: Date) -> Severity {
        guard isCurrent(at: now), used > pace(at: now) else { return .normal }

        if used >= 0.9 { return .critical }
        return used >= 0.75 ? .warning : .normal
    }
}

public nonisolated struct CodexUsage: Codable, Sendable, Hashable {
    public static let staleAfter: TimeInterval = 3600

    public let usage: PlanUsage
    public let recordedAt: Date

    public init(usage: PlanUsage, recordedAt: Date) {
        self.usage = usage
        self.recordedAt = recordedAt
    }

    public func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(recordedAt) > Self.staleAfter
    }
}

public nonisolated struct AntigravityUsage: Codable, Sendable, Hashable {
    public struct ModelGroup: Codable, Sendable, Hashable {
        public let name: String
        public let usage: PlanUsage
    }

    public static let staleAfter: TimeInterval = 3600
    static let geminiModels = "Gemini Models"

    public let groups: [ModelGroup]
    public let recordedAt: Date

    public func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(recordedAt) > Self.staleAfter
    }

    public static func parse(_ output: String, at now: Date) -> Self? {
        let names = [geminiModels, "Claude and GPT models"]
        let windowKeys = ["Five Hour Limit Remaining": "five_hour", "Weekly Limit Remaining": "seven_day"]
        var parsed: [String: [String: UsageWindow]] = [:]

        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard fields.count == 4, names.contains(fields[0]),
                  let key = windowKeys[fields[1]], let window = PlanUsage.windows.first(where: { $0.key == key }),
                  let remaining = Double(fields[2].hasSuffix("%") ? String(fields[2].dropLast()) : fields[2]),
                  (0...100).contains(remaining), let reset = PlanUsage.date(fields[3])
            else { continue }

            parsed[fields[0], default: [:]][window.key] = UsageWindow(
                id: window.key, title: window.title, length: window.length,
                used: 1 - remaining / 100, resetsAt: reset.timeIntervalSince1970 == 0 ? nil : reset
            )
        }

        let groups = names.compactMap { name -> ModelGroup? in
            guard let group = parsed[name] else { return nil }

            return ModelGroup(name: name, usage: PlanUsage(windows: group.values.sorted { $0.length < $1.length }))
        }
        return groups.isEmpty ? nil : Self(groups: groups, recordedAt: now)
    }
}

public nonisolated struct PlanUsage: Codable, Sendable, Hashable {
    public static let windows: [(key: String, title: String, length: TimeInterval)] = [
        ("five_hour", "Session", 5 * 3600),
        ("seven_day", "Week", 7 * 86_400),
        ("seven_day_opus", "Week (Opus)", 7 * 86_400),
        ("seven_day_sonnet", "Week (Sonnet)", 7 * 86_400),
    ]

    public let windows: [UsageWindow]

    public init(windows: [UsageWindow]) {
        self.windows = windows
    }

    public func current(at now: Date) -> [UsageWindow] {
        windows.map { $0.rolledOver(at: now) }
    }

    public static func parse(_ data: Data) -> Self? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let windows = Self.windows.compactMap { key, title, length -> UsageWindow? in
            guard let window = root[key] as? [String: Any] else { return nil }

            if window["resets_at"] is NSNull || window["resets_at"] == nil {
                return UsageWindow(id: key, title: title, length: length, used: 0, resetsAt: nil)
            }

            guard let percent = (window["utilization"] as? NSNumber)?.doubleValue,
                  let resetsAt = (window["resets_at"] as? String).flatMap(date)
            else { return nil }

            return UsageWindow(id: key, title: title, length: length, used: percent / 100, resetsAt: resetsAt)
        }
        return windows.isEmpty ? nil : Self(windows: windows)
    }

    fileprivate static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

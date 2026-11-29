public nonisolated struct PermissionModeCycle: Sendable {
    private var successors = ["default": "acceptEdits", "acceptEdits": "plan", "plan": "default"]

    public init() {}

    public func next(after mode: String) -> String? {
        successors[mode]
    }

    public func reachable(from mode: String) -> [String] {
        var path = [mode]
        while let next = successors[path[path.count - 1]], !path.contains(next) { path.append(next) }
        return path
    }

    public func presses(from mode: String, to target: String) -> Int? {
        reachable(from: mode).firstIndex(of: target)
    }

    public mutating func learn(from mode: String, to next: String) {
        successors[mode] = next
    }
}

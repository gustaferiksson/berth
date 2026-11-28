public nonisolated struct PermissionModeCycle: Sendable {
    private var successors = ["default": "acceptEdits", "acceptEdits": "plan", "plan": "default"]

    public init() {}

    public func next(after mode: String) -> String? {
        successors[mode]
    }

    public mutating func learn(from mode: String, to next: String) {
        successors[mode] = next
    }
}

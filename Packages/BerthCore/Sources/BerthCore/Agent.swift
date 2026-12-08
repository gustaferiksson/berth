public enum Agent: String, Sendable, Codable, Hashable, CaseIterable {
    case claude, codex, antigravity

    public var name: String { harness.name }
}

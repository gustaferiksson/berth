import Foundation

public nonisolated struct PermissionModeCycle: Codable, Sendable {
    private static let requiredModes = ["default", "acceptEdits", "plan"]
    private static let optionalModes = ["bypassPermissions", "auto"]
    private let available: Set<String>
    private let fixedOrder: [String]?
    private var successors: [String: String] = [:]

    public init() {
        self.init(available: [])
    }

    public init(available: Set<String>) {
        self.available = available
        fixedOrder = nil
    }

    public init(fixedOrder: [String]) {
        available = Set(fixedOrder)
        self.fixedOrder = fixedOrder
    }

    public func next(after mode: String) -> String? {
        next(after: mode, available: available)
    }

    public func reachable(from mode: String) -> [String] {
        let availableModes = available.union([mode])
        var path = [mode]
        while let current = path.last, let successor = next(after: current, available: availableModes), !path.contains(successor) { path.append(successor) }
        return path
    }

    public func presses(from mode: String, to target: String) -> Int? {
        reachable(from: mode).firstIndex(of: target)
    }

    public mutating func learn(from mode: String, to next: String) {
        let modes = Self.requiredModes + Self.optionalModes
        guard modes.contains(mode), modes.contains(next) else { return }

        successors[mode] = next
    }

    public static func available(settings: Data) -> Set<String> {
        guard let root = try? JSONSerialization.jsonObject(with: settings) as? [String: Any] else { return [] }

        var available: Set<String> = []
        let permissions = root["permissions"] as? [String: Any]
        if let mode = permissions?["defaultMode"] as? String, optionalModes.contains(mode) { available.insert(mode) }
        if root["autoMode"] != nil || root["skipAutoPermissionPrompt"] as? Bool == true { available.insert("auto") }
        if root["skipDangerousModePermissionPrompt"] as? Bool == true { available.insert("bypassPermissions") }
        return available
    }

    private func next(after mode: String, available: Set<String>) -> String? {
        if let fixedOrder {
            guard let index = fixedOrder.firstIndex(of: mode) else { return nil }

            return fixedOrder[(index + 1) % fixedOrder.count]
        }
        if let next = successors[mode] { return next }

        let order = Self.requiredModes + Self.optionalModes.filter { $0 == mode || available.contains($0) }
        guard let index = order.firstIndex(of: mode) else { return nil }

        return order[(index + 1) % order.count]
    }
}

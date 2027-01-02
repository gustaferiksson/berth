import Foundation

public struct PushMutes: Codable, Equatable, Sendable {
    private var byToken: [String: Set<String>] = [:]

    public init() {}

    public mutating func set(_ muted: [String], for token: String) {
        let kinds = Set(muted).intersection(RemotePushPreferencesFeature.kinds)
        byToken[token.lowercased()] = kinds.isEmpty ? nil : kinds
    }

    public mutating func forget(_ token: String) {
        byToken[token.lowercased()] = nil
    }

    public func allows(_ alert: PushAlert, for token: String) -> Bool {
        let kind = alert == .question ? PushAlert.needsYou : alert
        return alert == .test || byToken[token.lowercased()]?.contains(kind.rawValue) != true
    }
}

import BerthCore
import Foundation

extension Store {
    var isCodexEnabled: Bool {
        Self.isEnabled(.codex)
    }

    static func isEnabled(_ agent: Agent) -> Bool {
        let key = "\(agent.rawValue)Enabled"
        return UserDefaults.standard.object(forKey: key) == nil ? !agent.harness.isOptIn : UserDefaults.standard.bool(forKey: key)
    }

    static var defaultAgent: Agent {
        let enabled = Agent.allCases.filter(isEnabled)
        let chosen = UserDefaults.standard.string(forKey: GeneralSettings.defaultAgentKey).flatMap(Agent.init(rawValue:))
        return chosen.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled.first ?? .claude
    }

    static var otherAgent: Agent? {
        Agent.allCases.first { $0 != defaultAgent && isEnabled($0) }
    }
}

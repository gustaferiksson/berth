import BerthCore
import Foundation

extension Store {
    var isCodexEnabled: Bool {
        Self.isEnabled(.codex)
    }

    var isAntigravityEnabled: Bool {
        Self.isEnabled(.antigravity)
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

    static var otherAgents: [Agent] {
        Agent.allCases.filter { $0 != defaultAgent && isEnabled($0) }
    }

    func sessionIndex(for agent: Agent) -> any SessionIndex {
        switch agent {
        case .claude: index
        case .codex: codexIndex
        case .antigravity: antigravityIndex
        }
    }

    func agentDirectory(for agent: Agent) -> URL {
        switch agent {
        case .claude: Self.claudeDirectory
        case .codex: Self.codexDirectory
        case .antigravity: Self.antigravityDirectory
        }
    }

    func applyCodexSetting() {
        let paths = ["sessions", "session_index.jsonl"].map { Self.codexDirectory.appending(path: $0).path }
        codexWatcher = isCodexEnabled ? FileWatcher(paths: paths, latency: 1) { [weak self] _ in
            self?.refresh()
            Task { await self?.refreshCodexUsage() }
        } : nil
        refresh()
        Task { await refreshCodexUsage() }
    }

    func applyAntigravitySetting() {
        let paths = ["history.jsonl", "annotations", "brain"].map { Self.antigravityDirectory.appending(path: $0).path }
        antigravityWatcher = isAntigravityEnabled ? FileWatcher(paths: paths, latency: 1) { [weak self] _ in self?.refresh() } : nil
        refresh()
    }
}

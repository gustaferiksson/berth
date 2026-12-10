#if DEBUG
import BerthCore
import Foundation

extension Snapshot {
    @MainActor
    static func driveLaunchChip(_ token: String, store: Store) async -> Bool {
        guard token.hasPrefix("chip:") else { return false }

        let parts = token.dropFirst(5).split(separator: "=", maxSplits: 1).map(String.init)
        if parts[0] == "agent", parts.count == 2, let agent = Agent(rawValue: parts[1]) {
            store.launcherLaunch = LaunchChoice(agent: agent)
            await store.loadLaunchModels(agent)
            store.launcherLaunch.settle(with: store.launchModels[agent] ?? [])
        } else if parts[0] == "model", parts.count == 2 {
            store.launcherLaunch.model = parts[1] == "default" ? "" : parts[1]
        } else if parts[0] == "effort", parts.count == 2 {
            store.launcherLaunch.effort = parts[1] == "default" ? "" : parts[1]
        } else if parts[0] != "menu" {
            fail("snapshotLauncherKeys chip: needs agent=, model=, effort= or menu")
        }
        let choice = store.launcherLaunch
        let models = store.launchModels[choice.agent] ?? []
        let efforts = choice.efforts(in: models)
        let effortLine = models.isEmpty ? "none" : efforts.isEmpty ? "part of the model" : "default, \(efforts.joined(separator: ", "))"
        print("chip: agent \(choice.agent.name), model \(choice.model.isEmpty ? "default" : choice.model), effort \(choice.effort.isEmpty ? "default" : choice.effort), stored launchModel \(Agent.allCases.map { "\($0.rawValue)=\(UserDefaults.standard.string(forKey: "launchModel.\($0.rawValue)") ?? "-")" })")
        guard parts[0] == "menu" else { return true }

        print("chip menu: agents \(Store.enabledAgents.map(\.name)), models \(models.isEmpty ? "unavailable, starts with the default" : (["default"] + models.map(\.slug)).joined(separator: ", ")), efforts \(effortLine)")
        return true
    }

    static func launchModelFixture(for agent: Agent) -> [LaunchModel] {
        switch agent {
        case .claude: [LaunchModel(slug: "opus", title: "Opus", efforts: ClaudeLaunch.efforts), LaunchModel(slug: "sonnet", title: "Sonnet", efforts: ClaudeLaunch.efforts), LaunchModel(slug: "haiku", title: "Haiku", efforts: ClaudeLaunch.efforts)]
        case .codex: [LaunchModel(slug: "gpt-fixture-1", title: "GPT Fixture 1", efforts: ["low", "medium", "high"]), LaunchModel(slug: "gpt-fixture-mini", title: "GPT Fixture Mini", efforts: ["low", "medium"])]
        case .antigravity: [LaunchModel(slug: "gemini-fixture-neon-high", title: "Gemini Fixture Neon (High)"), LaunchModel(slug: "gemini-fixture-neon-low", title: "Gemini Fixture Neon (Low)"), LaunchModel(slug: "claude-fixture-sonnet-medium", title: "Claude Fixture Sonnet (Medium)")]
        }
    }
}
#endif

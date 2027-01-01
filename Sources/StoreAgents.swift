import BerthCore
import BerthUI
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

    static var enabledAgents: [Agent] {
        Agent.allCases.filter(isEnabled)
    }

    static var defaultAgent: Agent {
        let enabled = Agent.allCases.filter(isEnabled)
        let chosen = UserDefaults.standard.string(forKey: GeneralSettings.defaultAgentKey).flatMap(Agent.init(rawValue:))
        return chosen.flatMap { enabled.contains($0) ? $0 : nil } ?? enabled.first ?? .claude
    }

    func launchAgents(on connection: MachineConnection?) -> [Agent] {
        Self.enabledAgents.filter { connection?.agents?.contains($0) != false }
    }

    func defaultAgent(on connection: MachineConnection?) -> Agent {
        let agents = launchAgents(on: connection)
        let preferred = connection?.launchOptions.flatMap { Agent(rawValue: $0.defaultAgent) } ?? Self.defaultAgent
        return agents.contains(preferred) ? preferred : agents.first ?? preferred
    }

    func launchModels(of agent: Agent, on connection: MachineConnection?) -> [LaunchModel] {
        guard let connection else { return launchModels[agent] ?? [] }

        let there = connection.launchOptions?.agents.first { $0.id == agent.rawValue }
        return there?.models?.map { LaunchModel(slug: $0.slug, title: $0.title, efforts: $0.efforts) } ?? []
    }

    func loadLaunchModels(_ agent: Agent) async {
        guard launchModels[agent]?.isEmpty != false else { return }

        #if DEBUG
        if Snapshot.output != nil || SettingsSnapshot.output != nil {
            launchModels[agent] = Snapshot.launchModelFixture(for: agent)
            return
        }
        #endif
        launchModels[agent] = await agent.harness.launchModels()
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

    // A server has no settings window to turn usage on in, and reading Codex's own files needs no sign-in.
    var readsCodexUsage: Bool { isCodexEnabled && (BerthServer.isThisProcess || UserDefaults.standard.bool(forKey: PlanUsageFetch.enabledKey)) }

    func refreshCodexUsage() async {
        guard Snapshot.output == nil else { return }
        guard readsCodexUsage else {
            codexUsage = nil
            codexUsageReadAt = .distantPast
            return
        }
        guard codexUsageReadAt.timeIntervalSinceNow < -20 else { return }

        codexUsageReadAt = .now
        let own = await Task.detached { [directory = Self.codexDirectory] in CodexUsage.latest(in: directory) }.value
        let usage = ([own] + machines.connections.map(\.codexUsage)).compactMap(\.self).max { $0.recordedAt < $1.recordedAt }
        if usage != codexUsage { codexUsage = usage }
    }

    func refreshAntigravityUsage() async {
        guard Snapshot.output == nil else { return }
        guard UserDefaults.standard.bool(forKey: PlanUsageFetch.enabledKey), isAntigravityEnabled else {
            antigravityUsage = nil
            antigravityUsageFetchedAt = .distantPast
            return
        }

        let startedAt = Date.now
        guard !isFetchingAntigravityUsage, startedAt.timeIntervalSince(antigravityUsageFetchedAt) >= 300 else { return }

        isFetchingAntigravityUsage = true
        antigravityUsageFetchedAt = startedAt
        let usage = await Task.detached { await AntigravityUsageFetch.fetch() }.value
        isFetchingAntigravityUsage = false

        guard UserDefaults.standard.bool(forKey: PlanUsageFetch.enabledKey), isAntigravityEnabled else {
            antigravityUsage = nil
            antigravityUsageFetchedAt = .distantPast
            return
        }

        if let usage { antigravityUsage = usage }
    }

    static func scanCache(named name: String) -> URL? {
        guard Snapshot.output == nil || Snapshot.cachesScans else { return nil }

        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth")
            .appending(path: "scan-\(name).json")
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
        let paths = ["history.jsonl", "cache/last_conversations.json", "annotations", "brain", "conversations"].map { Self.antigravityDirectory.appending(path: $0).path }
        antigravityWatcher = isAntigravityEnabled ? FileWatcher(paths: paths, latency: 1) { [weak self] _ in self?.refresh() } : nil
        refresh()
        Task { await refreshAntigravityUsage() }
    }

    func scheduleLiveExpiry() {
        let now = Date.now.timeIntervalSince1970
        let expiry = liveBySession.values.filter { $0.kind == "tab" && $0.status == "busy" }.compactMap { $0.statusUpdatedAt.map { $0 / 1000 + LiveProbe.busyWindow } }.filter { $0 > now }.min()
        guard expiry != liveExpiry?.date else { return }

        liveExpiry?.task.cancel()
        liveExpiry = nil
        guard let expiry else { return }

        let task = Task { [weak self] in
            guard await (try? Task.sleep(for: .seconds(expiry - now + 1))) != nil else { return }

            self?.liveExpiry = nil
            self?.refreshLive()
        }
        liveExpiry = (expiry, task)
    }
}

import BerthCore
import SwiftUI

struct AgentsSettings: View {
    let page: SettingsTab
    @Environment(Store.self) private var store
    @AppStorage(GeneralSettings.claudeKey) private var isClaudeEnabled = true
    @AppStorage(GeneralSettings.codexKey) private var isCodexEnabled = false
    @AppStorage(GeneralSettings.antigravityKey) private var isAntigravityEnabled = false
    @AppStorage(GeneralSettings.defaultAgentKey) private var defaultAgent = Agent.claude.rawValue
    @AppStorage(GeneralSettings.claudeModelKey) private var claudeModel = ""
    @AppStorage(GeneralSettings.claudeEffortKey) private var claudeEffort = ""
    @AppStorage(GeneralSettings.codexModelKey) private var codexModel = ""
    @AppStorage(GeneralSettings.codexEffortKey) private var codexEffort = ""
    @AppStorage(GeneralSettings.antigravityModelKey) private var antigravityModel = ""

    private var codexModels: [CodexModel] { CodexModels.load(from: Store.codexDirectory) }

    private var enabledAgents: [Agent] {
        var agents: [Agent] = []
        if isClaudeEnabled { agents.append(.claude) }
        if isCodexEnabled { agents.append(.codex) }
        if isAntigravityEnabled { agents.append(.antigravity) }
        return agents
    }

    var body: some View {
        let codexModels = codexModels
        let antigravityModels = store.launchModels[.antigravity] ?? []
        let hidden: Set<SettingID> = Set(codexModels.isEmpty ? [.codexModel, .codexEffort] : []).union(antigravityModels.isEmpty ? [.antigravityModel] : [])
        SettingsForm(page: page, hidden: hidden, values: [.claude: isClaudeEnabled ? "On" : "Off", .codex: isCodexEnabled ? "On" : "Off", .antigravity: isAntigravityEnabled ? "On" : "Off"]) { id in
            row(id, codexModels: codexModels, antigravityModels: antigravityModels)
        }
        .task(id: isAntigravityEnabled) {
            if isAntigravityEnabled { await store.loadLaunchModels(.antigravity) }
        }
    }

    @ViewBuilder
    private func row(_ id: SettingID, codexModels: [CodexModel], antigravityModels: [LaunchModel]) -> some View {
        let enabledAgents = enabledAgents
        let isLocked = enabledAgents.count == 1
        if id == .newSessionAgent {
            Picker(selection: Binding(
                get: { enabledAgents.first { $0.rawValue == defaultAgent }?.rawValue ?? enabledAgents.first?.rawValue ?? Agent.claude.rawValue },
                set: { defaultAgent = $0 }
            )) {
                ForEach(enabledAgents.count >= 2 ? enabledAgents : Agent.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
            } label: {
                SettingLabel(id)
            }
            .disabled(enabledAgents.count < 2)
            .settingRow(id, key: GeneralSettings.defaultAgentKey)
        } else if id == .claudeEnabled {
            agentToggle(id, isOn: $isClaudeEnabled, isLocked: isLocked, key: GeneralSettings.claudeKey) { store.refresh() }
        } else if id == .claudeModel {
            modelPicker(id, model: $claudeModel, effort: $claudeEffort, efforts: ClaudeLaunch.efforts, models: ClaudeLaunch.models.map { (slug: $0, name: $0.capitalized) }, key: GeneralSettings.claudeModelKey)
                .disabled(!isClaudeEnabled)
        } else if id == .claudeEffort {
            effortPicker(id, effort: $claudeEffort, efforts: ClaudeLaunch.efforts, key: GeneralSettings.claudeEffortKey)
                .disabled(!isClaudeEnabled)
        } else if id == .codexEnabled {
            agentToggle(id, isOn: $isCodexEnabled, isLocked: isLocked, key: GeneralSettings.codexKey) { store.applyCodexSetting() }
        } else if id == .codexModel {
            modelPicker(id, model: $codexModel, effort: $codexEffort, efforts: codexEfforts(codexModels), models: codexModels.map { (slug: $0.slug, name: $0.displayName) }, key: GeneralSettings.codexModelKey)
                .disabled(!isCodexEnabled)
        } else if id == .codexEffort {
            effortPicker(id, effort: $codexEffort, efforts: codexEfforts(codexModels), key: GeneralSettings.codexEffortKey)
                .disabled(!isCodexEnabled)
        } else if id == .antigravityEnabled {
            agentToggle(id, isOn: $isAntigravityEnabled, isLocked: isLocked, key: GeneralSettings.antigravityKey) { store.applyAntigravitySetting() }
        } else if id == .antigravityModel {
            modelPicker(id, model: $antigravityModel, effort: .constant(""), efforts: [], models: antigravityModels.map { (slug: $0.slug, name: $0.title) }, key: GeneralSettings.antigravityModelKey)
                .disabled(!isAntigravityEnabled)
        }
    }

    private func codexEfforts(_ models: [CodexModel]) -> [String] {
        models.first { $0.slug == codexModel }?.efforts ?? models.flatMap(\.efforts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    private func agentToggle(_ id: SettingID, isOn: Binding<Bool>, isLocked: Bool, key: String, onToggle: @escaping () -> Void) -> some View {
        Toggle(isOn: isOn) { SettingLabel(id) }
            .disabled(isOn.wrappedValue && isLocked)
            .onChange(of: isOn.wrappedValue, onToggle)
            .settingRow(id, key: key)
    }

    private func modelPicker(_ id: SettingID, model: Binding<String>, effort: Binding<String>, efforts: [String], models: [(slug: String, name: String)], key: String) -> some View {
        Picker(selection: model) {
            Text("Default").tag("")
            ForEach(models, id: \.slug) { Text($0.name).tag($0.slug) }
        } label: {
            SettingLabel(id)
        }
        .onChange(of: model.wrappedValue) {
            if !effort.wrappedValue.isEmpty, !efforts.contains(effort.wrappedValue) { effort.wrappedValue = "" }
        }
        .settingRow(id, key: key)
    }

    private func effortPicker(_ id: SettingID, effort: Binding<String>, efforts: [String], key: String) -> some View {
        Picker(selection: effort) {
            Text("Default").tag("")
            ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
        } label: {
            SettingLabel(id)
        }
        .settingRow(id, key: key)
    }
}

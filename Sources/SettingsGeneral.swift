import BerthCore
import SwiftUI

struct GeneralSettings: View {
    static let unloadIdleKey = "unloadIdleSessionsAfter"
    static var unloadIdleThreshold: TimeInterval {
        UserDefaults.standard.object(forKey: unloadIdleKey) == nil ? 14_400 : UserDefaults.standard.double(forKey: unloadIdleKey)
    }

    static let reviewKey = "reviewEnabled"
    static let conversationKey = "conversationEnabled"
    static let conversationViewKey = "conversationDefaultView"
    static let terminalBelowKey = "reviewTerminalBelow"
    static let worktreeKey = "startsInWorktree"
    static let languageServersKey = "languageServersEnabled"
    static let claudeKey = "claudeEnabled"
    static let claudeModelKey = "launchModel.claude"
    static let claudeEffortKey = "launchEffort.claude"
    static let defaultAgentKey = "newSessionAgent"
    static let codexKey = "codexEnabled"
    static let codexModelKey = "launchModel.codex"
    static let codexEffortKey = "launchEffort.codex"
    static let antigravityKey = "antigravityEnabled"
    static let antigravityModelKey = "launchModel.antigravity"
    static let keepsSessionsRunningKey = "keepsSessionsRunning"
    static let pullRequestPromptKey = "pullRequestPrompt"
    static let defaultPullRequestPrompt = "Summarize PR #{number} ({url})."
    static let issuePromptKey = "issuePrompt"
    static let issueCheckoutKey = "issueCheckout"
    static let defaultIssuePrompt = "Work on issue #{number} ({url})."

    @AppStorage(NeedsYouAlerts.notifiesKey) private var notifiesWhenNeeded = true
    @AppStorage(unloadIdleKey) private var unloadIdleAfter = 14_400.0
    @Environment(Store.self) private var store
    @AppStorage(worktreeKey) private var startsInWorktree = false
    @AppStorage(claudeKey) private var isClaudeEnabled = true
    @AppStorage(pullRequestPromptKey) private var pullRequestPrompt = defaultPullRequestPrompt
    @AppStorage(issuePromptKey) private var issuePrompt = defaultIssuePrompt
    @AppStorage(issueCheckoutKey) private var issueCheckout = NewSessionCheckout.preferred.rawValue
    @AppStorage(codexKey) private var isCodexEnabled = false
    @AppStorage(antigravityKey) private var isAntigravityEnabled = false
    @AppStorage(defaultAgentKey) private var defaultAgent = Agent.claude.rawValue
    @AppStorage(claudeModelKey) private var claudeModel = ""
    @AppStorage(claudeEffortKey) private var claudeEffort = ""
    @AppStorage(codexModelKey) private var codexModel = ""
    @AppStorage(codexEffortKey) private var codexEffort = ""
    @AppStorage(antigravityModelKey) private var antigravityModel = ""
    @AppStorage(keepsSessionsRunningKey) private var keepsSessionsRunning = false
    @AppStorage(ControlService.enabledKey) private var isControlEnabled = false
    @State private var control = ControlInstaller()
    @State private var showsSkillSheet = false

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
        SettingsForm(page: .general, hidden: hidden, footers: control.failure.map { [.controlEnabled: Text($0).foregroundStyle(.red)] } ?? [:]) { id in
            row(id, codexModels: codexModels, antigravityModels: antigravityModels)
        }
        .task(id: isAntigravityEnabled) {
            if isAntigravityEnabled { await store.loadLaunchModels(.antigravity) }
        }
        .sheet(isPresented: $showsSkillSheet) { ControlSkillSheet(installer: control) }
    }

    @ViewBuilder
    private func row(_ id: SettingID, codexModels: [CodexModel], antigravityModels: [LaunchModel]) -> some View {
        let enabledAgents = enabledAgents
        let isLocked = enabledAgents.count == 1
        if id == .startsInWorktree {
            Toggle(isOn: $startsInWorktree) { SettingLabel(id) }
                .settingRow(id, key: Self.worktreeKey)
        } else if id == .pullRequestPrompt {
            OpeningPromptField(id: id, prompt: $pullRequestPrompt, defaultPrompt: Self.defaultPullRequestPrompt)
                .settingRow(id, key: Self.pullRequestPromptKey)
        } else if id == .issuePrompt {
            OpeningPromptField(id: id, prompt: $issuePrompt, defaultPrompt: Self.defaultIssuePrompt)
                .settingRow(id, key: Self.issuePromptKey)
        } else if id == .issueCheckout {
            Picker(selection: $issueCheckout) {
                ForEach(NewSessionCheckout.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: Self.issueCheckoutKey)
        } else if id == .newSessionAgent {
            Picker(selection: Binding(
                get: { enabledAgents.first { $0.rawValue == defaultAgent }?.rawValue ?? enabledAgents.first?.rawValue ?? Agent.claude.rawValue },
                set: { defaultAgent = $0 }
            )) {
                ForEach(enabledAgents.count >= 2 ? enabledAgents : Agent.allCases, id: \.self) { Text($0.name).tag($0.rawValue) }
            } label: {
                SettingLabel(id)
            }
            .disabled(enabledAgents.count < 2)
            .settingRow(id, key: Self.defaultAgentKey)
        } else if id == .claudeEnabled {
            agentToggle(id, isOn: $isClaudeEnabled, isLocked: isLocked, key: Self.claudeKey) { store.refresh() }
        } else if id == .claudeModel {
            modelPicker(id, model: $claudeModel, effort: $claudeEffort, efforts: ClaudeLaunch.efforts, models: ClaudeLaunch.models.map { (slug: $0, name: $0.capitalized) }, key: Self.claudeModelKey)
                .disabled(!isClaudeEnabled)
        } else if id == .claudeEffort {
            effortPicker(id, effort: $claudeEffort, efforts: ClaudeLaunch.efforts, key: Self.claudeEffortKey)
                .disabled(!isClaudeEnabled)
        } else if id == .codexEnabled {
            agentToggle(id, isOn: $isCodexEnabled, isLocked: isLocked, key: Self.codexKey) { store.applyCodexSetting() }
        } else if id == .codexModel {
            modelPicker(id, model: $codexModel, effort: $codexEffort, efforts: codexEfforts(codexModels), models: codexModels.map { (slug: $0.slug, name: $0.displayName) }, key: Self.codexModelKey)
                .disabled(!isCodexEnabled)
        } else if id == .codexEffort {
            effortPicker(id, effort: $codexEffort, efforts: codexEfforts(codexModels), key: Self.codexEffortKey)
                .disabled(!isCodexEnabled)
        } else if id == .antigravityEnabled {
            agentToggle(id, isOn: $isAntigravityEnabled, isLocked: isLocked, key: Self.antigravityKey) { store.applyAntigravitySetting() }
        } else if id == .antigravityModel {
            modelPicker(id, model: $antigravityModel, effort: .constant(""), efforts: [], models: antigravityModels.map { (slug: $0.slug, name: $0.title) }, key: Self.antigravityModelKey)
                .disabled(!isAntigravityEnabled)
        } else if id == .keepsSessionsRunning {
            Toggle(isOn: $keepsSessionsRunning) { SettingLabel(id) }
                .settingRow(id, key: Self.keepsSessionsRunningKey)
        } else if id == .controlEnabled {
            Toggle(isOn: $isControlEnabled) { SettingLabel(id) }
                .onChange(of: isControlEnabled) { store.control.update() }
                .settingRow(id, key: ControlService.enabledKey)
        } else if id == .installBerthCommand {
            LabeledContent {
                Button(control.isCLIInstalled ? "Reinstall" : "Install") { control.installCLI() }
            } label: {
                Text(SettingsIndex.entry(id).title)
                Text(control.isCLIInstalled ? "Linked at ~/.local/bin/berth." : SettingsIndex.entry(id).detail)
            }
            .disabled(!isControlEnabled)
            .settingRow(id)
        } else if id == .installAgentSkill {
            LabeledContent {
                Button(control.isSkillInstalled ? "Reinstall…" : "Install…") { showsSkillSheet = true }
            } label: {
                SettingLabel(id)
            }
            .disabled(!isControlEnabled)
            .settingRow(id)
        } else if id == .unloadIdleSessions {
            Picker(selection: $unloadIdleAfter) {
                Text("Never").tag(0.0)
                Text("1 hour").tag(3600.0)
                Text("4 hours").tag(14_400.0)
                Text("1 day").tag(86_400.0)
            } label: {
                SettingLabel(id)
            }
            .settingRow(id, key: Self.unloadIdleKey)
        } else if id == .notifiesWhenNeeded {
            Toggle(isOn: $notifiesWhenNeeded) { SettingLabel(id) }
                .settingRow(id, key: NeedsYouAlerts.notifiesKey)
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

private struct OpeningPromptField: View {
    let id: SettingID
    @Binding var prompt: String
    let defaultPrompt: String

    var body: some View {
        let title = SettingsIndex.entry(id).title
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            TextField(title, text: $prompt, axis: .vertical)
                .labelsHidden()
                .lineLimit(2...6)
            HStack {
                Spacer()
                Button("Reset to Default") { prompt = defaultPrompt }
                    .disabled(prompt == defaultPrompt)
            }
        }
    }
}

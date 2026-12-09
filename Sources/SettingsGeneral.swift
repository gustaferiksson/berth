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

    private var codexModels: [CodexModel] { CodexModels.load(from: Store.codexDirectory) }

    private var enabledAgents: [Agent] {
        var agents: [Agent] = []
        if isClaudeEnabled { agents.append(.claude) }
        if isCodexEnabled { agents.append(.codex) }
        if isAntigravityEnabled { agents.append(.antigravity) }
        return agents
    }

    var body: some View {
        let enabledAgents = enabledAgents
        let isLocked = enabledAgents.count == 1
        let selectedAgent = Binding(
            get: { enabledAgents.first { $0.rawValue == defaultAgent }?.rawValue ?? enabledAgents.first?.rawValue ?? Agent.claude.rawValue },
            set: { defaultAgent = $0 }
        )
        Form {
            Section {
                Toggle("Start new sessions in a worktree", isOn: $startsInWorktree)
            } header: {
                Text("New Sessions")
            } footer: {
                Text("Sessions started in a folder inside a git repository get their own worktree and branch. Hold ⌥ in the launcher to start in the main checkout.")
            }
            Section {
                OpeningPromptField(title: "Pull requests", prompt: $pullRequestPrompt, defaultPrompt: Self.defaultPullRequestPrompt)
                OpeningPromptField(title: "Issues", prompt: $issuePrompt, defaultPrompt: Self.defaultIssuePrompt)
                Picker("Issues without a pull request open in", selection: $issueCheckout) {
                    ForEach(NewSessionCheckout.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
                }
            } header: {
                Text("Opening Prompts")
            } footer: {
                Text("Sent as the first prompt when you open a pull request, or an issue without a pull request, in a new session. Use {number}, {url} and {repo} (owner/name) anywhere, and {title} for issues. Leave a prompt empty to open the session without one.")
            }
            Section {
                if enabledAgents.count >= 2 {
                    Picker("New sessions start with", selection: selectedAgent) {
                        ForEach(enabledAgents, id: \.self) { Text($0.name).tag($0.rawValue) }
                    }
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("Hold ⌥⇧ in the launcher to start the first enabled agent other than the one picked in its agent chip. At least one stays on.")
            }
            AgentSection(
                harness: .claude,
                isEnabled: $isClaudeEnabled,
                isLocked: isLocked,
                model: $claudeModel,
                effort: $claudeEffort,
                models: ClaudeLaunch.models.map { (slug: $0, name: $0.capitalized) },
                efforts: ClaudeLaunch.efforts,
                footer: "Lists Claude sessions from ~/.claude. Model and effort apply per launch. Berth never edits settings.json."
            ) { store.refresh() }
            AgentSection(
                harness: .codex,
                isEnabled: $isCodexEnabled,
                isLocked: isLocked,
                model: $codexModel,
                effort: $codexEffort,
                models: codexModels.map { (slug: $0.slug, name: $0.displayName) },
                efforts: codexModels.first { $0.slug == codexModel }?.efforts ?? codexModels.flatMap(\.efforts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } },
                footer: "Lists Codex sessions from ~/.codex. Model and effort apply per launch. Berth never edits config.toml."
            ) { store.applyCodexSetting() }
            AgentSection(
                harness: .antigravity,
                isEnabled: $isAntigravityEnabled,
                isLocked: isLocked,
                model: $antigravityModel,
                effort: .constant(""),
                models: (store.launchModels[.antigravity] ?? []).map { (slug: $0.slug, name: $0.title) },
                efforts: [],
                footer: "Lists Antigravity sessions from ~/.gemini/antigravity-cli. The model applies to new sessions, and its reasoning effort is part of the model name. Berth never edits its files."
            ) { store.applyAntigravitySetting() }
            Section {
                Toggle("Keep sessions running when Berth quits", isOn: $keepsSessionsRunning)
            } header: {
                Text("Quitting")
            } footer: {
                Text("New tabs run behind a small background helper, so quitting or updating Berth leaves shells and agents running and relaunching reattaches them. Closing a tab or unloading an idle session still ends it. Applies to tabs opened after you turn it on.")
            }
            Section {
                Toggle("Let sessions control Berth", isOn: $isControlEnabled)
                    .onChange(of: isControlEnabled) { store.control.update() }
                if isControlEnabled {
                    ControlInstallRows(installer: control)
                }
            } header: {
                Text("Agent Control")
            } footer: {
                Text("Sessions in tabs opened after you turn this on get a berth command that lists tabs, opens terminals in their folder, reads their output and closes the ones they opened. It talks to Berth over a private socket in Application Support.")
            }
            Section {
                Picker("Unload idle sessions after", selection: $unloadIdleAfter) {
                    Text("Never").tag(0.0)
                    Text("1 hour").tag(3600.0)
                    Text("4 hours").tag(14_400.0)
                    Text("1 day").tag(86_400.0)
                }
            } header: {
                Text("Memory")
            } footer: {
                Text("Unloaded sessions stay in the sidebar and resume when clicked. Pinned, working and waiting sessions stay loaded.")
            }
            Section {
                Toggle("Notify when a session needs you", isOn: $notifiesWhenNeeded)
            } header: {
                Text("Notifications")
            } footer: {
                Text("The Dock icon always shows how many sessions need you.")
            }
        }
        .formStyle(.grouped)
        .task(id: isAntigravityEnabled) {
            if isAntigravityEnabled { await store.loadLaunchModels(.antigravity) }
        }
        .frame(height: 1000)
    }
}

private struct AgentSection: View {
    let harness: Harness
    @Binding var isEnabled: Bool
    let isLocked: Bool
    @Binding var model: String
    @Binding var effort: String
    let models: [(slug: String, name: String)]
    let efforts: [String]
    let footer: String
    let onToggle: () -> Void

    var body: some View {
        Section {
            Toggle("Enabled", isOn: $isEnabled)
                .disabled(isEnabled && isLocked)
                .onChange(of: isEnabled, onToggle)
            if isEnabled, !models.isEmpty {
                Picker("Model", selection: $model) {
                    Text("Default").tag("")
                    ForEach(models, id: \.slug) { Text($0.name).tag($0.slug) }
                }
                .onChange(of: model) {
                    if !effort.isEmpty, !efforts.contains(effort) { effort = "" }
                }
                Picker("Reasoning effort", selection: $effort) {
                    Text("Default").tag("")
                    ForEach(efforts, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
        } header: {
            Label {
                Text(harness.name)
            } icon: {
                Image(harness.asset)
            }
        } footer: {
            Text(footer)
        }
    }
}

private struct OpeningPromptField: View {
    let title: String
    @Binding var prompt: String
    let defaultPrompt: String

    var body: some View {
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

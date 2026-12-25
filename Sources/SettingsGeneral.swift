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
    static let nativeTranscriptKey = "conversationNativeTranscript"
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

    let page: SettingsTab
    @AppStorage(NeedsYouAlerts.notifiesKey) private var notifiesWhenNeeded = true
    @AppStorage(unloadIdleKey) private var unloadIdleAfter = 14_400.0
    @AppStorage(worktreeKey) private var startsInWorktree = false
    @AppStorage(pullRequestPromptKey) private var pullRequestPrompt = defaultPullRequestPrompt
    @AppStorage(issuePromptKey) private var issuePrompt = defaultIssuePrompt
    @AppStorage(issueCheckoutKey) private var issueCheckout = NewSessionCheckout.preferred.rawValue
    @AppStorage(keepsSessionsRunningKey) private var keepsSessionsRunning = false

    var body: some View {
        SettingsForm(page: page) { id in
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
            } else if id == .keepsSessionsRunning {
                Toggle(isOn: $keepsSessionsRunning) { SettingLabel(id) }
                    .settingRow(id, key: Self.keepsSessionsRunningKey)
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

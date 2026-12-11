import Foundation

public enum SettingsPageID: String, CaseIterable, Sendable {
    case general, appearance, sidebar, terminal, conversation, review, github, browser, simulator, remote, about
}

public enum SettingID: String, CaseIterable, Sendable {
    case startsInWorktree, pullRequestPrompt, issuePrompt, issueCheckout
    case newSessionAgent, claudeEnabled, claudeModel, claudeEffort, codexEnabled, codexModel, codexEffort, antigravityEnabled, antigravityModel
    case keepsSessionsRunning, controlEnabled, installBerthCommand, installAgentSkill, unloadIdleSessions, notifiesWhenNeeded
    case appearanceMode, windowBackground, matchesSidebarBackground, windowTransparency
    case sidebarPosition, groupingMode, finishedMembers, showsPlanUsage, sessionUsageDivisions, weeklyUsageDivisions, usageMeterStyle, showsUsagePercentages, showsHeadlessSessions, richPreviews
    case ghosttyConfig, ghosttyTheme, terminalOverrides
    case conversationEnabled, conversationDefaultView, conversationShellCompletions
    case conversationStyle, conversationBodyFont, conversationBodyFamily, conversationBodySize, conversationLineSpacing, conversationMessageWidth, resetConversationText
    case reviewEnabled, reviewColorScheme, reviewSyntaxColors, reviewFontFamily, reviewFontSize, reviewLineHeight, reviewShowsMinimap, reviewShowsBlame, reviewWrapsLines, reviewStylePreview
    case reviewDiffLayout, reviewTerminalBelow, reviewChangesAsTree
    case languageServersEnabled, deletePullRequestCopies, languageServerList, addLanguageServer
    case projectsEnabled, projectList, projectsAllowsEditing
    case browserSearchEngine, browserAppearance, browserKeepsWebsiteData, browserDeveloperTools, agentBrowserControl, browserExtensionsEnabled, browserExtensionList, addBrowserExtension
    case simulatorEnabled, agentSimulatorControl, simulatorMaxRunning
    case remoteEnabled, remoteToken, pairIPhone, regenerateRemoteToken, remotePushKeyFile, remotePushKeyID, remotePushTeamID, sendTestNotification
    case checkForUpdates
}

public struct SettingEntry: Identifiable, Sendable {
    public let id: SettingID
    public let title: String
    public let detail: String
    public let keywords: [String]
    public let key: String?
    public let gate: SettingID?
    public let showsDetail: Bool

    static func row(_ id: SettingID, _ title: String, _ detail: String, keywords: [String] = [], key: String? = nil, gate: SettingID? = nil) -> Self {
        Self(id: id, title: title, detail: detail, keywords: keywords, key: key, gate: gate, showsDetail: false)
    }

    static func captioned(_ id: SettingID, _ title: String, _ detail: String, keywords: [String] = [], key: String? = nil, gate: SettingID? = nil) -> Self {
        Self(id: id, title: title, detail: detail, keywords: keywords, key: key, gate: gate, showsDetail: true)
    }
}

public struct SettingSection: Identifiable, Sendable {
    public let title: String?
    public let footer: String?
    public let icon: String?
    public let entries: [SettingEntry]

    public var id: SettingID { entries[0].id }

    init(_ title: String?, footer: String? = nil, icon: String? = nil, _ entries: [SettingEntry]) {
        self.title = title
        self.footer = footer
        self.icon = icon
        self.entries = entries
    }
}

public struct SettingsPage: Identifiable, Sendable {
    public let id: SettingsPageID
    public let title: String
    public let symbol: String
    public let sections: [SettingSection]
}

public struct SettingLocation: Sendable {
    public let entry: SettingEntry
    public let section: SettingSection
    public let page: SettingsPage
}

public enum SettingsIndex {
    public static let pages = [general, appearance, sidebar, terminal, conversation, review, github, browser, simulator, remote, about]

    public static let locations = pages.flatMap { page in
        page.sections.flatMap { section in section.entries.map { SettingLocation(entry: $0, section: section, page: page) } }
    }

    private static let byID = Dictionary(locations.map { ($0.entry.id, $0) }) { first, _ in first }

    public static func location(of id: SettingID) -> SettingLocation {
        byID[id]!
    }

    public static func entry(_ id: SettingID) -> SettingEntry {
        byID[id]!.entry
    }

    public static func page(_ id: SettingsPageID) -> SettingsPage {
        pages.first { $0.id == id }!
    }
}

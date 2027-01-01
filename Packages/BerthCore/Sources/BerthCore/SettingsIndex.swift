import Foundation

public enum SettingsPageID: String, CaseIterable, Sendable {
    case general
    case openingPrompts = "general.openingPrompts"
    case appearance, sidebar
    case usage = "sidebar.usage"
    case terminal, agents
    case claude = "agents.claude"
    case codex = "agents.codex"
    case antigravity = "agents.antigravity"
    case control, conversation
    case conversationText = "conversation.text"
    case review
    case diffStyle = "review.diffStyle"
    case reviewLayout = "review.layout"
    case languageServers = "review.languageServers"
    case github, browser
    case extensions = "browser.extensions"
    case simulator, remote
    case pushNotifications = "remote.push"
    case about
}

public enum SettingsTint: String, Sendable {
    case gray, graphite, blue, cyan, teal, green, orange, red, pink, purple, indigo
}

public enum SettingID: String, CaseIterable, Sendable {
    case localProjects, startsInWorktree, pullRequestPrompt, issuePrompt, issueCheckout
    case newSessionAgent, claudeEnabled, claudeModel, claudeEffort, codexEnabled, codexModel, codexEffort, antigravityEnabled, antigravityModel
    case opensAtLogin, keepsSessionsRunning, controlEnabled, installBerthCommand, installAgentSkill, claudeChannels, unloadIdleSessions, notifiesWhenNeeded
    case appearanceMode, windowBackground, matchesSidebarBackground, windowTransparency
    case sidebarPosition, groupingMode, finishedMembers, secondLineProject, secondLineBranch, secondLineActivity, showsPlanUsage, sessionUsageDivisions, weeklyUsageDivisions, usageMeterStyle, showsUsagePercentages, showsHeadlessSessions, richPreviews
    case ghosttyConfig, ghosttyTheme, terminalOverrides
    case conversationEnabled, conversationDefaultView, conversationShellCompletions
    case conversationStyle, conversationBodyFont, conversationBodyFamily, conversationBodySize, conversationLineSpacing, conversationMessageWidth, resetConversationText
    case reviewEnabled, reviewColorScheme, reviewSyntaxColors, reviewFontFamily, reviewFontSize, reviewLineHeight, reviewShowsMinimap, reviewShowsBlame, reviewWrapsLines, reviewStylePreview
    case reviewDiffLayout, reviewTerminalBelow, reviewChangesAsTree
    case languageServersEnabled, deletePullRequestCopies, languageServerList, addLanguageServer
    case projectsEnabled, projectList, projectsAllowsEditing
    case browserSearchEngine, browserAppearance, browserKeepsWebsiteData, browserDeveloperTools, agentBrowserControl, browserExtensionsEnabled, browserExtensionList, addBrowserExtension
    case simulatorEnabled, agentSimulatorControl, simulatorMaxRunning
    case remoteEnabled, remoteTerminals, remoteToken, pairIPhone, copyMacLink, regenerateRemoteToken, otherMacs, addMac, remotePushKeyFile, remotePushKeyID, remotePushTeamID, sendTestNotification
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
    public let entries: [SettingEntry]

    public var id: SettingID { entries[0].id }

    init(_ title: String?, footer: String? = nil, _ entries: [SettingEntry]) {
        self.title = title
        self.footer = footer
        self.entries = entries
    }
}

public struct SettingsPage: Identifiable, Sendable {
    public enum Place: Sendable, Equatable {
        case category(group: Int)
        case subpage(parent: SettingsPageID)
    }

    public let id: SettingsPageID
    public let title: String
    public let summary: String
    public let symbol: String
    public let image: String?
    public let tint: SettingsTint
    public let place: Place
    public let sections: [SettingSection]

    init(_ id: SettingsPageID, _ title: String, _ summary: String, symbol: String, image: String? = nil, tint: SettingsTint, place: Place, sections: [SettingSection]) {
        self.id = id
        self.title = title
        self.summary = summary
        self.symbol = symbol
        self.image = image
        self.tint = tint
        self.place = place
        self.sections = sections
    }

    public var parent: SettingsPageID? {
        guard case let .subpage(parent) = place else { return nil }

        return parent
    }

    public var group: Int? {
        guard case let .category(group) = place else { return nil }

        return group
    }

    public var trail: String {
        parent.map { "\(SettingsIndex.page($0).title) › \(title)" } ?? title
    }
}

public struct SettingLocation: Sendable {
    public let entry: SettingEntry
    public let section: SettingSection
    public let page: SettingsPage
}

public enum SettingsIndex {
    public static let pages = [
        general, openingPrompts, appearance, sidebar, usage, terminal, agents, claude, codex, antigravity, control, conversation, conversationText,
        review, diffStyle, reviewLayout, languageServers, github, browser, extensions, simulator, remote, pushNotifications, about,
    ]

    public static let sidebarGroups = Dictionary(grouping: pages.filter { $0.group != nil }) { $0.group ?? 0 }.sorted { $0.key < $1.key }.map(\.value)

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

    public static func subpages(of id: SettingsPageID) -> [SettingsPage] {
        pages.filter { $0.parent == id }
    }
}

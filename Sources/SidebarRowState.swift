import BerthCore
import BerthUI
import Foundation
import Observation

@Observable
final class SidebarRowState {
    var isSelected: Bool
    var isUnread: Bool
    var session: SessionSummary?
    var live: LiveSession?
    var wait: BackgroundWait?
    var line: LiveLine?
    var tabID: Tab.ID?
    var tab: Tab?
    var task: StoredTask?
    var suggestion: TaskSuggestion?
    var issue: IssueRef?
    var heading: SessionTask?
    var sharedPullRequest: PullRequest?

    var status: RowState? {
        RowState(live: live, isWaitingOnTasks: wait?.waitsOnAgent == false)
    }

    init(isSelected: Bool, isUnread: Bool) {
        self.isSelected = isSelected
        self.isUnread = isUnread
    }
}

extension Store {
    var selection: SidebarItem? {
        guard let tab = tabs.first(where: { $0.id == mainTabID }) else { return nil }

        if showsProjects, let project = project(ofTab: tab) { return .project(project.id) }
        if let sessionID = tab.sessionID, activeSessions.contains(where: { $0.id == sessionID }) {
            return .session(sessionID)
        }
        return .tab(tab.id)
    }

    var multiSelectedTabs: [Tab] {
        selectedLast.compactMap { item in
            if case let .tab(id) = item { return tabs.first { $0.id == id } }
            if case let .project(id) = item { return listedProjects.first { $0.id == id }.flatMap(tab(of:)) }
            guard case let .session(id) = item else { return nil }

            return tab(forSession: id)
        }
    }

    var multiSelectedSessions: [SessionSummary] {
        selectedLast.compactMap { item in
            guard case let .session(id) = item else { return nil }

            return sessionsByID[id]
        }
    }

    private var selectedLast: [SidebarItem] {
        let current = selection
        return multiSelection.filter { $0 != current } + multiSelection.filter { $0 == current }
    }

    func hasUnseenActivity(_ session: SessionSummary) -> Bool {
        guard let seen = seenAt[session.id] else { return false }

        return (session.lastOutput ?? session.lastActivity) > seen
    }

    func isUnread(_ session: SessionSummary) -> Bool {
        guard !isDelegate(session.id), hasUnseenActivity(session) else { return false }

        let isViewed = isAppActive && tabs.contains { ($0.id == selectedTabID || separateWindows[$0.id] != nil) && $0.sessionID == session.id }
        return !isViewed && liveBySession[session.id]?.activity != .working
    }

    func rowState(of item: SidebarItem) -> SidebarRowState {
        if let state = sidebarRows[item] { return state }

        let isUnread = if case let .session(id) = item { unreadSessionIDs.contains(id) } else { false }
        let state = SidebarRowState(isSelected: selectedSidebarItems.contains(item), isUnread: isUnread)
        sidebarRows[item] = state
        return state
    }

    func syncSidebarValues<Value: Equatable>(_ values: [String: Value], from previous: [String: Value], at keyPath: ReferenceWritableKeyPath<SidebarRowState, Value?>, item: (String) -> SidebarItem = SidebarItem.session) {
        for (id, value) in values where previous[id] != value {
            rowState(of: item(id))[keyPath: keyPath] = value
        }
        for id in previous.keys where values[id] == nil {
            sidebarRows[item(id)]?[keyPath: keyPath] = nil
        }
    }

    func syncSidebarTabs(from previous: UniqueList<Tab>) {
        let open = Set(tabs.map(\.id))
        for tab in previous where !open.contains(tab.id) {
            sidebarRows.removeValue(forKey: .tab(tab.id))?.tab = nil
        }

        for tab in tabs {
            let row = rowState(of: .tab(tab.id))
            let old = row.tab
            if old?.label !== tab.label || old?.sessionID != tab.sessionID || old?.cwd != tab.cwd || old?.agent != tab.agent || old?.isHosted != tab.isHosted {
                row.tab = tab
            }
        }
    }

    func syncSidebarRows() {
        let main = tabs.first { $0.id == mainTabID }
        let selected: Set<SidebarItem> = if !multiSelection.isEmpty {
            Set(multiSelection)
        } else if let sidebarCursor {
            [sidebarCursor]
        } else {
            Set([main.map { SidebarItem.tab($0.id) }, main?.sessionID.map(SidebarItem.session)].compactMap(\.self))
        }
        let unread = Set(sessionsByID.values.filter(isUnread).map(\.id))

        for item in selected.symmetricDifference(selectedSidebarItems) {
            sidebarRows[item]?.isSelected = selected.contains(item)
        }
        for id in unread.symmetricDifference(unreadSessionIDs) {
            sidebarRows[.session(id)]?.isUnread = unread.contains(id)
        }
        selectedSidebarItems = selected
        unreadSessionIDs = unread
    }
}

func liveText(state: RowState?, line: LiveLine?, wait: BackgroundWait?, recap: String?) -> String? {
    switch state {
    case let .needsYou(reason, _): if case let .waitsFor(text) = line { text } else { LiveLine.request(reason) }
    case .compacting: "Compacting the conversation"
    case .working, .waitingOnTasks: if let wait { wait.title } else if case let .doing(text) = line { text } else { recap ?? "Working" }
    case .runningShell, nil: recap
    }
}

func waitingChildrenText(_ count: Int) -> String {
    count == 1 ? "A delegate needs you" : "\(count) delegates need you"
}
